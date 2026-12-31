/* Formulas for the conversation page. The rules are those of Sources/Chat/MathText.swift,
 * which the Mac app uses; the drawing is done by KaTeX. */
(function () {
  'use strict';

  // Private characters stand for a formula while Markdown is parsed: inline, alone, end.
  const PLACEHOLDER = /([\uE000\uE001])(\d+)\uE002/g;
  // Markdown encodes the placeholders in link addresses.
  const ENCODED = /(?:\uE00[01]|%EE%80%8[01])(\d+)(?:\uE002|%EE%80%82)/gi;
  const CACHE_LIMIT = 500;
  const cache = new Map(); // display flag + source -> drawn node

  function isLikelyMath(text) {
    return /[\\^_={}+<>]/.test(text) || ([...text].length <= 2 && /^\p{L}+$/u.test(text));
  }

  // Code first, so that what looks like a formula inside it is left alone. A single "$" is also money
  // and shell variables: it counts only when it hugs its content and the closing one is not followed by a letter or a digit.
  function extractMath(source) {
    if (!source.includes('$') && !source.includes('\\(') && !source.includes('\\[')) return { text: source, formulas: [] };
    const pattern = /^[ \t>]*(`{3,}|~{3,})[\s\S]*?(?:^[ \t>]*\1[`~]*[ \t]*$|$(?![\s\S]))|(?<!`)(`+)(?!`)[\s\S]+?(?<!`)\2(?!`)|\$\$([\s\S]+?)\$\$|\\\[([\s\S]+?)\\\]|\\\(([^\n]+?)\\\)|(?<![\\$\p{L}\p{N}_])\$(?![\s$])([^\n$`]+?)(?<![\s\\])\$(?![\p{L}\p{N}_$])/gmu;
    const formulas = [];
    let text = '';
    let position = 0;
    for (const match of source.matchAll(pattern)) {
      const group = [3, 4, 5, 6].find((index) => match[index] !== undefined);
      if (group === undefined) continue;
      const formula = match[group].trim();
      if (!formula || (group === 6 && !isLikelyMath(formula))) continue;
      text += source.slice(position, match.index);
      text += (group < 5 ? '\uE001' : '\uE000') + formulas.length + '\uE002';
      formulas.push({ source: formula, raw: match[0] });
      position = match.index + match[0].length;
    }
    return { text: text + source.slice(position), formulas };
  }

  function drawFormula(source, display) {
    const span = document.createElement('span');
    try {
      katex.render(source, span, { displayMode: display, throwOnError: true, trust: false, maxExpand: 500, maxSize: 50, output: 'html' });
      return span;
    } catch (error) {
      const code = document.createElement('code');
      code.textContent = source;
      return code;
    }
  }

  function formulaNode(source, display) {
    const key = (display ? 'd' : 'i') + source;
    if (!cache.has(key)) {
      if (cache.size >= CACHE_LIMIT) cache.delete(cache.keys().next().value);
      cache.set(key, drawFormula(source, display));
    }
    return cache.get(key).cloneNode(true);
  }

  // A formula alone in its paragraph is shown as a block; inside code or links its text stays as written.
  function restoreNode(node, formulas) {
    const holder = node.parentNode instanceof Element ? node.parentNode : null;
    const verbatim = !!holder && !!holder.closest('code, pre, a');
    const solo = /^\s*\uE001(\d+)\uE002\s*$/.exec(node.data);
    if (solo && formulas[solo[1]] && holder && holder.tagName === 'P' && holder.childNodes.length === 1) {
      const block = document.createElement('div');
      block.className = 'math-block';
      block.append(formulaNode(formulas[solo[1]].source, true));
      holder.replaceWith(block);
      return;
    }
    const fragment = document.createDocumentFragment();
    let last = 0;
    let found = false;
    for (const match of node.data.matchAll(PLACEHOLDER)) {
      const formula = formulas[match[2]];
      if (!formula) continue;
      fragment.append(node.data.slice(last, match.index));
      fragment.append(verbatim ? formula.raw : formulaNode(formula.source, false));
      last = match.index + match[0].length;
      found = true;
    }
    if (!found) return;
    fragment.append(node.data.slice(last));
    node.replaceWith(fragment);
  }

  function restoreFragment(fragment, formulas) {
    for (const element of fragment.querySelectorAll('[href], [title]')) {
      for (const name of ['href', 'title']) {
        const value = element.getAttribute(name);
        if (value === null) continue;
        element.setAttribute(name, value.replace(ENCODED, (text, index) => (formulas[index] ? formulas[index].raw : text)));
      }
    }
    const walker = document.createTreeWalker(fragment, NodeFilter.SHOW_TEXT);
    const nodes = [];
    while (walker.nextNode()) {
      if (/[\uE000\uE001]/.test(walker.currentNode.data)) nodes.push(walker.currentNode);
    }
    for (const node of nodes) restoreNode(node, formulas);
  }

  // toFragment renders the Markdown and sanitises it; the formulas are drawn only after that.
  function markdownFragment(text, toFragment) {
    const marked = extractMath(text);
    const fragment = toFragment(marked.text);
    if (marked.formulas.length) restoreFragment(fragment, marked.formulas);
    return fragment;
  }

  window.Rich = { extractMath, markdownFragment };
})();
