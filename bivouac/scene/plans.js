/* -- plans: read large, remarks beside the text, copied in one go. A plan is a document; its page takes the place of the list. --
   A remark holds the words it is about, and a little of what stands around them. When the plan is written again they are looked
   for in the new text: where there is no doubt the remark follows them; if not, it is told apart, never put beside something else. */
const pbox = el('div'), pbad = el('p'), pw = el('div'), phead = el('header'), ps = el('div'), pg = el('div'), lost = el('section'), plan = el('article'), notes = el('aside'), pin = el('button', 'go'), psay = say('p', 'x', ''), pmeta = say('p', 'x', ''), pcopy = el('button', 'do'), pterm = button('go', 'Aller au terminal', () => { const s = planSession(leafOf); if (s?.live) go(s.live); });
pbox.id = 'pbox'; pw.id = 'pw'; phead.id = 'phead'; ps.id = 'ps'; pg.id = 'pg'; lost.id = 'lost'; plan.id = 'plan'; notes.id = 'notes'; pin.id = 'pin'; psay.id = 'psay'; pmeta.id = 'pmeta'; psay.setAttribute('role', 'status'); pbad.id = 'pbad'; pbad.setAttribute('role', 'alert'); pcopy.id = 'pcopy'; pterm.id = 'pterm'; pcopy.type = pin.type = 'button'; pcopy.tabIndex = 0; pin.tabIndex = -1; pin.textContent = 'Commenter'; notes.setAttribute('aria-label', 'Remarques'); lost.setAttribute('aria-label', 'Remarques sans passage');
const pback = button('go', 'Tous les documents', () => leavePlan()); phead.append(pback, pmeta, psay, pterm, pcopy, pbad); pg.append(lost, plan, notes, pin); ps.append(pg); pw.append(phead, ps); ROOMS.documents.append(pw);
let leafOf = null, sheetOf = null, R_ = [], text_ = '', bits = [], blocks_ = [], live_ = null, isBeside = true, psayTo = 0; const cards = new Map(), { CTX, TEXT_MAX, QUOTE_MAX, REMARKS_MAX, hhmm } = PASSAGE;
/* What the shell last said of the plans. undefined: nothing yet. Too old, it is no longer known. */
let plans_, plansAt = 0; const PLANS_OLD = 6e4, PLANS_WAIT = 12e3, bornAt = performance.now(), plansNow = () => plans_ === undefined ? performance.now() - bornAt > PLANS_WAIT ? null : undefined : performance.now() - plansAt > PLANS_OLD ? null : plans_;
const planOf = id => { const v = plansNow(); return v ? [v.open, ...(v.rows || []), ...v.gone].find(p => p?.id === id) : undefined; }, toRead = p => p.remarks === null || p.isGone ? '' : p.seenAt === null ? 'nouveau' : p.modifiedAt > p.seenAt ? 'réécrit depuis ta lecture' : '';
/* The one session a plan leads to, if it is still there. `live`: null when it is over, undefined when the sessions are not known. */
const planSession = p => { if (!p?.session) return null; const live = st.isUnknown ? undefined : st.sessions.find(s => s.isReal && (s.id === p.session.id || s.movedFrom === p.session.id)) || null; return { name: live?.name || p.session.name || 'sans nom', live }; };
const planFrom = p => { const s = planSession(p); return s ? `session ${s.name}${s.live === null ? ', terminée' : s.live ? '' : ', état inconnu'}` : 'session : inconnue'; };

