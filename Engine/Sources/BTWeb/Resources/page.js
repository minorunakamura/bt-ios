// Page script, in the app's own content world and the main frame only: reports the paragraphs as trees of inline nodes,
// where they are and how the page changes them, puts translated trees in their place and puts the original back. All
// text work (tags, prompt, retries) is native.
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
  // {id, el, source, byId}, plus {original, translated, translatedText, shown, shownAt} once translated, and
  // originalChanged once the page changes its original. nodes goes once it is reported, visible and ahead come from the
  // observers. A paragraph the page changes is a new one, with a new id.
  let run;
  const paragraphs = new Map();

  // A page whose script changes every translation it sees would be translated forever. A change this soon after the
  // translation is a reaction to it, and after this many in a row the paragraph stays as it is until translation is off.
  const REACTION_MS = 1000;
  const MAX_REACTIONS = 3;
  // Element -> its reactions in a row.
  // shortcut: a page that reacts by making the element itself anew is not counted, upgrade if a real page does that.
  let reactions = new WeakMap();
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
  // What apply writes comes here too: check() finds the paragraph as apply left it.
  const mutations = new MutationObserver((records) => {
    const touched = new Set();
    for (const { target, addedNodes } of records) {
      let el = target;
      const root = target.getRootNode();
      if (root !== document) {
        // The page still holds the original nodes of a translated paragraph and changed one.
        const p = [...paragraphs.values()].find((p) => p.original?.includes(root));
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

  // Takes el as the page has it now.
  function check(el) {
    const p = paragraphs.get(el);
    if (p) {
      if (reactions.get(el) === MAX_REACTIONS) return;
      const isUnchanged = p.original ? textOf(el) === p.shown && !p.originalChanged : isAsReported(p);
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
    paragraphs.set(el, { id: ++lastId, el, source: textOf(el), nodes: toInline(el, byId), byId });
    for (const o of viewObservers) o.observe(el);
  }

  function forget(p) {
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

  function apply(ofRun, id, nodes) {
    if (run !== ofRun) return;
    const p = [...paragraphs.values()].find((p) => p.id === id);
    // The page changed the paragraph meanwhile: it stays as the page made it.
    if (!p?.el.isConnected || !isAsReported(p)) return;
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
    for (const p of paragraphs.values()) if (p.original) restore(p);
    run = undefined;
    paragraphs.clear();
    reactions = new WeakMap();
    lastReport = undefined;
  }

  // The app turns translation off when the page leaves: one kept in the back/forward cache comes back untranslated.
  // isTrusted: the page's own scripts can dispatch this event too.
  addEventListener("pagehide", (event) => {
    if (event.isTrusted) stop(run);
  });

  return { start, apply, stop };
})();
