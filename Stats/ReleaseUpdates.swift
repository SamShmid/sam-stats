//
//  ReleaseUpdates.swift
//  Sam-stats
//
//  The one part of Sam-stats that uses the network. It asks the GitHub API for
//  the latest release of SamShmid/sam-stats (at launch, then once a day while
//  the app stays open, and from "Check for Updates…"), and when a newer build
//  is installed it downloads that release's zip from the same repository.
//  Nothing else in the app talks to the network; audit/local_only_audit.py
//  allows networking APIs and URLs in this file only, and only these addresses.
//
//  Before anything is installed: the zip's SHA-256 must match the one in the
//  release notes, every zip entry must stay inside Sam-stats.app (no absolute
//  paths, no "..", links only to places inside the bundle), and the app must be
//  Developer ID signed by team YDVVF4HW49, notarized by Apple (signature
//  requirement and spctl's "source=Notarized Developer ID"), and have the bundle
//  id eu.exelban.Stats and the build number the release names.
//
//  Conventions follow Sparkle (the usual macOS updater): check at launch and
//  every 24 hours, a setting to turn automatic checks off, a setting to install
//  automatically (off by default), release notes in the prompt, Install / Later,
//  "Check for Updates…" in the application menu, no install attempt from a
//  read-only or translocated location.
//
//  Also, while the switch-over release is current: removes the separate
//  LaunchAgent used before this (com.sam.sam-stats-update), moving its files to
//  the Trash. To be deleted in the release after that.
//

import Cocoa
import CryptoKit
import Compression
import Security
import os
import Kit

internal struct SamStatsRelease {
    let tag: String
    let version: String
    let build: Int
    let sha256: String
    let zipURL: URL
    let notes: String
}

internal final class ReleaseUpdates: NSObject, URLSessionTaskDelegate {
    static let shared = ReleaseUpdates()

    static let defaultAPI = "https://api.github.com/repos/SamShmid/sam-stats/releases/latest"
    static let defaultDownloadPrefix = "https://github.com/SamShmid/sam-stats/releases/download/"
    static let team = "YDVVF4HW49"
    static let bundleID = "eu.exelban.Stats"
    static let appName = "Sam-stats.app"
    // the place the old LaunchAgent installed to; only a copy there removes it
    static let installedPath = "/Applications/Sam-stats.app"
    // Developer ID Application certificate of team YDVVF4HW49, notarized by Apple
    static let requirement = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"YDVVF4HW49\" and notarized"
    static let oldAgentLabel = "com.sam.sam-stats-update"
    static let oldFolder = "Library/Application Support/Sam-stats Updater"
    // Sparkle's default SUScheduledCheckInterval
    static let interval: TimeInterval = 24 * 60 * 60

    static let autoCheckKey = "SamStatsUpdates_autoCheck"
    static let autoInstallKey = "SamStatsUpdates_autoInstall"
    static let lastCheckKey = "SamStatsUpdates_lastCheck"

    enum Answer { case install, later }

    // Fixed for the app. The unit tests (Tests/ReleaseUpdatesTests.swift, compiled
    // together with this file) point these at local fixtures; nothing outside
    // code compiled with this file can change them.
    var apiURL = URL(string: ReleaseUpdates.defaultAPI)!
    var downloadPrefix = ReleaseUpdates.defaultDownloadPrefix
    var bundleURL = Bundle.main.bundleURL
    var ask: ((SamStatsRelease) -> Answer)?
    var tell: ((String, String?) -> Void)?
    var relaunch: ((URL) -> Void)?
    var move: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
    var launchctl: ([String]) -> Int32? = ReleaseUpdates.runLaunchctl
    // Size limits: a release zip is about 8 MB and unpacks to about 20 MB.
    var maxDownload = 256 * 1024 * 1024
    var maxUnpacked = 1024 * 1024 * 1024
    // the open update or message window (not modal: the menu bar keeps updating)
    private(set) var window: ReleasePromptWindow?
    var finished: ((String) -> Void)?   // the outcome of each check (tests)

    private let log = Logger(subsystem: "eu.exelban.Stats", category: "ReleaseUpdates")
    private var timer: Timer?
    private(set) var busy = false

