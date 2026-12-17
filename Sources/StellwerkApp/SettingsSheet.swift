import StellwerkCore
import SwiftUI

/// The detected groups preview of a settings draft: one row per folder group, named as the draft's name mode would.
struct DetectedGroupRow: Equatable, Identifiable {
    let path: String
    let name: String
    let relativePath: String
    let repoCount: Int

    var id: String { path }

    static func rows(_ groups: [DetectedFolderGroup], mainFolder: String, mode: GroupNameMode) -> [DetectedGroupRow] {
        let paths = groups.map(\.path)
        let names = FolderGroups.names(for: paths, mainFolder: mainFolder, mode: mode)
        let relative = FolderGroups.names(for: paths, mainFolder: mainFolder, mode: .wholePath)
        return groups.map { group in
            DetectedGroupRow(
                path: group.path,
                name: names[group.path] ?? group.path,
                relativePath: relative[group.path] ?? group.path,
                repoCount: group.repoCount
            )
        }
    }
}

/// Settings on a draft: Cancel discards it, Save applies it through `AppModel.saveSettings`.
struct SettingsSheet: View {
    let model: AppModel
    @State private var draft: AppSettings
    @State private var preview: FolderScanResult?
    @State private var rescans = 0

    init(model: AppModel) {
        self.model = model
        _draft = State(initialValue: model.workspace.state.settings)
    }

    private struct PreviewRequest: Equatable {
        let mainFolder: String?
        let detects: Bool
        let rescans: Int
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.string("settings.title"))
                    .font(.system(size: 17, weight: .semibold))
                Text(L10n.string("settings.headerHint"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    mainFolderSection
                    independentSection
                    groupsSection
                    sidebarSection
                    windowSection
                    notificationsSection
                    usageSection
                    appearanceSection
                    SettingsSection(title: L10n.string("settings.design")) {
                        DesignSettingsSection(model: model, opening: $draft.designOpening)
                    }
                }
                .padding(20)
            }

