import Foundation
import Testing
@testable import NoxxieKit

@Suite struct TermsTests {
    @Test func legalPagesFollowTheLanguage() {
        #expect(LegalPages.terms(Locale(identifier: "pt-BR")).absoluteString == "https://noxxie.io/pt-BR/terms")
        #expect(LegalPages.privacy(Locale(identifier: "es")).absoluteString == "https://noxxie.io/es/privacy")
        #expect(LegalPages.privacy(Locale(identifier: "en")).absoluteString == "https://noxxie.io/en/privacy")
    }

    @Test func theAccountSaysIfTheTermsArePending() throws {
        let decoder = NoxxieJSON.decoder()
        let pending = try decoder.decode(User.self, from: Data(#"{"id":"1","name":"Ana","termsPending":true,"termsVersion":"2026-12-22"}"#.utf8))
        #expect(pending.termsPending == true && pending.termsVersion == "2026-12-22")
        // Servidor antigo: nada a aceitar.
        let old = try decoder.decode(User.self, from: Data(#"{"id":"1","name":"Ana"}"#.utf8))
        #expect(old.termsPending == nil)
    }
}