    // A new session for each request, closed once the request is done, so no
    // connection stays open between checks.
    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.waitsForConnectivity = false
        config.httpAdditionalHeaders = ["Accept": "application/vnd.github+json", "User-Agent": "Sam-stats"]
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    var autoCheck: Bool {
        get { Store.shared.bool(key: ReleaseUpdates.autoCheckKey, defaultValue: true) }
        set {
            Store.shared.set(key: ReleaseUpdates.autoCheckKey, value: newValue)
            self.scheduleNext()
        }
    }
    var autoInstall: Bool {
        get { Store.shared.bool(key: ReleaseUpdates.autoInstallKey, defaultValue: false) }
        set { Store.shared.set(key: ReleaseUpdates.autoInstallKey, value: newValue) }
    }
    var lastCheck: Date? {
        get {
            let ts = Store.shared.int(key: ReleaseUpdates.lastCheckKey, defaultValue: 0)
            return ts > 0 ? Date(timeIntervalSince1970: TimeInterval(ts)) : nil
        }
        set { Store.shared.set(key: ReleaseUpdates.lastCheckKey, value: Int(newValue?.timeIntervalSince1970 ?? 0)) }
    }

    // MARK: - schedule

    func start() {
        self.trashLeftoverFromLastInstall()
        if self.bundleURL.path == ReleaseUpdates.installedPath {
            self.removeOldLaunchAgent(home: FileManager.default.homeDirectoryForCurrentUser)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(self.didWake), name: NSWorkspace.didWakeNotification, object: nil)
        // a check at every launch, then once a day while the app stays open
        self.scheduleNext(delay: 5)
    }

    // Seconds until the next scheduled check: 24 h after the last one, now if
    // that is past (for example after the Mac slept through it), and now if the
    // clock moved back past the last check.
    static func nextCheckDelay(lastCheck: Date?, now: Date, interval: TimeInterval = ReleaseUpdates.interval) -> TimeInterval {
        guard let last = lastCheck, last <= now else { return 0 }
        return max(0, last.addingTimeInterval(interval).timeIntervalSince(now))
    }

    // Timers do not count time asleep, so the delay is worked out from the
    // date of the last check, again at every wake.
    func scheduleNext(delay: TimeInterval? = nil) {
        let run = {
            self.timer?.invalidate()
            self.timer = nil
            guard self.autoCheck else {
                self.log.info("automatic update checks are off")
                return
            }
            let wait = delay ?? ReleaseUpdates.nextCheckDelay(lastCheck: self.lastCheck, now: Date())
            let t = Timer(timeInterval: wait, repeats: false) { [weak self] _ in self?.check(userInitiated: false) }
            t.tolerance = min(max(wait / 10, 1), 600)
            RunLoop.main.add(t, forMode: .common)
            self.timer = t
            self.log.info("next update check in \(Int(wait), privacy: .public) s")
        }
        Thread.isMainThread ? run() : DispatchQueue.main.async(execute: run)
    }

    @objc private func didWake() {
        // give the network a moment to come back
        self.scheduleNext(delay: max(10, ReleaseUpdates.nextCheckDelay(lastCheck: self.lastCheck, now: Date())))
    }

    // MARK: - check

    @objc func checkForUpdates(_ sender: Any?) {
        self.check(userInitiated: true)
    }

    func check(userInitiated: Bool) {
        guard !self.busy else {
            if userInitiated {
                if let w = self.window, w.isVisible { w.show() } else { self.say(localizedString("An update check is already in progress.")) }
            }
            return
        }
        self.busy = true
        self.log.info("checking for updates (\(userInitiated ? "by hand" : "scheduled", privacy: .public))")
        let session = self.makeSession()
        session.dataTask(with: self.apiURL) { data, response, err in
            DispatchQueue.main.async {
                self.lastCheck = Date()
                self.handle(data: data, response: response, error: err, userInitiated: userInitiated)
            }
        }.resume()
        session.finishTasksAndInvalidate()
    }

    private func finish(_ outcome: String) {
        self.busy = false
        self.finished?(outcome)
        self.scheduleNext()
    }

    private func handle(data: Data?, response: URLResponse?, error: Error?, userInitiated: Bool) {
        if let http = response as? HTTPURLResponse, http.statusCode == 404 {
            self.log.info("no release published yet")
            if userInitiated { self.say(localizedString("No release of Sam-stats has been published yet.")) }
            return self.finish("no release")
        }
        let ok = (response as? HTTPURLResponse).map { $0.statusCode == 200 } ?? true
        guard error == nil, ok, let data, let release = self.parse(data) else {
            self.log.error("update check failed: \(error?.localizedDescription ?? "unreadable release info", privacy: .public)")
            if userInitiated {
                self.say(localizedString("Could not check for updates."), localizedString("GitHub could not be reached, or the release information was not readable."))
            }
            return self.finish("check failed")
        }
        let have = self.installedBuild
        guard release.build > have else {
            self.log.info("up to date (installed build \(have, privacy: .public), latest \(release.tag, privacy: .public))")
            if userInitiated { self.say(localizedString("Sam-stats is up to date."), "\(self.installedVersion) (build \(have))") }
            return self.finish("up to date")
        }
        self.log.info("update available: build \(have, privacy: .public) -> \(release.tag, privacy: .public)")
        if let problem = self.locationProblem() {
            self.log.error("cannot install here: \(problem, privacy: .public)")
            if userInitiated {
                self.say(localizedString("A new version of Sam-stats is available"), problem)
            }
            return self.finish("cannot install here")
        }
        if self.autoInstall && !userInitiated {
            return self.install(release, silent: true)
        }
        self.prompt(release) { answer in
            switch answer {
            case .install:
                self.log.info("Install chosen for \(release.tag, privacy: .public)")
                self.install(release, silent: false)
            case .later:
                // asked again at the next check (Sparkle's "Remind Me Later")
                self.log.info("Later chosen for \(release.tag, privacy: .public)")
                self.finish("later")
            }
        }
    }

