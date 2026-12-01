//
//  ReleaseUpdatesTests.swift
//  Tests
//
//  Sam-stats: tests of the in-app update check (Stats/ReleaseUpdates.swift),
//  against local fixtures only (file:// release info and downloads). Run by
//  scripts/run-unit-tests.sh, which compiles Stats/ReleaseUpdates.swift into
//  the test executable.
//
//  Optional fixtures (tests that need them are skipped without):
//    SAM_STATS_TEST_RELEASE_ZIP  a published, notarized release zip
//    SAM_STATS_TEST_RELEASE_BUILD  its build number
//    SAM_STATS_TEST_ADHOC_APP    an ad-hoc signed Sam-stats.app (make build sign)
//

import XCTest
import CryptoKit
import Kit

private func shell(_ path: String, _ args: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    guard (try? p.run()) != nil else { return (-1, "") }
    let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    p.waitUntilExit()
    return (p.terminationStatus, out)
}

private func sha256(_ url: URL) -> String {
    SHA256.hash(data: try! Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
}

// A stored (uncompressed) zip with chosen names, contents and link flags.
private func makeZip(_ entries: [(name: String, data: String, link: Bool)], localNames: [String: String] = [:],
                     hidden: [(name: String, data: String)] = [], trailing: String = "") -> Data {
    func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xff), UInt8((v >> 8) & 0xff)] }
    func le32(_ v: Int) -> [UInt8] { le16(v & 0xffff) + le16((v >> 16) & 0xffff) }
    var body: [UInt8] = []
    var dir: [UInt8] = []
    for e in entries {
        let name = Array(e.name.utf8)
        let lname = Array((localNames[e.name] ?? e.name).utf8)
        let data = Array(e.data.utf8)
        let offset = body.count
        body += le32(0x04034b50) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0)
        body += le32(data.count) + le32(data.count) + le16(lname.count) + le16(0) + lname + data
        let mode = e.link ? 0o120777 : (e.name.hasSuffix("/") ? 0o040755 : 0o100644)
        dir += le32(0x02014b50) + le16(0x031e) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0)
        dir += le32(data.count) + le32(data.count) + le16(name.count) + le16(0) + le16(0) + le16(0) + le16(0)
        dir += le32(mode << 16) + le32(offset) + name
    }
    // local entries the central directory does not list
    for h in hidden {
        let name = Array(h.name.utf8), data = Array(h.data.utf8)
        body += le32(0x04034b50) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0)
        body += le32(data.count) + le32(data.count) + le16(name.count) + le16(0) + name + data
    }
    let end = le32(0x06054b50) + le16(0) + le16(0) + le16(entries.count) + le16(entries.count) + le32(dir.count) + le32(body.count) + le16(0)
    return Data(body + dir + end + Array(trailing.utf8))
}

class ReleaseUpdatesTests: XCTestCase {
    var tmp: URL!

    override func setUp() {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sam-stats-updates-test-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        // no scheduled checks from the test instances
        Store.shared.set(key: ReleaseUpdates.autoCheckKey, value: false)
    }
    override func tearDown() {
        try? FileManager.default.removeItem(at: tmp)
    }

    // a stand-in for the installed app: just an Info.plist with a build number
    private func fakeInstalledApp(build: Int) -> URL {
        let app = tmp.appendingPathComponent("Applications/Sam-stats.app")
        try! FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleIdentifier": "eu.exelban.Stats", "CFBundleShortVersionString": "3.1.2", "SamStatsBuild": build]
        info.write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
        return app
    }
    private func buildOf(_ app: URL) -> Int {
        (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["SamStatsBuild"] as? Int) ?? -1
    }

    private func releaseJSON(tag: String, sha: String, prefix: String, draft: Bool = false, prerelease: Bool = false, asset: String = "Sam-stats-3.1.2.zip", urlPrefix: String? = nil) -> Data {
        let r: [String: Any] = [
            "tag_name": tag, "draft": draft, "prerelease": prerelease,
            "body": "Sam-stats test release.\n\nSHA-256: \(sha)",
            "assets": [["name": asset, "browser_download_url": (urlPrefix ?? prefix) + tag + "/" + asset]]
        ]
        return try! JSONSerialization.data(withJSONObject: r)
    }

    // MARK: parsing

