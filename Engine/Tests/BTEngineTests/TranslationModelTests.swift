import Foundation
import Testing

@testable import BTEngine

struct TranslationModelTests {
    // The SHA-256 of "abc" is from FIPS 180-2, that of a million "a" too.
    private static let abc = model(size: 3, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    private static let million = model(size: 1_000_000, "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")

    @Test func fileOfTheModelMatches() throws {
        #expect(try matches(Self.abc, Data("abc".utf8)))
        #expect(try matches(Self.million, Data(repeating: UInt8(ascii: "a"), count: 1_000_000)))
    }

    @Test func fileOfAnotherSizeDoesNotMatch() throws {
        #expect(try !matches(Self.abc, Data("ab".utf8)))
        #expect(try !matches(Self.model(size: 4, Self.abc.sha256), Data("abc".utf8)))
    }

    @Test func fileWithOtherContentsDoesNotMatch() throws {
        #expect(try !matches(Self.abc, Data("abd".utf8)))
    }

    @Test func fileThatCannotBeReadDoesNotMatch() {
        #expect(!Self.abc.matches(URL.temporaryDirectory.appending(path: UUID().uuidString)))
    }

    private func matches(_ model: TranslationModel, _ contents: Data) throws -> Bool {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try contents.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return model.matches(file)
    }

    private static func model(size: Int64, _ sha256: String) -> TranslationModel {
        TranslationModel(name: "test", url: URL(string: "https://example.com/test.gguf")!, size: size, sha256: sha256)
    }
}
