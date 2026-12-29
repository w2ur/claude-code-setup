/* ---- the four places to read: tasks, documents, memory (memory.js), portrait ----
   Dusk (or mist, by day) comes down over the camp, the summit stays clear, and the text stands in it. One at a time.
   What waits is still said, at the top. */
const room = el('div'), ROOMS = {}, bar = el('nav'); room.id = 'room'; bar.id = 'bar'; bar.setAttribute('aria-label', 'Aller à');
const cp = el('button', 'foot'), tk = el('button', 'foot'), dk = el('button', 'foot'), mm = el('button', 'foot'), po = el('button', 'foot'), wt = el('button', 'foot'), DOORS = { taches: tk, documents: dk, memoire: mm, portrait: po, repondre: wt };
const gear = el('button', 'foot', '<svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linejoin="round" aria-hidden="true"><circle cx="10" cy="10" r="2.6"/><path d="M8.6 2h2.8l.4 2.2 1.5.7 1.9-1.2 2 2-1.2 1.9.7 1.5 2.2.4v2.8l-2.2.4-.7 1.5 1.2 1.9-2 2-1.9-1.2-1.5.7-.4 2.2H8.6l-.4-2.2-1.5-.7-1.9 1.2-2-2 1.2-1.9-.7-1.5-2.2-.4V8.6l2.2-.4.7-1.5-1.2-1.9 2-2 1.9 1.2 1.5-.7z"/></svg>');
cp.id = 'cp'; tk.id = 'tk'; dk.id = 'dk'; mm.id = 'mm'; po.id = 'po'; wt.id = 'wt'; gear.id = 'gear'; cp.textContent = 'camp'; gear.setAttribute('aria-label', gear.title = 'Réglages'); for (const b of [cp, gear]) { b.type = 'button'; b.tabIndex = 0; }
cp.onclick = () => { if (open) toggle(null); }; gear.onclick = () => post({ kind: 'settings' }); bar.append(cp, tk, dk, mm, po, wt, gear);
for (const [k, b] of Object.entries(DOORS)) { const r = ROOMS[k] = el('section', 'room'); r.id = 'r-' + k; r.tabIndex = -1; r.setAttribute('aria-label', { taches: 'Tâches', documents: 'Documents', memoire: 'Mémoire', portrait: 'Portrait', repondre: 'Répondre' }[k]); b.type = 'button'; b.tabIndex = 0; b.setAttribute('aria-expanded', 'false'); b.setAttribute('aria-controls', r.id); b.onclick = () => toggle(open === k ? null : k); room.append(r); }
let open = null, lastOpen = 0; const isLow = () => open === 'repondre';   // the view went down to the tents: the camp is still there
function toggle(k) {
  const was = open; if ((k === 'repondre') !== (was === 'repondre')) { lowKey = ''; hears(); movedAt = performance.now(); } open = k; lastOpen = performance.now(); ui.classList.toggle('in', !!k); ui.classList.toggle('low', k === 'repondre'); win.classList.toggle('low', k === 'repondre'); if (k) room.dataset.on = k;   // kept while it fades
  for (const [n, b] of Object.entries(DOORS)) { ROOMS[n].classList.toggle('on', n === k); b.setAttribute('aria-expanded', String(n === k)); }
  if (was === 'memoire') leaveMap(); if (was === 'taches') pressedAt = -1e9; 
  if (k === 'documents') { ask(find.value, true); (leafOf ? pback : find).focus({ preventScroll: true }); } else if (k === 'memoire') { recall(mfind.value, true); mfind.focus({ preventScroll: true }); if (document.activeElement !== mfind) mleaf.focus({ preventScroll: true }); } else if (k) ROOMS[k].focus({ preventScroll: true }); else if (was && (room.contains(document.activeElement) || document.activeElement === document.body)) (was === 'repondre' ? doorOf() : DOORS[was].disabled || DOORS[was].hidden ? dk : DOORS[was]).focus();
  words(clock());
}
addEventListener('keydown', e => {
  if (e.key === 'Escape') { if (!open) return show(null); if (open === 'documents' && leafOf) return leavePlan(); if (open === 'documents' && document.activeElement === find && find.value) { find.value = ''; return ask(''); } if (open === 'memoire') { if (document.activeElement === mfind && mfind.value) { mfind.value = ''; return recall(''); } if (picked) return shut(); } toggle(null); }
  else if ((open === 'documents' || open === 'memoire') && (e.key === 'ArrowDown' || e.key === 'ArrowUp')) { const [box, first] = open === 'memoire' ? [mrows, mfind] : [rowsEl, find], R = [...box.querySelectorAll('button')], i = R.indexOf(document.activeElement); if (i < 0 && document.activeElement !== first) return; e.preventDefault(); const n = i + (e.key === 'ArrowDown' ? 1 : -1); if (n < 0) first.focus(); else R[n]?.focus(); }
});
room.addEventListener('pointerdown', e => { if (e.target === room || e.target.classList.contains('room')) toggle(null); });
const plural = (n, one, many = one + 's') => `${n} ${n > 1 ? many : one}`, DAYF = new Intl.DateTimeFormat('fr-FR', { day: 'numeric', month: 'short' }), DAYY = new Intl.DateTimeFormat('fr-FR', { day: 'numeric', month: 'short', year: 'numeric' });
const dueWords = d => { const m = /^(\d{4})-(\d\d)-(\d\d)/.exec(d); return m ? DAYF.format(new Date(+m[1], m[2] - 1, +m[3])) : d; };
function dayWords(ms) { const d = new Date(ms), n = new Date(wall()), a = Math.round((new Date(n.getFullYear(), n.getMonth(), n.getDate()) - new Date(d.getFullYear(), d.getMonth(), d.getDate())) / 864e5); return a === 0 ? `aujourd’hui, ${d.getHours()} h ${String(d.getMinutes()).padStart(2, '0')}` : a === 1 ? 'hier' : a > 1 && a < 7 ? `il y a ${a} jours` : (d.getFullYear() === n.getFullYear() ? DAYF : DAYY).format(d); }
const button = (cls, text, go) => { const b = say('button', cls, text); b.type = 'button'; b.tabIndex = 0; b.onclick = go; return b; };

