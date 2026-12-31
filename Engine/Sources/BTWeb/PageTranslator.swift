import BTEngine
import Foundation
import Observation
import WebKit

// One web page and its translation: runs the page script, and has the engine translate the paragraphs it reports.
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
    // Which paragraphs may be translated now. With .nothing, those being translated are stopped, and start again later.
    @ObservationIgnored public var policy = TranslationPolicy.wholePage {
        didSet {
            order?.policy = policy
            if policy == .nothing { stopRunning() }
            startNext()
        }
    }
    // Counts the times translation was turned on or off: an answer for an older number is late and is dropped.
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var order: TranslationOrder?
    @ObservationIgnored private var engine: EngineOwner?
    // The paragraphs the engine is translating, by id. One whose translation has come is not here any more: it only waits
    // for the page to show it, and nothing stops that.
    @ObservationIgnored private var tasks: [Int: Task<Void, Never>] = [:]

    public init() {
        let configuration = WebPage.Configuration()
        let script = try! String(contentsOf: Bundle.module.url(forResource: "page", withExtension: "js")!, encoding: .utf8)
        configuration.userContentController.addUserScript(
            WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world))
        let receiver = ReportReceiver()
        configuration.userContentController.add(receiver, contentWorld: Self.world, name: "bt")
        page = WebPage(configuration: configuration)
        receiver.translator = self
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

    public func turnOn(with engine: EngineOwner) {
        reset()
        state = .translating
        self.engine = engine
        Task { [run] in
            do {
                try await page.callJavaScript("await btPage.start(run)", arguments: ["run": run], contentWorld: Self.world)
            } catch {
                if run == self.run { reset() }
            }
        }
    }

    // The page script reports the page when translation starts and whenever the page changes or scrolls.
    fileprivate func receive(_ message: Any) {
        guard let message = message as? [String: Any], message["run"] as? Int == run else { return }
        guard let json = message["page"] as? String,
            let page = try? JSONDecoder().decode(TranslationOrder.Page.self, from: Data(json.utf8))
        else { return turnOff() }
        for id in order?.update(page) ?? [] { tasks.removeValue(forKey: id)?.cancel() }
        order = order ?? TranslationOrder(page, policy: policy)
        startNext()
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
        order = nil
        for task in tasks.values { task.cancel() }
        tasks = [:]
        state = .off
    }

    private func stopRunning() {
        for (id, task) in tasks {
            task.cancel()
            order?.putBack(id)
            Task { [run] in
                _ = try? await page.callJavaScript(
                    "btPage.pause(run, id)", arguments: ["run": run, "id": id], contentWorld: Self.world)
            }
        }
        tasks = [:]
    }

    private func startNext() {
        guard let engine, order != nil else { return }
        for paragraph in order?.next() ?? [] {
            tasks[paragraph.id] = Task { [run] in
                // Only the newest text waits for its turn: the page gets one every 0.15 seconds at most.
                let (texts, newest) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
                let showing = Task {
                    for await text in texts where !text.isEmpty && !Task.isCancelled {
                        _ = try? await page.callJavaScript(
                            "btPage.preview(run, id, text)", arguments: ["run": run, "id": paragraph.id, "text": text],
                            contentWorld: Self.world)
                        try? await Task.sleep(for: .milliseconds(150))
                    }
                }
                let translation = await withTaskCancellationHandler {
                    try? await engine.translate(paragraph.nodes, context: paragraph.context, preview: { newest.yield($0) })
                } onCancel: {
                    // At once: a preview after btPage.pause would stay.
                    showing.cancel()
                }
                showing.cancel()
                // Cancelled: tasks may hold a newer one for the same paragraph.
                guard run == self.run, !Task.isCancelled else { return }
                tasks[paragraph.id] = nil
                if let translation, let nodes = try? JSONEncoder().encode(translation.nodes) {
                    _ = try? await page.callJavaScript(
                        "btPage.apply(run, id, nodes)",
                        arguments: ["run": run, "id": paragraph.id, "nodes": String(decoding: nodes, as: UTF8.self)],
                        contentWorld: Self.world)
                } else {
                    // A paragraph that fails stays in its original text, with a mark.
                    _ = try? await page.callJavaScript(
                        "btPage.fail(run, id)", arguments: ["run": run, "id": paragraph.id], contentWorld: Self.world)
                }
                guard run == self.run else { return }
                order?.finish(paragraph.id)
                startNext()
            }
        }
        state = order?.isDone == true ? .done : .translating
    }
}

// The web view's configuration keeps its message handlers alive, so this one holds the translator weakly.
private final class ReportReceiver: NSObject, WKScriptMessageHandler {
    weak var translator: PageTranslator?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        translator?.receive(message.body)
    }
}
