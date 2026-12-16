//
//  Stats.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 24/12/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import SwiftUI
import Combine
import Kit

class Dashboard: NSView {
    private var processorValue: String {
        guard let cpu = SystemKit.shared.device.info.cpu, cpu.name != nil || cpu.physicalCores != nil || cpu.logicalCores != nil else {
            return localizedString("Unknown")
        }
        
        var value = ""
        
        if let name = cpu.name {
            value += name
        }
        
        if cpu.physicalCores != nil || cpu.logicalCores != nil {
            if !value.isEmpty {
                value += "\n"
            }
            
            var mini = ""
            if let cores = cpu.physicalCores {
                mini += localizedString("Number of cores", "\(cores)")
            }
            if let threads = cpu.logicalCores {
                if !mini.isEmpty {
                    mini += ", "
                }
                mini += localizedString("Number of threads", "\(threads)")
            }
            value += "\(mini)"
        }
        
        if cpu.eCores != nil || cpu.pCores != nil {
            if !value.isEmpty {
                value += "\n"
            }
            
            var mini = ""
            if let eCores = cpu.eCores {
                mini += localizedString("Number of e-cores", "\(eCores)")
            }
            if let pCores = cpu.pCores {
                if !mini.isEmpty {
                    mini += "\n"
                }
                mini += localizedString("Number of p-cores", "\(pCores)")
            }
            if let sCores = cpu.sCores {
                if !mini.isEmpty {
                    mini += "\n"
                }
                mini += localizedString("Number of s-cores", "\(sCores)")
            }
            value += "\(mini)"
        }
        
        return value
    }
    private var memoryValue: String {
        guard let dimms = SystemKit.shared.device.info.ram?.dimms else {
            return localizedString("Unknown")
        }
        
        let sizeFormatter = ByteCountFormatter()
        sizeFormatter.allowedUnits = [.useGB]
        sizeFormatter.countStyle = .memory
        
        var value = ""
        for i in 0..<dimms.count {
            let dimm = dimms[i]
            var row = ""
            
            if let size = dimm.size {
                row += size
            }
            
            if let speed = dimm.speed {
                if !row.isEmpty && row.last != " " {
                    row += " "
                }
                row += speed
            }
            
            if let type = dimm.type {
                if !row.isEmpty && row.last != " " {
                    row += " "
                }
                row += type
            }
            
            if dimm.bank != nil || dimm.channel != nil {
                if !row.isEmpty && row.last != " " {
                    row += " "
                }
                
                var mini = "("
                if let bank = dimm.bank {
                    mini += "slot \(bank)"
                }
                if let ch = dimm.channel {
                    mini += "\(mini == "(" ? "" : "/")ch \(ch)"
                }
                row += "\(mini))"
            }
            
            value += "\(row)\(i == dimms.count-1 ? "" : "\n")"
        }
        return value
    }
    private var graphicsValue: String {
        guard let gpus = SystemKit.shared.device.info.gpu else {
            return localizedString("Unknown")
        }
        
        var value = ""
        for i in 0..<gpus.count {
            var row = gpus[i].name != nil ? gpus[i].name! : localizedString("Unknown")
            
            if gpus[i].vram != nil || gpus[i].cores != nil {
                row += " ("
                if let cores = gpus[i].cores {
                    row += localizedString("Number of cores", "\(cores)")
                }
                if let size = gpus[i].vram {
                    if gpus[i].cores != nil {
                        row += ", \(size)"
                    } else {
                        row += "\(size)"
                    }
                }
                row += ")"
            }
            
            value += "\(row)\(i == gpus.count-1 ? "" : "\n")"
        }
        return value
    }
    private var disksValue: String {
        guard let disks = SystemKit.shared.device.info.disk else {
            return localizedString("Unknown")
        }
        
        var value = ""
        for i in 0..<disks.count {
            var row = disks[i].name != nil ? disks[i].name! : localizedString("Unknown")
            if let size = disks[i].size {
                let value = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
                row += " (\(value))"
            }
            value += "\(row)\(i == disks.count-1 ? "" : "\n")"
        }
        
        return value
    }
    private var displaysValue: String {
        guard let displays = SystemKit.shared.device.display else {
            return localizedString("Unknown")
        }
        
        var value = ""
        for i in 0..<displays.count {
            var row = displays[i].name != nil ? displays[i].name! : localizedString("Unknown")
            if let size = displays[i].size {
                let displaySize = String(format: "%.1f", size).replacingOccurrences(of: ".0", with: "")
                row += " (\(displaySize)\")"
            }
            if displays[i].resolution != nil || displays[i].refreshRate != nil {
                var details = ""
                if let res = displays[i].resolution {
                    details = "\(Int(res.width))x\(Int(res.height))"
                }
                if let rr = displays[i].refreshRate {
                    if !details.isEmpty {
                        details += ", "
                    }
                    details += "\(String(format: "%.0f", rr))Hz"
                }
                if !details.isEmpty {
                    row += "\n\(details)"
                }
            }
            value += "\(row)\(i == displays.count-1 ? "" : "\n")"
        }
        
        return value
    }
    private var uptimeValue: String {
        let form = DateComponentsFormatter()
        form.maximumUnitCount = 2
        form.unitsStyle = .full
        form.allowedUnits = [.day, .hour, .minute]
        
        var value = localizedString("Unknown")
        if let bootDate = SystemKit.shared.device.bootDate {
            if let duration = form.string(from: bootDate, to: Date()) {
                value = duration
            }
        }
        
        return value
    }
    
    private var uptimeField: NSTextField?
    
    init() {
        super.init(frame: NSRect.zero)
        
        let scrollView = ScrollableStackView(orientation: .vertical)
        scrollView.stackView.edgeInsets = NSEdgeInsets(
            top: 0,
            left: Constants.Settings.margin,
            bottom: Constants.Settings.margin,
            right: Constants.Settings.margin
        )
        scrollView.stackView.spacing = Constants.Settings.margin
        
        scrollView.stackView.addArrangedSubview(self.deviceView())
        let editor = NSHostingView(rootView: MenuBarEditor())
        scrollView.stackView.addArrangedSubview(editor)
        editor.widthAnchor.constraint(equalTo: scrollView.stackView.widthAnchor, constant: -2 * Constants.Settings.margin).isActive = true
        
        scrollView.stackView.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Processor"), "", component: self.textView(self.processorValue, alignment: .trailing)),
            PreferencesRow(localizedString("Memory"), component: self.textView(self.memoryValue, alignment: .trailing)),
            PreferencesRow(localizedString("Graphics"), component: self.textView(self.graphicsValue, alignment: .trailing)),
            PreferencesRow(localizedString("Disks"), component: self.textView(self.disksValue, alignment: .trailing)),
            PreferencesRow(localizedString("Display"), "", component: self.textView(self.displaysValue, alignment: .trailing))
        ]))
        
        scrollView.stackView.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Model identifier"), component: self.textView(SystemKit.shared.device.model.id)),
            PreferencesRow(localizedString("Production year"), component: self.textView("\(SystemKit.shared.device.model.year)")),
            PreferencesRow(localizedString("Serial number"), component: self.textView(SystemKit.shared.device.serialNumber ?? localizedString("Unknown")))
        ]))
        
        self.uptimeField = self.textView(self.uptimeValue)
        scrollView.stackView.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Uptime"), component: self.uptimeField!)
        ]))
        
        // The hosting view's ideal width must not determine the scroll viewport.
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        
        NotificationCenter.default.addObserver(self, selector: #selector(self.windowOpens), name: .openModuleSettings, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.windowOpens), name: .toggleSettings, object: nil)
    }
    
    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self, name: .openModuleSettings, object: nil)
        NotificationCenter.default.removeObserver(self, name: .toggleSettings, object: nil)
    }
    
    private func deviceView() -> NSView {
        let container: NSGridView = NSGridView()
        container.rowSpacing = 0
        container.yPlacement = .center
        container.xPlacement = .center
        
        let deviceImageView: NSImageView = NSImageView(image: SystemKit.shared.device.model.icon)
        deviceImageView.widthAnchor.constraint(equalToConstant: 140).isActive = true
        deviceImageView.heightAnchor.constraint(equalToConstant: 140).isActive = true
        
        let deviceNameField: NSTextField = TextView()
        deviceNameField.alignment = .center
        deviceNameField.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
        deviceNameField.stringValue = SystemKit.shared.device.model.name
        deviceNameField.isSelectable = true
        deviceNameField.toolTip = SystemKit.shared.device.model.id
        
        let osField: NSTextField = TextView()
        osField.alignment = .center
        osField.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        osField.stringValue = "macOS \(SystemKit.shared.device.os?.name ?? localizedString("Unknown")) (\(SystemKit.shared.device.os?.version.getFullVersion() ?? ""))"
        osField.toolTip = SystemKit.shared.device.os?.build ?? localizedString("Unknown")
        osField.isSelectable = true
        
        container.addRow(with: [deviceImageView])
        container.addRow(with: [deviceNameField])
        container.addRow(with: [osField])
        
        container.row(at: 1).height = 22
        container.row(at: 2).height = 20
        
        return container
    }
    
    @objc private func windowOpens(_ notification: Notification) {
        guard let moduleName = notification.userInfo?["module"] as? String, moduleName == "Dashboard" || moduleName == "Combined modules" else { return }
        self.uptimeField?.stringValue = self.uptimeValue
    }
}

