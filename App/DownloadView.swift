import BTEngine
import SwiftUI

// The consent to the model's license and its download. There is no way past it without a model.
struct DownloadView: View {
    @State private var model = TranslationModel.small
    // nil: none was started.
    @State private var download = pausedDownloads().first

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("翻訳モデルの取得")
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                if let download, download.state != .notDownloaded {
                    DownloadProgress(download: download)
                } else {
                    choice
                }
            }
            .padding(24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: download?.state) { if $1 == .downloaded { AppEngine.shared.modelDownloaded() } }
    }

    @ViewBuilder private var choice: some View {
        Text("ページを日本語に訳すには、翻訳モデル（PLaMo 翻訳）を端末に取得します。翻訳は端末の中で行い、ページの内容は外に送りません。")
        VStack(spacing: 8) {
            row(.small, "ふだん使い向けの小さいモデルです。")
            row(.large, "より大きいモデルです。メモリの使用量と、翻訳にかかる時間が増えます。")
        }
        Text("モデルは、あとから設定で変更・追加できます。気になった段落だけを 2B で訳し直すこともできます。")
            .font(.subheadline)
        Text("PLaMo コミュニティライセンス契約")
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
        LicenseText()
        Link("公式のページで読む", destination: URL(string: "https://plamo.preferredai.jp/info/plamo-community-license-ja")!)
        Button {
            guard let modelTransfer else { return }
            download = ModelDownload(model, to: modelFolder, with: modelTransfer)
            download?.start()
        } label: {
            Text("ライセンスに同意して取得").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(modelTransfer == nil)
    }

    private func row(_ option: TranslationModel, _ description: String) -> some View {
        let isSelected = option == model
        return Button { model = option } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(option.name).font(.headline)
                        Spacer()
                        Text("\((Double(option.size) / 1e9).formatted(.number.precision(.significantDigits(2))))GB")
                            .foregroundStyle(.secondary)
                    }
                    Text(description).font(.subheadline).multilineTextAlignment(.leading)
                }
            }
            .padding(12)
            .contentShape(.rect)
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// A download that was started: how much has come, and what can be done with it.
private struct DownloadProgress: View {
    let download: ModelDownload

    var body: some View {
        switch download.state {
        case .notDownloaded: EmptyView()
        case .downloading(let received):
            Text("\(download.model.name) を取得しています。")
            amount(received)
            Text("アプリを離れても取得は続きます。")
            Button("中止", action: download.stop)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
        case .paused(let received):
            Text("\(download.model.name) の取得は止まっています。")
            amount(received)
            VStack(spacing: 12) {
                Button(action: download.resume) { Text("再開").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                Button("取得をやめてモデルを選び直す", action: download.discard)
            }
            .controlSize(.large)
        case .downloaded: amount(download.model.size)
        }
    }

    @ViewBuilder private func amount(_ received: Int64) -> some View {
        ProgressView(value: Double(received), total: Double(download.model.size))
            .accessibilityLabel("取得の進み具合")
        Text(verbatim: "\(received / 1_000_000)MB / \(download.model.size / 1_000_000)MB")
            .monospacedDigit()
    }
}

// The whole license, in a box that scrolls by itself.
private struct LicenseText: View {
    // A line is a paragraph of the license. One text of its own for each: VoiceOver reads them one by one.
    @State private var lines = try! String(
        contentsOf: Bundle.main.url(forResource: "plamo-community-license-ja", withExtension: "txt")!, encoding: .utf8
    ).split(separator: "\n")

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(lines.indices, id: \.self) { Text(lines[$0]) }
            }
            .font(.footnote)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 200)
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary) }
    }
}
