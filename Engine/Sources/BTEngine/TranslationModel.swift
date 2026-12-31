import CryptoKit
import Foundation

// A model the app can download: a file of a fixed revision on Hugging Face.
public struct TranslationModel: Sendable, Equatable {
    public let name: String
    public let url: URL
    // In bytes.
    public let size: Int64
    public let sha256: String

    public static let small = TranslationModel(
        name: "0.8B",
        url: URL(string: "https://huggingface.co/pfnet/plamo-3-translate-0.8b-GGUF/resolve/437115d67f543bcf630eac1cdc0735f8cdee4b2e/plamo-3-translate-0.8b-Q4_K_M.gguf")!,
        size: 573_126_848,
        sha256: "70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6")
    public static let large = TranslationModel(
        name: "2B",
        url: URL(string: "https://huggingface.co/pfnet/plamo-3-translate-2b-GGUF/resolve/784723518cc5a92bdca184a79b4b9934c9543b2d/plamo-3-translate-2b-Q4_K_M.gguf")!,
        size: 1_807_203_040,
        sha256: "1ffd9073afcc70e35ccc942428aa2b73d7aa2b9ea779bf504b775369e0276c13")

    // Whether the file is this model's. One that cannot be read is not. Takes seconds: it reads the whole file, in parts.
    func matches(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file), (try? handle.seekToEnd()) == UInt64(size),
            (try? handle.seek(toOffset: 0)) != nil
        else { return false }
        var hash = SHA256()
        do {
            while try autoreleasepool(invoking: {
                guard let part = try handle.read(upToCount: 1 << 20), !part.isEmpty else { return false }
                hash.update(data: part)
                return true
            }) {}
        } catch {
            return false
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == sha256
    }
}