    func testParse() {
        let u = ReleaseUpdates()
        let sha = String(repeating: "a", count: 64)
        let p = ReleaseUpdates.defaultDownloadPrefix
        let r = u.parse(releaseJSON(tag: "local-v3.1.3-9", sha: sha, prefix: p))
        XCTAssertEqual(r?.build, 9)
        XCTAssertEqual(r?.version, "3.1.3")
        XCTAssertEqual(r?.sha256, sha)
        XCTAssertEqual(r?.zipURL.absoluteString, ReleaseUpdates.defaultDownloadPrefix + "local-v3.1.3-9/Sam-stats-3.1.2.zip")
        XCTAssertNil(u.parse(releaseJSON(tag: "local-v3.1.3-9", sha: sha, prefix: p, draft: true)), "draft")
        XCTAssertNil(u.parse(releaseJSON(tag: "local-v3.1.3-9", sha: sha, prefix: p, prerelease: true)), "pre-release")
        XCTAssertNil(u.parse(releaseJSON(tag: "v3.1.3", sha: sha, prefix: p)), "tag without build")
        XCTAssertNil(u.parse(releaseJSON(tag: "local-v3.1.3-9", sha: "abc", prefix: p)), "no checksum")
        XCTAssertNil(u.parse(releaseJSON(tag: "local-v3.1.3-9", sha: sha, prefix: p, urlPrefix: "file:///elsewhere/download/")), "asset from another place")
        XCTAssertNil(u.parse(releaseJSON(tag: "local-v3.1.3-9", sha: sha, prefix: p, urlPrefix: p.replacingOccurrences(of: "SamShmid/sam-stats", with: "someone/else"))), "asset from another repository")
        XCTAssertNil(u.parse(releaseJSON(tag: "local-v3.1.3-9", sha: sha, prefix: p, asset: "Other.zip")), "other asset name")
        XCTAssertNil(u.parse(Data("not json".utf8)))
    }

    // MARK: the 24 hour schedule

    func testNextCheckDelay() {
        let now = Date()
        let day: TimeInterval = 86_400
        XCTAssertEqual(ReleaseUpdates.interval, day)
        XCTAssertEqual(ReleaseUpdates.nextCheckDelay(lastCheck: nil, now: now), 0, "never checked: now")
        XCTAssertEqual(ReleaseUpdates.nextCheckDelay(lastCheck: now, now: now), day, "just checked: in 24 h")
        XCTAssertEqual(ReleaseUpdates.nextCheckDelay(lastCheck: now.addingTimeInterval(-3_600), now: now), day - 3_600, accuracy: 0.001)
        XCTAssertEqual(ReleaseUpdates.nextCheckDelay(lastCheck: now.addingTimeInterval(-day - 60), now: now), 0, "overdue (slept through it): now")
        XCTAssertEqual(ReleaseUpdates.nextCheckDelay(lastCheck: now.addingTimeInterval(3_600), now: now), 0, "clock moved back: now")
    }

    // MARK: zip paths

