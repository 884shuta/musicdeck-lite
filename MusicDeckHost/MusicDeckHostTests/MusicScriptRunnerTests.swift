import Foundation
import Testing
@testable import MusicDeckHost

struct MusicScriptRunnerTests {
    @Test func playerPayloadIsReturnedAsPlainTextWithoutShellExpansion() {
        let result = MusicScriptRunner.run(#"return \"title=A $HOME `text`\" & linefeed & \"position=42\""#.replacingOccurrences(of: "\\\"", with: "\""))
        #expect(result.output == "title=A $HOME `text`\nposition=42")
        #expect(result.error == nil)
    }

    @Test func stalledScriptHasABoundedLifetime() {
        let start = Date()
        let result = MusicScriptRunner.run("delay 5\nreturn \"late\"", timeout: 0.2)
        #expect(result.output == nil)
        #expect(Date().timeIntervalSince(start) < 3)
    }

    @Test func scriptFailureIsReportedWithoutSuccessfulOutput() {
        let result = MusicScriptRunner.run("error \"Denied\" number -1743")
        #expect(result.output == nil)
        #expect(result.error?.contains("(-1743)") == true)
    }
}
