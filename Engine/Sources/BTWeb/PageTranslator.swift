import BTEngine
import Foundation
import Observation
import WebKit

// One web page and its translation: runs the page script, and has the engine translate the paragraphs it lists.
@MainActor
@Observable
public final class PageTranslator {
    public enum State: Sendable {
        case off
        case translating
        case done
    }

    // The page script runs here, apart from the page's own scripts: they cannot call it.
    private static let world = WKContentWorld.world(name: "bt")

    public let page: WebPage
    public private(set) var state = State.off
    // Counts the times translation was turned on or off: an answer for an older number is late and is dropped.
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var order: TranslationOrder?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []

    public init() {
        let configuration = WebPage.Configuration()
        let script = try! String(contentsOf: Bundle.module.url(forResource: "page", withExtension: "js")!, encoding: .utf8)
        configuration.userContentController.addUserScript(
            WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world))
        page = WebPage(configuration: configuration)
        Task { [weak self, page] in
            while true {
                do {
                    // Another document: translation ended with the old one.
                    for try await event in page.navigations where event == .committed { self?.reset() }
                    return
                } catch WebPage.NavigationError.pageClosed {
                    return
                } catch WebPage.NavigationError.webContentProcessTerminated {
                    self?.reset()
                } catch {
                    // A load that failed, before or after its commit: the document stays, and so does its translation.
                    // The sequence ended with the error, so it is asked for again.
                }
            }
        }
    }

    public func turnOn(with engine: any TranslationEngine) {
        reset()
        state = .translating
        tasks.append(Task { [run] in
            let list = try? await page.callJavaScript(
                "return await btPage.start(run)", arguments: ["run": run], contentWorld: Self.world) as? String
            guard run == self.run else { return }
            guard let list, let paragraphs = try? JSONDecoder().decode(TranslationOrder.Page.self, from: Data(list.utf8))
            else { return reset() }
            order = TranslationOrder(paragraphs)
            startNext(engine)
        })
    }

    // Puts the original page back.
    public func turnOff() {
        let ended = run
        reset()
        Task { _ = try? await page.callJavaScript("btPage.stop(run)", arguments: ["run": ended], contentWorld: Self.world) }
    }

    // Stops generating.
    private func reset() {
        run += 1
        order?.cancel()
        for task in tasks { task.cancel() }
        tasks = []
        state = .off
    }

    private func startNext(_ engine: any TranslationEngine) {
        for paragraph in order?.next() ?? [] {
            tasks.append(Task { [run] in
                // A paragraph that fails stays in its original text.
                let translation = try? await engine.translate(paragraph.nodes, context: paragraph.context)
                guard run == self.run else { return }
                if let translation, let nodes = try? JSONEncoder().encode(translation.nodes) {
                    _ = try? await page.callJavaScript(
                        "btPage.apply(run, id, nodes)",
                        arguments: ["run": run, "id": paragraph.id, "nodes": String(decoding: nodes, as: UTF8.self)],
                        contentWorld: Self.world)
                    guard run == self.run else { return }
                }
                order?.finish(paragraph.id)
                startNext(engine)
            })
        }
        if order?.isDone == true { state = .done }
    }
}
