import Foundation
import Testing

@testable import BTEngine

private func el(_ id: Int, _ kind: String, _ children: InlineNode...) -> InlineNode {
    .element(InlineElement(id: id, kind: kind, children: children))
}

@Test func taggedNumbersOnlyRepeatedNames() {
    let tagged = toTagged([.text("a < b &  "), el(5, "code", .text("x")), .text("\n and "), el(6, "a", el(8, "code", .text("y")))])
    #expect(tagged.text == #"a &lt; b &amp; <code id="1">x</code> and <a><code id="3">y</code></a>"#)
    #expect(tagged.tags["<a>"]?.id == 6)
    #expect(tagged.tags[#"<code id="3">"#]?.id == 8)
}

@Test func restoreKeepsCodeAndUnescapes() throws {
    let nodes: [InlineNode] = [.text("Use "), el(1, "code", .text("a<b")), .text(" in "), el(2, "a", .text("docs"))]
    let tagged = toTagged(nodes)
    let restored = try restoreTags("<a>文書 &amp; 資料</a>で<code>書き換え</code>を使う", tagged.tags).get()
    #expect(restored == [
        .element(id: 2, children: [.text("文書 & 資料")]), .text("で"),
        .element(id: 1, children: [.text("a<b")]), .text("を使う"),
    ])
}

@Test func restoreReportsMismatches() {
    let tags = toTagged([el(1, "a", .text("x")), el(2, "em", .text("y"))]).tags
    #expect(restoreTags("<a>x</a>", tags) == .failure(TagMismatch(problems: ["missing <em>"])))
    #expect(restoreTags("<a>x</a><em>y</em><b>z</b>", tags) == .failure(TagMismatch(problems: ["unknown <b>"])))
    #expect(restoreTags("<a>x</a><a>x</a><em>y</em>", tags) == .failure(TagMismatch(problems: ["duplicated <a>"])))
    #expect(restoreTags("<a>x<em>y</a></em>", tags) == .failure(TagMismatch(problems: ["unbalanced </a>"])))
    #expect(restoreTags("<a>x</a><em>y", tags) == .failure(TagMismatch(problems: ["unclosed <em>"])))
    #expect(restoreTags("</a><a>x</a><em>y</em>", tags) == .failure(TagMismatch(problems: ["unbalanced </a>"])))
    #expect(restoreTags("x<br>y", [:]) == .failure(TagMismatch(problems: ["unknown <br>"])))
}

