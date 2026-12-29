/* -- answering --
   The view goes down to the tents, and the request opens on the ground, tied to its own by the plumb line it hangs from in the camp.
   The other lit tents are the queue. One session's request, whole: its questions, or what a tool is about to run. A permission is read to its end before its buttons are reached.
   Drawn once for each request: a new state never moves what is under the finger. What was picked or typed is kept by request until it is over. */
const sheetEl = el('div'); sheetEl.id = 'sheet'; sheetEl.tabIndex = 0; const plumb = el('i', 'v'), level = el('i', 'h'); ROOMS.repondre.append(plumb, level, sheetEl);
let asking = null, card = null, leaving = 0, wanted_ = null; const drafts = new Map(), sentBy = new Map(), timers = new Map();   // card: what is drawn; sentBy: request → its session, until the shell has said what became of it; wanted_: asked for by the icon, before the state that holds it
const sessionOf = id => st?.sessions.find(s => s.id === id), requestOf = id => { const s = sessionOf(id); return s?.state === 'attend' && s.request || null; };
/* another session's request, the longest wait first, then round again */
const nextAsk = () => { const R = queue().filter(s => s.request), i = isLow() ? R.findIndex(s => s.id === asking) : -1, n = R[(i + 1) % R.length]; return n && !(isLow() && n.id === asking) ? n : null; };
/* How far the view goes down: what the request needs, but the tents stay in view. Set once for a request and a size. */
let lowKey = '', movedAt = -1e9;
const isMoving_ = () => performance.now() - movedAt < 600;   // what comes under the pointer while the view moves was not what was aimed at
function lower() {
  const rule0 = ruleOf(), isStay = lowKey.startsWith(W + '|' + H + '|'), most = Math.max(0, Math.min(...M.pitch.map(p => sy(p.top))) - 52), key = [W, H, card?.id].join('|');
  if (key !== lowKey && card && !card.isOver) {
    lowKey = key; const at = sheetEl.scrollTop; sheetEl.style.bottom = 'auto'; const need = sheetEl.offsetHeight; sheetEl.style.bottom = ''; sheetEl.scrollTop = at;
    // from one request to the next it never comes back up
    let rule = Math.round(clamp(H - need, rule0 - most, Math.max(rule0 - most, Math.min(rule0, H * .6)))); const was = parseFloat(win.style.getPropertyValue('--rule')); if (isStay) rule = Math.min(rule, was); if (!isStay || rule !== was) movedAt = performance.now(); win.style.setProperty('--low', rule0 - rule + 'px'); win.style.setProperty('--rule', rule + 'px');
  }
  const r = recs.get(asking), rule = parseFloat(win.style.getPropertyValue('--rule')), isTied = !!r?.btn && !r.gone && !st.isUnknown; plumb.hidden = !isTied; if (!isTied) return;
  const p = M.pitch[r.p], n = r.btn.firstChild, top = sy(p.top) - 4 + parseFloat(n.style.top) + n.offsetHeight + 4 - (rule0 - rule); css(plumb, { left: Math.round(sx((p.left + p.right) / 2)), top, height: Math.max(0, rule - top) });
}
addEventListener('keydown', e => {   // the place of the key, not its letter: a French keyboard gives digits with shift only
  const n = /^(?:Digit|Numpad)([1-9])$/.exec(e.code)?.[1]; if (!n || !isLow() || !card || card.isOver || isWriting || e.target.tagName === 'INPUT' || !alive || e.repeat || e.metaKey || e.ctrlKey || e.altKey) return;
  const row = card.rows?.[n - 1]; if (row) { e.preventDefault(); if (row.tagName === 'INPUT') row.focus({ preventScroll: false }); else row.click(); }
});
/* A digit answers only a hand that is not writing. The caret in a field, or a letter typed anywhere, and digits are no longer
   answers, on this request or the next, until a click elsewhere or Tab: on a French keyboard, é and the apostrophe are digit keys. */
