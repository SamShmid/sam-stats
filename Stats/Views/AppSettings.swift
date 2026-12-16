//
//  AppSettings.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 15/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

class ApplicationSettings: NSStackView {
    private var temperatureUnitsValue: String {
        get { Store.shared.string(key: "temperature_units", defaultValue: "system") }
        set { Store.shared.set(key: "temperature_units", value: newValue) }
    }
    
    private var combinedModulesState: Bool {
        get { Store.shared.bool(key: "CombinedModules", defaultValue: false) }
        set { Store.shared.set(key: "CombinedModules", value: newValue) }
    }
    private var alwaysShowAllWidgets: Bool {
        get { Store.shared.bool(key: "CombinedModules_alwaysShowAll", defaultValue: false) }
        set { Store.shared.set(key: "CombinedModules_alwaysShowAll", value: newValue) }
    }
    private var combinedModulesSpacing: String {
        get { Store.shared.string(key: "CombinedModules_spacing", defaultValue: "none") }
        set { Store.shared.set(key: "CombinedModules_spacing", value: newValue) }
    }
    private var combinedModulesSeparator: Bool {
        get { Store.shared.bool(key: "CombinedModules_separator", defaultValue: false) }
        set { Store.shared.set(key: "CombinedModules_separator", value: newValue) }
    }
    private var combinedModulesPopup: Bool {
        get { Store.shared.bool(key: "CombinedModules_popup", defaultValue: true) }
        set { Store.shared.set(key: "CombinedModules_popup", value: newValue) }
    }
    private var combinedModulesAlternateDetails: Bool {
        get { Store.shared.bool(key: "CombinedModules_alternateDetails", defaultValue: true) }
        set { Store.shared.set(key: "CombinedModules_alternateDetails", value: newValue) }
    }
    private var combinedModulesModifierKeys: [UInt16] {
        get { Store.shared.array(key: "CombinedModules_modifierKeys", defaultValue: [58]) as? [UInt16] ?? [58] }
        set { Store.shared.set(key: "CombinedModules_modifierKeys", value: newValue) }
    }
    
    private var systemWidgetsUpdatesState: Bool {
        get {
            let userDefaults = UserDefaults(suiteName: "\(Bundle.main.object(forInfoDictionaryKey: "TeamId") as! String).eu.exelban.Stats.widgets")
            return userDefaults?.bool(forKey: "systemWidgetsUpdates_state") ?? false
        }
        set {
            let userDefaults = UserDefaults(suiteName: "\(Bundle.main.object(forInfoDictionaryKey: "TeamId") as! String).eu.exelban.Stats.widgets")
            userDefaults?.set(newValue, forKey: "systemWidgetsUpdates_state")
        }
    }
    
    private var keepMenuBarPosition: Bool {
        get { Store.shared.bool(key: "keep_menubar_positions", defaultValue: false) }
        set { Store.shared.set(key: "keep_menubar_positions", value: newValue) }
    }
    
    private var startAtLoginBtn: NSSwitch?
    private var autoInstallUpdatesBtn: NSSwitch?
    
    private var combinedModulesView: PreferencesSection?
    private lazy var combinedSwitch = self.switchView(
        action: #selector(self.toggleCombinedModules),
        state: self.combinedModulesState
    )
    private lazy var combinedDisplay = self.selectView(
        action: #selector(self.toggleCombinedModulesWidget),
        items: CombinedModulesWidget.all,
        selected: CombinedModulesWidget.current.rawValue
    )
    
    private var CPUeButton: NSButton?
    private var CPUpButton: NSButton?
    private var CPUsButton: NSButton?
    private var GPUButton: NSButton?
    
