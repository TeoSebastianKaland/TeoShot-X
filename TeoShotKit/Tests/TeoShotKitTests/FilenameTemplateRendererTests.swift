import Foundation
import Testing
@testable import TeoShotKit

struct FilenameTemplateRendererTests {
    /// Fixed calendar + date so rendering is deterministic: 2026-07-03 09:05:07 GMT.
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "GMT")!
        return c
    }()
    private var date: Date {
        calendar.date(from: DateComponents(
            year: 2026, month: 7, day: 3, hour: 9, minute: 5, second: 7
        ))!
    }

    private func render(_ template: String) -> String {
        FilenameTemplateRenderer.render(template, date: date, calendar: calendar)
    }

    @Test func defaultTemplateRendersWithFourDigitYear() {
        let name = render(SettingsStore.defaultFileNamingTemplate)
        #expect(name == "TeoShot 2026-07-03 at 09.05.07")
    }

    @Test func allTokensRender() {
        #expect(render("%Y|%y|%m|%d|%H|%M|%S") == "2026|26|07|03|09|05|07")
    }

    @Test func singleDigitComponentsAreZeroPadded() {
        #expect(render("%m%d%H%M%S") == "0703090507")
    }

    @Test func escapedPercentRendersLiterally() {
        #expect(render("100%% %Y") == "100% 2026")
    }

    @Test func unknownTokensPassThroughUntouched() {
        #expect(render("%q%Z") == "%q%Z")
    }

    @Test func trailingPercentIsLiteral() {
        #expect(render("shot %") == "shot %")
    }

    @Test func plainTextRendersUnchanged() {
        #expect(render("My Capture") == "My Capture")
    }

    @Test func pathSeparatorsAreSanitized() {
        #expect(render("a/b%Y/c") == "a-b2026-c")
        #expect(!render("../../escape").contains("/"))
    }
}
