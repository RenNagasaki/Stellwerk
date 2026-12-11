import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Exported in Support/Info.plist. Conforms to public.data only, so no text field or terminal accepts it.
    static let stellwerkSessionReference = UTType(exportedAs: "stellwerk.session-reference", conformingTo: .data)
}

/// The drag payload of a session: its launch token, never plain text.
struct SessionReference: Codable, Transferable {
    let token: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .stellwerkSessionReference)
    }
}

extension View {
    func sessionDraggable(_ token: String, name: String) -> some View {
        draggable(SessionReference(token: token)) {
            Text(name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
        }
    }

    /// Accepts dragged sessions; `isTargeted` drives the drop highlight.
    func sessionDropTarget(
        isTargeted: Binding<Bool>,
        perform: @escaping (_ token: String, _ location: CGPoint) -> Bool
    ) -> some View {
        dropDestination(for: SessionReference.self) { items, location in
            guard let token = items.first?.token else { return false }
            return perform(token, location)
        } isTargeted: { isTargeted.wrappedValue = $0 }
    }

    func dropHighlight(_ active: Bool, cornerRadius: CGFloat = 8) -> some View {
        overlay {
            if active {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(RoundedRectangle(cornerRadius: cornerRadius).fill(Theme.accent.opacity(0.08)))
                    .allowsHitTesting(false)
            }
        }
    }
}