    // read from disk each time (Bundle caches its Info.plist)
    private var installedInfo: NSDictionary? { NSDictionary(contentsOf: self.bundleURL.appendingPathComponent("Contents/Info.plist")) }
    var installedBuild: Int { (self.installedInfo?["SamStatsBuild"] as? Int) ?? 0 }
    private var installedVersion: String { (self.installedInfo?["CFBundleShortVersionString"] as? String) ?? "?" }

    // Same rules as the old script: tag local-v<version>-<build>, not a draft or
    // pre-release, "SHA-256: <hex>" in the notes, and a Sam-stats-<version>.zip
    // asset whose address is this repository's release download for that tag.
    func parse(_ data: Data) -> SamStatsRelease? {
        guard let r = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if (r["draft"] as? Bool) != false || (r["prerelease"] as? Bool) != false { return nil }
        guard let tag = r["tag_name"] as? String,
              let m = ReleaseUpdates.match("^local-v([0-9][0-9A-Za-z.]*)-([0-9]+)$", tag), m.count == 3,
              let build = Int(m[2]) else { return nil }
        let notes = (r["body"] as? String) ?? ""
        guard let sha = ReleaseUpdates.match("SHA-256: ([0-9a-f]{64})", notes)?.last else { return nil }
        var zip: URL?
        for a in (r["assets"] as? [[String: Any]]) ?? [] {
            guard let name = a["name"] as? String, let url = a["browser_download_url"] as? String,
                  ReleaseUpdates.match("^Sam-stats-[0-9A-Za-z.]+\\.zip$", name) != nil,
                  url == self.downloadPrefix + tag + "/" + name else { continue }
            zip = URL(string: url)
            break
        }
        guard let zip else { return nil }
        return SamStatsRelease(tag: tag, version: m[1], build: build, sha256: sha, zipURL: zip, notes: notes)
    }

