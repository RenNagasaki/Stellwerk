import Foundation
import StellwerkCore
import Testing

@Suite struct DesignSettingsTests {
    @Test func defaultIsWindow() {
        #expect(AppSettings().designOpening == .window)
    }

    @Test func missingKeyDecodesToWindow() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"showCost":true}"#.utf8))

        #expect(settings.designOpening == .window)
        #expect(settings.showCost)
    }

    @Test(arguments: [#""tabs""#, #""Tab""#, "1", "null", #"{"kind":"tab"}"#])
    func unknownValueDecodesToWindow(json: String) throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"designOpening":\#(json)}"#.utf8))

        #expect(settings.designOpening == .window)
    }

    @Test func tabRoundTrips() throws {
        let settings = AppSettings(mainFolder: "/work", designOpening: .tab)

        let data = try JSONEncoder().encode(settings)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(object["designOpening"] as? String == "tab")
        #expect(try JSONDecoder().decode(AppSettings.self, from: data) == settings)
    }

    @Test func windowIsWrittenAndRoundTrips() throws {
        let data = try JSONEncoder().encode(AppSettings(designOpening: .window))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(object["designOpening"] as? String == "window")
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).designOpening == .window)
    }
}