private struct MenuLayout {
    let eligible: [Kit.Module]
    let visible: [String]
    let paused = Store.shared.bool(key: "pause", defaultValue: false)
    let combined = Store.shared.bool(key: "CombinedModules", defaultValue: false)
    let display = CombinedModulesWidget.current
    let hiddenForSpace = MenuBarSpace.hiddenCount

    init() {
        let ordered = modules.filter { $0.menuBarEligible }.sorted { $0.combinedPosition < $1.combinedPosition }
        eligible = ordered
        let usesLayout = combined && display == .widgets
        visible = ordered.filter { !usesLayout || !$0.menuBarHidden }.map(\.name)
    }

    func matches(_ other: MenuLayout) -> Bool {
        eligible.map(\.name) == other.eligible.map(\.name) && visible == other.visible &&
            combined == other.combined && display == other.display && paused == other.paused
    }

    // Recheck eligibility on Done. A module may have changed while another pane was open.
    func save(_ draft: [String]) {
        guard !paused else { return }
        let order = draft.compactMap { name in eligible.first { $0.name == name } }
        guard order.map(\.name) != visible else { return }
        let hidden = eligible.filter { !draft.contains($0.name) }
        let keepSummary = combined && display.isSummaryWidget && hidden.isEmpty
        for (index, module) in (order + hidden).enumerated() {
            module.combinedPosition = index
            if !keepSummary { module.menuBarHidden = index >= order.count }
        }
        if !keepSummary { CombinedModulesWidget.current = .widgets }
        if !combined {
            Store.shared.set(key: "CombinedModules", value: true)
            NotificationCenter.default.post(name: .toggleOneView, object: nil)
        }
        NotificationCenter.default.post(name: .moduleRearrange, object: nil)
    }
}

