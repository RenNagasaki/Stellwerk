import StellwerkCore
import SwiftUI

struct MainArea: View {
    let model: AppModel

    var body: some View {
        if model.mainScreen == .history {
            HistoryScreen(model: model)
        } else if let record = model.selectedHistoryRecord {
            HistoryDetail(model: model, record: record)
        } else if model.isLoading {
            LoadingView(restoring: model.loginEnvironment != nil)
        } else if model.showsStartScreen {
            StartScreen(model: model)
        } else {
            switch model.workspace.state.arrangement {
            case .tabs:
                if let session = model.selectedSession {
                    TabsView(model: model, session: session)
                } else {
                    VStack(spacing: 0) {
                        MainBar(model: model, title: nil)
                        PlaceholderView(text: L10n.string("main.noSelection"))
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
    /// The login environment is there and the previous run's rows are being restored.
    let restoring: Bool

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text(restoring ? L10n.string("loading.restore") : L10n.string("loading.environment"))
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
