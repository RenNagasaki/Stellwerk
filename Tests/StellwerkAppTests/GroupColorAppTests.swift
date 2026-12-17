import AppKit
@testable import Stellwerk
import StellwerkCore
import Testing

@Suite("Group colours in the app")
@MainActor
struct GroupColorAppTests {
    private func saveTint(_ strength: Double, in model: AppModel) {
        var draft = model.workspace.state.settings
        draft.terminalTint = strength
        model.saveSettings(draft)
    }

    // MARK: Terminal background

    @Test("a session in a blue group gets the blue tint at the default strength")
    func blueGroupTint() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let token = try await h.newSession("api")
            h.model.moveSession(token, to: .group(shop))
            #expect(h.model.workspace.state.group(shop)?.color == .palette(.blue))
            #expect(h.model.terminalBackground(for: token) == 0x161B23)
        }
    }

    @Test("Ungrouped and Independent keep the plain background; an independent session in a group is tinted")
    func untintedBuckets() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let project = try await h.newSession("api")
            let solo = try await h.newIndependent("Solo")
            #expect(h.model.bucket(of: project) == .ungrouped)
            #expect(h.model.terminalBackground(for: project) == 0x0F1115)
            #expect(h.model.bucket(of: solo) == .independent)
            #expect(h.model.terminalBackground(for: solo) == 0x0F1115)

            h.model.moveSession(solo, to: .group(shop))
            #expect(h.model.terminalBackground(for: solo) == 0x161B23)
        }
    }

    @Test("strength 0 turns the tint off")
    func zeroStrength() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let token = try await h.newSession("api")
            h.model.moveSession(token, to: .group(shop))
            saveTint(0, in: h.model)
            #expect(h.model.terminalBackground(for: token) == 0x0F1115)
        }
    }

    @Test("the background follows the group colour, the membership and the saved strength")
    func backgroundFollowsChanges() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let tools = try h.addGroup("Tools")
            let token = try await h.newSession("api")
            h.model.moveSession(token, to: .group(shop))

            h.model.setColor(.custom(rgb: 0xFF0000), of: shop)
            #expect(h.model.terminalBackground(for: token) == 0x1D1014)

            #expect(h.model.workspace.state.group(tools)?.color == .palette(.amber))
            h.model.moveSession(token, to: .group(tools))
            #expect(h.model.terminalBackground(for: token) == 0x1D1A16)

            h.model.setColor(.palette(.blue), of: tools)
            saveTint(0.03, in: h.model)
            #expect(h.model.terminalBackground(for: token) == 0x12161C)
        }
    }

    @Test("applyBackground stores the value and sets SwiftTerm's background in sRGB")
    func applyBackground() async throws {
        try await withHarness { h in
            let token = try await h.newSession("api")
            let session = try #require(h.model.session(token))
            let view = SessionTerminalView(processDelegate: session) {}
            #expect(view.appliedBackground == Theme.Hex.background)

            view.applyBackground(0x161B23)
            #expect(view.appliedBackground == 0x161B23)
            let color = try #require(view.nativeBackgroundColor.usingColorSpace(.sRGB))
            let expected: [CGFloat] = [0x16, 0x1B, 0x23].map { CGFloat($0) / 255 }
            let actual = [color.redComponent, color.greenComponent, color.blueComponent]
            for (a, e) in zip(actual, expected) {
                #expect(abs(a - e) <= 0.5 / 255)
            }
        }
    }

    // MARK: Group menu

    @Test("the group menu offers Custom Colour and keeps a custom colour as the picker's selected row")
    func customColourMenu() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            h.model.setColor(.custom(rgb: 0x123456), of: shop)
            let items = ContextMenuItem.group(try #require(h.model.workspace.state.group(shop)), in: h.model)
            #expect(Array(items.prefix(3)) == [.rename, .colour(current: .custom(rgb: 0x123456)), .customColour])
            let palette = PaletteColor.allCases.map(GroupColor.palette)
            #expect(GroupContextMenu.colourChoices(current: .custom(rgb: 0x123456)) == palette + [.custom(rgb: 0x123456)])
            #expect(GroupColor.custom(rgb: 0x123456).name == "colour.custom")
            #expect(GroupColor.palette(.green).name == "colour.green")
        }
    }

    @Test("a palette colour gives exactly the six palette rows")
    func paletteChoices() {
        #expect(GroupContextMenu.colourChoices(current: .palette(.violet)) == [
            .palette(.blue), .palette(.amber), .palette(.green), .palette(.red), .palette(.violet), .palette(.grey),
        ])
    }

    // MARK: Colour panel

    @Test("a panel change stores the sRGB colour; a palette value is stored as its palette entry")
    func panelStoresColour() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let panel = h.model.colorPanel!
            panel.bind(to: shop)

            panel.colorChanged(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            panel.flush()
            #expect(h.model.workspace.state.group(shop)?.color == .custom(rgb: 0xFF0000))

            panel.colorChanged(NSColor(hex: 0x7DB3FF))
            panel.flush()
            #expect(h.model.workspace.state.group(shop)?.color == .palette(.blue))
        }
    }

    @Test("rebinding sends to the new group only")
    func panelRebinds() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let tools = try h.addGroup("Tools")
            let panel = h.model.colorPanel!
            panel.bind(to: shop)
            panel.colorChanged(NSColor(hex: 0x112233))
            panel.bind(to: tools)
            panel.flush()
            #expect(h.model.workspace.state.group(shop)?.color == .palette(.blue))
            #expect(h.model.workspace.state.group(tools)?.color == .palette(.amber))

            panel.colorChanged(NSColor(hex: 0x112233))
            panel.flush()
            #expect(h.model.workspace.state.group(shop)?.color == .palette(.blue))
            #expect(h.model.workspace.state.group(tools)?.color == .custom(rgb: 0x112233))
        }
    }

    @Test("a click in another Stellwerk window applies the pending colour and closes the panel; a click in the panel does not")
    func panelClosesOnClickElsewhere() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let panel = h.model.colorPanel!
            let panelWindow = NSWindow()
            let mainWindow = NSWindow()
            panel.bind(to: shop)

            panel.colorChanged(NSColor(hex: 0x112233))
            panel.noteMouseDown(in: panelWindow, panel: panelWindow)
            #expect(panel.boundGroup == shop)

            panel.colorChanged(NSColor(hex: 0x445566))
            panel.noteMouseDown(in: mainWindow, panel: panelWindow)
            #expect(panel.boundGroup == nil)
            #expect(h.model.workspace.state.group(shop)?.color == .custom(rgb: 0x445566))

            panel.colorChanged(NSColor(hex: 0x778899))
            panel.flush()
            #expect(h.model.workspace.state.group(shop)?.color == .custom(rgb: 0x445566))
        }
    }

    @Test("a dissolved group unbinds the panel and receives nothing")
    func panelUnbindsWhenGroupIsGone() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let panel = h.model.colorPanel!
            panel.bind(to: shop)
            h.model.dissolveGroup(shop)
            panel.colorChanged(NSColor(hex: 0x112233))
            panel.flush()
            #expect(panel.boundGroup == nil)
            #expect(h.model.workspace.state.groups.isEmpty)
        }
    }

    @Test("many changes in one run loop turn are applied once with the latest colour")
    func panelCoalescesChanges() {
        let id = GroupID()
        var applied: [GroupColor] = []
        let panel = GroupColorPanel(colorOf: { _ in .palette(.blue) }, apply: { color, _ in applied.append(color) })
        panel.colorChanged(NSColor(hex: 0x112233))
        #expect(applied == [])
        panel.bind(to: id)
        panel.colorChanged(NSColor(hex: 0x112233))
        panel.colorChanged(NSColor(hex: 0x445566))
        panel.colorChanged(NSColor(hex: 0x778899))
        panel.flush()
        panel.flush()
        #expect(applied == [.custom(rgb: 0x778899)])
    }

    @Test("a colour without an sRGB form is ignored; components outside 0...1 are clamped")
    func panelConversion() throws {
        let image = NSImage(size: NSSize(width: 1, height: 1))
        #expect(GroupColorPanel.rgb(of: NSColor(patternImage: image)) == nil)
        let extended = try #require(NSColor(colorSpace: .extendedSRGB, components: [1.4, -0.2, 0.5, 1], count: 4))
        #expect(GroupColorPanel.rgb(of: extended) == 0xFF0080)
    }

    // MARK: Settings

    @Test("the tint value text follows the locale")
    func tintText() {
        #expect(SettingsSheet.tintText(0.06, locale: Locale(identifier: "en_US")) == "6%")
        #expect(SettingsSheet.tintText(0.06, locale: Locale(identifier: "de_DE")) == "6\u{00A0}%")
        #expect(SettingsSheet.tintText(TerminalTint.safeStrength, locale: Locale(identifier: "en_US")) == "11%")
    }
}
