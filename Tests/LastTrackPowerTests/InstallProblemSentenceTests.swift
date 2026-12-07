import LastTrackCore
import LastTrackPower
import Foundation
import Testing

/// The sentences of a refused install must say what `SudoersRule` and `BootResetDaemon` really
/// check, so that a person knows what to change.
@Suite struct InstallProblemSentenceTests {
    private func sentence(_ language: Language, _ problem: PrivilegeInstallProblem) -> String {
        Language.withLanguage(language) { problem.line }
    }

    /// A quoted symbol as the language writes it.
    private func quoted(_ symbol: String, _ language: Language) -> String {
        language == .french ? "«\u{00A0}\(symbol)\u{00A0}»" : "“\(symbol)”"
    }

    @Test(arguments: Language.allCases)
    func theUserNameSentenceNamesTheRulesThatRefuseNames(_ language: Language) {
        let line = sentence(language, .invalidUserName("ADMIN"))
        #expect(line.contains("ADMIN"))
        // The limit, the characters it takes and the two kinds of names it refuses.
        #expect(line.contains("\(SudoersRule.maxUserNameLength)"))
        for needle in ["a–z", "A–Z", "Defaults", quoted("_", language), quoted("-", language), quoted(".", language)] {
            #expect(line.contains(needle), "\(needle) in \(line)")
        }
        // What it says is refused is refused, and what it says is taken is taken.
        for refused in ["ADMIN", "X", "A_1", "Defaults", "é", "1abc"] { #expect(!SudoersRule.isValidUserName(refused)) }
        for taken in ["Alice", "john.smith", "_ADMIN", "a-b_c9"] { #expect(SudoersRule.isValidUserName(taken)) }
        // The old wording said "all capitals", which is wrong: "Alice" and "_ADMIN" are taken.
        #expect(!line.lowercased().contains("all capitals") && !line.lowercased().contains("tout en majuscules"))
    }

    @Test(arguments: Language.allCases)
    func theHomeFolderSentenceNamesEveryPartOfTheCheck(_ language: Language) {
        let line = sentence(language, .invalidHomeFolder)
        for needle in [quoted("/", language), quoted("..", language), quoted("//", language)] {
            #expect(line.contains(needle), "\(needle) in \(line)")
        }
        #expect(line.lowercased().contains(language == .french ? "apostrophe droite" : "apostrophe"))
        #expect(line.lowercased().contains(language == .french ? "contrôle" : "control"))
        // Each part is refused by the check.
        for home in ["Users/me", "/Users/o'brien", "/Users/a\u{7}b", "/Users/../me", "/Users//me", "/Users/./me"] {
            #expect(!BootResetDaemon.isValidHomeFolder(home), "\(home)")
        }
    }
}