/* the list, at the head of the documents */
function planShelf() {
  const v = plansNow(), P = v && v.rows, n = P ? P.filter(toRead).length : 0; set(dk, 'documents' + (n ? `, ${plural(n, 'plan')} à lire` : v === null || v && !P ? ' : inconnu' : '')); dk.classList.toggle('un', v === null || !!v && !P); if (open !== 'documents') return;
  const k = JSON.stringify([v, v === undefined, [...(P || []), ...(v?.gone || [])].map(planFrom), leafOf?.id]); if (pbox.key !== k) { pbox.key = k; const had = pbox.contains(document.activeElement) ? document.activeElement.dataset.id : null;
    const line = p => { const b = button('', '', () => read(p.id)), w = toRead(p), m = p.remarks - p.copied, s = el('small'), c = el('small'); b.dataset.id = p.id; if (w) s.append(say('strong', '', w), ', '); if (p.isGone) s.append(say('span', '', `plan disparu, ${plural(p.remarks, 'remarque')} ${p.remarks > 1 ? 'gardées' : 'gardée'}`)); else s.append(say('span', '', [p.project || 'projet : inconnu', p.remarks === null ? 'remarques : inconnu' : m ? plural(m, 'remarque') + ' à copier' : ''].filter(Boolean).join(', ')), say('i', '', `, ${dayWords(p.modifiedAt)}`)); c.append(say('span', '', planFrom(p))); b.append(say('b', '', p.title), s, c); return b; };
    pbox.replaceChildren(say('h2', '', 'Plans'), ...(v === undefined ? [say('p', 'x', 'Je cherche les plans…')] : !P ? [say('p', 'x bad', v?.why || 'plans : inconnu')] : [...(v.why ? [say('p', 'x bad', v.why)] : []), ...(P.length ? P.map(line) : v.why ? [] : [say('p', 'x', 'Aucun plan récent.')]), ...v.gone.map(line)]));
    if (had) [...pbox.querySelectorAll('button')].find(b => b.dataset.id === had)?.focus({ preventScroll: true }); }
  if (leafOf) { const p = planOf(leafOf.id); if (p) { if (sheetOf && p.isGone !== sheetOf.isGone) { sheetOf.isGone = p.isGone; if (p.isGone) tellPlan('Le fichier du plan n’est plus là. Tes remarques restent.'); } if (sheetOf && !p.isGone && (p.modifiedAt !== sheetOf.modifiedAt || isKeptOnly) && leafOf.asked !== p.modifiedAt) { leafOf.asked = p.modifiedAt; post({ kind: 'read', document: p.id, again: true }); } leafOf = { ...p, title: p.title || leafOf.title, asked: leafOf.asked }; } headPlan(); }
}
let isKeptOnly = false;   // the plan was gone when it was opened: only its remarks are there
function readPlan(p) { closeCard(); if (saves) keepAll(); leafOf = { ...p, asked: p.modifiedAt }; sheetOf = null; R_ = []; cards.clear(); plan.replaceChildren(say('p', 'x', 'Je lis le plan…')); lost.replaceChildren(); notes.replaceChildren(); lost.hidden = true; CSS.highlights?.clear(); tellPlan(''); ROOMS.documents.classList.add('plan'); headPlan(); badPlan(''); ps.scrollTop = 0; pin.hidden = true; if (!p.isHere) post({ kind: 'read', document: p.id }); const mine = p.id, turn = ++turns_; setTimeout(guard(() => { if (leafOf?.id === mine && turn === turns_ && !sheetOf) plan.replaceChildren(say('p', 'x', 'Plan : inconnu, aucune réponse.')); }), 8000); }
let turns_ = 0; const badPlan = (t, isRefused) => { pbad.replaceChildren(...(t ? [t + ' ', ...(isRefused ? [button('go', 'Réessayer', () => keepAll())] : [])] : [])); };
function leavePlan() { const id = leafOf?.id; closeCard(); if (saves) keepAll(); leafOf = sheetOf = null; R_ = []; cards.clear(); CSS.highlights?.clear(); ROOMS.documents.classList.remove('plan'); pbox.key = null; planShelf(); ([...pbox.querySelectorAll('button')].find(b => b.dataset.id === id) || find).focus({ preventScroll: true }); }
function tellPlan(t) { set(psay, t); clearTimeout(psayTo); if (t) psayTo = setTimeout(() => set(psay, ''), 9000); }