private struct MenuBarEditor: View {
    @State private var layout = MenuLayout()
    @State private var draft: [String]?
    @State private var selection: String?
    @GestureState private var drag: (index: Int, offset: CGFloat)?
    private let changes = Publishers.MergeMany(
        [Notification.Name.toggleModule, .toggleWidget, .toggleOneView, .moduleRearrange, .pause, .widgetRearrange, MenuBarSpace.changed]
            .map { NotificationCenter.default.publisher(for: $0) }
    )

    private var visible: [String] { draft ?? layout.visible }
    private var hidden: [String] { layout.eligible.map(\.name).filter { !visible.contains($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Text(localizedString("Menu bar"))
                Spacer()
                if draft != nil {
                    if let selection, let index = visible.firstIndex(of: selection) {
                        Button { move(index, index - 1) } label: { Image(systemName: "chevron.left") }
                            .buttonStyle(.plain).disabled(index == 0).accessibilityLabel("Move left")
                        Button { move(index, index + 1) } label: { Image(systemName: "chevron.right") }
                            .buttonStyle(.plain).disabled(index == visible.count - 1).accessibilityLabel("Move right")
                    } else {
                        Text("Drag to reorder").font(.caption).foregroundColor(.secondary)
                    }
                    Button("Cancel") { finish(save: false) }
                    Button("Done") { finish(save: true) }.buttonStyle(.borderedProminent)
                } else if !layout.paused {
                    Button("Edit") { draft = layout.visible }.disabled(layout.eligible.isEmpty)
                }
            }.controlSize(.small)
            if layout.paused {
                Text("Resume monitoring to edit your menu bar.").foregroundColor(.secondary)
            } else {
                if visible.isEmpty {
                    Text(layout.eligible.isEmpty ? "Enable a widget in the sidebar to get started." : "No widgets shown.")
                        .foregroundColor(.secondary)
                } else {
                    GeometryReader { geometry in
                        strip(width: min(90, geometry.size.width / CGFloat(max(visible.count, 1))))
                    }.frame(height: 58)
                    if draft == nil && layout.combined && layout.display == .widgets && layout.hiddenForSpace > 0 {
                        let count = layout.hiddenForSpace
                        Text(count == 1 ? "1 widget hidden until there’s room in the menu bar." :
                                "\(count) widgets hidden until there’s room in the menu bar.")
                            .font(.caption).foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if draft != nil && !hidden.isEmpty {
                    Divider()
                    ForEach(Array(stride(from: 0, to: hidden.count, by: 4)), id: \.self) { start in
                        HStack(spacing: 12) {
                            ForEach(Array(hidden.dropFirst(start).prefix(4)), id: \.self) { name in
                                Button {
                                    draft?.append(name)
                                    selection = name
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "plus.circle.fill").foregroundColor(.secondary)
                                        Text(localizedString(name))
                                    }
                                }.buttonStyle(.plain).accessibilityLabel("Show \(name)")
                            }
                        }.font(.system(size: 12))
                    }
                }
                if draft != nil && (!layout.combined || layout.display == .icon || (layout.display.isSummaryWidget && !hidden.isEmpty)) {
                    Text("Saving changes groups the widgets in the menu bar.").font(.caption).foregroundColor(.secondary)
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .onAppear { refresh() }
        .onReceive(changes.receive(on: DispatchQueue.main)) { _ in refresh() }
    }

    private func refresh() {
        let next = MenuLayout()
        if !next.matches(layout) {
            draft = nil
            selection = nil
        }
        layout = next
    }

    private func finish(save: Bool) {
        let current = MenuLayout()
        if save, let draft, current.matches(layout) { current.save(draft) }
        draft = nil
        selection = nil
        layout = MenuLayout()
    }

    private func move(_ from: Int, _ to: Int) {
        guard var order = draft, order.indices.contains(from), order.indices.contains(to) else { return }
        let name = order.remove(at: from)
        order.insert(name, at: to)
        selection = name
        draft = order
    }

    private func preview(_ name: String, width: CGFloat) -> some View {
        let widgets = layout.eligible.first { $0.name == name }?.menuBar.activeWidgets.sorted { $0.position < $1.position } ?? []
        return VStack(spacing: 4) {
            HStack(spacing: 1) {
                ForEach(widgets, id: \.type) { widget in
                    Image(nsImage: widget.image).resizable().scaledToFit()
                        .frame(maxWidth: max(1, widget.image.size.width), maxHeight: 24)
                }
            }
            .foregroundColor(.black)
            .padding(.horizontal, 3)
            .frame(width: max(1, width - 5), height: 34)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(selection == name ? Color.accentColor : Color.gray.opacity(0.35)))
            Text(localizedString(name)).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 3)
        }.frame(width: width, height: 58).contentShape(Rectangle())
    }

    private func strip(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(visible.enumerated()), id: \.element) { index, name in
                if draft == nil {
                    Button {
                        NotificationCenter.default.post(name: .toggleSettings, object: nil, userInfo: ["module": name])
                    } label: { preview(name, width: width) }.buttonStyle(.plain)
                } else {
                    preview(name, width: width)
                        .onTapGesture { selection = selection == name ? nil : name }
                        .gesture(DragGesture(coordinateSpace: .global)
                            .updating($drag) { value, state, _ in state = (index, value.translation.width) }
                            .onEnded { value in move(index, destination(index, value.translation.width, width)) })
                        .accessibilityElement(children: .combine)
                        .accessibilityAdjustableAction { direction in
                            move(index, direction == .increment ? index + 1 : index - 1)
                        }
                        .overlay(alignment: .topTrailing) {
                            Button {
                                draft?.removeAll { $0 == name }
                                selection = nil
                            } label: {
                                Image(systemName: "minus.circle.fill").background(Color.white, in: Circle())
                                    .foregroundColor(Color(white: 0.36)).frame(width: 20, height: 20)
                            }.buttonStyle(.plain).accessibilityLabel("Hide \(name)").offset(x: 3, y: -6)
                        }
                        .offset(x: offset(index, width))
                        .zIndex(drag?.index == index ? 1 : 0)
                }
            }
        }
    }

    private func destination(_ index: Int, _ distance: CGFloat, _ width: CGFloat) -> Int {
        min(visible.count - 1, max(0, index + Int((distance / max(width, 1)).rounded())))
    }

    private func offset(_ index: Int, _ width: CGFloat) -> CGFloat {
        guard let drag else { return 0 }
        if index == drag.index {
            return min(CGFloat(visible.count - 1 - index) * width, max(-CGFloat(index) * width, drag.offset))
        }
        let target = destination(drag.index, drag.offset, width)
        if index > drag.index && index <= target { return -width }
        if index < drag.index && index >= target { return width }
        return 0
    }
}