/* Copying: the text goes to the shell, which writes it for the system and answers. « Copié » is said on its word only; no answer in 2 s is a no. */
let copies = 0; const copying = new Map();
function copier(cls, label, aria, text) { const b = button(cls, label, () => { const id = ++copies; clearTimeout(b.back); rest(); b.id_ = id; copying.set(id, ok => { copying.delete(id); if (b.id_ !== id) return; set(b, ok ? 'Copié' : 'Pas copié'); b.setAttribute('aria-label', b.textContent); b.classList.add('told'); clearTimeout(b.back); b.back = setTimeout(guard(rest), 1600); }); setTimeout(guard(() => copying.get(id)?.(false)), 2000); post({ kind: 'copy', id, text }); }), rest = () => { set(b, label); b.setAttribute('aria-label', aria); b.classList.remove('told'); }; b.setAttribute('aria-label', aria); b.setAttribute('aria-live', 'polite'); return b; }
const copyCode = text => copier('go copy', 'Copier', 'Copier ce bloc', text);
/* The whole source. One cut short may end in the middle of a letter. */
const copyAll = (s, what) => { const text = s.text.replace(/^\uFEFF/, ''), l = s.isCut ? 'Copier le début' : `Copier ${what}`; return copier('go', l, l, s.isCut ? text.replace(/\uFFFD$/, '') : text); };

/* -- tasks -- */
const isDone = k => { const w = wish.get(k.id); if (w && (w.done === k.isDone || w.until < performance.now())) wish.delete(k.id); return wish.has(k.id) ? w.done : k.isDone; };   // a tick the shell does not confirm in 20 s comes back
const sift = el('nav'), tl = el('div'); sift.id = 'sift'; sift.setAttribute('aria-label', 'Choisir les tâches'); tl.id = 'tl'; ROOMS.taches.append(sift, tl); let isPressed = false; for (const e of [tl, sift]) e.addEventListener('pointerdown', () => { isPressed = true; }); for (const n of ['pointerup', 'pointercancel', 'blur']) addEventListener(n, () => { if (isPressed) setTimeout(guard(() => { isPressed = false; words(clock()); }), 0); });   // a list rebuilt under the finger loses the click
let whose = 'toi', which = null;
/* A text being selected is not rebuilt under the hand by what comes from outside, for a minute at most: what is shown must not grow old. Another filter is the owner's own word: it is shown at once. */
let pressedAt = -1e9; tl.addEventListener('pointerdown', () => { pressedAt = performance.now(); }); const isSelecting = () => { const s = getSelection(); return performance.now() - pressedAt < 6e4 && !s.isCollapsed && tl.contains(s.anchorNode); };
/* A link of a task's text. No `href`: the page never leaves, and a drag selects instead of carrying the link away. A click follows it at once; a press that moved was a selection.
   Where it leads is sent back as it was shown: the shell refuses when the task has changed since. */
