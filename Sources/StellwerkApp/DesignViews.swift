import StellwerkCore
import SwiftUI

/// "Design" in a session header, an icon in the compact pane header; disabled with the reason while the folder
/// has no link folder.
struct DesignButton: View {
    let model: AppModel
    let token: String
    var compact = false

    var body: some View {
        let reason = model.designAvailability(of: token).reason
        Button {
            model.openDesign(token)
        } label: {
            if compact {
                Image(systemName: "paintpalette").font(.system(size: 11))
            } else {
                Label(L10n.string("design.button"), systemImage: "paintpalette")
                    .font(.system(size: 13))
            }
        }
        .modifier(DesignButtonLook(compact: compact))
        .disabled(!model.canShowDesign(token))
        .help(reason ?? L10n.string("menu.showDesign"))
        .accessibilityLabel(L10n.string("menu.showDesign"))
        .accessibilityHint(reason ?? "")
    }
}

private struct DesignButtonLook: ViewModifier {
    let compact: Bool

    func body(content: Content) -> some View {
        if compact {
            content.buttonStyle(IconButtonStyle())
        } else {
            content.buttonStyle(DesignButtonStyle())
        }
    }
}

/// Show Design, Reload Design and Open Design in Browser in the Sessions menu.
struct DesignMenuItems: View {
    let model: AppModel

    var body: some View {
        Button(L10n.string("menu.showDesign"), action: model.showSelectedDesign)
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(!model.canShowSelectedDesign)
        Button(L10n.string("menu.reloadDesign"), action: model.reloadDesign)
            .disabled(!model.isDesignKey)
        Button(L10n.string("menu.openDesignInBrowser"), action: model.openDesignInBrowser)
            .disabled(!model.isDesignKey)
    }
}

/// The settings section "Design view": the tab toggle is part of the draft; the removal acts at once.
struct DesignSettingsSection: View {
    let model: AppModel
    @Binding var opening: DesignOpening
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L10n.string("settings.designTabs"), isOn: Binding(
                get: { opening == .tab },
                set: { opening = $0 ? .tab : .window }
            ))
            .toggleStyle(.switch)
            hint(L10n.string("settings.designTabsHint"))
            Divider()
            HStack(spacing: 8) {
                if confirming {
                    Button(L10n.string("settings.designRemoveConfirm")) {
                        confirming = false
                        Task { await model.removeDesignData() }
                    }
                    .buttonStyle(DesignButtonStyle.destructive)
                    Button(L10n.string("common.cancel")) { confirming = false }
                        .buttonStyle(DesignButtonStyle())
                } else {
                    Button(L10n.string("settings.designRemove")) { confirming = true }
                        .buttonStyle(DesignButtonStyle())
                        .disabled(model.isRemovingDesignData)
                }
                if model.isRemovingDesignData {
                    Text(L10n.string("settings.designRemoving"))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                } else if let result = model.designDataRemoval {
                    Text(Self.text(result))
                        .font(.system(size: 12))
                        .foregroundStyle(result == .removed ? Theme.done : Theme.error)
                }
            }
            hint(L10n.string("settings.designRemoveHint"))
            hint(L10n.string("settings.designImmediate"))
        }
    }

    static func text(_ result: DesignDataRemoval) -> String {
        switch result {
        case .removed: L10n.string("settings.designRemoved")
        case .failed: L10n.string("settings.designRemoveFailed")
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }
}