/* the text, in one string, and where each piece of it stands on the page */
const BLOCK = 'p,h3,h4,h5,h6,li,pre,tr,dl', flat = s => s.replace(/\u00a0/g, ' ');
function indexPlan() {
  text_ = ''; bits = []; blocks_ = []; let head = '';
  for (const e of plan.querySelectorAll(BLOCK)) {
    const w = document.createTreeWalker(e, NodeFilter.SHOW_TEXT), own = []; for (let n; n = w.nextNode();) if (n.data && n.parentElement.closest(BLOCK) === e) own.push(n); if (!own.some(n => n.data.trim())) continue;
    if (text_) text_ += '\n'; const from = text_.length; let cell = null; for (const n of own) { const c = n.parentElement.closest('td,th,dt,dd'); if (cell && c !== cell) text_ += ' | '; cell = c; bits.push({ n, at: text_.length }); text_ += flat(n.data); }
    if (/^H/.test(e.tagName)) head = text_.slice(from); const b = { e, from, to: text_.length, head, last: own.at(-1) }; blocks_.push(b); e.tabIndex = blocks_.length === 1 ? 0 : -1; e.classList.add('bl');
  }
}
const trimmed = (a, b) => { while (a < b && /\s/.test(text_[a])) a++; while (b > a && /\s/.test(text_[b - 1])) b--; return a < b ? [a, b] : null; };
function spanOf(r) { let a = -1, b = -1; for (const { n, at } of bits) { if (!r.intersectsNode(n)) continue; const x = n === r.startContainer ? r.startOffset : 0, y = n === r.endContainer ? r.endOffset : n.data.length; if (x >= y) continue; if (a < 0) a = at + x; b = at + y; } return a < 0 ? null : trimmed(a, b); }
function rangeOf(a, b) { const r = document.createRange(); let has = false; for (const { n, at } of bits) { const end = at + n.data.length; if (!has && a < end) { r.setStart(n, Math.max(0, a - at)); has = true; } if (has && b <= end) { r.setEnd(n, Math.max(0, b - at)); break; } if (has) r.setEnd(n, n.data.length); } return r; }
const blockAt = at => blocks_.findLast(b => b.from <= at) || blocks_[0];
const locate = r => { r.at = PASSAGE.locate(text_, r, r.of === sheetOf.modifiedAt); };
const apart_ = () => R_.filter(r => r.at === null && !r.isGone).length;
function layPlan(d) {
  if (!d) d = { why: 'La réponse n’a pas pu être lue.' }; if (typeof d.text === 'string') d = { ...d, text: d.text.normalize('NFC') };   // é is one sign or two: the same letter
  if (typeof d.text !== 'string' && sheetOf) { if (!d.plan?.isGone) tellPlan(d.why || 'Ce plan n’a pas pu être relu.'); return; }   // what is on the page stays
  if (typeof d.text !== 'string' && !d.plan) { plan.replaceChildren(say('p', 'x', d.why || 'Ce plan n’a pas pu être lu.')); return; }
  const isAgain = !!sheetOf, wasIn = plan.contains(document.activeElement), was = document.activeElement?.closest?.('.rq')?.querySelector('textarea') === document.activeElement ? document.activeElement : null, caret = was && [was.selectionStart, was.selectionEnd], top = ps.scrollTop, isSame = isAgain && sheetOf.text === d.text && !isKeptOnly, was_ = apart_(), of_ = sheetOf?.modifiedAt; sheetOf = { ...d, title: d.title || leafOf.title, isGone: !!d.plan?.isGone }; isKeptOnly = typeof d.text !== 'string'; if (d.plan) leafOf = { ...d.plan, asked: d.modifiedAt }; if (isSame) { const L = R_.filter(r => r.of === of_); for (const r of L) r.of = d.modifiedAt; if (L.length) keepSoon(); headPlan(); post({ kind: 'seen', plan: d.id, modifiedAt: d.modifiedAt }); return; }
  if (!isAgain) { R_ = (d.remarks || []).map(r => ({ ...r })); if (d.remarksWhy) badPlan(d.remarksWhy, R_.length > 0); } for (const c of cards.values()) c.remove();
  { let t; try { t = isKeptOnly ? say('p', 'x', d.why || 'Ce plan n’est plus là.') : d.text.trim() ? MD.build(d.text, { glue: STATE.glue }) : say('p', 'x', 'Plan vide.'); } catch { t = say('p', 'x bad', 'Ce plan n’a pas pu être affiché. Il s’ouvre depuis le Finder.'); } plan.replaceChildren(t); } if (d.isCut) plan.append(say('p', 'x bad', 'Plan très long : seul le début est montré.')); indexPlan(); if (isKeptOnly) { text_ = ''; bits = []; blocks_ = []; } for (const r of R_) locate(r);
  drawCards(); headPlan(); if (!isAgain) { ps.scrollTop = 0; blocks_[0]?.e.focus({ preventScroll: true }); } else { ps.scrollTop = top; pin.hidden = true; const n = apart_() > was_ ? apart_() : 0; tellPlan(`Le plan vient d’être réécrit${n ? ` : ${n > 1 ? `${n} remarques n’ont` : 'une remarque n’a'} plus de place sûre, en haut` : ''}.`); if (was) { was.focus({ preventScroll: true }); was.setSelectionRange(...caret); } else if (wasIn) blocks_[0]?.e.focus({ preventScroll: true }); }
  if (!isKeptOnly) post({ kind: 'seen', plan: d.id, modifiedAt: d.modifiedAt });
}