@Test func restoreRepairsWrongNameOnNumberedTag() throws {
    let tags = toTagged([el(1, "a", .text("x")), el(2, "sup"), el(3, "a", .text("y")), el(4, "sup")]).tags
    let expected: [RestoredNode] = [
        .element(id: 1, children: [.text("x")]), .element(id: 2, children: []),
        .element(id: 3, children: [.text("y")]), .element(id: 4, children: []),
    ]
    // The opening name alone is wrong (what 2B wrote), or both names are.
    #expect(try restoreTags(#"<a id="1">x</a><a id="2"></sup><a id="3">y</a><sup id="4"></sup>"#, tags).get() == expected)
    #expect(try restoreTags(#"<a id="1">x</a><a id="2"></a><a id="3">y</a><sup id="4"></sup>"#, tags).get() == expected)
    // A number used twice, or one the source does not have, still fails.
    #expect(restoreTags(#"<a id="1">x</a><a id="2"></sup><a id="3">y</a><sup id="2"></sup>"#, tags)
        == .failure(TagMismatch(problems: [#"duplicated <sup id="2">"#, #"missing <sup id="4">"#])))
    #expect(restoreTags(#"<a id="1">x</a><sup id="2"></sup><a id="3">y</a><sup id="9"></sup>"#, tags)
        == .failure(TagMismatch(problems: [#"unknown <sup id="9">"#, #"missing <sup id="4">"#])))
}

@Test func glossaryMatchesWholeWordsIgnoringCase() {
    let glossary = [
        GlossaryEntry(source: "pull request", target: "プルリク"), GlossaryEntry(source: "C++", target: "シープラ"),
        GlossaryEntry(source: "", target: "x"),
    ]
    #expect(matchGlossary("Open a Pull Request now", glossary).map(\.target) == ["プルリク"])
    #expect(matchGlossary("pull requests in C++.", glossary).map(\.target) == ["シープラ"])
    #expect(matchGlossary("xpull request", glossary).isEmpty)
}

// The same string browser-translator's buildPfml3Prompt builds for this input.
@Test func promptMatchesTheReference() {
    let pieces = buildPrompt(
        source: "Hi.", context: PageContext(title: "T", description: "D", previous: "P").text,
        glossary: [GlossaryEntry(source: "Hi", target: "やあ")])
    let expected: String = [
        "<|plamo:tag|>dataset<|plamo:msg|>translation<|plamo:tag|>context<|plamo:msg|>Page: T - D\nPrevious paragraph: P",
        "<|plamo:tag|>glossary<|plamo:index|>Hi<|plamo:item|>やあ",
        "<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>en<|plamo:msg|>Hi.",
        "<|plamo:tag|>output<|plamo:key|>lang<|plamo:val|>ja<|plamo:key|>form<|plamo:val|>polite<|plamo:msg|>",
    ].joined()
    let actual: String = pieces.map(\.text).joined()
    #expect(actual == expected)
    #expect(pieces.filter(\.special).allSatisfy { !$0.text.contains("Hi") && !$0.text.contains("Page") })
}

@Test func nodesDecodeFromThePageScriptJSON() throws {
    let json = #"["Use ",{"id":3,"kind":"a","children":["docs"]}]"#
    let nodes = try JSONDecoder().decode([InlineNode].self, from: Data(json.utf8))
    #expect(nodes == [.text("Use "), el(3, "a", .text("docs"))])
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let out = try encoder.encode([RestoredNode.element(id: 3, children: [.text("文書")]), .text("。")])
    let outText = String(decoding: out, as: UTF8.self)
    #expect(outText == #"[{"children":["文書"],"id":3},"。"]"#)
}

@Test func glossaryTextParses() {
    let entries = parseGlossary("pull request = プルリク\n\n  a=b=c \nno separator\n= x\ny =")
    #expect(entries == [GlossaryEntry(source: "pull request", target: "プルリク"), GlossaryEntry(source: "a", target: "b=c")])
}

@Test func compactSendsFewerTagsAndExpandsBack() throws {
    // Git (<span><span><a>/<span>g</span>t/</a></span></span><sup><a><span>[8]</span></a></sup>) is <a><b>free software</b></a> with <code>-i</code>.
    let nodes: [InlineNode] = [
        .text("Git ("),
        el(1, "span", el(2, "span", el(3, "a", .text("/"), el(4, "span", .text("\u{261}")), .text("t/")))),
        el(5, "sup", el(6, "a", el(7, "span", .text("[8]")))),
        .text(") is "), el(8, "a", el(9, "b", .text("free software"))), .text(" with "), el(10, "code", .text("-i")), .text("."),
    ]
    let plan = compact(nodes)
    let tagged = toTagged(plan.nodes)
    #expect(tagged.text == "Git (<span></span><sup></sup>) is <a><b>free software</b></a> with <code></code>.")
    let restored = try restoreTags("Git（<span></span><sup></sup>）は<code></code>付きの<a><b>フリーソフトウェア</b></a>です。", tagged.tags).get()
    #expect(expand(restored, plan) == [
        .text("Git（"),
        .element(id: 1, children: [.element(id: 2, children: [.element(id: 3, children: [
            .text("/"), .element(id: 4, children: [.text("\u{261}")]), .text("t/"),
        ])])]),
        .element(id: 5, children: [.element(id: 6, children: [.element(id: 7, children: [.text("[8]")])])]),
        .text("）は"), .element(id: 10, children: [.text("-i")]), .text("付きの"),
        .element(id: 8, children: [.element(id: 9, children: [.text("フリーソフトウェア")])]), .text("です。"),
    ])
}