    private var CPUeTest: CPUStressTest = CPUStressTest(type: .efficiency)
    private var CPUpTest: CPUStressTest = CPUStressTest(type: .performance)
    private var CPUsTest: CPUStressTest = CPUStressTest(type: .super)
    private var GPUTest: GPUStressTest? = GPUStressTest()
    
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Constants.Settings.width, height: Constants.Settings.height))
        self.translatesAutoresizingMaskIntoConstraints = false
        
        let scrollView = ScrollableStackView(orientation: .vertical)
        scrollView.stackView.edgeInsets = NSEdgeInsets(
            top: 0,
            left: Constants.Settings.margin,
            bottom: Constants.Settings.margin,
            right: Constants.Settings.margin
        )
        scrollView.stackView.spacing = Constants.Settings.margin
        
        scrollView.stackView.addArrangedSubview(self.informationView())
        
        self.startAtLoginBtn = self.switchView(
            action: #selector(self.toggleLaunchAtLogin),
            state: LaunchAtLogin.isEnabled
        )
        
        scrollView.stackView.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Temperature"), component: self.selectView(
                action: #selector(self.toggleTemperatureUnits),
                items: TemperatureUnits,
                selected: self.temperatureUnitsValue
            )),
            PreferencesRow(localizedString("Show icon in dock"), component: self.switchView(
                action: #selector(self.toggleDock),
                state: Store.shared.bool(key: "dockIcon", defaultValue: false)
            )),
            PreferencesRow(localizedString("Start at login"), component: self.startAtLoginBtn!),
            PreferencesRow(localizedString("Keep the menubar items position"), component: self.switchView(
                action: #selector(self.toggleMenuBarPosition),
                state: self.keepMenuBarPosition
            )),
            PreferencesRow("macOS widgets", component: self.switchView(
                action: #selector(self.toggleSystemWidgetsUpdatesState),
                state: self.systemWidgetsUpdatesState
            ))
        ]))
        
        // Sam-stats updates (the app's only network use: GitHub releases of SamShmid/sam-stats)
        let autoInstall = self.switchView(
            action: #selector(self.toggleAutoInstallUpdates),
            state: ReleaseUpdates.shared.autoInstall
        )
        autoInstall.isEnabled = ReleaseUpdates.shared.autoCheck
        self.autoInstallUpdatesBtn = autoInstall
        scrollView.stackView.addArrangedSubview(PreferencesSection(title: localizedString("Updates"), [
            PreferencesRow(localizedString("Check for updates automatically"), component: self.switchView(
                action: #selector(self.toggleAutoCheckUpdates),
                state: ReleaseUpdates.shared.autoCheck
            )),
            PreferencesRow(localizedString("Install updates automatically"), component: autoInstall),
            PreferencesRow(localizedString("Check for updates"), component: self.buttonView(
                #selector(self.checkForUpdatesNow), text: localizedString("Check for Updates…")
            ))
        ]))
        
        self.combinedModulesView = PreferencesSection([
            PreferencesRow(localizedString("Combined modules"), component: self.combinedSwitch),
            PreferencesRow(localizedString("Menu bar"), component: self.combinedDisplay),
            PreferencesRow(
                localizedString("Always show all widgets"),
                localizedString("This may hide other menu bar items."),
                component: self.switchView(
                    action: #selector(self.toggleAlwaysShowAllWidgets),
                    state: self.alwaysShowAllWidgets
                )
            ),
            PreferencesRow(localizedString("Spacing"), component: self.selectView(
                action: #selector(self.toggleCombinedModulesSpacing),
                items: CombinedModulesSpacings,
                selected: self.combinedModulesSpacing
            )),
            PreferencesRow(localizedString("Separator"), component: self.switchView(
                action: #selector(self.toggleCombinedModulesSeparator),
                state: self.combinedModulesSeparator
            )),
            PreferencesRow(localizedString("Combined details"), component: self.switchView(
                action: #selector(self.toggleCombinedModulesPopup),
                state: self.combinedModulesPopup
            )),
            PreferencesRow(localizedString("Alternate details on click"), component: self.switchView(
                action: #selector(self.toggleCombinedModulesAlternateDetails),
                state: self.combinedModulesAlternateDetails
            )),
            PreferencesRow(localizedString("Keyboard shortcut"), localizedString("Hold Option or Shift, or both."), component: KeyboardShartcutView(
                callback: self.setCombinedModulesModifierKeys,
                value: self.combinedModulesModifierKeys,
                modifierKeys: [58, 60]
            ))
        ])
        scrollView.stackView.addArrangedSubview(self.combinedModulesView!)
        NotificationCenter.default.addObserver(self, selector: #selector(self.refreshLayout), name: .toggleOneView, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.refreshLayout), name: .moduleRearrange, object: nil)
        self.updateCombinedModulesSettings()
        
        scrollView.stackView.addArrangedSubview(PreferencesSection(title: localizedString("Settings"), [
            PreferencesRow(
                localizedString("Export settings"),
                component: self.buttonView(#selector(self.exportSettings), text: localizedString("Save"))
            ),
            PreferencesRow(
                localizedString("Import settings"),
                component: self.buttonView(#selector(self.importSettings), text: localizedString("Choose file"))
            ),
            PreferencesRow(
                localizedString("Reset settings"),
                component: self.buttonView(#selector(self.resetSettings), text: localizedString("Reset"))
            )
        ]))
        
        self.addArrangedSubview(scrollView)
        
        let CPUeButton = self.buttonView(#selector(self.toggleCPUeStressTest), text: localizedString("Run"))
        let CPUpButton = self.buttonView(#selector(self.toggleCPUpStressTest), text: localizedString("Run"))
        let CPUsButton = self.buttonView(#selector(self.toggleCPUsStressTest), text: localizedString("Run"))
        let GPUButton = self.buttonView(#selector(self.toggleGPUStressTest), text: localizedString("Run"))
        
        self.CPUeButton = CPUeButton
        self.CPUpButton = CPUpButton
        self.CPUsButton = CPUsButton
        self.GPUButton = GPUButton
        
        let cpu = SystemKit.shared.device.info.cpu
        var tests: [PreferencesRow] = []
        if (cpu?.eCores ?? 0) > 0 {
            tests.append(PreferencesRow(localizedString("Efficiency cores"), component: CPUeButton))
        }
        if (cpu?.pCores ?? 1) > 0 {
            tests.append(PreferencesRow(localizedString("Performance cores"), component: CPUpButton))
        }
        if (cpu?.sCores ?? 0) > 0 {
            tests.append(PreferencesRow(localizedString("Super cores"), component: CPUsButton))
        }
        if self.GPUTest != nil {
            tests.append(PreferencesRow(localizedString("GPU"), component: GPUButton))
        }
        
        #if arch(arm64)
        scrollView.stackView.addArrangedSubview(PreferencesSection(title: localizedString("Stress tests"), tests))
        #endif
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    internal func viewWillAppear() {
        self.startAtLoginBtn?.state = LaunchAtLogin.isEnabled ? .on : .off
    }
    
    private func informationView() -> NSView {
        let view = NSStackView()
        view.heightAnchor.constraint(equalToConstant: 220).isActive = true
        view.orientation = .vertical
        view.distribution = .fill
        view.alignment = .centerY
        view.spacing = 0
        
        let container: NSGridView = NSGridView()
        container.heightAnchor.constraint(equalToConstant: 180).isActive = true
        container.rowSpacing = 0
        container.yPlacement = .center
        container.xPlacement = .center
        
        let iconView: NSImageView = NSImageView(image: NSImage(named: NSImage.Name("Stats"))!)
        
        let statsName: NSTextField = TextView(frame: NSRect(x: 0, y: 0, width: view.frame.width, height: 22))
        statsName.alignment = .center
        statsName.font = NSFont.systemFont(ofSize: 20, weight: .regular)
        statsName.stringValue = "Sam-stats"
        statsName.isSelectable = true
        
        let versionNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String
        let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as! String
        
        let statsVersion: NSTextField = TextView(frame: NSRect(x: 0, y: 0, width: view.frame.width, height: 16))
        statsVersion.alignment = .center
        statsVersion.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        statsVersion.stringValue = "\(localizedString("Version")) \(versionNumber)"
        statsVersion.isSelectable = true
        statsVersion.toolTip = "\(localizedString("Build number")) \(buildNumber)"
        
        container.addRow(with: [iconView])
        container.addRow(with: [statsName])
        container.addRow(with: [statsVersion])
        
        container.row(at: 1).height = 22
        container.row(at: 2).height = 20
        
        view.addArrangedSubview(container)
        
        return view
    }
    
    // MARK: - actions
    
    @objc private func toggleTemperatureUnits(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.temperatureUnitsValue = key
    }
    
    @objc private func toggleDock(_ sender: NSButton) {
        let state = sender.state
        Store.shared.set(key: "dockIcon", value: state == NSControl.StateValue.on)
        NSApp.updateWindows()
        if state == .off {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }
    
    @objc private func toggleAutoCheckUpdates(_ sender: NSControl) {
        ReleaseUpdates.shared.autoCheck = controlState(sender)
        self.autoInstallUpdatesBtn?.isEnabled = ReleaseUpdates.shared.autoCheck
    }
    
    @objc private func toggleAutoInstallUpdates(_ sender: NSControl) {
        ReleaseUpdates.shared.autoInstall = controlState(sender)
    }
    
    @objc private func checkForUpdatesNow() {
        ReleaseUpdates.shared.check(userInitiated: true)
    }
    
    @objc private func toggleLaunchAtLogin(_ sender: NSButton) {
        LaunchAtLogin.isEnabled = sender.state == NSControl.StateValue.on
        if !Store.shared.exist(key: "runAtLoginInitialized") {
            Store.shared.set(key: "runAtLoginInitialized", value: true)
        }
    }
    
    @objc private func toggleCombinedModules(_ sender: NSSwitch) {
        self.combinedModulesState = sender.state == NSControl.StateValue.on
        NotificationCenter.default.post(name: .toggleOneView, object: nil, userInfo: nil)
    }
    
    @objc private func refreshLayout(_ notification: Notification) {
        guard notification.userInfo?["module"] == nil else { return }
        self.updateCombinedModulesSettings()
    }

    private func updateCombinedModulesSettings() {
        self.combinedSwitch.state = self.combinedModulesState ? .on : .off
        let display = CombinedModulesWidget.current.rawValue
        self.combinedDisplay.select(self.combinedDisplay.itemArray.first { $0.representedObject as? String == display })
        self.combinedModulesView?.setRowVisibility(1, newState: self.combinedModulesState)
        for row in 2...6 {
            self.combinedModulesView?.setRowVisibility(row, newState: self.combinedModulesState && CombinedModulesWidget.current == .widgets)
        }
        self.combinedModulesView?.setRowVisibility(7, newState: self.combinedModulesState && CombinedModulesWidget.current == .widgets && self.combinedModulesAlternateDetails)
    }
    
    @objc private func toggleCombinedModulesWidget(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String, let widget = CombinedModulesWidget(rawValue: key) else { return }
        CombinedModulesWidget.current = widget
        NotificationCenter.default.post(name: .moduleRearrange, object: nil, userInfo: nil)
    }
    
    @objc private func toggleAlwaysShowAllWidgets(_ sender: NSSwitch) {
        self.alwaysShowAllWidgets = sender.state == .on
        NotificationCenter.default.post(name: .moduleRearrange, object: nil)
    }

    @objc private func toggleCombinedModulesSpacing(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.combinedModulesSpacing = key
        NotificationCenter.default.post(name: .moduleRearrange, object: nil, userInfo: nil)
    }
    
    @objc private func toggleCombinedModulesSeparator(_ sender: NSButton) {
        self.combinedModulesSeparator = sender.state == NSControl.StateValue.on
        NotificationCenter.default.post(name: .moduleRearrange, object: nil, userInfo: nil)
    }
    
    @objc private func toggleCombinedModulesPopup(_ sender: NSButton) {
        self.combinedModulesPopup = sender.state == NSControl.StateValue.on
        NotificationCenter.default.post(name: .combinedModulesPopup, object: nil, userInfo: nil)
    }
    
    @objc private func toggleCombinedModulesAlternateDetails(_ sender: NSButton) {
        self.combinedModulesAlternateDetails = sender.state == NSControl.StateValue.on
        self.updateCombinedModulesSettings()
    }
    
    private func setCombinedModulesModifierKeys(_ binding: [UInt16]) {
        self.combinedModulesModifierKeys = binding
    }
    
    @objc private func toggleMenuBarPosition(_ sender: NSButton) {
        self.keepMenuBarPosition = sender.state == NSControl.StateValue.on
    }
    
    @objc private func importSettings() {
        let panel = NSOpenPanel()
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.modalPanelWindow)))
        panel.begin { (result) in
            guard result.rawValue == NSApplication.ModalResponse.OK.rawValue else { return }
            if let url = panel.url {
                Store.shared.import(from: url)
            }
        }
    }
    
    @objc private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Stats.plist"
        panel.showsTagField = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.modalPanelWindow)))
        panel.begin { (result) in
            guard result.rawValue == NSApplication.ModalResponse.OK.rawValue else { return }
            if let url = panel.url {
                Store.shared.export(to: url)
            }
        }
    }
    
    @objc private func resetSettings() {
        let alert = NSAlert()
        alert.messageText = localizedString("Reset settings")
        alert.informativeText = localizedString("Reset settings text")
        alert.alertStyle = .warning
        alert.addButton(withTitle: localizedString("Yes"))
        alert.addButton(withTitle: localizedString("No"))
        
        if alert.runModal() == .alertFirstButtonReturn {
            Store.shared.reset()
            restartApp(self)
        }
    }
    
    @objc private func toggleCPUeStressTest() {
        if self.CPUeTest.isRunning {
            self.CPUeTest.stop()
            self.CPUeButton?.title = localizedString("Run")
        } else {
            self.CPUeTest.start()
            self.CPUeButton?.title = localizedString("Stop")
        }
    }
    
    @objc private func toggleCPUpStressTest() {
        if self.CPUpTest.isRunning {
            self.CPUpTest.stop()
            self.CPUpButton?.title = localizedString("Run")
        } else {
            self.CPUpTest.start()
            self.CPUpButton?.title = localizedString("Stop")
        }
    }
    
    @objc private func toggleCPUsStressTest() {
        if self.CPUsTest.isRunning {
            self.CPUsTest.stop()
            self.CPUsButton?.title = localizedString("Run")
        } else {
            self.CPUsTest.start()
            self.CPUsButton?.title = localizedString("Stop")
        }
    }
    
    @objc private func toggleGPUStressTest() {
        guard let test = self.GPUTest else { return }
        
        if test.isRunning {
            test.stop()
            self.GPUButton?.title = localizedString("Run")
        } else {
            test.start()
            self.GPUButton?.title = localizedString("Stop")
        }
    }
    
    @objc private func toggleSystemWidgetsUpdatesState(_ sender: NSButton) {
        self.systemWidgetsUpdatesState = sender.state == NSControl.StateValue.on
    }
}