/* the line at the top: where it comes from, and the way out */
const real_ = () => R_.filter(r => r.text.trim() && !r.isGone), fresh_ = () => real_().filter(r => !r.copiedAt);
function headPlan() {
  if (!leafOf) return; const p = leafOf; set(pmeta, p.isGone ? `plan disparu, ${planFrom(p)}` : [p.project || 'projet : inconnu', planFrom(p), dayWords(sheetOf?.modifiedAt ?? p.modifiedAt).replace(/ h /, '\u00a0h\u00a0')].join(', ')); pterm.hidden = !planSession(p)?.live;
  const n = fresh_().length, all = real_().length; pcopy.hidden = !all; if (!pcopy.isTold) set(pcopy, n ? n > 1 ? `Copier les ${n} remarques` : 'Copier la remarque' : 'Copier à nouveau');
}
const letter = L => PASSAGE.letter(sheetOf, L, text_, at => blockAt(at)?.head);
pcopy.onclick = () => {
  closeCard(); const L = fresh_().length ? fresh_() : real_().filter(r => r.batch === Math.max(...real_().map(x => x.batch || 0))); if (!L.length) return; const id = ++copies, mine = leafOf.id;
  const done = ok => { if (!copying.delete(id) || leafOf?.id !== mine) return; pcopy.isTold = true; set(pcopy, ok ? 'Copié' : 'Pas copié'); if (ok) { const at = wall(); for (const r of L) { r.copiedAt = at; r.batch = at; } keepAll(); drawCards(); tellPlan(pterm.hidden ? 'À coller dans la session.' : 'À coller dans le terminal.'); } setTimeout(guard(() => { pcopy.isTold = false; headPlan(); }), 1800); };
  copying.set(id, done); setTimeout(guard(() => done(false)), 2000); post({ kind: 'copy', id, text: letter(L) });
};

/* the remarks */
let saves = 0, turn_ = 0;
/* All those of the plan, each time. The shell answers once they are on the disk, or says why they are not; no answer in 6 s is a no. */
function keepAll() {
  clearTimeout(saves); saves = 0; if (!sheetOf) return; const turn = ++turn_, mine = sheetOf.id;
  post({ kind: 'remarks', plan: mine, turn, remarks: real_().map(({ id, quote, before, after, hasTwin, of, place, text, copiedAt, batch }) => ({ id, quote, before, after, hasTwin: !!hasTwin, of, place, text, copiedAt: copiedAt ?? null, batch: batch ?? null })) });
  waits_ = { turn, plan: mine }; setTimeout(guard(() => { if (waits_?.turn === turn && leafOf?.id === mine) badPlan('Pas gardé : aucune réponse.', true); }), 6000);
}
let waits_ = null;
function keptPlan(k) { if (!k || k.turn !== waits_?.turn || k.plan !== waits_.plan) return; waits_ = null; if (leafOf?.id === k.plan) badPlan(k.why || '', !k.isKept); }
const keepSoon = () => { clearTimeout(saves); saves = setTimeout(guard(keepAll), 250); }, keepNow = () => { if (saves) keepAll(); };
addEventListener('pagehide', guard(keepNow)); addEventListener('blur', guard(keepNow));
function remarkOn(a, b) {
  closeCard(); if (b - a > QUOTE_MAX) return tellPlan('Ce passage est trop long pour une remarque : choisis-en une partie.'); if (R_.length >= REMARKS_MAX) return tellPlan(`Ce plan a déjà ${REMARKS_MAX} remarques : retires-en une avant d’en écrire d’autres.`);
  const r = { id: `${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`, ...PASSAGE.about(text_, a, b), of: sheetOf.modifiedAt, text: '', at: a, isOpen: true }; R_.push(r); live_ = r.id; drawCards(); cards.get(r.id).querySelector('textarea').focus({ preventScroll: true }); reveal(cards.get(r.id));
}
/* Closing keeps what is written; a remark left empty was never one. */
function closeCard() { const was = R_.filter(r => r.isOpen); if (!was.length) return null; for (const r of was) { r.isOpen = false; r.text = r.text.trim(); if (!r.text && r.wasText) { r.text = r.wasText; dropCard(r); }   // what was written before can be put back
    else if (!r.text) { R_.splice(R_.indexOf(r), 1); cards.get(r.id)?.remove(); cards.delete(r.id); } else cards.get(r.id)?.draw(); } live_ = null; keepAll(); drawCards(); headPlan(); return was[0]; }