function link(k, l) {
  const a = say('a', '', l.text), go = () => post({ kind: 'follow', task: k.id, start: l.start, target: l.target }); let from = null, isDragged = false; a.setAttribute('role', 'link'); a.tabIndex = 0; a.title = l.target; a.dataset.id = k.id;
  a.onpointerdown = e => { from = e; isDragged = false; a.removeAttribute('tabindex'); addEventListener('pointerup', () => { a.tabIndex = 0; }, { once: true }); };   // a drag that starts on what can take the focus selects nothing
  a.onpointermove = e => { if (from && e.buttons && Math.hypot(e.clientX - from.clientX, e.clientY - from.clientY) > 3) isDragged = true; };
  a.onclick = e => { if (e.detail > 1 || e.shiftKey || isDragged) return; go(); }; a.onkeydown = e => { if (e.key === 'Enter') e.preventDefault(); if (e.key === 'Enter' && !e.repeat) go(); };
  return a;
}
function linkedText(e, k) { let at = 0; for (const l of k.links) { e.append(k.text.slice(at, l.start), link(k, l)); at = l.end; } e.append(k.text.slice(at)); }
const CONTROLS = 'input,a,button';
let tickedAt = -1e9; const sunk = new Set();
const WHEN = [['Cochées', k => sunk.has(k.id)], ['En retard', k => k.dueInDays !== null && k.dueInDays < 0], ['Aujourd’hui', k => k.dueInDays === 0], ['Dans les sept jours', k => k.dueInDays > 0 && k.dueInDays <= 7], ['Plus tard', k => k.dueInDays > 7], ['Sans date', () => true]];
/* What never was on this Mac has no door. It comes back by itself with its data. */
function isLeftOut(k) { DOORS[k].hidden = st.absent.includes(k); if (DOORS[k].hidden && open === k) toggle(null); return DOORS[k].hidden; }
function tasks() {
  if (isLeftOut('taches')) return;
  const T = st.tasks, bad = st.unreadableTasks, unreadWords = `${bad} illisible${bad > 1 ? 's' : ''}`; if (!T) { set(tk, 'tâches : inconnu'); tk.setAttribute('aria-label', tk.textContent); tk.disabled = true; if (open === 'taches') { tl.at ??= tl.scrollTop; sift.key = tl.key = null; sift.replaceChildren(); tl.replaceChildren(say('p', 'x', 'tâches : inconnu')); } return; }
  const left = T.filter(k => !isDone(k)).length; tk.disabled = !T.length && !bad; if (open === 'taches' && tk.disabled) return toggle(null);
  set(tk, bad && !T.length ? `tâches, ${unreadWords}` : `tâches, ${left}` + (bad ? ` et ${unreadWords}` : '')); tk.setAttribute('aria-label', (left ? plural(left, 'tâche') : 'aucune tâche') + (bad ? `, ${unreadWords}` : '')); if (open !== 'taches') return;
  const of = w => T.filter(k => k.who === w), WHO = [['toi', 'pour toi'], ['Claude', 'pour Claude'], ...(of('inconnu').length ? [['inconnu', 'pour qui : inconnu']] : [])];
  if (which !== null && !T.some(k => (k.project || '') === which)) which = null; if (!of(whose).length && of('Claude').length + of('toi').length + of('inconnu').length && !of(whose).length) whose = WHO.find(([w]) => of(w).length)[0];
  const mine = of(whose), P = new Map(); for (const k of mine) if (!isDone(k)) P.set(k.project || '', (P.get(k.project || '') || 0) + 1); if (which !== null && !P.has(which) && mine.some(k => (k.project || '') === which)) P.set(which, 0); if (which !== null && !mine.some(k => (k.project || '') === which)) which = null;
  const n = w => of(w).filter(k => !isDone(k)).length, K = JSON.stringify([whose, which, WHO.map(([w]) => n(w)), [...P]]);
  if (sift.key !== K && !isPressed) {
    sift.key = K; const had = sift.contains(document.activeElement) ? document.activeElement.dataset.k : null, line = (k, label, count, on, go) => { const b = button('', '', () => { go(); tl.scrollTop = 0; words(clock()); }); b.dataset.k = k; b.append(say('span', '', label), say('i', '', String(count))); b.setAttribute('aria-pressed', String(on)); return b; };
    sift.replaceChildren(...WHO.map(([w, l]) => line('w' + w, l, n(w), whose === w, () => { whose = w; which = null; })), el('hr'), line('p', 'tous les projets', [...P.values()].reduce((a, b) => a + b, 0), which === null, () => { which = null; }), ...[...P].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).map(([p, c]) => line('p' + p, p || 'sans projet', c, which === p, () => { which = which === p ? null : p; })));
    if (had) [...sift.querySelectorAll('button')].find(b => b.dataset.k === had)?.focus({ preventScroll: true });
  }
  for (const k of T) if (!isDone(k)) sunk.delete(k.id); else if (performance.now() - tickedAt > 1500) sunk.add(k.id);   // ticked: struck where it stands, then at the bottom
  const seen_ = mine.filter(k => which === null || (k.project || '') === which), key = JSON.stringify([seen_.filter(k => sunk.has(k.id)).map(k => k.id), seen_.map(({ isDone, addedMsAgo, ...o }) => [o, addedMsAgo === null ? null : Math.floor(addedMsAgo / 864e5)]), bad, whose, which]), view = JSON.stringify([whose, which]);
  if (tl.key !== key && !isPressed && (tl.view !== view || !isSelecting())) {
    tl.key = key; tl.view = view; const at = tl.scrollTop, had = tl.contains(document.activeElement) ? [document.activeElement.dataset.id, [...(document.activeElement.closest('li')?.querySelectorAll(CONTROLS) || [])].indexOf(document.activeElement)] : null, rest = new Set(seen_), kids = [], wasAt = had ? [...tl.querySelectorAll('li')].findIndex(l => l.dataset.id === had[0]) : -1, wasSunk = !!had && !!tl.querySelector('.sunk [data-id="' + CSS.escape(had[0]) + '"]');
    const groups = WHEN.map(([title, is]) => { const G = [...rest].filter(is); G.forEach(k => rest.delete(k)); return [title, G]; }); groups.push(groups.shift());   // the ticked ones are taken first and stand last
    for (const [title, G_] of groups) {
      if (!G_.length) continue; const u = el('ul'); kids.push(say('h2', title === 'En retard' ? 'late' : '', title), u); u.classList.toggle('sunk', title === 'Cochées');
      for (const k of G_) {
        const li = el('li', '', '<div><input type="checkbox"><span></span></div><p><small></small></p><p class="said" role="status"></p>'), box = li.querySelector('input'), p = li.children[1]; box.dataset.id = k.id; box.tabIndex = 0; box.setAttribute('aria-label', k.text); linkedText(li.querySelector('span'), k); li.dataset.id = k.id;   // the box alone ticks: the text is there to be read, selected and followed
        const old = k.addedMsAgo === null ? '' : k.addedMsAgo >= 864e5 ? `notée il y a ${coarse(k.addedMsAgo)}` : 'notée aujourd’hui'; p.firstChild.textContent = [which === null ? k.project || '' : '', k.due && k.dueInDays !== 0 ? 'pour le ' + k.due.replace(/^en retard, /, '') : '', old, k.folder ? '' : 'dossier inconnu'].filter(Boolean).join(', ');
        box.onchange = () => { getSelection().removeAllRanges(); wish.set(k.id, { done: box.checked, until: performance.now() + 2e4 }); post({ kind: 'task', id: k.id, done: box.checked }); tickedAt = performance.now(); setTimeout(guard(() => words(clock())), 1600); words(clock()); };
        if (k.folder) { const b = button('go', k.project && k.folder !== k.project ? `Ouvrir une session dans ${k.folder}` : 'Ouvrir une session', () => { told = { id: k.id, text: 'La session s’ouvre dans Ghostty.', until: performance.now() + 6000 }; words(clock()); setTimeout(guard(() => words(clock())), 6100); post({ kind: 'start', task: k.id }); }); b.dataset.id = k.id; b.setAttribute('aria-label', `Ouvrir une session sur : ${k.text}`); p.append(b); }
        { const b = button(k.folder ? 'go else' : 'go', k.folder ? 'dans un autre dossier…' : 'Choisir où ouvrir une session…', () => post({ kind: 'choose', task: k.id })); b.dataset.id = k.id; b.setAttribute('aria-label', `Choisir le dossier d’une session sur : ${k.text}`); p.append(b); }
        u.append(li);
      }
    }
    if (!seen_.length) kids.push(say('p', 'x', 'Rien ici.')); if (bad) kids.push(say('p', 'x', bad > 1 ? `${bad} fiches n’ont pas pu être lues : la liste est incomplète.` : 'Une fiche n’a pas pu être lue : la liste est incomplète.'));
    tl.replaceChildren(...kids); tl.scrollTop = tl.at ?? at; tl.at = null; if (had) { const L = [...tl.querySelectorAll('li')], own = L.find(l => l.dataset.id === had[0]), isGone = own?.closest('.sunk') && !wasSunk, li = isGone ? L[wasAt] : own; (li?.querySelectorAll(CONTROLS)[isGone ? 0 : had[1]] || own?.querySelector('input'))?.focus({ preventScroll: true }); }   // the keyboard stays at its place, it does not run after the task
  }
  const by = new Map(seen_.map(k => [k.id, k])); for (const li of tl.querySelectorAll('li')) { const k = by.get(li.dataset.id); if (!k) continue; const v = isDone(k), box = li.querySelector('input'); if (box.checked !== v) box.checked = v; li.classList.toggle('done', v); set(li.lastChild, isTold(k.id) ? told.text : ''); }
}
const isTask = id => open === 'taches' && [...tl.querySelectorAll('li')].some(l => l.dataset.id === id);

