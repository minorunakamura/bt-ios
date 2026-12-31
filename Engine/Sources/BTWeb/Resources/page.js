// Page script, in the app's own content world and the main frame only: reports the paragraphs as trees of inline nodes,
// where they are and how the page changes them, shows the translation so far, puts translated trees in their place, marks
// those that failed and puts the original back. All text work (tags, prompt, retries) is native.
globalThis.btPage = (() => {
  // A block of a Draft.js editor (a read-only one shows an article, e.g. on X).
  const DRAFT_BLOCK = ".public-DraftStyleDefault-block";
  const PARAGRAPHS = `p, li, h1, h2, h3, h4, h5, h6, td, th, dt, dd, figcaption, ${DRAFT_BLOCK}`;
  // shortcut: a paragraph that contains another block is skipped (its inner blocks are translated); text directly inside such an li stays English. Upgrade if real pages need it.
  const NESTED_IN_DRAFT_BLOCK = `${PARAGRAPHS}, pre, ul, ol, table, blockquote`;
  const NESTED = `${NESTED_IN_DRAFT_BLOCK}, div`;
  // Their text is not the reader's (Wikipedia puts style elements inside its paragraphs).
  const HIDDEN = "style, script";

  // Text of el (without code when outsideCode), whitespace collapsed.
  function textOf(el, outsideCode = false) {
    let text = "";
    for (const child of el.childNodes) {
      if (child.nodeType === Node.TEXT_NODE) text += child.data;
      else if (child instanceof Element && !child.matches(HIDDEN) && !(outsideCode && child.localName === "code"))
        text += textOf(child, outsideCode);
    }
    return text.replace(/\s+/g, " ").trim();
  }

  // English letters, and not one upper-case word (an abbreviation or identifier such as HTTPS or DELETE).
  const hasTextToTranslate = (text) => /[A-Za-z]/.test(text) && !/^[A-Z0-9_-]+$/.test(text);

  // A cell whose only content is one link whose one-word text its href contains (a file or article name).
  function isNamedLinkCell(el) {
    if (!el.matches("td, th, dt, dd, figcaption")) return false;
    const children = [...el.childNodes].filter((c) =>
      c.nodeType === Node.TEXT_NODE ? /\S/.test(c.data) : c instanceof Element,
    );
    const link = children[0];
    if (children.length !== 1 || !(link instanceof HTMLAnchorElement)) return false;
    const name = textOf(link);
    if (name === "" || /\s/.test(name)) return false;
    let href = link.getAttribute("href") ?? "";
    try {
      href = decodeURIComponent(href);
    } catch {
      // not valid percent-encoding: compared as it is
    }
    return href.toLowerCase().includes(name.toLowerCase());
  }

  // A td or th holding a line of code laid out in a table (a gist): all its English text keeps whitespace.
  function isCodeRowCell(el) {
    if (!el.matches("td, th")) return false;
    const parents = [];
    const walk = (node) => {
      for (const child of node.childNodes) {
        if (child.nodeType === Node.TEXT_NODE) {
          if (/[A-Za-z]/.test(child.data)) parents.push(node);
        } else if (child instanceof Element && child.localName !== "code") walk(child);
      }
    };
    walk(el);
    return (
      parents.length > 0 &&
      parents.every((p) => ["preserve", "break-spaces"].includes(getComputedStyle(p).whiteSpaceCollapse))
    );
  }

  function holdsBlock(el) {
    const nested = el.matches(DRAFT_BLOCK) ? NESTED_IN_DRAFT_BLOCK : NESTED;
    return [...el.querySelectorAll(nested)].some((b) => /\S/.test(b.textContent));
  }

  // Worth sending, with no non-empty block inside, outside code and not editable.
  function isParagraph(el) {
    return (
      !el.isContentEditable &&
      !el.parentElement?.closest("pre, code") &&
      !holdsBlock(el) &&
      hasTextToTranslate(textOf(el, true)) &&
      !isNamedLinkCell(el) &&
      !isCodeRowCell(el)
    );
  }

  // Goes to the app without its contents and comes back as it was (img, br, style).
  const isLeaf = (el) => el.matches(HIDDEN) || el.textContent.trim() === "";

  // DOM -> the tree the app works on: text, or {id, kind, children}. byId gets the elements.
  function toInline(parent, byId) {
    const nodes = [];
    for (const child of parent.childNodes) {
      // Half a surrogate pair would make the whole list invalid JSON for the app.
      if (child.nodeType === Node.TEXT_NODE) nodes.push(child.data.toWellFormed());
      else if (child instanceof Element) {
        const id = byId.length;
        byId.push(child);
        nodes.push({ id, kind: child.localName, children: isLeaf(child) ? [] : toInline(child, byId) });
      }
    }
    return nodes;
  }

  // The translated tree -> DOM: each {id, children} is a copy of its source element around the translated children.
  function toDom(nodes, byId) {
    return nodes.map((node) => {
      if (typeof node === "string") return document.createTextNode(node);
      const source = byId[node.id];
      if (isLeaf(source)) return source.cloneNode(true);
      const copy = source.cloneNode(false);
      copy.append(...toDom(node.children, byId));
      return copy;
    });
  }

  // Set while the page is being translated or is translated: the app's number for this time, and element -> paragraph
  // {id, el, source, byId}, plus preview while the translation so far is shown, {original, translated, translatedText,
  // shown, shownAt} once translated, and originalChanged once the page changes its original. nodes goes once it is
  // reported, visible and ahead come from the observers. A paragraph the page changes is a new one, with a new id.
  let run;
  const paragraphs = new Map();

  // A page whose script changes every translation it sees would be translated forever. A change this soon after the
  // translation is a reaction to it, and after this many in a row the paragraph stays as it is until translation is off.
  const REACTION_MS = 1000;
  const MAX_REACTIONS = 3;
  // Element -> its reactions in a row.
  // shortcut: a page that reacts by making the element itself anew is not counted, upgrade if a real page does that.
  let reactions = new WeakMap();
  // Elements whose preview the page changed, or that got no translation after it: no preview until translation is off,
  // or a page that reacts to previews would be translated forever.
  let unpreviewed = new WeakSet();
  // The mark of a paragraph that failed: an attribute and a style, because a node in the paragraph would be a change of
  // it. Not a style element: a page's Content-Security-Policy can forbid those. all: the page may style its own ::after.
  const FAILED = "data-bt-failed";
  const failedStyle = new CSSStyleSheet();
  failedStyle.replaceSync(`[${FAILED}]::after {
    all: initial !important;
    content: "⚠\\FE0E  翻訳できませんでした" !important;
    display: inline-block !important;
    margin-inline-start: 6px !important;
    padding: 0 6px !important;
    border-radius: 4px !important;
    background: #b3261e !important;
    color: #fff !important;
    font: 12px/1.6 system-ui !important;
  }`);
  let lastId = 0;
  let lastReport;

  const observer = (key, options) =>
    new IntersectionObserver((entries) => {
      for (const { target, isIntersecting } of entries) {
        const p = paragraphs.get(target);
        if (p) p[key] = isIntersecting;
      }
      report();
    }, options);
  const viewObservers = [
    observer("visible"),
    // The look-ahead range: 2 screens below what is in view, in the page or in an element that scrolls by itself.
    // Without rootMargin: WebKit applies scrollMargin to the page too, and both together reach much further.
    observer("ahead", { scrollMargin: "0px 0px 200% 0px" }),
  ];

  const CHANGES = { childList: true, characterData: true, subtree: true };
  // What apply and preview write comes here too: check() finds the paragraph as they left it.
  const mutations = new MutationObserver((records) => {
    const touched = new Set();
    for (const { target, addedNodes } of records) {
      let el = target;
      const root = target.getRootNode();
      if (root !== document) {
        // The page still holds the original nodes of a translated or previewed paragraph and changed one.
        const p = [...paragraphs.values()].find((p) => (p.original ?? p.preview?.original)?.includes(root));
        if (p) {
          p.originalChanged = true;
          el = p.el;
        }
      }
      // The change can make a paragraph of any element around it, or stop it from being one.
      for (; el; el = el.parentElement) if (el instanceof Element && el.matches(PARAGRAPHS)) touched.add(el);
      for (const node of addedNodes) {
        if (!(node instanceof Element)) continue;
        for (const inner of [node, ...node.querySelectorAll(PARAGRAPHS)]) if (inner.matches(PARAGRAPHS)) touched.add(inner);
      }
    }
    touched.forEach(check);
    report();
  });

  // An untranslated paragraph still has the text and the inline elements that were reported.
  function isAsReported(p) {
    const byId = [];
    toInline(p.el, byId);
    return textOf(p.el) === p.source && byId.length === p.byId.length && byId.every((el, id) => el === p.byId[id]);
  }

  // The paragraph still shows its preview and nothing else.
  function isAsPreviewed({ el, preview: { node, text }, originalChanged }) {
    return el.childNodes.length === 1 && el.firstChild === node && node.data === text && !originalChanged;
  }

  // Takes el as the page has it now.
  function check(el) {
    const p = paragraphs.get(el);
    if (p) {
      if (reactions.get(el) === MAX_REACTIONS) return;
      const isUnchanged = p.preview
        ? isAsPreviewed(p)
        : p.original
          ? textOf(el) === p.shown && !p.originalChanged
          : isAsReported(p);
      if (isUnchanged && !holdsBlock(el)) return;
      if (p.original) {
        const count = performance.now() - p.shownAt <= REACTION_MS ? (reactions.get(el) ?? 0) + 1 : 0;
        reactions.set(el, count);
        if (count === MAX_REACTIONS) return;
        restore(p);
      }
      forget(p);
    }
    if (!isParagraph(el)) return;
    const byId = [];
    // A page that makes its elements anew from their HTML copies the mark.
    el.removeAttribute(FAILED);
    paragraphs.set(el, { id: ++lastId, el, source: textOf(el), nodes: toInline(el, byId), byId });
    for (const o of viewObservers) o.observe(el);
  }

  function forget(p) {
    dropPreview(p);
    p.el.removeAttribute(FAILED);
    paragraphs.delete(p.el);
    for (const o of viewObservers) o.unobserve(p.el);
  }

  // Tells the app the page as it is now. With new paragraphs it waits for the observers, which call this again: the app
  // must know what is in view before it starts any, also in the room that removed paragraphs make.
  function report() {
    // A translated one stays, to come back with its translation. Any other is a new one if it comes back.
    for (const p of paragraphs.values()) if (!p.original && !p.el.isConnected) forget(p);
    const list = [...document.querySelectorAll(PARAGRAPHS)].flatMap((el) => paragraphs.get(el) ?? []);
    if (list.some((p) => p.visible === undefined || p.ahead === undefined)) return;
    const ids = (key) => list.filter((p) => p[key]).map((p) => p.id);
    const page = JSON.stringify({
      // Not document.title: a form or img named "title" takes its place.
      title: Reflect.get(Document.prototype, "title", document).toWellFormed(),
      description: document.querySelector('meta[name="description"]')?.content?.trim().toWellFormed() ?? "",
      paragraphs: list.map(({ id, nodes }) => ({ id, nodes })),
      visible: ids("visible"),
      ahead: ids("ahead"),
    });
    for (const p of list) p.nodes = undefined;
    if (page === lastReport) return;
    lastReport = page;
    webkit.messageHandlers.bt.postMessage({ run, page });
  }

  async function start(newRun) {
    stop(run);
    run = newRun;
    if (document.readyState === "loading")
      await new Promise((resolve) => document.addEventListener("DOMContentLoaded", resolve, { once: true }));
    if (run !== newRun) return;
    mutations.observe(document, CHANGES);
    document.querySelectorAll(PARAGRAPHS).forEach(check);
    report();
  }

  const find = (ofRun, id) => (run === ofRun ? [...paragraphs.values()].find((p) => p.id === id) : undefined);

  // Dims el, from the opacity it has (0 where the page hides it), and keeps its size: what is below does not jump up and
  // back while the short text grows.
  function setPreviewStyles(el) {
    const { display, height, opacity } = getComputedStyle(el);
    let size = { "min-height": height };
    if (display === "table-cell") {
      // min-height does nothing here, and height is a minimum. box-sizing is set because quirks mode takes the height as
      // that of the border box anyway. A narrower cell would also change its column, and with it the other rows.
      const box = el.getBoundingClientRect();
      size = { "box-sizing": "border-box", height: `${box.height}px`, width: `${box.width}px` };
    }
    return Object.entries({ opacity: `${opacity * 0.7}`, ...size }).map(([name, value]) => {
      const before = el.style.getPropertyValue(name);
      const priority = el.style.getPropertyPriority(name);
      el.style.setProperty(name, value);
      return { name, value: el.style.getPropertyValue(name), before, priority };
    });
  }

  // Shows the translation so far instead of the paragraph's content, dimmed. It is a bare text node: a page that writes
  // to the paragraph's first child still reaches the paragraph.
  function preview(ofRun, id, text) {
    const p = find(ofRun, id);
    if (!p || p.original || unpreviewed.has(p.el)) return;
    if (!p.preview) {
      if (!p.el.isConnected || !isAsReported(p)) return;
      const original = [...p.el.childNodes];
      const hadStyle = p.el.hasAttribute("style");
      p.preview = { node: document.createTextNode(""), original, hadStyle, styles: setPreviewStyles(p.el) };
      for (const node of original) mutations.observe(node, CHANGES);
      p.el.replaceChildren(p.preview.node);
    }
    p.preview.text = p.preview.node.data = `${text}…`;
  }

  // Puts the original back in the place of the preview. What the page added around it stays, also in the same text node
  // or in new nodes (innerHTML +=); where the page has changed or removed the preview itself, the paragraph is left as
  // the page made it.
  function endPreview(p) {
    if (!p.preview) return;
    const { text, original, styles, hadStyle } = p.preview;
    p.preview = undefined;
    const texts = document.createTreeWalker(p.el, NodeFilter.SHOW_TEXT);
    let node = texts.nextNode();
    while (node && !node.data.includes(text)) node = texts.nextNode();
    if (node) {
      const start = node.data.indexOf(text);
      // Split only where the page added text: a split at an end leaves an empty node.
      if (start > 0) node = node.splitText(start);
      if (node.length > text.length) node.splitText(text.length);
      // A node the page has put somewhere else meanwhile stays there.
      node.replaceWith(...original.filter((n) => !n.parentNode));
    }
    for (const { name, value, before, priority } of styles)
      if (p.el.style.getPropertyValue(name) === value) p.el.style.setProperty(name, before, priority);
    // Reading the attribute first: WebKit writes it late, and would add an empty one after its removal.
    if (!hadStyle && p.el.getAttribute("style") === "") p.el.removeAttribute("style");
  }

  // The app stopped translating the paragraph and will start it again, with a preview: until then it can be read.
  function pause(ofRun, id) {
    const p = find(ofRun, id);
    if (p) endPreview(p);
  }

  // Ends a preview that no translation replaces.
  function dropPreview(p) {
    if (!p.preview) return;
    unpreviewed.add(p.el);
    endPreview(p);
  }

  function fail(ofRun, id) {
    const p = find(ofRun, id);
    if (!p) return;
    dropPreview(p);
    p.el.setAttribute(FAILED, "");
    if (!document.adoptedStyleSheets.includes(failedStyle)) document.adoptedStyleSheets.push(failedStyle);
  }

  function apply(ofRun, id, nodes) {
    const p = find(ofRun, id);
    if (!p) return;
    endPreview(p);
    // The page changed the paragraph meanwhile: it stays as the page made it.
    if (!p.el.isConnected || !isAsReported(p)) {
      unpreviewed.add(p.el);
      return;
    }
    p.translated = toDom(JSON.parse(nodes), p.byId);
    p.original = [...p.el.childNodes];
    p.el.replaceChildren(...p.translated);
    p.shown = textOf(p.el);
    p.shownAt = performance.now();
    p.translatedText = contentOf(p.translated);
    for (const node of p.original) mutations.observe(node, CHANGES);
  }

  const contentOf = (nodes) => nodes.map((node) => node.textContent).join("");

  // Puts the original of a translated paragraph back in the place of the translation. What the page added around it
  // stays; a translation the page has changed or replaced is left as the page made it.
  function restore(p) {
    if (
      p.translated.length > 0 &&
      p.translated.every((node) => p.el.contains(node)) &&
      contentOf(p.translated) === p.translatedText
    ) {
      p.translated[0].before(...p.original);
      for (const node of p.translated) node.remove();
    } else if (textOf(p.el) === p.shown) p.el.replaceChildren(...p.original);
  }

  function stop(ofRun) {
    if (run === undefined || run !== ofRun) return;
    for (const o of [mutations, ...viewObservers]) o.disconnect();
    for (const p of paragraphs.values()) {
      dropPreview(p);
      p.el.removeAttribute(FAILED);
      if (p.original) restore(p);
    }
    const sheet = document.adoptedStyleSheets.indexOf(failedStyle);
    if (sheet >= 0) document.adoptedStyleSheets.splice(sheet, 1);
    run = undefined;
    paragraphs.clear();
    reactions = new WeakMap();
    unpreviewed = new WeakSet();
    lastReport = undefined;
  }

  // The app turns translation off when the page leaves: one kept in the back/forward cache comes back untranslated.
  // isTrusted: the page's own scripts can dispatch this event too.
  addEventListener("pagehide", (event) => {
    if (event.isTrusted) stop(run);
  });

  return { start, preview, pause, fail, apply, stop };
})();
