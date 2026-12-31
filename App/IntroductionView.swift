import SwiftUI

// What the app does, in three pages, before the first download.
struct IntroductionView: View {
    let onEnd: () -> Void
    @State private var index = 0

    private let pages = [
        (symbol: "translate", title: "英語のページを、日本語で読む",
         text: "ページを開いて翻訳ボタンを押すと、ページ全体を日本語に置き換えます。見えている所から先に訳します。"),
        (symbol: "lock.iphone", title: "翻訳は端末の中で",
         text: "ページの内容は外に送りません。そのために、翻訳モデルを端末に取得します。"),
        (symbol: "arrow.left.arrow.right", title: "原文も確かめられる",
         text: "翻訳ボタンをもう一度押すと、ページが原文に戻ります。"),
    ]

    var body: some View {
        // Scrolls when large text does not fit.
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: pages[index].symbol)
                    .font(.system(size: 48))
                    .foregroundStyle(.tint)
                    .frame(width: 96, height: 96)
                    .background(.tint.opacity(0.12), in: .rect(cornerRadius: 24))
                    .padding(.top, 80)
                    .accessibilityHidden(true)
                Text(pages[index].title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(pages[index].text)
                HStack(spacing: 8) {
                    ForEach(pages.indices, id: \.self) { Circle().fill($0 == index ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)) }
                        .frame(width: 8, height: 8)
                }
                .accessibilityHidden(true)
                VStack(spacing: 12) {
                    Button(action: next) { Text("次へ").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                    Button("スキップ", action: onEnd)
                }
                .controlSize(.large)
            }
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        // Each page starts at its top.
        .id(index)
    }

    private func next() {
        if index + 1 == pages.count { return onEnd() }
        index += 1
        // VoiceOver would stay on the button and not tell that the page changed.
        AccessibilityNotification.ScreenChanged().post()
    }
}