    func testZipCheck() {
        let root = "Sam-stats.app/"
        let good = makeZip([
            ("Sam-stats.app/", "", false),
            ("Sam-stats.app/Contents/", "", false),
            ("Sam-stats.app/Contents/Info.plist", "x", false),
            ("Sam-stats.app/Contents/Frameworks/K.framework/Versions/A/K", "bin", false),
            ("Sam-stats.app/Contents/Frameworks/K.framework/Versions/Current", "A", true),
            ("Sam-stats.app/Contents/Frameworks/K.framework/K", "Versions/Current/K", true),
        ])
        XCTAssertNil(ZipCheck.problem(good, root: root))
        XCTAssertNotNil(ZipCheck.problem(makeZip([("/tmp/evil", "x", false)]), root: root), "absolute path")
        XCTAssertNotNil(ZipCheck.problem(makeZip([("Sam-stats.app/../evil", "x", false)]), root: root), "..")
        XCTAssertNotNil(ZipCheck.problem(makeZip([("Sam-stats.app/Contents/../../evil", "x", false)]), root: root), ".. deeper")
        XCTAssertNotNil(ZipCheck.problem(makeZip([("Other.app/x", "x", false)]), root: root), "outside the app")
        XCTAssertNotNil(ZipCheck.problem(makeZip([("Sam-stats.app/l", "/etc", true)]), root: root), "absolute link")
        XCTAssertNotNil(ZipCheck.problem(makeZip([("Sam-stats.app/Contents/l", "../../..", true)]), root: root), "link climbing out")
        XCTAssertNotNil(ZipCheck.problem(makeZip([("Sam-stats.app/l", "Contents", true), ("Sam-stats.app/l/x", "x", false)]), root: root), "write through a link")
        XCTAssertNotNil(ZipCheck.problem(makeZip([("Sam-stats.app/L", "Contents", true), ("Sam-stats.app/l/x", "x", false)]), root: root), "write through a link, other case")
        XCTAssertNotNil(ZipCheck.problem(makeZip([("Sam-stats.app/x", "x", false)], localNames: ["Sam-stats.app/x": "../../../xx"]), root: root), "local name differs")
        XCTAssertNotNil(ZipCheck.problem(Data("garbage".utf8), root: root))
        let one: [(name: String, data: String, link: Bool)] = [("Sam-stats.app/x", "x", false)]
        XCTAssertNil(ZipCheck.problem(makeZip(one), root: root))
        XCTAssertNotNil(ZipCheck.problem(makeZip(one, hidden: [("../../evil", "x")]), root: root), "hidden local entry")
        XCTAssertNotNil(ZipCheck.problem(makeZip(one, hidden: [("Sam-stats.app/y", "x")]), root: root), "hidden local entry inside the app")
        XCTAssertNotNil(ZipCheck.problem(makeZip(one, trailing: "junk"), root: root), "data after the end record")
        // a second, fake end record at the very end
        let fake = makeZip(one) + makeZip([("Sam-stats.app/z", "z", false)]).suffix(22)
        XCTAssertNotNil(ZipCheck.problem(fake, root: root), "fake end record")
        XCTAssertNotNil(ZipCheck.problem(makeZip([("Sam-stats.app/x", String(repeating: "a", count: 100), false)]), root: root, maxUnpacked: 50), "too large unpacked")
        XCTAssertNil(ZipCheck.problem(makeZip([("Sam-stats.app/x", String(repeating: "a", count: 100), false)]), root: root, maxUnpacked: 100))
    }