    // first match of an ASCII pattern: [whole, group1, ...]
    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let rx = try? NSRegularExpression(pattern: pattern),
              let m = rx.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: text).map { String(text[$0]) } ?? ""
        }
    }

    // Sparkle does not try to update an app that is translocated or not writable.
    func locationProblem() -> String? {
        let path = self.bundleURL.path
        if path.contains("/AppTranslocation/") {
            return localizedString("macOS is running Sam-stats from a temporary copy. Move Sam-stats to the Applications folder, open it from there, and check again.")
        }
        let fm = FileManager.default
        let parent = self.bundleURL.deletingLastPathComponent().path
        if !fm.isWritableFile(atPath: parent) || !fm.isWritableFile(atPath: path) {
            return localizedString("Sam-stats cannot replace itself in this folder. Install the update from the GitHub release by hand, or move Sam-stats to a folder you can write to.")
        }
        return nil
    }

    // MARK: - prompt

    // Not modal: the widgets update through the main queue, which a modal
    // alert started from a dispatch block would hold up until it closed.
    func prompt(_ release: SamStatsRelease, then: @escaping (Answer) -> Void) {
        if let ask = self.ask { return then(ask(release)) }
        let w = ReleasePromptWindow(
            title: localizedString("A new version of Sam-stats is available"),
            message: "Sam-stats \(release.version) (build \(release.build)) is available. You have \(self.installedVersion) (build \(self.installedBuild)). Release notes:",
            notes: release.notes,
            primary: localizedString("Install and Relaunch"),
            secondary: localizedString("Later")
        ) { [weak self] primary in
            self?.window = nil
            then(primary ? .install : .later)
        }
        self.window?.dismiss()
        self.window = w
        w.show()
    }

    private func say(_ message: String, _ info: String? = nil) {
        self.log.info("message: \(message, privacy: .public)")
        if let tell = self.tell { return tell(message, info) }
        let w = ReleasePromptWindow(title: message, message: info ?? "", notes: nil, primary: localizedString("OK"), secondary: nil) { [weak self] _ in
            self?.window = nil
        }
        self.window?.dismiss()
        self.window = w
        w.show()
    }

    // MARK: - install

    private func install(_ release: SamStatsRelease, silent: Bool) {
        self.log.info("downloading \(release.zipURL.lastPathComponent, privacy: .public) of \(release.tag, privacy: .public)")
        let session = self.makeSession()
        let limit = self.maxDownload
        var tooLarge = false
        var watch: NSKeyValueObservation?
        let task = session.downloadTask(with: release.zipURL) { tmp, response, err in
            watch?.invalidate()
            let result: Result<URL, InstallError>
            if tooLarge {
                result = .failure(.download("larger than \(limit / 1024 / 1024) MB"))
            } else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                result = .failure(.download("HTTP \(http.statusCode)"))
            } else if let tmp, err == nil {
                result = self.verifyAndStage(zip: tmp, release: release)
            } else {
                result = .failure(.download(err?.localizedDescription ?? "no file"))
            }
            DispatchQueue.main.async {
                switch result {
                case .failure(let e):
                    self.log.error("not installing \(release.tag, privacy: .public): \(e.text, privacy: .public)")
                    if !silent { self.say(localizedString("The update was not installed."), e.text) }
                    self.finish("refused: \(e.text)")
                case .success(let staged):
                    if let problem = self.swap(staged: staged) {
                        self.log.error("not installing \(release.tag, privacy: .public): \(problem.text, privacy: .public)")
                        // a broken swap is always reported, even for automatic installs
                        if !silent || problem.broken { self.say(localizedString("The update was not installed."), problem.text) }
                        return self.finish("refused: \(problem.text)")
                    }
                    self.log.info("installed \(release.tag, privacy: .public); relaunching")
                    if let relaunch = self.relaunch {
                        self.busy = false
                        self.finished?("installed")
                        return relaunch(self.bundleURL)
                    }
                    self.relaunchApp()
                }
            }
        }
        // stop a download that grows past the limit
        watch = task.observe(\.countOfBytesReceived) { t, _ in
            if t.countOfBytesReceived > Int64(limit) && !tooLarge {
                tooLarge = true
                t.cancel()
            }
        }
        task.resume()
        session.finishTasksAndInvalidate()
    }

    enum InstallError: Error {
        case download(String), checksum, zip(String), app(String), signature(String), place(String)
        var text: String {
            switch self {
            case .download(let s): return "download failed (\(s))"
            case .checksum: return "the download does not match the SHA-256 published with the release"
            case .zip(let s): return "the zip is not safe to unpack (\(s))"
            case .app(let s): return "the download is not the expected app (\(s))"
            case .signature(let s): return "signature check failed (\(s))"
            case .place(let s): return "could not put the new version in place (\(s))"
            }
        }
    }

    // Runs on the download queue. On success the checked app sits next to the
    // running one as .Sam-stats.new.app (same volume, so the swap is two renames).
    func verifyAndStage(zip: URL, release: SamStatsRelease) -> Result<URL, InstallError> {
        let size = ((try? FileManager.default.attributesOfItem(atPath: zip.path))?[.size] as? Int) ?? 0
        guard size <= self.maxDownload else { return .failure(.download("larger than \(self.maxDownload / 1024 / 1024) MB")) }
        guard let data = try? Data(contentsOf: zip) else { return .failure(.download("unreadable")) }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == release.sha256 else { return .failure(.checksum) }
        if let problem = ZipCheck.problem(data, root: ReleaseUpdates.appName + "/", maxUnpacked: self.maxUnpacked) { return .failure(.zip(problem)) }

        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("Sam-stats-update-\(UUID().uuidString)")
        let out = work.appendingPathComponent("x")
        do { try fm.createDirectory(at: out, withIntermediateDirectories: true) } catch { return .failure(.place("temporary folder")) }
        defer { try? fm.removeItem(at: work) }

        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zip.path, out.path]
        do { try unzip.run(); unzip.waitUntilExit() } catch { return .failure(.zip("ditto did not run")) }
        guard unzip.terminationStatus == 0 else { return .failure(.zip("ditto failed")) }
        guard (try? fm.contentsOfDirectory(atPath: out.path)) == [ReleaseUpdates.appName] else { return .failure(.zip("expected only \(ReleaseUpdates.appName)")) }
        let app = out.appendingPathComponent(ReleaseUpdates.appName)
        guard ReleaseUpdates.unpackedSize(out) <= self.maxUnpacked else { return .failure(.zip("unpacks to more than \(self.maxUnpacked / 1024 / 1024) MB")) }

        if let problem = ReleaseUpdates.appProblem(app, build: release.build) { return .failure(.app(problem)) }
        if let problem = ReleaseUpdates.signatureProblem(app) { return .failure(.signature(problem)) }

        let parent = self.bundleURL.deletingLastPathComponent()
        let staged = parent.appendingPathComponent(".Sam-stats.new.app")
        try? fm.removeItem(at: staged)   // a half-written stage of our own from an earlier attempt
        let copy = Process()
        copy.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        copy.arguments = [app.path, staged.path]
        do { try copy.run(); copy.waitUntilExit() } catch { return .failure(.place("ditto did not run")) }
        guard copy.terminationStatus == 0 else {
            try? fm.removeItem(at: staged)
            return .failure(.place("cannot write to \(parent.lastPathComponent)"))
        }
        // check again the copy that will be moved into place
        if let problem = ReleaseUpdates.appProblem(staged, build: release.build) {
            try? fm.removeItem(at: staged)
            return .failure(.app("staged copy: \(problem)"))
        }
        if let problem = ReleaseUpdates.signatureProblem(staged) {
            try? fm.removeItem(at: staged)
            return .failure(.signature("staged copy: \(problem)"))
        }
        return .success(staged)
    }

    static func appProblem(_ app: URL, build: Int) -> String? {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else { return "no Info.plist" }
        guard (info["CFBundleIdentifier"] as? String) == ReleaseUpdates.bundleID else { return "bundle id" }
        guard (info["SamStatsBuild"] as? Int) == build else { return "build number differs from the release" }
        return nil
    }

    // bytes of all regular files under a folder (links not followed)
    static func unpackedSize(_ dir: URL) -> Int {
        var total = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys) else { return Int.max }
        for case let f as URL in files {
            if let v = try? f.resourceValues(forKeys: Set(keys)), v.isRegularFile == true { total += v.fileSize ?? 0 }
        }
        return total
    }

    // Developer ID of the team and notarized (signature requirement, every
    // nested binary, strict), plus Gatekeeper's own verdict like the old script:
    // with Gatekeeper switched off spctl accepts anything, so its source is read.
    static func signatureProblem(_ app: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return "not signed" }
        var req: SecRequirement?
        guard SecRequirementCreateWithString(ReleaseUpdates.requirement as CFString, [], &req) == errSecSuccess, let req else { return "requirement" }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        let status = SecStaticCodeCheckValidity(code, flags, req)
        guard status == errSecSuccess else {
            return status == errSecCSReqFailed ? "not a notarized Developer ID build of team \(ReleaseUpdates.team)" : "invalid signature (\(status))"
        }
        let spctl = Process()
        spctl.executableURL = URL(fileURLWithPath: "/usr/sbin/spctl")
        spctl.arguments = ["-a", "-t", "exec", "-vv", app.path]
        let pipe = Pipe()
        spctl.standardOutput = pipe
        spctl.standardError = pipe
        do { try spctl.run() } catch { return "spctl did not run" }
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        spctl.waitUntilExit()
        guard spctl.terminationStatus == 0, text.split(separator: "\n").contains("source=Notarized Developer ID") else {
            return "Gatekeeper does not accept it as notarized"
        }
        return nil
    }

    struct SwapProblem { let text: String; let broken: Bool }

    // Swap in place: same path, so Login Items and the fan helper approval stay
    // valid. The old copy is moved aside and goes to the Trash at the next start.
    // If the new copy cannot be moved in and the old one cannot be moved back,
    // the old one is made visible next to it and the message says how to recover.
    func swap(staged: URL) -> SwapProblem? {
        let fm = FileManager.default
        let target = self.bundleURL
        let parent = target.deletingLastPathComponent()
        let old = parent.appendingPathComponent(".Sam-stats.old.app")
        if fm.fileExists(atPath: old.path) {
            do { try fm.trashItem(at: old, resultingItemURL: nil) } catch {
                try? fm.removeItem(at: staged)
                return SwapProblem(text: "an older copy is in the way: \(error.localizedDescription)", broken: false)
            }
        }
        do { try self.move(target, old) } catch {
            try? fm.removeItem(at: staged)
            return SwapProblem(text: "could not move the running app aside: \(error.localizedDescription)", broken: false)
        }
        do { try self.move(staged, target) } catch {
            let why = error.localizedDescription
            if (try? self.move(old, target)) != nil {
                try? fm.removeItem(at: staged)
                return SwapProblem(text: "could not put the new app in place, kept the old one: \(why)", broken: false)
            }
            let visible = parent.appendingPathComponent("Sam-stats (previous version).app")
            if !fm.fileExists(atPath: visible.path), (try? self.move(old, visible)) != nil {
                return SwapProblem(text: "Sam-stats could not be replaced (\(why)). The previous version is now \"\(visible.path)\": open it, or rename it to \(target.lastPathComponent). The checked new version is at \"\(staged.path)\".", broken: true)
            }
            return SwapProblem(text: "Sam-stats could not be replaced (\(why)). The previous version is the hidden folder \"\(old.path)\" (in Finder press Command-Shift-Period to show hidden files); rename it to \(target.lastPathComponent). Or download the release again from GitHub.", broken: true)
        }
        return nil
    }

    // reopen the new copy once this process has quit
    private func relaunchApp() {
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh", "\(getpid())", self.bundleURL.path]
        try? relaunch.run()
        NSApp.terminate(nil)
    }

    private func trashLeftoverFromLastInstall() {
        let old = self.bundleURL.deletingLastPathComponent().appendingPathComponent(".Sam-stats.old.app")
        guard FileManager.default.fileExists(atPath: old.path) else { return }
        do {
            try FileManager.default.trashItem(at: old, resultingItemURL: nil)
            self.log.info("moved the previous version to the Trash")
        } catch {
            self.log.error("could not move the previous version to the Trash: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - one-time switch-over from the separate LaunchAgent

    // Unloads and disables the old LaunchAgent and moves its plist and its
    // folder to the Trash. Does nothing when neither exists. Returns what it did.
    @discardableResult
    func removeOldLaunchAgent(home: URL, label: String = ReleaseUpdates.oldAgentLabel) -> [String] {
        let fm = FileManager.default
        let agent = home.appendingPathComponent("Library/LaunchAgents/\(label).plist")
        let dir = home.appendingPathComponent(ReleaseUpdates.oldFolder)
        guard fm.fileExists(atPath: agent.path) || fm.fileExists(atPath: dir.path) else { return [] }
        var done: [String] = []
        let domain = "gui/\(getuid())"
        for args in [["bootout", "\(domain)/\(label)"], ["disable", "\(domain)/\(label)"]] {
            guard let status = self.launchctl(args) else { continue }
            done.append("\(args[0]) \(status)")
            self.log.info("launchctl \(args[0], privacy: .public) \(label, privacy: .public): \(status, privacy: .public)")
        }
        for item in [agent, dir] where fm.fileExists(atPath: item.path) {
            do {
                var trashed: NSURL?
                try fm.trashItem(at: item, resultingItemURL: &trashed)
                done.append("trashed \(trashed?.path ?? item.lastPathComponent)")
                self.log.info("moved \(item.lastPathComponent, privacy: .public) of the old LaunchAgent to the Trash")
            } catch {
                self.log.error("could not move \(item.lastPathComponent, privacy: .public) to the Trash: \(error.localizedDescription, privacy: .public)")
            }
        }
        return done
    }

    static func runLaunchctl(_ args: [String]) -> Int32? {
        let launchctl = Process()
        launchctl.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        launchctl.arguments = args
        launchctl.standardOutput = FileHandle.nullDevice
        launchctl.standardError = FileHandle.nullDevice
        do { try launchctl.run() } catch { return nil }
        launchctl.waitUntilExit()
        return launchctl.terminationStatus
    }

    // MARK: - URLSessionTaskDelegate

    // GitHub sends release downloads to its own file host; follow https only
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme == "https" ? request : nil)
    }
}

