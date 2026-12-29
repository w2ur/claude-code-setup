// Markdown to a page of the scene. The text comes from any file: it only ever becomes text nodes, never html, and nothing is loaded.
// blocks(text) and spans(text) are pure, tested by work/markdown.test.mjs. build(text, o) makes the elements.
const MD = (() => {
  'use strict';
  const DEEP = 6, trim = s => s.trim();
  const HTML = 'a|abbr|article|b|blockquote|br|center|code|dd|del|details|div|dl|dt|em|figcaption|figure|font|footer|h[1-6]|header|hr|i|iframe|img|input|ins|kbd|label|li|main|mark|nav|ol|p|picture|pre|q|s|samp|script|section|small|source|span|strong|style|sub|summary|sup|svg|table|tbody|td|tfoot|th|thead|tr|u|ul|video|wbr';
  /* Marks set by the portrait: removed …, added … */
  const MARK = /\uE000([\s\S]*?)\uE001|\uE002([\s\S]*?)\uE003/;
  const RULES = [
    [MARK, m => m[1] !== undefined ? { t: 'del', in: m[1] } : { t: 'ins', in: m[2] }],
    [/(`+)([^`]|[^`][\s\S]*?[^`])\1(?!`)/, m => ({ t: 'code', text: m[2].trim() || m[2] })],
    [/!\[([^\]]*)\]\([^()\s]*(?:\s[^)]*)?\)/, m => ({ t: 'pic', text: m[1] })],
    [/\[((?:[^\[\]]|\[[^\]]*\])+)\]\(<?([^()\s<>]*(?:\([^()\s]*\)[^()\s]*)*)>?(?:\s+["'(][^)]*)?\)/, m => ({ t: 'link', in: m[1], to: m[2] })],
    [/\[\[([^\[\]|]+)(?:\|([^\]]+))?\]\]/, m => ({ t: 'link', in: m[2] || m[1], to: m[1] + '.md' })],
    [/\*\*(?=\S)([\s\S]*?\S)\*\*(?!\*)/, m => ({ t: 'b', in: m[1] })], [/(?<![\p{L}\p{N}_])__(?=\S)([\s\S]*?\S)__(?![\p{L}\p{N}_])/u, m => ({ t: 'b', in: m[1] })],
    [/~~(?=\S)([\s\S]*?\S)~~/, m => ({ t: 's', in: m[1] })],
    [/\*(?=[^\s*])([^*]*?[^\s*])\*/, m => ({ t: 'i', in: m[1] })], [/(?<![\p{L}\p{N}_])_(?=[^\s_])([^_]*?[^\s_])_(?![\p{L}\p{N}_])/u, m => ({ t: 'i', in: m[1] })],
    // only the tags of html: `a<b`, `<path>` and `<https://…>` are words
    [new RegExp(`</?(?:${HTML})(?:\\s+(?:[\\w:-]+=(?:"[^"]{0,500}"|'[^']{0,500}'|[^\\s"'<>]+)|open|controls|checked|disabled|hidden))*\\s*/?>|<!--[\\s\\S]*?-->`, 'i'), m => /^<br[\s/>]/i.test(m[0]) ? { t: 'br' } : { t: 'text', text: '' }],
  ];
  const plain = s => s.replace(/\\([\\`*_{}\[\]()#+\-.!|<>~])/g, '$1').replace(/&(amp|lt|gt|quot|nbsp|#39);/g, (_, n) => ({ amp: '&', lt: '<', gt: '>', quot: '"', nbsp: '\u00a0', '#39': "'" })[n]);
  // A paragraph this long is not prose: shown without its marks, for the rules slow down with the square of it.
  function spans(text, deep = 0) {
    if (text.length > 20000) return [{ t: 'text', text: plain(text) }];
    const out = [], put = s => { if (!s) return; const l = out[out.length - 1]; if (l && l.t === 'text') l.text += s; else out.push({ t: 'text', text: s }); };
    // an escaped sign is no mark: hidden from the rules, given back by plain()
    let rest = text; const hits = RULES.map(() => undefined); let from = 0;
    while (from < rest.length) {
      let best = null, which = -1;
      for (let i = 0; i < RULES.length; i++) {
        let h = hits[i]; if (h === null) continue;
        if (h === undefined || h.index < from) { h = null; let at = from; for (;;) { const m = RULES[i][0].exec(rest.slice(at)); if (!m) break; const x = at + m.index; if (x > 0 && rest[x - 1] === '\\' && i) { at = x + 1; continue; } h = { index: x, m }; break; } hits[i] = h; if (!h) continue; }
        if (!best || h.index < best.index) { best = h; which = i; }
      }
      if (!best) break; put(plain(rest.slice(from, best.index))); const n = RULES[which][1](best.m); from = best.index + best.m[0].length;
      if (n.t === 'text') put(n.text); else { if (n.in !== undefined) { n.in = deep < DEEP ? spans(n.in, deep + 1) : [{ t: 'text', text: n.in }]; } out.push(n); }
    }
    put(plain(rest.slice(from))); return out;
  }
  const ITEM = /^(\s*)([-*+]|\d{1,9}[.)])(\s+|$)(.*)$/, FENCE = /^\s{0,3}(`{3,}|~{3,})([^`]*)$/, HEAD = /^\s{0,3}(#{1,6})\s+(\S.*|)$/, RULE = /^\s{0,3}([-*_])(\s*\1){2,}\s*$/, DASHES = /^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$/;
  const wide = s => s.replace(/\t/g, '    '), cells = l => trim(l).replace(/^\||\|$/g, '').split(/(?<!\\)\|/).map(c => trim(c).replace(/\\\|/g, '|'));
  // Takes n columns of indentation off, and leaves the rest of the line as it was written.
  const cut = (s, n) => { let i = 0; for (; n > 0 && /[ \t]/.test(s[i] || ''); i++) n -= s[i] === '\t' ? 4 : 1; return ' '.repeat(Math.max(0, -n)) + s.slice(i); };
  const heading = s => { const t = s.trimEnd(); let n = t.length; while (n && t[n - 1] === '#') n--; return n < t.length && (!n || /\s/.test(t[n - 1])) ? t.slice(0, n).trimEnd() : t; };
  // A comment that opens a line is taken out up to its end, never inside a fence. One left open stays: it would hide all the rest.
  function uncommented(L) {
    const out = []; let mark = null;
    for (let i = 0; i < L.length; i++) {
      const l = L[i], t = l.trim().replace(/^(?:>\s?)+/, ''); if (mark) { out.push(l); if (t.startsWith(mark) && !t.slice(mark.length).replace(/[`~]/g, '')) mark = null; continue; }
      const m = ANYFENCE.exec(l); if (m) { mark = m[1]; out.push(l); continue; } if (!t.startsWith('<!--')) { out.push(l); continue; }
      let j = i, at = l.indexOf('-->', l.indexOf('<!--') + 4); if (at < 0) { if (isOpen(L, i)) { out.push(l); continue; } while (at < 0) at = L[++j].indexOf('-->'); } while (i < j) { out.push(''); i++; } out.push(L[j].slice(at + 3));
    }
    return out;
  }
  const ANYFENCE = /^\s*(?:(?:[-*+]|\d{1,9}[.)])\s+|>\s?)*(`{3,}|~{3,})([^`]*)$/;   // also in a list or a quote
  const OPENS = /^\s{0,3}(?:(?:[-*+]|\d{1,9}[.)])\s+)*(`{3,}|~{3,})([^`]*)$/;   // an item of an item may begin with code
  const isOpen = (L, i) => { if (L.lastEnd === undefined) { L.lastEnd = -1; for (let k = L.length; k--;) if (L[k].includes('-->')) { L.lastEnd = k; break; } } return L.lastEnd <= i; };
  function blocks(text, deep = 0) {
    const L = deep ? text.split('\n') : uncommented(text.replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n').split('\n')), out = []; let i = 0;
    if (!deep && L[0] === '---' && /^[\w-]+:/.test(L[1] || '')) { const e = L.indexOf('---', 1); if (e > 0 && e < 200) { const F = L.slice(1, e).filter(l => l.trim()), rows = F.map(l => /^([\w-]+):\s*(.*)$/.exec(l)); i = e + 1; // a list or a folded text in it: shown as it is
      out.push(rows.every(Boolean) ? { t: 'front', rows: rows.map(m => [m[1], m[2].replace(/^(["'])(.*)\1$/, '$2')]) } : { t: 'code', isFront: true, text: F.join('\n') }); } }
    const closes = (l, mark) => l.trim().startsWith(mark) && !l.trim().slice(mark.length).replace(/[`~]/g, '');
    const starts = (l, next) => HEAD.test(l) || FENCE.test(l) || RULE.test(l) || /^\s{0,3}>/.test(l) || ITEM.test(l) || next !== undefined && l.includes('|') && next.includes('-') && DASHES.test(next);
    while (i < L.length) {
      const l = L[i]; let m; if (!l.trim()) { i++; continue; }
      if (m = FENCE.exec(l)) { const mark = m[1], body = [], lead = /^\s*/.exec(l)[0], pad = new RegExp(`^${lead.includes('\t') ? '\\s' : ' '}{0,${lead.length}}`); i++; while (i < L.length && !closes(L[i], mark)) body.push(L[i++].replace(pad, '')); i++; out.push({ t: 'code', text: body.join('\n') }); continue; }
      if (m = HEAD.exec(l)) { out.push({ t: 'h', n: m[1].length, in: spans(heading(m[2])) }); i++; continue; }
      if (RULE.test(l)) { out.push({ t: 'hr' }); i++; continue; }
      if (/^\s{0,3}>/.test(l)) { const body = []; while (i < L.length && /^\s{0,3}>/.test(L[i])) body.push(L[i++].replace(/^\s{0,3}> ?/, '')); out.push({ t: 'quote', in: deep < DEEP ? blocks(body.join('\n'), deep + 1) : [{ t: 'p', in: spans(body.join(' ')) }] }); continue; }
      if (l.includes('|') && L[i + 1] !== undefined && L[i + 1].includes('-') && DASHES.test(L[i + 1])) { const head = cells(l), rows = []; i += 2; while (i < L.length && L[i].includes('|') && L[i].trim()) rows.push(cells(L[i++])); out.push({ t: 'table', head: head.map(c => spans(c)), rows: rows.map(r => (r.length > head.length ? r : head).map((_, k) => spans(r[k] || ''))) }); continue; }
      if (ITEM.test(l)) {
        const first = ITEM.exec(wide(l)), base = first[1].length, isOrdered = /\d/.test(first[2]), items = [];
        while (i < L.length) {
          const x = ITEM.exec(wide(L[i])); if (!x || x[1].length < base || x[1].length > base + 1 || /\d/.test(x[2]) !== isOrdered || RULE.test(L[i])) break;
          const inner = base + x[2].length + 1, body = [x[4]]; i++; let isLoose = false, mark = OPENS.exec(x[4])?.[1] || null, at = base + x[2].length + Math.max(1, x[3].length);   // at: where the lines of the open code begin
          while (i < L.length) { const w = wide(L[i]), pad = /^\s*/.exec(w)[0].length;
            // code goes in as it is written, blank lines too; one less indented ends it, as it ends the item
            if (mark && (!w.trim() || pad >= Math.min(at, inner))) { if (!w.trim()) { let j = i; while (j < L.length && !L[j].trim()) j++; if (j === L.length || /^\s*/.exec(wide(L[j]))[0].length < Math.min(at, inner)) break; while (i < j) body.push(cut(L[i++], at)); continue; } if (closes(L[i], mark)) { mark = null; isLoose = true; } body.push(cut(L[i++], Math.min(pad, at))); continue; }
            if (!w.trim()) { if (L[i + 1] === undefined || /^\s*/.exec(wide(L[i + 1]))[0].length < inner || !L[i + 1].trim()) break; body.push(''); isLoose = true; i++; continue; } if (pad <= base && (ITEM.test(w) || starts(w, L[i + 1]) || isLoose)) break; if (pad < inner && pad > base && ITEM.test(w)) { body.push(w.slice(pad)); i++; continue; } const off = Math.min(pad, inner), own = mark ? cut(L[i], off) : w.slice(off); if (mark) { if (closes(own, mark)) { mark = null; isLoose = true; } } else if (mark = OPENS.exec(own)?.[1] || null) at = off; body.push(own); i++; }
          const box = /^\[([ xX])\]\s+/.exec(body[0]); if (box) body[0] = body[0].slice(box[0].length);
          items.push({ box: box ? box[1] !== ' ' : null, in: deep < DEEP ? blocks(body.join('\n'), deep + 1) : [{ t: 'p', in: spans(body.join(' ')) }] });
          let j = i; while (j < L.length && !L[j].trim()) j++; if (j > i && j < L.length && ITEM.test(L[j])) i = j;
        }
        out.push({ t: 'list', start: isOrdered ? parseInt(first[2], 10) : null, items }); continue;
      }
      const body = [l.trim()], hard = s => s.endsWith('  ') ? s.trimEnd() + '<br>' : s.endsWith('\\') ? s.slice(0, -1) + '<br>' : s; body[0] = hard(l.replace(/^\s+/, '')); i++;
      while (i < L.length && L[i].trim() && !starts(L[i], L[i + 1])) body.push(hard(L[i++].replace(/^\s+/, '')));
      const p = spans(body.join(' ')); if (p.some(s => s.t !== 'text' || s.text.trim())) out.push({ t: 'p', in: p });
    }
    return out;
  }
  // o.link(to): what a click on a link to another document does, or null when it leads elsewhere. o.copy(text): the button that copies a block of code
  function build(text, o = {}) {
    const make = (tag, cls, ...kids) => { const e = document.createElement(tag); if (cls) e.className = cls; for (const k of kids.flat()) e.append(k); return e; };   // one by one: a list of 100 000 is too many arguments
    const TAG = { b: 'strong', i: 'em', s: 's', del: 'del', ins: 'ins' };
    const line = L => L.map(s => s.t === 'text' ? document.createTextNode(o.glue ? o.glue(s.text) : s.text) : s.t === 'br' ? make('br') : s.t === 'code' ? make('code', '', s.text) : s.t === 'pic' ? make('span', 'pic', s.text ? `image : ${s.text}` : 'image') : s.t === 'link' ? link(s) : make(TAG[s.t], '', line(s.in)));
    function link(s) { const go = o.link?.(s.to); if (!go) { const e = make('span', 'far', line(s.in)); if (/^https?:/.test(s.to)) e.title = s.to; return e; } const e = make('button', 'to', line(s.in)); e.type = 'button'; e.tabIndex = 0; e.onclick = go; return e; }
    const all = B => B.map(b => {
      switch (b.t) {
        case 'h': return make('h' + Math.min(6, b.n + 2), 'h' + b.n, line(b.in));
        case 'p': return make('p', '', line(b.in));
        case 'code': { const e = make('pre', '', make('code', '', b.text)); e.tabIndex = 0; return o.copy && !b.isFront && b.text.trim() ? make('div', 'code', e, o.copy(b.text)) : e; }
        case 'hr': return make('hr');
        case 'quote': return make('blockquote', '', all(b.in));
        case 'front': return make('dl', '', b.rows.flatMap(([k, v]) => [make('dt', '', k), make('dd', '', v)]));
        case 'table': { const row = (tag, r) => make('tr', '', r.map(c => make(tag, '', line(c)))), e = make('div', 'wide', make('table', '', make('thead', '', row('th', b.head)), make('tbody', '', b.rows.map(r => row('td', r))))); e.tabIndex = 0; return e; }
        case 'list': { const e = make(b.start === null ? 'ul' : 'ol', '', b.items.map(x => { const kids = x.in.length === 1 && x.in[0].t === 'p' ? line(x.in[0].in) : all(x.in), li = make('li', x.box === null ? '' : x.box ? 'box done' : 'box', kids); return li; })); if (b.start > 1) e.start = b.start; return e; }
      }
    });
    const page = document.createDocumentFragment(); for (const e of all(blocks(text))) page.append(e); return page;
  }
  return { blocks, spans, build };
})();