    // a zip as ditto writes it (deflate, data descriptors, links) passes
    func testZipCheckDittoZip() {
        let app = tmp.appendingPathComponent("src/Sam-stats.app")
        let fm = FileManager.default
        try! fm.createDirectory(at: app.appendingPathComponent("Contents/Frameworks/K.framework/Versions/A"), withIntermediateDirectories: true)
        try! Data(String(repeating: "binary ", count: 2000).utf8).write(to: app.appendingPathComponent("Contents/Frameworks/K.framework/Versions/A/K"))
        try! fm.createSymbolicLink(atPath: app.appendingPathComponent("Contents/Frameworks/K.framework/Versions/Current").path, withDestinationPath: "A")
        try! fm.createSymbolicLink(atPath: app.appendingPathComponent("Contents/Frameworks/K.framework/K").path, withDestinationPath: "Versions/Current/K")
        let zip = tmp.appendingPathComponent("d.zip")
        XCTAssertEqual(shell("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path]).0, 0)
        XCTAssertNil(ZipCheck.problem(try! Data(contentsOf: zip), root: "Sam-stats.app/"))
    }

    func testDownloadSizeLimit() {
        let u = ReleaseUpdates()
        u.bundleURL = fakeInstalledApp(build: 7)
        u.maxDownload = 10
        let zip = tmp.appendingPathComponent("a.zip")
        try! makeZip([("Sam-stats.app/x", "0123456789abcdef", false)]).write(to: zip)
        guard case .failure(.download(let why)) = u.verifyAndStage(zip: zip, release: release(build: 8, sha: sha256(zip))) else {
            return XCTFail("a download over the limit must be refused")
        }
        XCTAssertTrue(why.contains("larger"), why)
    }

    // MARK: swap failures

    private func stagedCopy(next app: URL, build: Int) -> URL {
        let staged = app.deletingLastPathComponent().appendingPathComponent(".Sam-stats.new.app")
        try! FileManager.default.createDirectory(at: staged.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleIdentifier": "eu.exelban.Stats", "SamStatsBuild": build]
        info.write(to: staged.appendingPathComponent("Contents/Info.plist"), atomically: true)
        return staged
    }

    func testSwapFailureKeepsOldApp() {
        let u = ReleaseUpdates()
        u.bundleURL = fakeInstalledApp(build: 7)
        let staged = stagedCopy(next: u.bundleURL, build: 8)
        var failedOnce = false
        u.move = { from, to in
            if from == staged && !failedOnce { failedOnce = true; throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: from, to: to)
        }
        let p = u.swap(staged: staged)
        XCTAssertEqual(p?.broken, false)
        XCTAssertEqual(buildOf(u.bundleURL), 7, "old app back in place")
    }

    func testSwapDoubleFailureLeavesVisibleApp() {
        let u = ReleaseUpdates()
        u.bundleURL = fakeInstalledApp(build: 7)
        let target = u.bundleURL
        let staged = stagedCopy(next: target, build: 8)
        // nothing can be moved to the app's own path after it was moved aside
        var aside = false
        u.move = { from, to in
            if to.standardizedFileURL.path == target.standardizedFileURL.path && aside { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: from, to: to)
            if from.standardizedFileURL.path == target.standardizedFileURL.path { aside = true }
        }
        let p = u.swap(staged: staged)
        XCTAssertEqual(p?.broken, true)
        let visible = target.deletingLastPathComponent().appendingPathComponent("Sam-stats (previous version).app")
        XCTAssertEqual(buildOf(visible), 7, "previous version made visible")
        XCTAssertTrue(p?.text.contains(visible.path) ?? false, p?.text ?? "")
        XCTAssertEqual(buildOf(staged), 8, "checked new version kept")

        // if even that fails, the message names the hidden copy
        let u2 = ReleaseUpdates()
        try? FileManager.default.removeItem(at: tmp.appendingPathComponent("Applications"))
        u2.bundleURL = fakeInstalledApp(build: 7)
        let staged2 = stagedCopy(next: u2.bundleURL, build: 8)
        let old2 = u2.bundleURL.deletingLastPathComponent().appendingPathComponent(".Sam-stats.old.app")
        u2.move = { from, to in
            if from.standardizedFileURL.path != u2.bundleURL.standardizedFileURL.path { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: from, to: to)
        }
        let p2 = u2.swap(staged: staged2)
        XCTAssertEqual(p2?.broken, true)
        XCTAssertTrue(p2?.text.contains(old2.path) ?? false, p2?.text ?? "")
    }

    // MARK: the prompt does not block the main queue (widgets update through it)

    func testPromptIsNotModal() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)   // no focus taken from the person at the Mac
        let zip = tmp.appendingPathComponent("p.zip")
        try! makeZip([("Sam-stats.app/x", "x", false)]).write(to: zip)
        let u = checker(installed: 7, zip: zip, build: 8)
        // a check that finds an update and shows the real prompt window
        let done = expectation(description: "check finished")
        var outcome = ""
        u.finished = { outcome = $0; done.fulfill() }
        u.check(userInitiated: false)
        let shown = expectation(description: "prompt shown")
        func poll() { if u.window?.isVisible == true { shown.fulfill() } else { DispatchQueue.main.async(execute: poll) } }
        DispatchQueue.main.async(execute: poll)
        wait(for: [shown], timeout: 60)
        // while it is open, blocks sent to the main queue still run
        let tick = expectation(description: "main queue runs while the prompt is open")
        var ticks = 0
        for _ in 0..<3 { DispatchQueue.main.async { ticks += 1; if ticks == 3 { tick.fulfill() } } }
        wait(for: [tick], timeout: 10)
        XCTAssertTrue(u.window?.isVisible ?? false, "prompt still open")
        XCTAssertNotNil(u.window?.secondaryButton)
        XCTAssertEqual(outcome, "", "no answer yet")
        // a second check while it is open does not stack another prompt
        u.check(userInitiated: false)
        u.window?.secondaryButton?.performClick(nil)   // Later
        wait(for: [done], timeout: 10)
        XCTAssertEqual(outcome, "later")
        XCTAssertNil(u.window)
        XCTAssertEqual(buildOf(u.bundleURL), 7)
    }

    // MARK: checks on the download

    private func release(build: Int, sha: String) -> SamStatsRelease {
        SamStatsRelease(tag: "local-v3.1.2-\(build)", version: "3.1.2", build: build, sha256: sha,
                        zipURL: URL(fileURLWithPath: "/nonexistent"), notes: "")
    }

    func testWrongChecksumRefused() {
        let u = ReleaseUpdates()
        u.bundleURL = fakeInstalledApp(build: 7)
        let zip = tmp.appendingPathComponent("a.zip")
        try! makeZip([("Sam-stats.app/", "", false)]).write(to: zip)
        guard case .failure(.checksum) = u.verifyAndStage(zip: zip, release: release(build: 8, sha: String(repeating: "0", count: 64))) else {
            return XCTFail("a wrong checksum must be refused")
        }
        XCTAssertEqual(buildOf(u.bundleURL), 7)
    }

    func testUnsafeZipRefusedEvenWithRightChecksum() {
        let u = ReleaseUpdates()
        u.bundleURL = fakeInstalledApp(build: 7)
        let zip = tmp.appendingPathComponent("a.zip")
        try! makeZip([("Sam-stats.app/", "", false), ("Sam-stats.app/../evil", "x", false)]).write(to: zip)
        guard case .failure(.zip) = u.verifyAndStage(zip: zip, release: release(build: 8, sha: sha256(zip))) else {
            return XCTFail("a zip that writes outside the app must be refused")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("evil").path))
    }

