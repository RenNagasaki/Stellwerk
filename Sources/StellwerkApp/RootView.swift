import SwiftUI

struct RootView: View {
    let model: AppModel

    var body: some View {
        Group {
            if model.loginEnvironment == nil {
                LoadingView()
            } else if let session = model.session {
                SessionView(
                    session: session,
                    canStartNewSession: model.canStartNewSession,
                    onNewSession: model.chooseFolder
                )
                // Without a per-session identity SwiftUI keeps the previous terminal view and never shows the new one.
                .id(session.token)
            } else {
                EmptyStateView(canChoose: model.canStartNewSession, onChoose: model.chooseFolder)
            }
        }
        .frame(minWidth: 720, minHeight: 460)
        .background(Theme.background)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }
}

private struct LoadingView: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text(L10n.string("loading.environment"))
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct EmptyStateView: View {
    let canChoose: Bool
    let onChoose: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text(L10n.string("empty.title"))
                .font(.system(size: 20, weight: .semibold))
            Text(L10n.string("empty.message"))
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button(L10n.string("empty.chooseFolder"), action: onChoose)
                .buttonStyle(DesignButtonStyle())
                .disabled(!canChoose)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DesignButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        DesignButtonBody(configuration: configuration)
    }
}

private struct DesignButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 32)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(configuration.isPressed ? Theme.border : Theme.surface)
            )
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.45)
    }
}
