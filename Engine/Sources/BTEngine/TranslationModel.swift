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
}
