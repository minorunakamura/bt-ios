// Page script, in the app's own content world and the main frame only: lists the paragraphs as trees of inline nodes,
// puts translated trees in their place and puts the original back. All text work (tags, prompt, retries) is native.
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

  // Worth sending, with no non-empty block inside, outside code and not editable.
  function isParagraph(el) {
    const nested = el.matches(DRAFT_BLOCK) ? NESTED_IN_DRAFT_BLOCK : NESTED;
    return (
      !el.isContentEditable &&
      !el.parentElement?.closest("pre, code") &&
      ![...el.querySelectorAll(nested)].some((b) => /\S/.test(b.textContent)) &&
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

  // Set while the page is being translated or is translated: the app's number for this time, and the paragraphs as
  // {el, source, byId}, plus {original, shown} once translated. A paragraph's id is its index.
  let run;
  let paragraphs = [];

  async function start(newRun) {
    stop(run);
    run = newRun;
    if (document.readyState === "loading")
      await new Promise((resolve) => document.addEventListener("DOMContentLoaded", resolve, { once: true }));
    if (run !== newRun) return null;
    const list = [...document.querySelectorAll(PARAGRAPHS)].filter(isParagraph).map((el, id) => {
      const byId = [];
      const nodes = toInline(el, byId);
      paragraphs.push({ el, source: textOf(el), byId });
      return { id, nodes };
    });
    return JSON.stringify({
      title: document.title.toWellFormed(),
      description: document.querySelector('meta[name="description"]')?.content?.trim().toWellFormed() ?? "",
      paragraphs: list,
    });
  }

  function apply(ofRun, id, nodes) {
    if (run !== ofRun) return;
    const p = paragraphs[id];
    // The page changed the paragraph meanwhile: it stays as the page made it.
    if (!p.el.isConnected || textOf(p.el) !== p.source) return;
    const translated = toDom(JSON.parse(nodes), p.byId);
    p.original = [...p.el.childNodes];
    p.el.replaceChildren(...translated);
    p.shown = textOf(p.el);
  }

  function stop(ofRun) {
    if (run === undefined || run !== ofRun) return;
    for (const p of paragraphs) {
      // A translation the page has replaced since is left as the page made it.
      if (p.original && textOf(p.el) === p.shown) p.el.replaceChildren(...p.original);
    }
    run = undefined;
    paragraphs = [];
  }

  // The app turns translation off when the page leaves: one kept in the back/forward cache comes back untranslated.
  // isTrusted: the page's own scripts can dispatch this event too.
  addEventListener("pagehide", (event) => {
    if (event.isTrusted) stop(run);
  });

  return { start, apply, stop };
})();