            HStack {
                Spacer()
                Button(L10n.string("common.cancel"), action: model.closeSheet)
                    .keyboardShortcut(.cancelAction)
                Button(L10n.string("settings.save")) {
                    model.saveSettings(draft)
                    model.closeSheet()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isPickingFolder)
            }
            .padding(16)
            .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
        }
        .frame(width: 640, height: 720)
        .background(Theme.background)
        .task(id: PreviewRequest(mainFolder: draft.mainFolder, detects: draft.groupMode == .fromFolders, rescans: rescans)) {
            await refreshPreview()
        }
    }

    private func refreshPreview() async {
        guard draft.groupMode == .fromFolders, let mainFolder = draft.mainFolder else {
            preview = nil
            return
        }
        preview = nil
        let result = await model.previewScan(mainFolder: mainFolder)
        guard !Task.isCancelled else { return }
        preview = result
    }

    // MARK: Folders

    private var mainFolderSection: some View {
        SettingsSection(title: L10n.string("settings.mainFolder")) {
            PathRow(
                path: draft.mainFolder.map(abbreviate) ?? L10n.string("settings.notSet"),
                isSet: draft.mainFolder != nil
            ) {
                Button(L10n.string("settings.change")) {
                    Task {
                        if let folder = await model.pickFolder(for: .mainFolder) {
                            draft.mainFolder = ProjectPath.standardize(folder.path)
                        }
                    }
                }
                .buttonStyle(DesignButtonStyle())
                Button(L10n.string("settings.remove")) {
                    draft.mainFolder = nil
                    draft.groupMode = .manual
                }
                .buttonStyle(DesignButtonStyle())
                .disabled(draft.mainFolder == nil)
            }
            if preview == .mainFolderMissing
                || draft.mainFolder.map({ !model.folderLister.exists(URL(fileURLWithPath: $0, isDirectory: true)) }) == true {
                SettingsHint(text: L10n.string("settings.mainFolderMissing"), color: Theme.error)
            }
            SettingsHint(text: L10n.string("settings.mainFolderHint"))
        }
    }

    private var independentSection: some View {
        let root = draft.resolvedIndependentRoot(home: model.homeDirectory).path
        let example = IndependentFolder.datePrefix(model.now, timeZone: model.zone) + "-"
            + IndependentFolder.slug(L10n.string("settings.independentExampleName"))
        return SettingsSection(title: L10n.string("settings.independentFolder")) {
            PathRow(path: abbreviate(root), isSet: true) {
                Button(L10n.string("settings.change")) {
                    Task {
                        if let folder = await model.pickFolder(for: .independentRoot) {
                            draft.independentRoot = ProjectPath.standardize(folder.path)
                        }
                    }
                }
                .buttonStyle(DesignButtonStyle())
            }
            SettingsHint(text: L10n.format("settings.independentHint", example))
            SettingsHint(text: L10n.string("settings.trustHint"))
        }
    }

    // MARK: Groups

    private var groupsSection: some View {
        SettingsSection(title: L10n.string("settings.groups")) {
            HStack(alignment: .top, spacing: 12) {
                GroupModeCard(
                    title: L10n.string("settings.manual"),
                    hint: L10n.string("settings.manualHint"),
                    selected: draft.groupMode == .manual,
                    enabled: true,
                    tree: ManualTree()
                ) { draft.groupMode = .manual }
                GroupModeCard(
                    title: L10n.string("settings.detect"),
                    hint: draft.mainFolder == nil
                        ? L10n.string("settings.detectNeedsMainFolder") : L10n.string("settings.detectHint"),
                    selected: draft.groupMode == .fromFolders,
                    enabled: draft.mainFolder != nil,
                    tree: DetectTree()
                ) { draft.groupMode = .fromFolders }
            }
            SettingsHint(text: L10n.string("settings.groupsHint"))
            if draft.groupMode == .fromFolders, let mainFolder = draft.mainFolder {
                detectedGroups(mainFolder: mainFolder)
            }
        }
    }

    @ViewBuilder
    private func detectedGroups(mainFolder: String) -> some View {
        let rows: [DetectedGroupRow]? = if case let .scanned(groups, _) = preview {
            DetectedGroupRow.rows(groups, mainFolder: mainFolder, mode: draft.groupNameMode)
        } else {
            nil
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(rows.map { L10n.plural("settings.detectedGroups", $0.count) } ?? L10n.string("settings.scanning"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.labelText)
                Spacer()
                Text(L10n.string("settings.groupName"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                SegmentedControl(
                    options: GroupNameMode.allCases,
                    selection: draft.groupNameMode,
                    label: Self.nameModeLabel,
                    onSelect: { draft.groupNameMode = $0 },
                    accessibilityLabel: L10n.string("settings.groupName")
                )
                .frame(width: 220)
                Button(L10n.string("settings.rescan")) { rescans += 1 }
                    .buttonStyle(DesignButtonStyle())
            }
            if let rows {
                if rows.isEmpty {
                    SettingsHint(text: L10n.string("settings.noGroupsDetected"))
                }
                ForEach(rows) { row in
                    HStack(spacing: 12) {
                        Text(row.name)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                        Text(row.relativePath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(L10n.plural("settings.repoCount", row.repoCount))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
                }
                if case .scanned(_, complete: false) = preview {
                    SettingsHint(text: L10n.string("settings.scanIncomplete"))
                }
            }
        }
    }

    static func nameModeLabel(_ mode: GroupNameMode) -> String {
        switch mode {
        case .folderName: L10n.string("settings.nameFolder")
        case .wholePath: L10n.string("settings.nameWholePath")
        }
    }

    // MARK: Sidebar

    private var sidebarSection: some View {
        SettingsSection(title: L10n.string("settings.sidebar")) {
            Toggle(L10n.string("settings.sidebarHistory"), isOn: $draft.sidebarHistory.show)
                .toggleStyle(.switch)
            HStack(spacing: 12) {
                Text(L10n.string("settings.sidebarHistoryPeriod"))
                SegmentedControl(
                    options: SidebarHistoryPeriod.allCases,
                    selection: draft.sidebarHistory.period,
                    label: Self.periodLabel,
                    onSelect: { draft.sidebarHistory.period = $0 },
                    accessibilityLabel: L10n.string("settings.sidebarHistoryPeriod")
                )
                .frame(width: 300)
            }
            .disabled(!draft.sidebarHistory.show)
            .opacity(draft.sidebarHistory.show ? 1 : 0.5)
            SettingsHint(text: L10n.string("settings.sidebarHistoryHint"))
        }
    }

    // MARK: Window

    private var windowSection: some View {
        SettingsSection(title: L10n.string("settings.window")) {
            Toggle(L10n.string("settings.acceptFirstClick"), isOn: $draft.acceptFirstClick)
                .toggleStyle(.switch)
            SettingsHint(text: L10n.string("settings.acceptFirstClickHint"))
        }
    }

    static func periodLabel(_ period: SidebarHistoryPeriod) -> String {
        switch period {
        case .today: L10n.string("settings.period.today")
        case .sevenDays: L10n.string("settings.period.sevenDays")
        case .thirtyDays: L10n.string("settings.period.thirtyDays")
        case .all: L10n.string("settings.period.all")
        }
    }

    // MARK: Notifications and usage

    private var notificationsSection: some View {
        SettingsSection(title: L10n.string("settings.notifications")) {
            Toggle(L10n.string("settings.notifyWaiting"), isOn: $draft.notifications.waiting)
            Toggle(L10n.string("settings.notifyDone"), isOn: $draft.notifications.done)
            Toggle(L10n.string("settings.notifyError"), isOn: $draft.notifications.error)
            Toggle(L10n.string("settings.notifyLimit"), isOn: $draft.notifications.limit)
            Toggle(L10n.string("settings.notifySound"), isOn: $draft.notifications.sound)
            Toggle(L10n.string("settings.notifyAutoResume"), isOn: $draft.notifications.autoResume)
            SettingsHint(text: L10n.string("settings.notificationsHint"))
            waitingPulseControls
            if model.notificationAuthorization == .denied {
                HStack(spacing: 8) {
                    SettingsHint(text: L10n.string("settings.notificationsDenied"), color: Theme.waiting)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(L10n.string("settings.openSystemSettings"), action: model.openNotificationSettings)
                }
            }
        }
        .toggleStyle(.switch)
    }

    private var waitingPulseControls: some View {
        let pulse = draft.waitingPulse
        return VStack(alignment: .leading, spacing: 8) {
            Text(L10n.string("settings.waitingPulse"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.labelText)
                .padding(.top, 6)
            HStack(spacing: 12) {
                Text(L10n.string("settings.waitingPulseMode"))
                SegmentedControl(
                    options: WaitingPulseMode.allCases,
                    selection: pulse.mode,
                    label: Self.pulseModeLabel,
                    onSelect: { draft.waitingPulse.mode = $0 },
                    accessibilityLabel: L10n.string("settings.waitingPulseMode")
                )
                .frame(width: 300)
            }
            HStack(spacing: 12) {
                Text(L10n.string("settings.waitingPulseInterval"))
                SegmentedControl(
                    options: WaitingPulseInterval.allCases,
                    selection: pulse.interval,
                    label: Self.pulseIntervalLabel,
                    onSelect: { draft.waitingPulse.interval = $0 },
                    accessibilityLabel: L10n.string("settings.waitingPulseInterval")
                )
                .frame(width: 300)
            }
            .disabled(pulse.mode != .repeating)
            .opacity(pulse.mode == .repeating ? 1 : 0.5)
            HStack(spacing: 12) {
                Text(L10n.string("settings.waitingPulseAfterSelection"))
                SegmentedControl(
                    options: WaitingPulseAfterSelection.allCases,
                    selection: pulse.afterSelection,
                    label: Self.pulseAfterSelectionLabel,
                    onSelect: { draft.waitingPulse.afterSelection = $0 },
                    accessibilityLabel: L10n.string("settings.waitingPulseAfterSelection")
                )
                .frame(width: 300)
            }
            .disabled(pulse.mode == .off)
            .opacity(pulse.mode == .off ? 0.5 : 1)
            SettingsHint(text: L10n.string("settings.waitingPulseHint"))
        }
    }

    static func pulseModeLabel(_ mode: WaitingPulseMode) -> String {
        switch mode {
        case .off: L10n.string("settings.waitingPulse.off")
        case .once: L10n.string("settings.waitingPulse.once")
        case .repeating: L10n.string("settings.waitingPulse.repeating")
        }
    }

    static func pulseIntervalLabel(_ interval: WaitingPulseInterval) -> String {
        switch interval {
        case .five: L10n.string("settings.waitingPulse.fiveSeconds")
        case .ten: L10n.string("settings.waitingPulse.tenSeconds")
        case .thirty: L10n.string("settings.waitingPulse.thirtySeconds")
        }
    }

    static func pulseAfterSelectionLabel(_ choice: WaitingPulseAfterSelection) -> String {
        switch choice {
        case .acknowledge: L10n.string("settings.waitingPulse.acknowledge")
        case .pulseAgain: L10n.string("settings.waitingPulse.pulseAgain")
        }
    }

    private var usageSection: some View {
        SettingsSection(title: L10n.string("settings.usage")) {
            Toggle(L10n.string("settings.showTokens"), isOn: $draft.showTokens)
            Toggle(L10n.string("settings.showCost"), isOn: $draft.showCost)
                .disabled(!draft.showTokens)
            SettingsHint(text: L10n.string("settings.usageHint"))
        }
        .toggleStyle(.switch)
    }

    // MARK: Appearance

    private var appearanceSection: some View {
        let value = Self.tintText(draft.terminalTint, locale: .current)
        return SettingsSection(title: L10n.string("settings.appearance")) {
            HStack(spacing: 12) {
                Text(L10n.string("settings.terminalTint"))
                Slider(value: $draft.terminalTint, in: 0...TerminalTint.maxStrength, step: 0.01)
                    .tint(Theme.accent)
                    .accessibilityLabel(L10n.string("settings.terminalTint"))
                    .accessibilityValue(value)
                Text(value)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(minWidth: 40, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            if TerminalTint.exceedsSafeStrength(draft.terminalTint) {
                Text(Self.tintWarning(locale: .current))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.waiting)
            }
        }
    }

    static func tintWarning(locale: Locale) -> String {
        L10n.format("settings.terminalTintWarning", tintText(TerminalTint.safeStrength, locale: locale))
    }

    static func tintText(_ strength: Double, locale: Locale) -> String {
        MetricsFormat.percent(strength * 100, locale: locale)
    }

    private func abbreviate(_ path: String) -> String {
        PathDisplay.abbreviate(path, home: model.homeDirectory.path)
    }
}

private struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .tracking(0.5)
                .textCase(.uppercase)
                .foregroundStyle(Theme.labelText)
            content
                .font(.system(size: 13))
        }
    }
}

private struct SettingsHint: View {
    let text: String
    var color: Color = Theme.secondaryText

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct PathRow<Buttons: View>: View {
    let path: String
    let isSet: Bool
    @ViewBuilder let buttons: Buttons

    var body: some View {
        HStack(spacing: 8) {
            Text(path)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(isSet ? Theme.text : Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 1))
            buttons
        }
    }
}

private struct GroupModeCard<Tree: View>: View {
    let title: String
    let hint: String
    let selected: Bool
    let enabled: Bool
    let tree: Tree
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(selected ? Theme.accent : Theme.secondaryText)
                        .accessibilityHidden(true)
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                }
                Text(hint)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                tree
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.labelText)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.background))
                    .accessibilityHidden(true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.sidebar))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Theme.accent : Theme.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Example folder trees of the designed cards. Names that read the same in every language stay literal; the