function editCard(r) { closeCard(); r.isOpen = true; r.wasText = r.text; live_ = r.id; cards.get(r.id).draw(); drawCards(); const t = cards.get(r.id).querySelector('textarea'); t.focus({ preventScroll: true }); t.setSelectionRange(t.value.length, t.value.length); reveal(cards.get(r.id)); }
function dropCard(r, isByHand) { r.isGone = true; r.isOpen = false; keepAll(); const c = cards.get(r.id); c.draw(); drawCards(); headPlan(); if (isByHand) c.querySelector('button')?.focus({ preventScroll: true }); r.end = setTimeout(guard(() => { const had = c.contains(document.activeElement), at = r.at; R_ = R_.filter(x => x !== r); cards.delete(r.id); c.remove(); drawCards(); if (had) (at === null ? blocks_[0] : blockAt(at))?.e.focus({ preventScroll: true }); }), 7000); }
function cardOf(r) {
  const c = el('div', 'rq'); c.dataset.id = r.id; c.setAttribute('role', 'group');
  c.draw = () => {
    c.classList.toggle('open', !!r.isOpen); c.classList.toggle('said', !!r.copiedAt || !!r.isGone); c.setAttribute('aria-label', `Remarque sur : ${r.quote.slice(0, 80)}`); const kids = []; if (r.at === null) { const q = say('p', 'was', r.quote.length > 260 ? r.quote.slice(0, 260) + '…' : r.quote); kids.push(q); }
    if (r.isGone) { const p = say('p', 'x', 'Remarque retirée. '); p.append(button('go', 'Rétablir', () => { clearTimeout(r.end); r.isGone = false; keepAll(); c.draw(); drawCards(); headPlan(); c.querySelector('button').focus({ preventScroll: true }); })); kids.push(p); }
    else if (r.isOpen) { const t = el('textarea'), hint = say('p', 'x hint', 'Entrée pour finir, ⇧ Entrée pour aller à la ligne'); t.value = r.text; t.maxLength = TEXT_MAX; t.rows = 1; t.tabIndex = 0; t.placeholder = 'Ta remarque'; t.setAttribute('aria-label', `Remarque sur : ${r.quote.slice(0, 80)}`);
      t.oninput = () => { r.text = t.value; r.copiedAt = r.batch = null; grow(t); arrange(); keepSoon(); headPlan(); };
      t.onkeydown = e => { if (e.isComposing) return; if (e.key === 'Escape' || e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); e.stopPropagation(); const at = r.at; closeCard(); (at === null ? cards.get(r.id)?.querySelector('button') : blockAt(at).e)?.focus({ preventScroll: true }); } };
      kids.push(t, hint); }
    else { const p = say('p', 'txt', r.text), u = el('p', 'tools'); p.onclick = () => { if (getSelection().isCollapsed) editCard(r); }; u.append(...(r.copiedAt ? [say('span', 'x', `Copiée à ${hhmm(r.copiedAt)}`)] : []), button('go', 'Modifier', () => editCard(r)), button('go', 'Retirer', () => dropCard(r, true))); kids.push(p, u); }
    c.replaceChildren(...kids); const t = c.querySelector('textarea'); if (t) { c.t = t; requestAnimationFrame(() => { grow(t); arrange(); }); }
  };
  for (const n of ['mouseenter', 'mouseleave', 'focusin', 'focusout']) c.addEventListener(n, () => requestAnimationFrame(tint)); c.draw(); return c;
}
const grow = t => { t.style.height = 'auto'; t.style.height = t.scrollHeight + 'px'; };
function drawCards() {
  if (!sheetOf) return;
  for (const r of R_) if (!cards.has(r.id)) cards.set(r.id, cardOf(r)); const L = R_.filter(r => r.at === null), sig_ = L.map(r => r.id + !!r.copiedAt).join();
  for (const r of R_) { const c = cards.get(r.id), isLost = r.at === null; if (c.wasLost !== isLost || c.wasCopied !== !!r.copiedAt) { const has = c.contains(document.activeElement); if (!r.isOpen || c.wasLost !== undefined && c.wasLost !== isLost) { const t = c.t, s = has && t ? [t.selectionStart, t.selectionEnd] : null; c.draw(); if (s) { c.t.focus({ preventScroll: true }); c.t.setSelectionRange(...s); } } c.wasLost = isLost; c.wasCopied = !!r.copiedAt; } }
  lost.hidden = !L.length; if (L.length) { if (lost.sig !== sig_ || !lost.firstChild) { lost.sig = sig_; const done = L.filter(r => r.copiedAt && !r.isGone), h = el('header'); h.append(say('h2', '', L.length > 1 ? `${L.length} remarques sans passage` : 'Une remarque sans passage'), say('p', 'x', isKeptOnly ? 'Le fichier du plan n’est plus là.' : `Le plan a été réécrit à ${hhmm(sheetOf.modifiedAt)} : ${L.some(r => text_.includes(r.quote)) ? 'ces mots n’y sont plus tels quels, ou leur place n’est plus sûre' : 'ces mots n’y sont plus tels quels'}.`)); if (done.length > 1) h.append(button('go', `Retirer les ${done.length} déjà copiées`, () => { for (const r of done) dropCard(r, true); })); lost.replaceChildren(h); } for (const r of L) { const c = cards.get(r.id); css(c, { top: '' }); if (c.parentNode !== lost) lost.append(c); } }
  arrange(); tint(); headPlan();
}
/* Beside the text when both can be read; under the paragraph when the window is too narrow, or the letters too large. */
function arrange() {
  if (!leafOf || !sheetOf || !ps.clientWidth) return; const cs = getComputedStyle(ps), room_ = ps.clientWidth - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight), em = parseFloat(getComputedStyle(plan).fontSize), gap = clamp(room_ * .045, 26, 48), side = clamp(room_ * .32, 215, 330); isBeside = room_ - gap - side >= em * 27; const wide = Math.min(660, isBeside ? room_ - gap - side : room_);
  pg.classList.toggle('beside', isBeside); pg.style.setProperty('--wide', wide + 'px'); phead.style.maxWidth = (isBeside ? wide + gap + side : wide) + parseFloat(cs.paddingLeft) + parseFloat(cs.paddingRight) + 'px'; notes.style.left = wide + gap + 'px'; pin.style.left = wide + gap + 14 + 'px'; notes.style.width = (isBeside ? side : 0) + 'px';
  const L = R_.filter(r => r.at !== null).sort((a, b) => a.at - b.at || a.id.localeCompare(b.id)); set(hint_, !real_().length && !live_ ? 'Sélectionne un passage, ou pointe un paragraphe.' : '');
  if (isBeside) {
    let i = 0; for (const r of L) { const c = cards.get(r.id); if (notes.children[i] !== c) { const a = document.activeElement, has = c.contains(a); notes.insertBefore(c, notes.children[i] || null); if (has) a.focus({ preventScroll: true }); } i++; }
    const base = pg.getBoundingClientRect().top, Y = L.map(r => rangeOf(r.at, r.at + r.quote.length).getClientRects()[0]?.top - base || 0), Hh = L.map(r => cards.get(r.id).offsetHeight), k = Math.max(0, L.findIndex(r => r.id === live_)), y = [...Y], G_ = 16;
    for (let j = k - 1; j >= 0; j--) y[j] = Math.min(y[j], y[j + 1] - Hh[j] - G_); const floor = plan.offsetTop; for (let j = 0, low = floor; j < y.length; j++) { y[j] = Math.max(y[j], low); low = y[j] + Hh[j] + G_; } L.forEach((r, j) => { r.y = y[j]; r.h = Hh[j]; css(cards.get(r.id), { top: y[j] }); }); pg.style.minHeight = L.length ? y.at(-1) + Hh.at(-1) + 'px' : '';
  } else { pg.style.minHeight = ''; for (const r of L) { const c = cards.get(r.id), b = blockAt(r.at); let at; if (/^(P|H\d|PRE|DL)$/.test(b.e.tagName)) at = b.e; else if (b.e.tagName === 'TR') at = b.e.closest('.wide'); else { at = b.last; while (at.parentNode !== b.e) at = at.parentNode; } while (at.nextSibling?.classList?.contains('rq') && at.nextSibling !== c && R_.find(x => x.id === at.nextSibling.dataset.id)?.at <= r.at) at = at.nextSibling; if (at.nextSibling !== c) { const a = document.activeElement, has = c.contains(a); at.after(c); if (has) a.focus({ preventScroll: true }); } css(c, { top: '' }); } }
  if (!pin.hidden && pin.b) pinTo(pin.b);
}
const hint_ = say('p', 'x', ''); hint_.id = 'phint'; phead.append(hint_);
function tint() { if (!CSS.highlights || !sheetOf) return; const on = [], off = []; for (const c of cards.values()) c.isHot = c.isConnected && c.matches(':hover,:focus-within'); for (const r of R_) if (r.at !== null && !r.isGone) (r.isOpen || cards.get(r.id)?.isHot ? on : off).push(rangeOf(r.at, r.at + r.quote.length)); CSS.highlights.set('passage', new Highlight(...off)); CSS.highlights.set('passage-on', new Highlight(...on)); for (const r of R_) cards.get(r.id)?.classList.toggle('hot', !!cards.get(r.id).isHot || !!r.isOpen); }
function reveal(c) { arrange(); requestAnimationFrame(() => { const a = ps.getBoundingClientRect(), b = c.getBoundingClientRect(); if (b.bottom > a.bottom - 44) ps.scrollTop += b.bottom - a.bottom + 44; else if (b.top < a.top + 24) ps.scrollTop += b.top - a.top - 24; }); }