// Checks a zip before anything is unpacked and reports the first thing that
// could write outside Sam-stats.app or hide content from this check:
// - the end record sits exactly at the end of the file (its comment reaches EOF),
//   one disk, the central directory directly before it;
// - the local entries run back to back from the start of the file in the same
//   order as the central directory, each with the same name, method and sizes,
//   and nothing else sits between them (no hidden entries);
// - every name stays inside root (no absolute paths, no "..", no backslashes),
//   links point inside root, nothing is unpacked through a link;
// - the unpacked sizes add up to no more than maxUnpacked.
internal enum ZipCheck {
    private static func u16(_ d: Data, _ o: Int) -> Int? {
        guard o >= 0, o + 2 <= d.count else { return nil }
        return Int(d[d.startIndex + o]) | Int(d[d.startIndex + o + 1]) << 8
    }
    private static func u32(_ d: Data, _ o: Int) -> Int? {
        guard let lo = u16(d, o), let hi = u16(d, o + 2) else { return nil }
        return lo | hi << 16
    }
    private static func bytes(_ d: Data, _ o: Int, _ n: Int) -> Data? {
        guard o >= 0, n >= 0, o + n <= d.count else { return nil }
        return d.subdata(in: (d.startIndex + o)..<(d.startIndex + o + n))
    }
    private static func key(_ s: String) -> String {
        s.decomposedStringWithCanonicalMapping.lowercased()
    }
    // resolves "." and ".." without touching the file system; nil if it climbs out
    private static func normalize(_ path: String) -> String? {
        var parts: [String] = []
        for p in path.split(separator: "/", omittingEmptySubsequences: true) {
            if p == "." { continue }
            if p == ".." {
                if parts.isEmpty { return nil }
                parts.removeLast()
            } else {
                parts.append(String(p))
            }
        }
        return parts.joined(separator: "/")
    }

