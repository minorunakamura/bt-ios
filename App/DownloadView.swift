import BTEngine
import SwiftUI

// The consent to the model's license and its download. There is no way past it without a model.
struct DownloadView: View {
    @State private var model = TranslationModel.small
    // What kept the download from starting. It stays while the alert goes away.
    @State private var obstacle: ModelDownload.Obstacle?
    @State private var isBlocked = false

    private var download: ModelDownload? { AppEngine.shared.download }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("翻訳モデルの取得")
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                if !AppEngine.shared.hasLookedForDownload {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let download, download.state != .notDownloaded {
                    DownloadProgress(download: download, go: go)
                } else {
                    choice
                }
            }
            .padding(24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: download?.state, initial: true) { if $1 == .downloaded { AppEngine.shared.modelDownloaded() } }
        // So that it is known by the time a download starts.
        .task { _ = currentIsExpensive() }
        .alert(
            obstacle == .notEnoughSpace ? "空き容量が足りません" : "通信量のかかる接続です",
            isPresented: $isBlocked, presenting: obstacle
        ) { obstacle in
            switch obstacle {
            case .notEnoughSpace: Button("OK") {}
            case .expensiveConnection:
                Button("キャンセル", role: .cancel) {}
                Button("取得する") {
                    download?.allowExpensiveConnection()
                    go()
                }
            }
        } message: { obstacle in
            if let download {
                let size = gigabytes(download.remaining)
                switch obstacle {
                case .notEnoughSpace: Text("\(download.model.name) の取得には \(size) の空きが必要です。")
                case .expensiveConnection: Text("モバイル通信などで \(size) を取得します。よろしいですか？")
                }
            }
        }
    }

    // Starts the download, or goes on with it, unless something has to be told or asked first.
    private func go() {
        guard let download else { return }
        obstacle = download.state == .notDownloaded ? download.start() : download.resume()
        isBlocked = obstacle != nil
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
            AppEngine.shared.download = modelDownload(model)
            go()
        } label: {
            Text("ライセンスに同意して取得").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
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
                        Text(gigabytes(option.size))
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

private func gigabytes(_ bytes: Int64) -> String {
    "\((Double(bytes) / 1e9).formatted(.number.precision(.significantDigits(2))))GB"
}

// A download that was started: how much has come, and what can be done with it.
private struct DownloadProgress: View {
    let download: ModelDownload
    let go: () -> Void

    var body: some View {
        switch download.state {
        case .notDownloaded: EmptyView()
        case .downloading(let received):
            Text("\(download.model.name) を取得しています。")
            amount(received)
            if download.isWaitingForWiFi { Text("Wi-Fi につながるのを待っています。").bold() }
            Text("アプリを離れても取得は続きます。")
            Button("中止", action: download.stop)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
        case .paused(let received):
            Text("\(download.model.name) の取得は止まっています。")
            amount(received)
            goOnOrDiscard("再開")
        case .failed(let failure, let received):
            Text("\(download.model.name) を取得できませんでした。").bold()
            Text(reason(failure))
            amount(received)
            goOnOrDiscard("再試行")
        case .checking:
            Text("取得したファイルを確認しています。")
            amount(download.model.size)
        case .downloaded: amount(download.model.size)
        }
    }

    private func goOnOrDiscard(_ label: String) -> some View {
        VStack(spacing: 12) {
            Button(action: go) { Text(label).frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
            Button("取得をやめてモデルを選び直す", action: download.discard)
        }
        .controlSize(.large)
    }

    private func reason(_ failure: DownloadFailure) -> String {
        switch failure {
        case .connection: "通信が切れました。"
        case .server: "配信元（Hugging Face）がエラーを返しました。時間をおいて試してください。"
        case .storage: "空き容量が足りなくなりました。空きを増やしてから試してください。"
        case .corruptFile: "取得したファイルが壊れていました。再試行すると最初から取り直します。"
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