let isWriting = false; const write = on => { isWriting = on; sheetEl.classList.toggle('deaf', on); }, hears = () => write(false);
sheetEl.addEventListener('focusin', e => { if (e.target.tagName === 'INPUT') write(true); });
addEventListener('pointerdown', e => { if (e.target.tagName !== 'INPUT') hears(); }, true);
addEventListener('keydown', e => { if (e.key === 'Tab') { if (!e.ctrlKey && !e.metaKey && !e.altKey) hears(); } else if (isLow() && !e.metaKey && !e.ctrlKey && (e.key === 'Dead' || e.key.length === 1 && e.key !== ' ' && !/^(Digit|Numpad)/.test(e.code))) write(true); }, true);
win.addEventListener('pointerdown', e => { if (isLow() && !isMoving_() && (e.target === cv || e.target === ui || e.target === win)) toggle(null); });
const WORDS = { tooLate: 'Trop tard : la session a déjà eu sa réponse au terminal, ou elle est partie.', unsure: 'L’état de la session n’a pas pu être lu. Rien n’a été envoyé.', unfit: 'Cette réponse ne va pas avec la question. Rien n’a été envoyé.', silent: 'Bivouac ne sait pas si la réponse est arrivée. Regarde le terminal.' };
function answerTo(id) { if (!requestOf(id)) return; clearTimeout(leaving); asking = id; if (card) { card.at = performance.now(); if (card.isOver || (open !== 'repondre' && card.id !== requestOf(id).id)) card = null; } if (open !== 'repondre') toggle('repondre'); else words(clock()); sheetEl.focus({ preventScroll: true }); }
function leaveIn(text) { const hadFocus = sheetEl.contains(document.activeElement); sheetEl.replaceChildren(say('p', 'x bad', text)); if (hadFocus) sheetEl.focus({ preventScroll: true }); if (card) card.isOver = true; clearTimeout(leaving); leaving = setTimeout(guard(() => { if (!isLow()) return; const n = nextAsk(); if (n) answerTo(n.id); else toggle(null); }), 2200); }
/* the focus goes back to the question it came from */
const doorOf = () => { const b = recs.get(asking)?.q?.children[4]; return b && b.tabIndex === 0 && b.checkVisibility() ? b : wt.hidden ? dk : wt; };
function answering() {
  if (wanted_ && performance.now() - wanted_.at > 5000) wanted_ = null; if (wanted_ && requestOf(wanted_.id)) { const { id } = wanted_; wanted_ = null; return answerTo(id); }
  if (!st.isUnknown) { const R = new Set(st.sessions.map(s => s.request?.id)); if (!st.sessions.some(s => s.state === 'inconnu')) for (const id of drafts.keys()) if (!R.has(id)) drafts.delete(id); }
  if (open !== 'repondre') return; const s = sessionOf(asking), r = requestOf(asking), isUnknown = st.isUnknown || s?.state === 'inconnu';
  if (r && card?.id !== r.id) return drawSheet(s, r);
  if (!card || card.isOver) return;
  card.tell(); if (isUnknown) return card.hold('L’état de la session est inconnu pour l’instant.');   // nothing is taken, nothing is lost
  if (!r && !sentBy.has(card.id)) return leaveIn('Déjà répondu, ou la demande n’est plus là.');
  card.hold(null);
}
function drawSheet(s, r) {
  const hadFocus = sheetEl.contains(document.activeElement);
  const isNext = card && !card.isOver && card.session === s.id, who = say('p', 'who', ''), foot = el('div', 'acts'), tell = say('p', 'x bad tell', ''), far = button('go', 'Aller au terminal', () => go(s)), onward = button('go', 'Voir la suivante', () => { const n = nextAsk(); if (n) answerTo(n.id); }), links = el('div', 'links'); links.append(far, onward);
  // a question on the left, what answers it on the right
  const kids = [], part = (title, ...more) => { const p = el('div', 'part'), l = el('div', 'l'), a = el('div', 'a'); if (!kids.length) l.append(who); l.append(title, ...more); if (!kids.length) l.append(links); p.append(l, a); kids.push(p); return a; }; let held = null, had = null, full = () => true, send_ = null; tell.setAttribute('role', 'status'); clearTimeout(leaving);
  const mine = card = { id: r.id, session: s.id, at: performance.now(), isOver: false, hold(why) { if (why === held) return; if (why) had = sheetEl.contains(document.activeElement) ? document.activeElement : null; held = why; mine.at = performance.now(); paint(); if (!why && had && document.activeElement === document.body) had.focus({ preventScroll: true }); }, say(text) { mine.at = performance.now(); set(tell, text); }, paint: () => paint(), rows: null, tell() { const q = sessionOf(s.id); if (q?.state === 'attend') set(who, `${s.name}${isNext ? ', nouvelle demande' : ` attend ${since(q)}`}`.trimEnd()); onward.hidden = !nextAsk(); } };
  const paint = () => { const isBusy = !!held || sentBy.has(r.id); sheetEl.classList.toggle('busy', isBusy); for (const b of sheetEl.querySelectorAll('.opts button,.opts input,.do')) b.disabled = isBusy; if (send_ && !isBusy) send_.disabled = !full(); if (held) set(tell, held); else if (tell.was) set(tell, ''); tell.was = !!held; };
  // a request may take the place of another under the finger: nothing is taken in its first moment
  const send = m => { if (!alive || performance.now() - mine.at < 600 || held || sentBy.has(r.id)) return; sentBy.set(r.id, s.id); set(tell, ''); paint(); post({ ...m, request: r.id }); timers.set(r.id, setTimeout(guard(() => told_(r.id, 'silent')), 12000)); };
  if (r.tool) {
    const isLine = r.tool === 'Bash' && r.fields[0]?.name === 'commande', a = part(say('h3', 'h1', isLine ? 'Lancer cette commande ?' : `${r.tool} demande l’autorisation`));
    [...r.fields, { name: 'dossier', value: r.folder }].forEach((f, i) => { const d = el('div', 'field' + (/\n/.test(f.value) || f.value.length > 60 ? ' long' : '')), p = el('pre'); p.append(say('code', '', f.value)); if (!isLine || i) d.append(say('p', 'x', f.name)); else d.classList.add('line'); d.append(p); a.append(d); });
    foot.append(button('do', 'Autoriser', () => send({ kind: 'decide', allow: true })), button('do no', 'Refuser', () => send({ kind: 'decide', allow: false })));
  } else {
    if (!drafts.has(r.id)) drafts.set(r.id, r.questions.map(() => ({ picks: new Set(), own: '' }))); const R = drafts.get(r.id), isOne = r.questions.length === 1 && !r.questions[0].isMulti; full = () => R.every(a => a.picks.size || a.own.trim());
    const give = () => { if (full()) send({ kind: 'answer', replies: R.map(a => ({ picks: [...a.picks], own: a.own.trim() || null })) }); }; send_ = button('do', 'Envoyer', give); send_.hidden = isOne && !R[0].own.trim();
    r.questions.forEach((q, i) => {
      const box = el('div', 'opts' + (isOne ? '' : q.isMulti ? ' many' : ' one')), own = el('input'), marks = [], rows = [], mark = () => say('i', '', isOne && rows.length < 9 ? String(rows.length + 1) : ''); part(say('h3', 'h1', STATE.glue(q.text)), ...(q.isMulti ? [say('p', 'x', 'Plusieurs réponses possibles.')] : [])).append(box);
      const shown = () => { for (const [b, label] of marks) b.setAttribute('aria-pressed', String(R[i].picks.has(label))); send_.hidden = isOne && !own.value.trim(); paint(); };
      for (const o of q.options) {
        const b = button('', '', () => { if (isOne) { if (performance.now() - mine.at < 600) return; R[i].own = own.value = ''; R[i].picks = new Set([o.label]); give(); return; } if (R[i].picks.has(o.label)) R[i].picks.delete(o.label); else { if (!q.isMulti) { R[i].picks.clear(); R[i].own = own.value = ''; } R[i].picks.add(o.label); } shown(); });
        const m = mark(); m.setAttribute('aria-hidden', 'true'); rows.push(b); b.append(m, say('b', '', STATE.glue(o.label))); if (o.detail) b.append(say('small', '', STATE.glue(o.detail))); if (o.preview) b.append(say('span', 'look', o.preview)); if (!isOne) { b.setAttribute('aria-pressed', String(R[i].picks.has(o.label))); marks.push([b, o.label]); } box.append(b);
      }
      own.type = 'text'; own.tabIndex = 0; own.maxLength = 5000; own.autocomplete = 'off'; own.value = R[i].own; own.placeholder = q.isMulti ? 'Autre chose à ajouter' : 'Autre réponse'; own.setAttribute('aria-label', `${own.placeholder} : ${q.text}`); own.oninput = () => { R[i].own = own.value; if ((isOne || !q.isMulti) && own.value.trim()) R[i].picks.clear(); shown(); };
      own.onkeydown = e => { if (e.key === 'Enter' && !e.isComposing && e.keyCode !== 229) { e.preventDefault(); if (isOne && !own.value.trim()) return; give(); } };   // 229: WebKit's Enter that ends a composition
      const line = el('div', 'own'), m = mark(); m.setAttribute('aria-hidden', 'true'); rows.push(own); line.append(m, own); box.append(line); if (isOne) card.rows = rows;
    });
    foot.append(send_);
  }
  kids.at(-1).lastChild.append(tell, foot); sheetEl.replaceChildren(...kids); if (hadFocus) sheetEl.focus({ preventScroll: true }); sheetEl.scrollTop = 0; paint(); card.tell();
}
/* What became of an answer: said on the sheet if it is there, else on its session. Never « répondu » without the shell's word. */
function told_(id, how) {
  // a page that started again no longer knows whose it was: what did not leave is said all the same
  const session = sentBy.get(id); if (session === undefined) { if (how !== 'sent') window.bivouac.said(id, WORDS[how] || WORDS.silent); return; } clearTimeout(timers.get(id)); timers.delete(id); sentBy.delete(id); const isHere = open === 'repondre' && card?.id === id && !card.isOver, text = WORDS[how] || WORDS.silent;
  if (how === 'sent') drafts.delete(id);
  if (!isHere) { if (card?.id === id) card.isOver = true; if (how !== 'sent') window.bivouac.said(session, `${sessionOf(session)?.name || 'Session'} : ${text[0].toLowerCase()}${text.slice(1)}`); return; }
  if (how === 'sent') return leaveIn('Répondu.'); if (how === 'tooLate' || !requestOf(session)) return leaveIn(text); card.paint(); card.say(text);
}
ROOMS.answers.answered = guard((id, how) => told_(id, how));
ROOMS.answers.ask = guard(id => { if (typeof id !== 'string') return; wanted_ = { id, at: performance.now() }; due = true; });