/* a whole paragraph: « Commenter » stands beside the one under the pointer or under the keyboard */
function pinTo(b) {
  pin.b = b; pin.hidden = !b || !!live_; if (pin.hidden) return; const base = pg.getBoundingClientRect().top, r = b.e.getBoundingClientRect(); let y = r.top - base;
  if (isBeside) { const h = 22; for (const x of R_.filter(x => x.at !== null).sort((p, q) => p.y - q.y)) if (y < x.y + x.h && y + h > x.y - 2) y = x.y + x.h + 1; css(pin, { top: y, right: '' }); } else css(pin, { top: r.bottom - base - 2, left: 'auto', right: 0 });
}
const blockUnder = e => { const b = e.target.closest?.('.bl'); return b && blocks_.find(x => x.e === b); };
plan.addEventListener('pointerover', e => { if (e.buttons) return; const b = blockUnder(e); if (b && b !== pin.b) pinTo(b); }); ps.addEventListener('pointerleave', () => pinTo(blockUnder({ target: document.activeElement })));
pin.onclick = () => { const b = pin.b, s = b && trimmed(b.from, b.to); if (s) remarkOn(...s); };
plan.addEventListener('focusin', e => { const b = blockUnder(e); if (!b || e.target !== b.e) return; for (const x of blocks_) x.e.tabIndex = x === b ? 0 : -1; pinTo(b); });
/* a passage: selected, it is at once being commented */
let isPicking = false, clicks = 0, opening = 0; const chosen = () => { const s = getSelection(); return s.rangeCount && !s.isCollapsed ? spanOf(s.getRangeAt(0)) : null; };
ps.addEventListener('mousedown', e => { clicks = e.detail; });
ps.addEventListener('pointerdown', e => { clearTimeout(opening); isPicking = e.button === 0 && plan.contains(e.target) && !e.target.closest('.rq'); if (live_ && !e.target.closest('.rq')) { const y = e.target.getBoundingClientRect().top; closeCard(); if (e.target.isConnected && plan.contains(e.target)) ps.scrollTop += e.target.getBoundingClientRect().top - y; }   /* under the paragraph, the field that goes would pull the words away from the pointer */ if (isPicking) pin.hidden = true; });
addEventListener('pointerup', e => { if (!isPicking) return; isPicking = false; const { clientX: x, clientY: y } = e; opening = setTimeout(guard(() => { if (!sheetOf) return; const s = chosen(); if (s) return remarkOn(...s); const p = document.caretRangeFromPoint?.(x, y), b = p && bits.find(b => b.n === p.startContainer); if (!b) return; const at = b.at + p.startOffset, r = R_.find(r => r.at !== null && at >= r.at && at < r.at + r.quote.length && !r.isGone); if (r) editCard(r); }), clicks === 2 ? 300 : 0); });   // after two clicks a third may come, for the whole paragraph
/* by hand on the keyboard: up and down go from one paragraph to the next, right takes its words one by one, Enter comments */
plan.addEventListener('keydown', e => {
  const i = blocks_.findIndex(b => b.e === e.target); if (i < 0 || e.metaKey || e.ctrlKey || e.altKey) return; const b = blocks_[i], s = getSelection();
  if ((e.key === 'ArrowDown' || e.key === 'ArrowUp') && !e.shiftKey) { e.preventDefault(); e.stopPropagation(); s.removeAllRanges(); const n = blocks_[i + (e.key === 'ArrowDown' ? 1 : -1)]; if (n) { n.e.focus({ preventScroll: true }); n.e.scrollIntoView({ block: 'nearest' }); } }
  else if (e.key === 'ArrowRight' || e.key === 'ArrowLeft') { e.preventDefault(); const W_ = [...text_.slice(b.from, b.to).matchAll(/[\p{L}\p{N}][\p{L}\p{N}’'_./-]*/gu)].map(m => [b.from + m.index, b.from + m.index + m[0].replace(/[./-]+$/, '').length]); if (!W_.length) return; const d = e.key === 'ArrowRight' ? 1 : -1; let k = b.e.words; if (!k || !chosen()) k = [d > 0 ? -1 : W_.length, d > 0 ? -1 : W_.length]; const n = clamp(k[1] + d, 0, W_.length - 1); k = e.shiftKey && chosen() ? [k[0], n] : [n, n]; b.e.words = k; const [p, q] = [Math.min(...k), Math.max(...k)], r = rangeOf(W_[p][0], W_[q][1]); s.removeAllRanges(); s.addRange(r); }
  else if (e.key === 'Enter') { e.preventDefault(); const w = chosen() || trimmed(b.from, b.to); if (w) remarkOn(...w); }
});
/* From the shell. */
function plansCame(raw) { plans_ = STATE.plans(raw); plansAt = performance.now(); planShelf(); }
ROOMS.answers.plans = guard(plansCame); ROOMS.answers.kept = guard(raw => keptPlan(STATE.kept(raw))); ROOMS.answers.leave = guard(() => { if (sheetOf) { closeCard(); keepNow(); } });
/* ⌘C, here as from the button: what is seen. Nothing written yet, the words it is about, which were selected. */
pw.addEventListener('copy', guard(e => { const t = document.activeElement, r = t?.tagName === 'TEXTAREA' && R_.find(r => r.id === t.closest('.rq')?.dataset.id), w = r ? t.value ? t.value.slice(t.selectionStart, t.selectionEnd) : r.quote : getSelection().toString(); if (!w) return; e.preventDefault(); e.clipboardData.setData('text/plain', PASSAGE.plain(w)); }));
/* Laying the page out may change the size that is watched: on the next frame, never while it is being measured. */
let isAsked_ = false; new ResizeObserver(() => { if (isAsked_) return; isAsked_ = true; requestAnimationFrame(guard(() => { isAsked_ = false; arrange(); })); }).observe(ps); ps.style.scrollPadding = '26px 0 48px';