    func testAdhocBuildRefused() throws {
        guard let src = ProcessInfo.processInfo.environment["SAM_STATS_TEST_ADHOC_APP"] else { throw XCTSkip("no SAM_STATS_TEST_ADHOC_APP") }
        let u = ReleaseUpdates()
        u.bundleURL = fakeInstalledApp(build: 7)
        // an ad-hoc build that claims build 8, signed again after stamping, zipped like a release
        let app = tmp.appendingPathComponent("stage/Sam-stats.app")
        try FileManager.default.createDirectory(at: app.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertEqual(shell("/usr/bin/ditto", [src, app.path]).0, 0)
        let plist = app.appendingPathComponent("Contents/Info.plist")
        let info = NSMutableDictionary(contentsOf: plist)!
        info["SamStatsBuild"] = 8
        info.write(to: plist, atomically: true)
        XCTAssertEqual(shell("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", app.path]).0, 0)
        let zip = tmp.appendingPathComponent("adhoc.zip")
        XCTAssertEqual(shell("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path]).0, 0)
        guard case .failure(.signature(let why)) = u.verifyAndStage(zip: zip, release: release(build: 8, sha: sha256(zip))) else {
            return XCTFail("an ad-hoc build must be refused")
        }
        XCTAssertTrue(why.contains("YDVVF4HW49"), why)
        XCTAssertFalse(FileManager.default.fileExists(atPath: u.bundleURL.deletingLastPathComponent().appendingPathComponent(".Sam-stats.new.app").path))
        XCTAssertEqual(buildOf(u.bundleURL), 7)
    }

    private func releaseFixture() throws -> (URL, Int) {
        let env = ProcessInfo.processInfo.environment
        guard let z = env["SAM_STATS_TEST_RELEASE_ZIP"], let b = env["SAM_STATS_TEST_RELEASE_BUILD"].flatMap(Int.init) else {
            throw XCTSkip("no SAM_STATS_TEST_RELEASE_ZIP / SAM_STATS_TEST_RELEASE_BUILD")
        }
        return (URL(fileURLWithPath: z), b)
    }

    func testNotarizedReleaseAcceptedAndSwapped() throws {
        let (zip, build) = try releaseFixture()
        let u = ReleaseUpdates()
        u.bundleURL = fakeInstalledApp(build: build - 1)
        // build number in the release must match the app's
        guard case .failure(.app) = u.verifyAndStage(zip: zip, release: release(build: build + 1, sha: sha256(zip))) else {
            return XCTFail("build mismatch must be refused")
        }
        guard case .success(let staged) = u.verifyAndStage(zip: zip, release: release(build: build, sha: sha256(zip))) else {
            return XCTFail("the notarized release must be accepted")
        }
        XCTAssertNil(u.swap(staged: staged))
        XCTAssertEqual(buildOf(u.bundleURL), build)
        XCTAssertNil(ReleaseUpdates.signatureProblem(u.bundleURL))
        XCTAssertEqual(buildOf(u.bundleURL.deletingLastPathComponent().appendingPathComponent(".Sam-stats.old.app")), build - 1, "old copy kept aside")
    }

    // MARK: whole check, against file:// fixtures

    private func runCheck(_ u: ReleaseUpdates, userInitiated: Bool = false) -> String {
        let done = expectation(description: "check finished")
        var outcome = ""
        u.finished = { outcome = $0; done.fulfill() }
        u.check(userInitiated: userInitiated)
        wait(for: [done], timeout: 300)
        return outcome
    }

    private func checker(installed: Int, zip: URL, build: Int, sha: String? = nil, draft: Bool = false) -> ReleaseUpdates {
        let u = ReleaseUpdates()
        u.bundleURL = fakeInstalledApp(build: installed)
        let prefix = tmp.appendingPathComponent("download", isDirectory: true).absoluteString
        let tag = "local-v3.1.2-\(build)"
        let dir = tmp.appendingPathComponent("download/\(tag)")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: dir.appendingPathComponent("Sam-stats-3.1.2.zip").path) {
            try! FileManager.default.copyItem(at: zip, to: dir.appendingPathComponent("Sam-stats-3.1.2.zip"))
        }
        let api = tmp.appendingPathComponent("latest.json")
        try! releaseJSON(tag: tag, sha: sha ?? sha256(zip), prefix: prefix, draft: draft).write(to: api)
        u.apiURL = api
        u.downloadPrefix = prefix
        u.tell = { _, _ in }
        return u
    }

    func testCheckFlow() throws {
        let (zip, build) = try releaseFixture()

        // up to date: nothing offered
        var u = checker(installed: build, zip: zip, build: build)
        u.ask = { _ in XCTFail("no prompt when up to date"); return .later }
        XCTAssertEqual(runCheck(u), "up to date")

        // drafts are ignored
        u = checker(installed: build - 1, zip: zip, build: build, draft: true)
        u.ask = { _ in XCTFail("no prompt for a draft"); return .later }
        XCTAssertEqual(runCheck(u), "check failed")

        // newer build found, Later: nothing changes
        u = checker(installed: build - 1, zip: zip, build: build)
        var offered: SamStatsRelease?
        u.ask = { offered = $0; return .later }
        XCTAssertEqual(runCheck(u), "later")
        XCTAssertEqual(offered?.build, build)
        XCTAssertTrue(offered?.notes.contains("SHA-256") ?? false, "release notes are shown")
        XCTAssertEqual(buildOf(u.bundleURL), build - 1)
        XCTAssertFalse(u.busy)

        // wrong checksum in the release: refused, nothing changes
        u = checker(installed: build - 1, zip: zip, build: build, sha: String(repeating: "0", count: 64))
        u.ask = { _ in .install }
        XCTAssertTrue(runCheck(u).contains("SHA-256"))
        XCTAssertEqual(buildOf(u.bundleURL), build - 1)

        // newer build found, Install: swapped in place, relaunch asked for
        u = checker(installed: build - 1, zip: zip, build: build)
        u.ask = { _ in .install }
        var relaunched: URL?
        u.relaunch = { relaunched = $0 }
        XCTAssertEqual(runCheck(u), "installed")
        XCTAssertEqual(buildOf(u.bundleURL), build)
        XCTAssertEqual(relaunched, u.bundleURL)

        // install automatically: no prompt (first clear the copy the last install
        // set aside, which the app itself would move to the Trash at its next start)
        try? FileManager.default.removeItem(at: u.bundleURL.deletingLastPathComponent().appendingPathComponent(".Sam-stats.old.app"))
        u = checker(installed: build - 1, zip: zip, build: build)
        u.autoInstall = true
        defer { u.autoInstall = false }
        u.ask = { _ in XCTFail("no prompt with automatic install"); return .later }
        u.relaunch = { _ in }
        XCTAssertEqual(runCheck(u), "installed")
        XCTAssertEqual(buildOf(u.bundleURL), build)
    }

    func testCheckFlowAdhocRefused() throws {
        guard let src = ProcessInfo.processInfo.environment["SAM_STATS_TEST_ADHOC_APP"] else { throw XCTSkip("no SAM_STATS_TEST_ADHOC_APP") }
        let app = tmp.appendingPathComponent("stage/Sam-stats.app")
        try FileManager.default.createDirectory(at: app.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertEqual(shell("/usr/bin/ditto", [src, app.path]).0, 0)
        let plist = app.appendingPathComponent("Contents/Info.plist")
        let info = NSMutableDictionary(contentsOf: plist)!
        info["SamStatsBuild"] = 99
        info.write(to: plist, atomically: true)
        XCTAssertEqual(shell("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", app.path]).0, 0)
        let zip = tmp.appendingPathComponent("adhoc.zip")
        XCTAssertEqual(shell("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path]).0, 0)
        let u = checker(installed: 7, zip: zip, build: 99)
        u.ask = { _ in .install }
        u.relaunch = { _ in XCTFail("must not relaunch") }
        let outcome = runCheck(u, userInitiated: true)
        XCTAssertTrue(outcome.hasPrefix("refused: signature"), outcome)
        XCTAssertEqual(buildOf(u.bundleURL), 7)
    }

    func testReadOnlyLocationNotAttempted() {
        let u = ReleaseUpdates()
        u.bundleURL = URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/ABC/d/Sam-stats.app")
        XCTAssertNotNil(u.locationProblem())
        u.bundleURL = URL(fileURLWithPath: "/System/Applications/Sam-stats.app")
        XCTAssertNotNil(u.locationProblem())
        u.bundleURL = fakeInstalledApp(build: 1)
        XCTAssertNil(u.locationProblem())
    }

    // MARK: one-time switch-over, on a throwaway LaunchAgent in a temp folder

    func testRemoveOldLaunchAgent() {
        let fm = FileManager.default
        let label = "com.sam.sam-stats-update-test-\(UUID().uuidString.prefix(8))"
        let home = tmp.appendingPathComponent("home")
        let agents = home.appendingPathComponent("Library/LaunchAgents")
        let dir = home.appendingPathComponent(ReleaseUpdates.oldFolder)
        try! fm.createDirectory(at: agents, withIntermediateDirectories: true)
        try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try! Data("#!/bin/sh\nexit 0\n".utf8).write(to: dir.appendingPathComponent("sam-stats-update"))
        let plist = agents.appendingPathComponent("\(label).plist")
        let agent: NSDictionary = ["Label": label, "ProgramArguments": ["/bin/sh", "-c", "sleep 3600"], "RunAtLoad": true]
        agent.write(to: plist, atomically: true)
        let domain = "gui/\(getuid())"
        XCTAssertEqual(shell("/bin/launchctl", ["bootstrap", domain, plist.path]).0, 0, "test agent loads")
        XCTAssertEqual(shell("/bin/launchctl", ["print", "\(domain)/\(label)"]).0, 0, "test agent is loaded")

        // bootout runs for real on the throwaway agent; disable is recorded, not run,
        // because launchd keeps every disabled or enabled label in its override list
        let u = ReleaseUpdates()
        var calls: [[String]] = []
        u.launchctl = { args in
            calls.append(args)
            return args.first == "bootout" ? ReleaseUpdates.runLaunchctl(args) : 0
        }
        let done = u.removeOldLaunchAgent(home: home, label: label)

        XCTAssertNotEqual(shell("/bin/launchctl", ["print", "\(domain)/\(label)"]).0, 0, "unloaded")
        XCTAssertEqual(calls, [["bootout", "\(domain)/\(label)"], ["disable", "\(domain)/\(label)"]], "unload, then disable")
        XCTAssertFalse(shell("/bin/launchctl", ["print-disabled", domain]).1.contains(label), "no override left behind")
        XCTAssertFalse(fm.fileExists(atPath: plist.path))
        XCTAssertFalse(fm.fileExists(atPath: dir.path))
        let trashed = done.filter { $0.hasPrefix("trashed /") }.map { String($0.dropFirst("trashed ".count)) }
        XCTAssertEqual(trashed.count, 2, "\(done)")
        for t in trashed {
            XCTAssertTrue(t.contains("/.Trash/"), t)
            XCTAssertTrue(fm.fileExists(atPath: t), "in the Trash: \(t)")
        }
        // a second launch finds nothing to do
        XCTAssertEqual(u.removeOldLaunchAgent(home: home, label: label), [])

        // clean up this test's own files from the Trash
        for t in trashed { try? fm.removeItem(atPath: t) }
    }
}