    private struct Entry {
        let name: String, rawName: Data, flags: Int, method: Int, crc: Int, csize: Int, usize: Int, attrs: Int, local: Int
    }

    static func problem(_ d: Data, root: String, maxUnpacked: Int = Int.max) -> String? {
        // end of central directory record: the one whose comment ends exactly at EOF
        var eocd = -1
        var i = d.count - 22
        while i >= max(0, d.count - 65_557) {
            if u32(d, i) == 0x06054b50, let clen = u16(d, i + 20), i + 22 + clen == d.count { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0, u16(d, eocd + 4) == 0, u16(d, eocd + 6) == 0,
              let count = u16(d, eocd + 10), u16(d, eocd + 8) == count, count != 0xFFFF,
              let cdSize = u32(d, eocd + 12), let cdOffset = u32(d, eocd + 16),
              cdOffset != 0xFFFFFFFF, cdOffset + cdSize == eocd else { return "no valid end record at the end of the file" }

        // central directory, in order, filling exactly the space before the end record
        var entries: [Entry] = []
        var o = cdOffset
        for _ in 0..<count {
            guard u32(d, o) == 0x02014b50, let flags = u16(d, o + 8), let method = u16(d, o + 10), let crc = u32(d, o + 16),
                  let csize = u32(d, o + 20), let usize = u32(d, o + 24),
                  let nlen = u16(d, o + 28), let elen = u16(d, o + 30), let clen = u16(d, o + 32),
                  let attrs = u32(d, o + 38), let local = u32(d, o + 42),
                  let raw = bytes(d, o + 46, nlen), let name = String(data: raw, encoding: .utf8) else {
                return "unreadable entry"
            }
            if csize == 0xFFFFFFFF || usize == 0xFFFFFFFF || local == 0xFFFFFFFF { return "zip64 entry" }
            if flags & 1 != 0 { return "encrypted entry" }
            entries.append(Entry(name: name, rawName: raw, flags: flags, method: method, crc: crc, csize: csize, usize: usize, attrs: attrs, local: local))
            o += 46 + nlen + elen + clen
        }
        guard o == eocd else { return "data between the central directory and the end record" }

        var names: [String] = []
        var links: [String] = []
        var total = 0
        var p = 0   // where the next local entry must start
        for e in entries {
            let name = e.name
            if !name.hasPrefix(root) || name.hasPrefix("/") || name.contains("\\") || name.split(separator: "/").contains("..") {
                return "entry outside \(root)"
            }
            // the local entry: right after the previous one, same name, method and sizes
            guard e.local == p else { return "local entries out of order or with hidden data" }
            guard u32(d, p) == 0x04034b50, let lflags = u16(d, p + 6), let lmethod = u16(d, p + 8),
                  let lcrc = u32(d, p + 14), let lcsize = u32(d, p + 18), let lusize = u32(d, p + 22),
                  let lnlen = u16(d, p + 26), let lelen = u16(d, p + 28),
                  bytes(d, p + 30, lnlen) == e.rawName, lmethod == e.method, lflags & 8 == e.flags & 8 else {
                return "local header differs from the directory"
            }
            if e.flags & 8 == 0 {
                guard lcrc == e.crc, lcsize == e.csize, lusize == e.usize else { return "local sizes differ from the directory" }
            }
            let start = p + 30 + lnlen + lelen
            guard start + e.csize <= cdOffset else { return "entry runs past its space" }
            p = start + e.csize
            if e.flags & 8 != 0 {
                // data descriptor, with or without its signature
                if u32(d, p) == 0x08074b50, u32(d, p + 4) == e.crc, u32(d, p + 8) == e.csize, u32(d, p + 12) == e.usize {
                    p += 16
                } else if u32(d, p) == e.crc, u32(d, p + 4) == e.csize, u32(d, p + 8) == e.usize {
                    p += 12
                } else {
                    return "data descriptor differs from the directory"
                }
            }
            total += e.usize
            if total > maxUnpacked { return "unpacks to more than \(maxUnpacked / 1024 / 1024) MB" }

            if (e.attrs >> 16) & 0o170000 == 0o120000 {
                guard let raw = bytes(d, start, e.csize) else { return "unreadable link" }
                var target = raw
                if e.method == 8 {
                    guard e.usize > 0, e.usize < 4096, e.csize > 0 else { return "unreadable link" }
                    var buf = [UInt8](repeating: 0, count: e.usize)
                    let n = raw.withUnsafeBytes { src in
                        compression_decode_buffer(&buf, e.usize, src.bindMemory(to: UInt8.self).baseAddress!, e.csize, nil, COMPRESSION_ZLIB)
                    }
                    guard n == e.usize else { return "unreadable link" }
                    target = Data(buf)
                } else if e.method != 0 {
                    return "unreadable link"
                }
                guard let t = String(data: target, encoding: .utf8), !t.hasPrefix("/"),
                      let resolved = normalize((name as NSString).deletingLastPathComponent + "/" + t),
                      resolved.hasPrefix(root) || resolved + "/" == root else { return "link pointing outside \(root)" }
                links.append(key(name.hasSuffix("/") ? name : name + "/"))
            }
            names.append(key(name))
        }
        guard p == cdOffset else { return "hidden data before the central directory" }
        // nothing may be unpacked through a link (case-insensitive, like APFS)
        for n in names where links.contains(where: { n.hasPrefix($0) }) {
            return "entry inside a link"
        }
        return nil
    }
}

// A small, non-modal window for the update prompt and update messages: the
// rest of the app (widgets, popups) keeps running while it is open.
internal final class ReleasePromptWindow: NSPanel {
    private var onClose: ((Bool) -> Void)?
    private(set) var primaryButton: NSButton!
    private(set) var secondaryButton: NSButton?

    init(title: String, message: String, notes: String?, primary: String, secondary: String?, onClose: @escaping (Bool) -> Void) {
        self.onClose = onClose
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 120), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        self.title = "Sam-stats"
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.isFloatingPanel = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let head = NSTextField(wrappingLabelWithString: title)
        head.font = NSFont.boldSystemFont(ofSize: 13)
        head.preferredMaxLayoutWidth = 420
        stack.addArrangedSubview(head)
        if !message.isEmpty {
            let body = NSTextField(wrappingLabelWithString: message)
            body.font = NSFont.systemFont(ofSize: 12)
            body.preferredMaxLayoutWidth = 420
            body.isSelectable = true
            stack.addArrangedSubview(body)
        }
        if let notes {
            let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 160))
            text.isEditable = false
            text.isRichText = false
            text.string = notes
            text.font = NSFont.systemFont(ofSize: 11)
            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            scroll.documentView = text
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.widthAnchor.constraint(equalToConstant: 420).isActive = true
            scroll.heightAnchor.constraint(equalToConstant: 160).isActive = true
            stack.addArrangedSubview(scroll)
        }

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        buttons.addArrangedSubview(spacer)
        if let secondary {
            let b = NSButton(title: secondary, target: self, action: #selector(self.secondaryClicked))
            b.keyEquivalent = "\u{1b}"
            buttons.addArrangedSubview(b)
            self.secondaryButton = b
        }
        let ok = NSButton(title: primary, target: self, action: #selector(self.primaryClicked))
        ok.keyEquivalent = "\r"
        buttons.addArrangedSubview(ok)
        self.primaryButton = ok
        buttons.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(buttons)
        buttons.widthAnchor.constraint(equalToConstant: 420).isActive = true

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        self.contentView = content
        self.setContentSize(content.fittingSize)
    }

    func show() {
        if NSApp.activationPolicy() != .prohibited { NSApp.activate(ignoringOtherApps: true) }
        if !self.isVisible { self.center() }
        self.makeKeyAndOrderFront(nil)
        self.orderFrontRegardless()
    }

    // closes without an answer (replaced by a newer window)
    func dismiss() {
        self.onClose = nil
        self.orderOut(nil)
    }

    private func answer(_ primary: Bool) {
        let done = self.onClose
        self.onClose = nil
        self.orderOut(nil)
        done?(primary)
    }

    @objc private func primaryClicked() { self.answer(true) }
    @objc private func secondaryClicked() { self.answer(false) }
    // the close button counts as Later / OK
    override func close() {
        if self.onClose != nil { return self.answer(self.secondaryButton == nil) }
        super.close()
    }
}
