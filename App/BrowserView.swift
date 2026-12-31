import BTEngine
import BTWeb
import SwiftUI
import WebKit

struct BrowserView: View {
    @State private var translator = PageTranslator()
    @State private var address = ""
    @State private var addressSelection: TextSelection?
    @FocusState private var editingAddress: Bool

    var body: some View {
        VStack(spacing: 0) {
            WebView(translator.page)
            HStack(spacing: 12) {
                TextField("URL を入力", text: $address, selection: $addressSelection)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($editingAddress)
                    .onSubmit { if let url = pageURL(address) { translator.page.load(url) } }
                    .accessibilityLabel("アドレス")
                TranslateButton(state: appEngine == nil ? nil : translator.state) {
                    if translator.state == .off, let appEngine { translator.turnOn(with: appEngine) } else { translator.turnOff() }
                }
                .disabled(appEngine == nil || translator.page.url == nil)
            }
            .padding(12)
            .background(.bar)
        }
        .onChange(of: translator.page.url) { if !editingAddress { showAddress() } }
        .onChange(of: editingAddress) {
            if editingAddress {
                addressSelection = TextSelection(range: address.startIndex..<address.endIndex)
            } else {
                showAddress()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            Task { await appEngine?.release() }
        }
        #if DEBUG
        .task {
            if let article = DebugLaunch.article { translator.page.load(html: article.html, baseURL: article.url) }
        }
        #endif
    }

    private func showAddress() { address = translator.page.url?.absoluteString ?? "" }
}

// The address field's text as a page: an http(s) URL as it is, a host name over https, nil for anything else.
private func pageURL(_ text: String) -> URL? {
    let text = text.trimmingCharacters(in: .whitespaces)
    if let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil { return url }
    guard !text.contains(" "), text.contains("."), let url = URL(string: "https://\(text)"), url.host() != nil else { return nil }
    return url
}

private struct TranslateButton: View {
    // nil: there is no model.
    let state: PageTranslator.State?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            switch state {
            case nil: Image(systemName: "externaldrive.badge.xmark")
            case .off: Image(systemName: "translate")
            case .translating: ProgressView()
            case .done: Image(systemName: "checkmark.circle.fill")
            }
        }
        .frame(width: 44, height: 44)
        .accessibilityLabel("翻訳")
        .accessibilityValue(value)
    }

    private var value: String {
        switch state {
        case nil: "モデルなし"
        case .off: "オフ"
        case .translating: "翻訳中"
        case .done: "完了"
        }
    }
}