/* -- documents -- */
const shelf = el('div'), find = el('input'), rowsEl = el('div'), leaf = el('article'); shelf.id = 'shelf'; rowsEl.id = 'rows'; leaf.id = 'leaf'; leaf.tabIndex = 0; find.type = 'text'; find.tabIndex = 0; find.spellcheck = false; find.maxLength = 200; find.autocomplete = 'off'; find.placeholder = 'Chercher un document'; find.setAttribute('aria-label', 'Chercher un document');
shelf.append(find, rowsEl); ROOMS.documents.append(shelf, leaf); const GROUPS = { sessions: 'Écrits par les sessions', projets: 'Projets', reglages: 'Réglages' }; let asked = null, askedAt = 0, answeredAt = 0, typing = 0, reading = null, view = null, sheet = null;
function ask(text, isFirst) { asked = text.trim(); askedAt = performance.now(); clearTimeout(typing); const mine = asked; typing = setTimeout(guard(() => post({ kind: 'documents', words: mine })), isFirst ? 0 : 140); if (isFirst && !view) rowsEl.replaceChildren(say('p', 'x', 'Je parcours les dossiers…')); setTimeout(guard(() => { if (asked === mine && answeredAt < askedAt && performance.now() - askedAt > 14e3) rowsEl.replaceChildren(say('p', 'x', 'documents : inconnu, aucune réponse.')); }), 15e3); }
find.oninput = () => ask(find.value);
const where = d => { const e = el('small'); e.append(say('span', '', d.place), say('i', '', `, ${dayWords(d.modifiedAt)}`)); return e; };
function shelve(v) {
  if (v && v.words !== asked) return; view = v; answeredAt = performance.now(); if (!v) return rowsEl.replaceChildren(say('p', 'x', 'documents : inconnu, réponse illisible.'));
  const inBox = pbox.contains(document.activeElement); if (inBox && !v.words) requestAnimationFrame(() => [...pbox.querySelectorAll('button')].find(b => b.dataset.id === pbox.had)?.focus({ preventScroll: true })); pbox.had = inBox ? document.activeElement.dataset.id : null; const had = rowsEl.contains(document.activeElement) ? document.activeElement.dataset.id : null, kids = [], isRecent = !v.words;
  const row = d => { const b = button('', '', () => read(d.id)); b.dataset.id = d.id; b.append(say('b', '', d.title), where(d)); b.title = d.id.split('/').pop(); b.setAttribute('aria-current', String(reading === d.id)); return b; };
  if (v.unread.length) kids.push(say('p', 'x bad', `Pas pu être parcouru : ${v.unread.join(', ')}.`));
  if (isRecent) kids.push(pbox); if (isRecent) for (const [g, title] of Object.entries(GROUPS)) { const R = v.rows.filter(d => d.group === g); if (R.length) kids.push(say('h2', '', title), ...R.map(row)); }
  else kids.push(say('p', 'x', v.found ? plural(v.found, 'document') + (v.found > v.rows.length ? `, les ${v.rows.length} premiers` : '') : 'Aucun document avec ces mots, ni dans le titre ni dans le chemin.'), ...v.rows.map(row));
  if (isRecent) kids.push(say('p', 'x', `Les plus récents. Une recherche en parcourt ${v.total}.`));
  const at = rowsEl.scrollTop, same = rowsEl.words === v.words; rowsEl.words = v.words; rowsEl.replaceChildren(...kids); rowsEl.scrollTop = same ? at : 0; if (had) [...rowsEl.querySelectorAll('button')].find(b => b.dataset.id === had)?.focus({ preventScroll: true });
}
let trail_ = [];
const isPlanRow = id => view?.rows.find(d => d.id === id && d.isPlan);
function read(id, isBack) { const p = planOf(id) || isPlanRow(id); if (p) return readPlan({ project: null, session: null, isGone: false, ...p }); if (!isBack && reading && reading !== id) trail_.push(reading); reading = id; sheet = null; const mine = id; post({ kind: 'read', document: id }); for (const b of rowsEl.querySelectorAll('button')) b.setAttribute('aria-current', String(b.dataset.id === id)); ROOMS.documents.classList.add('two'); setTimeout(guard(() => { if (reading === mine && sheet?.id !== mine) leaf.replaceChildren(say('p', 'x', 'Document : inconnu, aucune réponse.')); }), 8000); }
/* A link to another markdown file, from the folder of this one. A bare name, as memory notes write them, is looked for beside it. */
function linked(from, to) { if (/^[a-z][a-z0-9+.-]*:|^#|^\//i.test(to)) return null; let p; try { p = decodeURIComponent(to.replace(/[?#].*$/, '')); } catch { return null; } if (!/\.md$/i.test(p)) return null; const at = from.split('/').slice(0, -1); for (const x of p.split('/')) { if (x === '..') { if (!at.length) return null; at.pop(); } else if (x && x !== '.') at.push(x); } const id = at.join('/'); return () => read(id); }
function lay_(d) {
  if (d && d.id !== reading) return; sheet = d || { id: reading, why: 'La réponse n’a pas pu être lue.' }; const s = sheet, head = el('header'), kids = [head];
  head.append(say('p', 'x', [s.place, s.modifiedAt === null || s.modifiedAt === undefined ? '' : dayWords(s.modifiedAt)].filter(Boolean).join(', '))); if (trail_.length) head.append(button('go', 'Document précédent', () => read(trail_.pop(), true)));
  if (typeof s.text === 'string') head.append(...(s.text.trim() ? [copyAll(s, 'le document')] : []), button('go', 'Montrer dans le Finder', () => post({ kind: 'reveal', document: s.id }))); else kids.push(say('p', 'x', s.why || 'Ce document n’a pas pu être lu.'));
  if (s.isCut) kids.push(say('p', 'x bad', 'Document très long : seul le début est montré.'));
  if (typeof s.text === 'string') { let t; try { t = MD.build(s.text, { link: to => linked(s.id, to), copy: copyCode, glue: STATE.glue }); } catch (e) { t = document.createDocumentFragment(); t.append(say('p', 'x bad', 'Ce document n’a pas pu être affiché. Il s’ouvre depuis le Finder.')); } const first = t.firstElementChild; if (!s.text.trim()) kids.push(say('p', 'x', 'Document vide.')); if (!t.querySelector('.h1') && s.title && !(first && /^h\d$/.test(first.className))) kids.push(say('h3', 'h1', s.title)); kids.push(t); }
  leaf.replaceChildren(...kids); leaf.scrollTop = 0; if (open === 'documents' && document.activeElement !== find && (document.activeElement === document.body || ROOMS.documents.contains(document.activeElement))) leaf.focus({ preventScroll: true });
}

/* -- portrait -- */
const bust = el('canvas'), pl = el('div'); bust.id = 'bust'; bust.setAttribute('aria-hidden', 'true'); pl.id = 'pl'; pl.tabIndex = 0; ROOMS.portrait.append(bust, pl); let bustKey = '';
const VERB = { ajoute: 'À ajouter', retire: 'À retirer', change: 'À changer' };
/* The changes shown where they would fall, found as /portrait finds them: each in the text the ones before it leave, once and only once.
   A change is drawn in place only if the page then holds it whole and keeps its shape; if not it is told apart, in words. */
const LEAD = /^(?:\s*(?:[-*+]|\d{1,9}[.)])\s+(?:\[[ xX]\]\s+)?|#{1,6}\s+)/, WHY = { unread: ', mais le portrait n’a pas pu être lu', none: ', mais le passage n’est plus dans le portrait', twice: ', mais le passage s’y trouve deux fois', touched: ', sur un passage déjà changé par une autre proposition', plain: '' };
function proposed(text, sheets) {
  let P = [{ k: 'same', t: text || '' }]; const apart = [], SIGN = { del: ['\uE000', '\uE001'], ins: ['\uE002', '\uE003'] }, marked = Q => Q.map(p => p.k === 'same' ? p.t : SIGN[p.k][0] + p.t + SIGN[p.k][1]).join('');
  const shape = f => ['li', 'p', 'h3', 'h4', 'h5', 'h6', 'td', 'th', 'pre', 'dd', 'strong', 'em', 'code'].map(q => f.querySelectorAll(q).length).join(), whole = sheets.length ? shape(MD.build(P[0].t)) : '';
  const isDrawn = Q => { const f = MD.build(marked(Q)); return shape(f) === whole && !/[\uE000-\uE003]/.test(f.textContent) && ['del', 'ins'].every(k => { const L = [...f.querySelectorAll(k)]; return L.length === Q.filter(p => p.k === k).length && L.every(e => e.textContent.trim()); }); };
  // The text as /portrait would leave it after each one, those told apart and the added ones included: it says whether a change still applies.
  let after = text || '', left = 100; const add = c => { after = after.replace(/\n+$/, '') + '\n' + (c.after.startsWith('- ') ? '' : '- ') + c.after + '\n'; return 'plain'; };
  function applies(c) {
    if (c.kind === 'change') { const at = after.indexOf(c.before); if (at < 0) return 'none'; if (at !== after.lastIndexOf(c.before)) return 'twice'; after = after.slice(0, at) + c.after + after.slice(at + c.before.length); return null; }
    const L = after.split('\n'), at = L.flatMap((l, i) => l.trimEnd() === c.before ? [i] : []); if (at.length !== 1) return at.length ? 'twice' : 'none'; L.splice(at[0], 1); after = L.join('\n'); return null;
  }
  // each one drawn builds the page again: past a hundred, the rest is told apart
  const why = c => { if (c.kind === 'ajoute') return add(c); if (text === null) return 'unread'; const no = applies(c); if (no) return no; if (left-- <= 0) return 'plain'; const w = place(c); return w === 'none' || w === 'twice' ? 'touched' : w; };
  function place(c) {
    const now = P.filter(p => p.k !== 'del').map(p => p.t).join(''); let at, n = 0;
    if (c.kind === 'change') { at = now.indexOf(c.before); n = at < 0 ? 0 : at === now.lastIndexOf(c.before) ? 1 : 2; }
    else { let i = 0; for (const l of now.split('\n')) { if (l.trimEnd() === c.before) { if (!n++) at = i; } i += l.length + 1; } }
    if (!n) return 'none'; if (n > 1) return 'twice'; let i = 0, j = 0; for (; j < P.length; j++) { if (P[j].k === 'del') continue; if (at < i + P[j].t.length) break; i += P[j].t.length; }
    const p = P[j], from = at - i, to = from + c.before.length; if (!p || p.k !== 'same' || to > p.t.length) return 'touched';
    const isFirst = at === 0 || now[at - 1] === '\n', m = isFirst ? LEAD.exec(c.before)?.[0] || '' : '', lead = c.kind === 'retire' || c.after.startsWith(m) ? m : '';
    const Q = [...P.slice(0, j), { k: 'same', t: p.t.slice(0, from) + lead }, { k: 'del', t: c.before.slice(lead.length) }, ...(c.after ? [{ k: 'ins', t: c.after.slice(lead.length) }] : []), { k: 'same', t: p.t.slice(to) }, ...P.slice(j + 1)];
    if (!isDrawn(Q)) return 'plain'; P = Q; return null;
  }
  for (const s of sheets) for (const c of s.changes) { const w = why(c); if (w) apart.push({ ...c, why: w }); }
  return [marked(P), apart];
}
function portrait() {
  if (isLeftOut('portrait')) return;
  const P = st.portrait, S_ = P && P.sheets, n = S_ ? S_.reduce((a, s) => a + s.changes.length, 0) : 0, odd = S_ ? S_.filter(s => s.notes.length).length : 0, isKnown = !!P && P.text !== null;
  set(po, !P ? 'portrait : inconnu' : !S_ ? 'portrait, propositions : inconnu' : isKnown ? 'portrait' + (n ? `, ${n}` : odd ? `, ${plural(odd, 'fiche')} à voir` : '') : 'portrait : inconnu'); po.setAttribute('aria-label', po.title = isKnown && n ? `portrait, ${plural(n, 'proposition')}` : po.textContent); po.disabled = !P; if (!P) { if (open === 'portrait') { pl.at ??= pl.scrollTop; pl.key = null; pl.replaceChildren(say('p', 'x', 'portrait : inconnu')); drawBust(null); } return; } if (open !== 'portrait') return;
  const k = JSON.stringify(P); if (pl.key !== k) {
    pl.key = k; const kids = [], at = pl.scrollTop, days = [...new Set((S_ || []).filter(s => s.changes.length).map(s => dueWords(s.date)))].join(', ');
    const note = !S_ ? 'Propositions : inconnu, leur dossier n’a pas pu être lu.' : n ? `${plural(n, 'proposition')} du ${days}. Pour répondre : /portrait\u00a0tout` : odd ? `${plural(odd, 'fiche')} à voir.` : 'Aucune proposition en attente.', stamp = P.modifiedAt && dayWords(P.modifiedAt); kids.push(say('p', 'x' + (n ? ' call' : ''), (stamp ? `Écrit ${/^(hier|aujourd|il)/.test(stamp) ? '' : 'le '}${stamp.replace(/\.$/, '')}. ` : '') + note));
    if (!isKnown) kids.push(say('h3', 'h1', 'inconnu'), say('p', '', 'Le portrait n’a pas pu être lu.')); const [T, apart] = proposed(P.text, S_ || []);
    if (apart.length) { const u = el('ul', 'new'); for (const c of apart) { const li = el('li'); if (c.kind !== 'ajoute') li.append(`${VERB[c.kind]}${WHY[c.why]} : `); if (c.before) li.append(say('del', '', c.before), ' '); if (c.after) li.append(say('ins', '', c.after)); if (c.source) li.append(say('small', '', c.source)); u.append(li); } kids.push(say('h4', 'h2', apart.every(c => c.kind === 'ajoute') ? 'Proposé en plus' : 'Proposé à part'), u); }
    for (const s of S_ || []) for (const x of s.notes) kids.push(say('p', 'x', `Fiche du ${dueWords(s.date)} : ${x}`));
    const page = MD.build(T, { glue: STATE.glue }); if (apart.length) { const first = page.querySelector('.h1'); first?.remove(); pl.replaceChildren(kids.shift(), ...(first ? [first] : []), ...kids, page); } else pl.replaceChildren(...kids, page); pl.scrollTop = pl.at ?? at; pl.at = null;
  }
  drawBust(isKnown ? P.text : null);
}
/* A person seen from behind, the face just lost, looking at the mountain, made of the portrait's own words. The outline is swollen
   into a relief, and the relief is lit from the left and a little from above, like the rocks: the words are the grain of the picture. */
const FIGURE = [[.002, .060], [-.060, .056, -.104, .100, -.106, .172], [-.107, .215, -.099, .250, -.084, .280], [-.079, .298, -.080, .318, -.082, .336], [-.096, .338, -.107, .348, -.109, .364], [-.114, .390, -.160, .410, -.212, .430], [-.290, .460, -.328, .508, -.344, .600], [-.362, .720, -.372, .860, -.380, 1.02], [.350, 1.02, .350, 1.02, .350, 1.02], [.344, .860, .334, .720, .318, .604], [.300, .520, .262, .468, .196, .438], [.150, .418, .114, .396, .110, .366], [.108, .350, .098, .342, .084, .340], [.081, .333, .083, .325, .087, .317], [.099, .299, .107, .281, .109, .262], [.110, .250, .117, .243, .1165, .232], [.116, .222, .109, .214, .111, .200], [.114, .186, .114, .172, .111, .158], [.101, .092, .058, .056, .002, .060]];
function drawBust(text) {
  const w = Math.round(bust.clientWidth), h = Math.round(bust.clientHeight), day = set_?.day, k = [w, h, D, day, text].join('|'); if (!w || !h || k === bustKey) return; bustKey = k;
  bust.width = Math.round(w * D); bust.height = Math.round(h * D); const g = bust.getContext('2d'), V = h, X = w * .47, body = z => { const p = new Path2D(); FIGURE.forEach((c, i) => { const q = c.map((v, j) => j % 2 ? v * V * z : (v * V + X) * z); if (i) p.bezierCurveTo(...q); else p.moveTo(...q); }); p.closePath(); return p; };
  // the relief, on a small grid: the outline blurred twice, wide for the volume, narrow for the edge
  const z = 150 / h, gw = Math.ceil(w * z), gh = 150, m = document.createElement('canvas'); m.width = gw; m.height = gh; const mg = m.getContext('2d', { willReadFrequently: true }); mg.fill(body(z)); const px = mg.getImageData(0, 0, gw, gh).data, mask = new Float32Array(gw * gh); for (let i = 0; i < mask.length; i++) mask[i] = px[i * 4 + 3] / 255;
  const blur = (src, r) => { let a = src; for (let n = 0; n < 3; n++) for (const [dx, len, dy, lines] of [[1, gw, gw, gh], [gw, gh, 1, gw]]) { const b = new Float32Array(a.length); for (let l = 0; l < lines; l++) { let sum = 0; const at = i => a[l * dy + Math.min(len - 1, Math.max(0, i)) * dx]; for (let i = -r; i <= r; i++) sum += at(i); for (let i = 0; i < len; i++) { b[l * dy + i * dx] = sum / (2 * r + 1); sum += at(i + r + 1) - at(i - r); } } a = b; } return a; };
  const big = blur(mask, 9), fine = blur(mask, 2), slope = (F, x, y) => { const i = clamp(Math.round(y * z), 1, gh - 2) * gw + clamp(Math.round(x * z), 1, gw - 2); return [(F[i + 1] - F[i - 1]), (F[i + gw] - F[i - gw])]; };
  const smooth = (a, b, x) => { const t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t); }, spot = (u, v, a, b, r, s) => Math.exp(-((u - a) ** 2) / (r * r) - ((v - b) ** 2) / (s * s));
  function light(x, y) {
    const u = (x - X) / V, v = y / V, [ax, ay] = slope(big, x, y), [bx, by] = slope(fine, x, y); let L = .055 + 9.5 * Math.max(0, ax * .90 + ay * .46) + 1.9 * Math.max(0, bx * .95 + by * .30) + .7 * Math.max(0, -bx);
    const isHair = 1 - smooth(-.004, .012, v - (.292 - .085 * smooth(.02, .07, u))), strand = .5 + .5 * Math.sin((u + .3 * (v - .06)) * 260 + Math.sin(v * 60) * 1.4); L *= 1 - isHair * (.46 - .34 * strand);
    L += .34 * spot(u, v, .047, .222, .009, .023) - .20 * spot(u, v, .060, .228, .008, .020);                                       // the ear, and the hollow behind it
    const collar = .347 + 1.3 * u * u, d = v - collar; if (Math.abs(u) < .108) L += .42 * Math.exp(-((d / .0055) ** 2)) * smooth(.10, -.10, u) - .5 * L * Math.exp(-(((d + .014) / .010) ** 2));   // the collar
    const seam = Math.abs(u + .012 + .02 * (v - .4)); if (v > .40) L += .05 * Math.exp(-((seam / .004) ** 2)); const fold = Math.sin((u * 1.5 + v * .8) * 24 + Math.sin(v * 15) * 1.1); if (v > .42) L *= 1 + .26 * fold * smooth(.42, .56, v);
    return clamp(L);
  }
  g.setTransform(D, 0, 0, D, 0, 0); g.clearRect(0, 0, w, h); const path = body(1); g.save(); g.fillStyle = day ? 'rgba(20,20,20,.94)' : 'rgba(6,6,6,.90)'; g.fill(path); g.clip(path);
  const fs = clamp(h / 92, 5.4, 9), lh = fs * 1.06; g.font = `600 ${fs}px -apple-system, "SF Pro Text", system-ui, sans-serif`; g.textBaseline = 'middle';
  const flow = (text === null ? 'inconnu' : text.replace(/^#+\s*/gm, '').replace(/^[-*] /gm, '').replace(/[*_`]/g, '').replace(/\s+/g, ' ').trim()) + ' ', wd = new Map(), size = c => { let x = wd.get(c); if (x === undefined) wd.set(c, x = g.measureText(c).width * (c === ' ' ? .8 : .97)); return x; }; let i = 0;
  for (let y = lh * .5; y < h; y += lh) { const row = Math.round(clamp(y * z, 0, gh - 1)) * gw; let a = 0, b = gw - 1; while (a < gw && mask[row + a] < .3) a++; while (b > a && mask[row + b] < .3) b--; if (a >= b) continue;
    for (let x = a / z - fs; x < (b + 1) / z;) { const c = flow[i++ % flow.length], q = size(c); if (c !== ' ') { const L = light(x + q / 2, y) * (text === null ? .4 : 1), A = Math.pow(L, .82); if (A > .035) { g.fillStyle = `rgba(244,243,239,${A.toFixed(3)})`; g.fillText(c, x, y); } } x += q; } }
  g.restore();
}

function rooms(U) {
  tasks(); planShelf(); set(mm, 'mémoire'); portrait(); chart(); answering(); cp.setAttribute('aria-pressed', String(!open));
  // what waits is said in every place, at the right
  const W_ = queue(), odd = st.sessions.filter(s => s.state === 'inconnu').length, L = [W_.length > 1 ? `${W_.length} sessions attendent` : '', odd ? `${plural(odd, 'session')} : état inconnu` : '', W_.length === 1 ? `attend : ${W_[0].name}` : ''].filter(Boolean); set(wt, U ? 'sessions : inconnu' : L.join(', ')); wt.hidden = !wt.textContent; wt.title = wt.textContent; wt.classList.toggle('w', W_.length > 0 && !U);
  wt.setAttribute('aria-label', wt.textContent + (nextAsk() ? '. Répondre' : open ? '. Revenir au camp' : W_.length ? '. Aller au terminal' : ''));
}
/* the longest wait first */
const queue = () => st.sessions.filter(s => s.state === 'attend').sort((a, b) => (b.sinceMs || 0) - (a.sinceMs || 0));
wt.onclick = () => { if (isMoving_()) return; const n = nextAsk(); if (n) answerTo(n.id); else if (open) toggle(null); else if (queue()[0]?.isReal) go(queue()[0]); };
/* Asked for by the menu of the window. */
function place(k) {
  if (k === 'camp') { if (open) toggle(null); return; }
  if (k === 'chercher') { if (open !== 'memoire' && open !== 'documents') toggle('documents'); if (open === 'documents' && leafOf) leavePlan(); const f = open === 'memoire' ? mfind : find; f.focus({ preventScroll: true }); f.select(); return; }
  if (k !== 'repondre' && Object.hasOwn(DOORS, k) && !DOORS[k].disabled && !DOORS[k].hidden && open !== k) toggle(k);
}
ROOMS.answers = { place: guard(place), moved: guard(() => { if (open === 'documents') ask(find.value, true); else if (open === 'memoire') recall(mfind.value, true); }), copied: guard((id, ok) => copying.get(id)?.(ok === true)), documents: guard(raw => shelve(STATE.documents(raw))), memory: guard(raw => remember(STATE.memory(raw))), page: guard(raw => { const d = STATE.page(raw); if (leafOf && raw?.id === leafOf.id) return layPlan(d); if (d?.plan) { if (open === 'documents' && reading === d.id) { reading = trail_.pop() ?? null; readPlan({ ...d.plan, isHere: true }); layPlan(d); } return; } if (d || open !== 'memoire') lay_(d); if (d || open === 'memoire') layNote(d); }) };
