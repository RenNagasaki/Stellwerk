import StellwerkCore
import SwiftUI

struct MainArea: View {
    let model: AppModel

    var body: some View {
        if model.loginEnvironment == nil {
            LoadingView()
        } else {
            switch model.workspace.state.arrangement {
            case .tabs:
                if let session = model.selectedSession {
                    TabsView(model: model, session: session)
                } else {
                    VStack(spacing: 0) {
                        MainBar(model: model, title: nil)
                        EmptyStateView(canChoose: model.canStartNewSession, onChoose: model.chooseFolder)
                    }
                }
            case .sideBySide:
                SideBySideView(model: model)
            case .overview:
                OverviewView(model: model)
            }
        }
    }
}

/// Header row of the arrangements without a session header.
struct MainBar: View {
    let model: AppModel
    let title: String?
    var subtitle: Text?

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title ?? "")
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                if let subtitle {
                    subtitle
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ArrangementPicker(model: model)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(minHeight: 60)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }
}

struct PlaceholderView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Theme.secondaryText)
            .multilineTextAlignment(.center)
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
