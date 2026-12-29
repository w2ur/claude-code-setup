// A remark and the words it is about. Pure: no page, no clock. Tested by work/passages.test.mjs.
const PASSAGE = (() => {
  'use strict';
  // The last three are those of Remarks.swift: what is longer is refused before it is written, never cut.
  const CTX = 40, TEXT_MAX = 4000, QUOTE_MAX = 20000, REMARKS_MAX = 200;
  function hits(text, q) { const L = []; if (q) for (let i = text.indexOf(q); i >= 0; i = text.indexOf(q, i + 1)) L.push(i); return L; }
  const isLow = c => c >= 0xdc00 && c < 0xe000, whole = text => '\n' + text + '\n';
  /* The words with the rest of their line, as far as what is kept around them goes. Shorter than CTX, what is kept ends where the plan does. */
  function lineOf(r) { const a = r.before.length < CTX ? '\n' + r.before : r.before, b = r.after.length < CTX ? r.after + '\n' : r.after, i = Math.max(0, a.lastIndexOf('\n')), j = b.indexOf('\n'); return [a.slice(i) + r.quote + (j < 0 ? b : b.slice(0, j + 1)), a.length - i]; }
  /* Lines that differ only by their figures are the same: steps are numbered again when one goes. */
  let folded = ['', '']; const same = s => s.replace(/\d+/g, '#'), fold = s => (folded[0] === s ? folded : folded = [s, same(s)])[1], twins = (text, line) => hits(fold(text), same(line));
  function about(text, a, b) {
    let from = Math.max(0, a - CTX), to = Math.min(text.length, b + CTX); if (from && isLow(text.charCodeAt(from))) from--; if (isLow(text.charCodeAt(to))) to++;   // an emoji is kept whole
    const r = { quote: text.slice(a, b), before: text.slice(from, a), after: text.slice(b, to), place: a }; return { ...r, hasTwin: twins(whole(text), lineOf(r)[0]).length > 1 };
  }
  /* Where the words are now, or null. In the version they were taken from, where they were. In another one: a remark follows its words only when their line, figures aside, stood once in the plan and stands there once, with all that was kept from before it or all that was kept from after. */
  function locate(text, r, isSame) {
    if (!r.quote) return null; if (isSame && text.startsWith(r.quote, r.place)) return r.place;
    const T = whole(text), [line, skip] = lineOf(r); if (r.hasTwin || twins(T, line).length !== 1) return null; const at = T.indexOf(line); if (at < 0) return null;
    const i = at + skip - 1, end = i + r.quote.length, isBefore = text.slice(0, i).endsWith(r.before) && (r.before.length >= CTX || i === r.before.length), isAfter = text.startsWith(r.after, end) && (r.after.length >= CTX || end + r.after.length === text.length); return isBefore || isAfter ? i : null;
  }
  const hhmm = ms => { const d = new Date(ms); return `${d.getHours()} h ${String(d.getMinutes()).padStart(2, '0')}`; };
  /* What is copied is what is seen: no command to a terminal, no sign that turns the writing over, nothing without a shape. */
  const HIDDEN = /(?![\n\t])[\p{Cc}\p{Cf}\p{Cs}\p{Default_Ignorable_Code_Point}]/gu, plain = s => s.replace(HIDDEN, '').replace(/[\u2028\u2029\u2800]/g, ' '), line = s => plain(s.replace(/[\r\n\t\u2028\u2029]+/g, ' '));
  /* Plain text for the session: each passage, then its remark, in the order of the plan. headAt(at): the heading above this place. */
  function letter(plan, remarks, text, headAt) {
    const quoted = s => s.split('\n').map(l => '> ' + l).join('\n'), order = [...remarks].sort((a, b) => (a.at ?? 1e9) - (b.at ?? 1e9));
    return plain(`Mes remarques sur le plan « ${line(plan.title)} » (~/${line(plan.id)}), ${plan.isGone ? 'qui n’est plus là' : `version de ${hhmm(plan.modifiedAt)}`} :\n\n` + order.map(r => { const head = r.at !== null && hits(text, r.quote).length > 1 && headAt(r.at), where = head ? `Dans « ${head} » :\n` : ''; return `${where}${quoted(r.quote)}\n${r.at === null ? `(passage de la version de ${hhmm(r.of)}, ${hits(text, r.quote).length ? 'sa place n’est plus sûre' : 'il n’est plus tel quel'} dans le plan)\n` : ''}${r.text.trim()}`; }).join('\n\n') + '\n');
  }
  return { CTX, TEXT_MAX, QUOTE_MAX, REMARKS_MAX, hits, about, locate, plain, letter, hhmm };
})();
