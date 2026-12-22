import Foundation
import Testing
@testable import NoxxieKit

@Suite struct AppleLoginTests {
    @Test func sendsTheNameOnlyWhenAppleTellsIt() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var name = PersonNameComponents()
        name.givenName = "Ana"
        name.familyName = "Lima"
        let first = try #require(AppleLogin(identityToken: Data("t.o.k".utf8), authorizationCode: Data("c0d".utf8), nonce: "n", name: name))
        #expect(String(decoding: try encoder.encode(first), as: UTF8.self) == #"{"authorizationCode":"c0d","identityToken":"t.o.k","name":"Ana Lima","nonce":"n"}"#)
        // Nos logins seguintes os componentes vêm vazios.
        let again = try #require(AppleLogin(identityToken: Data("t".utf8), authorizationCode: Data("c".utf8), nonce: "n", name: PersonNameComponents()))
        #expect(again.name == nil)
        #expect(AppleLogin(identityToken: nil, authorizationCode: Data("c".utf8), nonce: "n", name: nil) == nil)
    }

    @Test func hashesTheNonceInHex() {
        #expect(AppleLogin.hashed("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