/// others come from L10n.
private struct ManualTree: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "~/code")
            ForEach(["webshop-api", "webshop-frontend", "payment-service", "portal-web"], id: \.self) { name in
                TreeLine(prefix: "\u{251C}\u{2500} ", name: name, tag: "git", accent: false)
            }
            TreeLine(prefix: "\u{2514}\u{2500} ", name: "build-scripts", tag: "git", accent: false)
        }
    }
}

private struct DetectTree: View {
    var body: some View {
        let group = L10n.string("settings.treeGroup")
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "~/code")
            Text(verbatim: "\u{251C}\u{2500} " + L10n.string("settings.tree.work"))
            TreeLine(prefix: "\u{2502}  \u{251C}\u{2500} ", name: "shop-relaunch", tag: group, accent: true)
            TreeLine(prefix: "\u{2502}  \u{2502}  \u{2514}\u{2500} ", name: "webshop-api", tag: "git", accent: false)
            TreeLine(
                prefix: "\u{2502}  \u{2514}\u{2500} ", name: L10n.string("settings.tree.customerPortal"), tag: group, accent: true
            )
            Text(verbatim: "\u{2514}\u{2500} " + L10n.string("settings.tree.private"))
            TreeLine(prefix: "   \u{2514}\u{2500} ", name: "games", tag: group, accent: true)
        }
    }
}

private struct TreeLine: View {
    let prefix: String
    let name: String
    let tag: String
    let accent: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: prefix + name).lineLimit(1)
            Text(verbatim: tag)
                .foregroundStyle(accent ? Theme.accent : Theme.secondaryText)
        }
    }
}
