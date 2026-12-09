import StellwerkCore
import SwiftUI

struct DesignButtonStyle: ButtonStyle {
    var tint: Color = Theme.text
    var fill: Color = Theme.surface
    var stroke: Color = Theme.border

    func makeBody(configuration: Configuration) -> some View {
        DesignButtonBody(configuration: configuration, tint: tint, fill: fill, stroke: stroke)
    }

    static let destructive = DesignButtonStyle(tint: Theme.error, stroke: Theme.errorBorder)
    static let primary = DesignButtonStyle(tint: Theme.background, fill: Theme.accent, stroke: Theme.accent)
}

private struct DesignButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let tint: Color
    let fill: Color
    let stroke: Color
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 14)
            .frame(minHeight: 32)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(configuration.isPressed ? Theme.hover : fill)
            )
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(stroke, lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// Borderless square icon button of the sidebars and rails.
struct IconButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Theme.secondaryText)
            .frame(width: 40, height: 40)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(configuration.isPressed || selected ? Theme.selectedRow : Color.clear)
            )
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 8).stroke(Theme.accent, lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
    }
}

/// The design's segmented control (sort mode, arrangement).
struct SegmentedControl<Option: Hashable>: View {
    let options: [Option]
    let selection: Option
    let label: (Option) -> String
    let onSelect: (Option) -> Void
    var accessibilityLabel: String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button {
                    onSelect(option)
                } label: {
                    Text(label(option))
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.text : Theme.secondaryText)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Theme.border : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.background))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// Hidden from VoiceOver: every place that shows a dot also names the status in text or in its label.
struct StatusDot: View {
    let style: StatusPresentation.DotStyle
    let color: Color

    var body: some View {
        shape.accessibilityHidden(true)
    }

    @ViewBuilder private var shape: some View {
        switch style {
        case .filled:
            Circle().fill(color).frame(width: 10, height: 10)
        case .halo:
            Circle().fill(color).frame(width: 10, height: 10)
                .background(Circle().fill(color.opacity(0.25)).frame(width: 16, height: 16))
        case .ring:
            Circle().strokeBorder(color, lineWidth: 2).frame(width: 10, height: 10)
        case .ringDot:
            Circle().strokeBorder(color, lineWidth: 2).frame(width: 10, height: 10)
                .overlay(Circle().fill(color).frame(width: 4, height: 4))
        case .square:
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
        }
    }
}

extension StatusDot {
    init(category: StatusCategory) {
        self.init(style: StatusPresentation.dot(category), color: StatusPresentation.color(category))
    }
}

struct StatusBadge: View {
    let presentation: StatusPresentation

    var body: some View {
        HStack(spacing: 6) {
            StatusDot(style: presentation.dot, color: presentation.color)
            Text(presentation.label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(presentation.color)
                .lineLimit(1)
        }
        .help(presentation.detail ?? presentation.label)
    }
}

/// A warning line under a session header, with optional buttons at its end.
struct NoticeBar<Actions: View>: View {
    let text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Theme.waiting)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .background(Theme.warningBackground)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.warningBorder).frame(height: 1)
        }
    }
}

extension NoticeBar where Actions == EmptyView {
    init(text: String) {
        self.init(text: text) { EmptyView() }
    }
}

struct RailSeparator: View {
    var body: some View {
        Rectangle().fill(Theme.border).frame(width: 24, height: 1).padding(.vertical, 4)
    }
}

extension GroupColor {
    var color: Color { Color(hex: Theme.groupDisplay(self)) }
}
