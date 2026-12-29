/* ---- the memory ----
   The camp is seen from the side, the memory from above: a map, a massif for each project, a mark for each note, a dotted path for each link.
   map.js makes the country; here it is drawn, searched and walked. Drawn only when something changes: a map that rests costs nothing.
   The list on the left names the notes, and a note those it is linked with, for the keyboard and for whoever does not see the map. */
const KINDS = { project: ['Projets', '▲'], feedback: ['Façons de travailler', '●'], reference: ['Repères', '■'], user: ['Toi', '◆'], none: ['Genre inconnu', '○'] }, LISTED = 60;
const mcv = el('canvas'), mside = el('div'), mshelf = el('div'), mfind = el('input'), kindsEl = el('div'), mrows = el('div'), mleaf = el('article');
mcv.id = 'map'; mcv.setAttribute('aria-hidden', 'true'); mside.id = 'mside'; mshelf.id = 'mshelf'; kindsEl.id = 'kinds'; mrows.id = 'mrows'; mleaf.id = 'mleaf'; mleaf.tabIndex = 0; mleaf.hidden = true;
mfind.type = 'text'; mfind.tabIndex = 0; mfind.spellcheck = false; mfind.maxLength = 200; mfind.autocomplete = 'off'; mfind.placeholder = 'Chercher dans la mémoire'; mfind.setAttribute('aria-label', 'Chercher dans la mémoire');
const lostEl = say('p', 'x bad', 'La carte n’a pas pu être dessinée.'); lostEl.hidden = true; mshelf.append(mfind, kindsEl, lostEl, mrows); mside.append(mshelf); ROOMS.memoire.append(mcv, mside, mleaf);
const fold = s => s.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase(), noteKey = s => fold(s).replace(/_/g, '-'), folderOf = id => id.slice(0, id.lastIndexOf('/') + 1);

/* -- what the shell answers -- */
let mem = null, country = null, found = new Set(), kindOn = null, mAsked = null, mAskedAt = 0, mAnsweredAt = 0, mTyping = 0;
let picked = null, over = null, page_ = null, mTrail = [];   // picked: the id of the note being read; over: the one under the pointer
function recall(text, isFirst) {
  mAsked = text.trim(); mAskedAt = performance.now(); clearTimeout(mTyping); const mine = mAsked; mTyping = setTimeout(guard(() => post({ kind: 'memory', words: mine })), isFirst ? 0 : 140);
  if (!mem) mrows.replaceChildren(say('p', 'x', 'Je lis la mémoire…'));
  setTimeout(guard(() => { if (mAsked === mine && mAnsweredAt < mAskedAt && performance.now() - mAskedAt > 14e3) forget('mémoire : inconnu, aucune réponse.'); }), 15e3);
}
mfind.oninput = () => recall(mfind.value);
/* Not known any more: an old map would pass for the present one. */
function forget(why) { mem = country = null; found = new Set(); over = null; if (picked) shut(); kindsEl.replaceChildren(); mrows.replaceChildren(say('p', 'x', why)); survey++; wantedKey = null; draw_(); }
function remember(v) {
  if (v && v.words !== mAsked) return; mAnsweredAt = performance.now(); if (!v) return forget('mémoire : inconnu, réponse illisible.');
  const day = new Date(wall()).toDateString(), whole = day + JSON.stringify(v), key = JSON.stringify(v.notes.map(n => [n.id, n.place, n.links])), isNew = key !== wantedKey; if (!isNew && whole === mem?.whole) return; const had = mem?.words ?? '', isNextDay = !!mem && mem.day !== day;
  mem = v; mem.whole = whole; mem.day = day; if (isNew) country = null; mem.byId = new Map(v.notes.map(n => [n.id, n])); found = new Set(v.found); mem.named = new Map();
  for (const n of v.notes) { const k = folderOf(n.id) + noteKey(n.id.slice(folderOf(n.id).length, -3)); if (!mem.named.has(k)) mem.named.set(k, n.id); }
  for (const n of v.notes) if (n.name) { const k = folderOf(n.id) + noteKey(n.name); if (!mem.named.has(k)) mem.named.set(k, n.id); }
  if (kindOn && !v.notes.some(n => kindOf(n) === kindOn)) kindOn = null; if (over && !mem.byId.has(over)) over = null;
  if (picked && page_ && (isNextDay || page_.modifiedAt !== mem.byId.get(picked)?.modifiedAt)) post({ kind: 'read', document: picked });   // rewritten or gone while it was open
  if (v.words !== had) isWalked = false; shelveNotes(); if (isNew) return raise(key); if (v.words !== had) reach(); draw_();
}
const kindOf = n => n.kind || 'none', isShown = n => found.has(n.id) && (!kindOn || kindOf(n) === kindOn), rank = () => mem.found.map(id => mem.byId.get(id)).filter(n => n && isShown(n));

/* -- the list -- */
function shelveNotes() {
  const hadKind = kindsEl.contains(document.activeElement) ? document.activeElement.dataset.k : null, had = mrows.contains(document.activeElement) ? document.activeElement.dataset.id : null;
  kindsEl.replaceChildren(...Object.entries(KINDS).filter(([k]) => mem.notes.some(n => kindOf(n) === k)).map(([k, [label, mark]]) => {
    const b = button('', '', () => { kindOn = kindOn === k ? null : k; mrows.scrollTop = 0; shelveNotes(); if (!picked) reach(); draw_(); }), i = say('i', 'm', mark); i.setAttribute('aria-hidden', 'true');
    b.dataset.k = k; b.append(i, say('span', '', label), say('i', '', String(mem.notes.filter(n => kindOf(n) === k).length))); b.setAttribute('aria-pressed', String(kindOn === k)); return b; }));
  const L_ = rank(), kids = [];
  if (mem.unread.length) kids.push(say('p', 'x bad', `Pas pu être lu en entier : ${mem.unread.join(', ')}.`));
  if (mem.words) kids.push(say('p', 'x', L_.length ? plural(L_.length, 'note') + (L_.length > LISTED ? `, les ${LISTED} premières` : '') : mem.found.length ? 'Aucune note de ce genre avec ces mots.' : 'Aucune note avec ces mots.')); else kids.push(mem.notes.length ? say('h2', '', 'Dernières écrites') : say('p', 'x', 'Aucune note.'));
  for (const n of L_.slice(0, LISTED)) { const b = button('', '', () => pick(n.id)), s = el('small'); b.dataset.id = n.id; s.append(say('span', '', n.place), say('i', '', `, ${dayWords(n.modifiedAt)}`)); b.append(say('b', '', n.title), s); if (n.about) b.title = n.about; b.setAttribute('aria-current', String(n.id === picked)); point(b, n.id); kids.push(b); }
  if (!mem.words && L_.length > LISTED) kids.push(say('p', 'x', `Les ${LISTED} dernières. Une recherche parcourt les ${mem.notes.length}.`));
  const at = mrows.scrollTop, same = mrows.words === mem.words; mrows.words = mem.words; mrows.replaceChildren(...kids); mrows.scrollTop = same ? at : 0;
  if (hadKind) [...kindsEl.children].find(b => b.dataset.k === hadKind)?.focus({ preventScroll: true }); if (had) [...mrows.querySelectorAll('button')].find(b => b.dataset.id === had)?.focus({ preventScroll: true });
}
/* A line that names a note shows it on the map. */
function point(b, id) { b.onpointerenter = () => { over = id; draw_(); }; b.onpointerleave = () => { if (over === id) { over = null; draw_(); } }; b.onfocus = () => { if (b.matches(':focus-visible')) b.onpointerenter(); }; b.onblur = b.onpointerleave; }

/* -- a note -- */
const noteAt = id => country?.world.by.get(id), linkedTo = (from, to) => { const name = STATE.noteNamed(to), id = name && mem?.named.get(folderOf(from) + noteKey(name)); return id ? () => pick(id) : null; };
function pick(id, isBack) {
  if (!isBack && picked && picked !== id) mTrail.push(picked); picked = id; page_ = null; over = null; mleaf.hidden = false; ROOMS.memoire.classList.add('two'); const mine = id; post({ kind: 'read', document: id });
  for (const b of mrows.querySelectorAll('button')) b.setAttribute('aria-current', String(b.dataset.id === id));
  setTimeout(guard(() => { if (picked === mine && page_?.id !== mine) layNote({ id: mine, why: 'Note : inconnu, aucune réponse.' }); }), 8000);
  look(); draw_();
}
/* Back to the whole map, and the keyboard to the line the note was opened from. */
function shut() { const id = picked, was = mleaf.contains(document.activeElement) || document.activeElement === document.body; picked = page_ = null; mTrail = []; mleaf.hidden = true; mleaf.replaceChildren(); ROOMS.memoire.classList.remove('two'); const R = [...mrows.querySelectorAll('button')]; for (const b of R) b.setAttribute('aria-current', 'false'); if (was && open === 'memoire') (R.find(b => b.dataset.id === id) || mfind).focus({ preventScroll: true }); reach(); draw_(); }
function layNote(d) {
  if (!picked || d && d.id !== picked) return; const isAgain = !!page_ && page_.id === picked && typeof page_.text === 'string', at = mleaf.scrollTop, wasIn = mleaf.contains(document.activeElement), s = page_ = d || { id: picked, why: 'La réponse n’a pas pu être lue.' }, n = mem?.byId.get(s.id), head = el('header'), kids = [head], when = s.modifiedAt ?? n?.modifiedAt, place = s.place || n?.place;
  head.append(say('p', 'x', [place, when === undefined || when === null ? '' : dayWords(when)].filter(Boolean).join(', '))); if (mTrail.length) head.append(button('go', 'Note précédente', () => pick(mTrail.pop(), true)));
  if (typeof s.text === 'string') head.append(...(s.text.trim() ? [copyAll(s, 'la note')] : []), button('go', 'Montrer dans le Finder', () => post({ kind: 'reveal', document: s.id }))); head.append(button('go', 'Fermer', () => shut()));
  const title = n?.title || s.title; if (title) kids.push(say('h3', 'h1', title)); if (n?.about) kids.push(say('p', 'about', n.about));
  if (typeof s.text !== 'string') kids.push(say('p', 'x bad', s.why || 'Cette note n’a pas pu être lue.')); if (s.isCut) kids.push(say('p', 'x bad', 'Note très longue : seul le début est montré.'));
  if (typeof s.text === 'string') { const text = s.text.replace(/^\uFEFF?---[ \t]*\r?\n(?=[\w-]+[ \t]*:)(?:[\s\S]*?\r?\n)?---[ \t]*(?:\r?\n|$)/, ''); let t; try { t = MD.build(text, { link: to => linkedTo(s.id, to), copy: copyCode, glue: STATE.glue }); } catch (e) { t = say('p', 'x bad', 'Cette note n’a pas pu être affichée. Elle s’ouvre depuis le Finder.'); } if (!text.trim()) kids.push(say('p', 'x', 'Note vide.')); kids.push(t); }
  kids.push(el('div', 'nearby')); mleaf.replaceChildren(...kids); layNear(); mleaf.scrollTop = isAgain ? at : 0;   // read again: it stays where it was
  if (isAgain ? wasIn : open === 'memoire' && document.activeElement !== mfind && (document.activeElement === document.body || ROOMS.memoire.contains(document.activeElement))) mleaf.focus({ preventScroll: true });
}
/* Apart from the text: a new map changes what is linked, not what is being read. */
function layNear() {
  const box = mleaf.querySelector('.nearby'); if (!box || !mem) return; const kids = [], had = box.contains(document.activeElement) ? document.activeElement.dataset.id : null;
  const near = [...noteAt(picked)?.near || []].map(m => mem.byId.get(m.id)).filter(Boolean).sort((a, b) => b.modifiedAt - a.modifiedAt);
  if (near.length) { const u = el('ul', 'near'); for (const m of near) { const li = el('li'), b = button('to', m.title, () => pick(m.id)); b.dataset.id = m.id; point(b, m.id); li.append(b); u.append(li); } kids.push(say('h4', 'h2', 'Notes liées'), u); }
  box.replaceChildren(...kids); if (had) ([...box.querySelectorAll('button')].find(b => b.dataset.id === had) || mleaf).focus({ preventScroll: true });
}

/* -- the country: made once for the same notes, in steps, so that the scene is not held for all of it at once -- */
let wantedKey = null, survey = 0, isWalked = false, cam = null,   // isWalked: moved by hand since it was last framed, so it is left there
   flight = null, isDue = false, mDrawn = '', mSize = '';
function raise(key) {
  wantedKey = key; const mine = ++survey, notes = mem.notes.map(n => ({ id: n.id, place: n.place, links: n.links })), next = f => setTimeout(guard(() => { if (mine !== survey || !mem) return; try { f(); } catch (e) { lose(e); } }), 0);
  next(() => { const world = MAP.world(notes); next(() => { const relief = MAP.relief(world), lines = [], levels = []; for (let v = .3, i = 0; v < 14; v += i < 10 ? .3 : .5, i++) levels.push([v, i % 4 === 0]);
    const some = () => { const t = performance.now(); while (levels.length && performance.now() - t < 40) { const [v, isBig] = levels.shift(); lines.push([MAP.contours(relief, v), isBig]); } if (levels.length) return next(some);
      country = { key, world, relief, lines, ground: null }; lostEl.hidden = true; if (picked && page_) layNear(); if (!cam || !isWalked) { cam = flight = null; look(); } draw_(); }; next(some); }); });
}
/* A map that cannot be drawn takes nothing else down: the list still answers. */
function lose(e) { country = null; wantedKey = null; flight = null; mcv.width = mcv.height = 0; report('carte : ' + String(e?.message || e).slice(0, 180)); lostEl.hidden = false; }

/* -- where it is looked at from: cam is the point of the country at the top left of the window, and the scale -- */
const freeMap = () => { const l = mside.offsetWidth, r = mleaf.offsetWidth || 20; return [l, 56, Math.max(80, W - l - r), H - 76]; };
function around(N, m, max) { const [x, y, w, h] = freeMap(), X = N.map(n => n.x), Y = N.map(n => n.y), x0 = Math.min(...X) - m, x1 = Math.max(...X) + m, y0 = Math.min(...Y) - m, y1 = Math.max(...Y) + m, z = Math.min(w / (x1 - x0), h / (y1 - y0), max); return { z, x: (x0 + x1) / 2 - (x + w / 2) / z, y: (y0 + y1) / 2 - (y + h / 2) / z }; }
/* The whole country, or what the search and the kind leave of it. */
function reach() { isWalked = false; if (!country) return; const all = country.world.notes, N = all.filter(n => isShown(mem.byId.get(n.id))); go_(!all.length ? { z: 1, x: -W / 2, y: -H / 2 } : N.length && N.length < all.length && mem.words ? around(N, 90, 2) : around(all, 50, 9)); }
/* The note being read and those around it, else the country. */
function look() { const n = noteAt(picked); if (n) go_(around([n, ...n.near], 90, 2.1)); else reach(); }
function go_(to) { isWalked = false; if (!cam || mq.matches || DEMO?.frozen) { cam = to; flight = null; return draw_(); } flight = { from: cam, to, at: performance.now() }; draw_(); }
function fly(t) { const k = clamp((t - flight.at) / 620), e = 1 - (1 - k) ** 3, a = flight.from, b = flight.to, z = a.z * (b.z / a.z) ** e, mid = c => [c.x + W / 2 / c.z, c.y + H / 2 / c.z], p = mid(a), q = mid(b); cam = k === 1 ? b : { z, x: p[0] + (q[0] - p[0]) * e - W / 2 / z, y: p[1] + (q[1] - p[1]) * e - H / 2 / z }; if (k === 1) flight = null; }

/* -- drawn -- */
function draw_() { if (isDue || open !== 'memoire') return; isDue = true; requestAnimationFrame(guard(t => { isDue = false; if (open !== 'memoire') return; try { if (flight) fly(Math.max(t, flight.at)); paint(); } catch (e) { lose(e); } if (flight) draw_(); })); }
/* From rooms(), each second and at each change of size, density or theme. */
function chart() {
  if (open === 'memoire' && performance.now() - Math.max(mAskedAt, mAnsweredAt) > 6e4) recall(mfind.value);   // left open, it must not age in silence
  const k = [W, H, D, set_?.day].join(), size = W + 'x' + H; if (open !== 'memoire' || k === mDrawn) return; mDrawn = k; if (size !== mSize) { mSize = size; cam = null; look(); } draw_(); }
const FACE = '-apple-system,BlinkMacSystemFont,"SF Pro Text",sans-serif', cutTitle = (t, n) => t.length > n ? t.slice(0, n).replace(/\s+\S*$/, '') + '…' : t;
function mark(g, kind, x, y, s) {
  g.beginPath(); if (kind === 'project') { g.moveTo(x, y - s * 1.25); g.lineTo(x + s * 1.2, y + s * .9); g.lineTo(x - s * 1.2, y + s * .9); g.closePath(); } else if (kind === 'user') { g.moveTo(x, y - s * 1.2); g.lineTo(x + s * 1.2, y); g.lineTo(x, y + s * 1.2); g.lineTo(x - s * 1.2, y); g.closePath(); }
  else if (kind === 'reference') g.rect(x - s * .8, y - s * .8, s * 1.6, s * 1.6); else g.arc(x, y, s * .85, 0, 7);
}
function paint() {
  const g = mcv.getContext('2d'), day = !!set_?.day, w = Math.round(W * D), h = Math.round(H * D); if (mcv.width !== w || mcv.height !== h) { mcv.width = w; mcv.height = h; }
  g.setTransform(D, 0, 0, D, 0, 0); const ink = day ? '12,12,12' : '243,242,239', earth = day ? '206,206,206' : '13,13,13'; g.fillStyle = `rgb(${earth})`; g.fillRect(0, 0, W, H); if (!country || !cam) return;
  const { world, relief: R, lines } = country, z = cam.z, at = n => [(n.x - cam.x) * z, (n.y - cam.y) * z], off = (x, y, m) => x < -m || y < -m || x > W + m || y > H + m; if (country.ground?.day !== day) country.ground = { day, cv: MAP.shade(R, day) };
  g.imageSmoothingQuality = 'high'; g.drawImage(country.ground.cv, (R.x0 - cam.x - R.C / 2) * z, (R.y0 - cam.y - R.C / 2) * z, R.w * R.C * z, R.h * R.C * z);
  g.save(); g.setTransform(D * z, 0, 0, D * z, -cam.x * z * D, -cam.y * z * D); for (const [p, isBig] of lines) { g.lineWidth = (isBig ? .9 : .5) / z; g.strokeStyle = `rgba(${ink},${(isBig ? .34 : .17) * (day ? 1.15 : 1)})`; g.stroke(p); } g.restore();
  // paths
  const F = world.by.get(over || picked), near = F ? new Set([F, ...F.near]) : null, isSifted = !!(mem.words || kindOn), on = new Set(world.notes.filter(n => isShown(mem.byId.get(n.id))));
  g.lineCap = 'round'; for (const [a, b] of world.E) { const isHot = F && (a === F || b === F); if (isSifted && !isHot && !(on.has(a) && on.has(b))) continue; const [x, y] = at(a), [X, Y] = at(b), q = ((a.x * 7 + b.y * 3) % 2 > 0 ? 1 : -1) * .12; g.setLineDash(isHot ? [1, 4.5] : [.6, 4]); g.lineWidth = isHot ? 2 : 1.15; g.strokeStyle = `rgba(${ink},${isHot ? 1 : F ? .16 : .42})`; g.beginPath(); g.moveTo(x, y); g.quadraticCurveTo((x + X) / 2 + (Y - y) * q, (y + Y) / 2 - (X - x) * q, X, Y); g.stroke(); } g.setLineDash([]);
  // notes: brighter when written in the last seven days, then thirty
  const now = wall(), k = clamp(Math.sqrt(z) * .95, .6, 1.7);
  for (const n of world.notes) { const [x, y] = at(n); if (off(x, y, 20)) continue; const m = mem.byId.get(n.id), isHot = near?.has(n), old = (now - m.modifiedAt) / 864e5, a = !on.has(n) && n !== F ? .13 : F && !isHot ? .4 : isHot || old < 7 ? 1 : old < 30 ? .8 : .58, s = (2.1 + Math.min(3, Math.sqrt(n.deg) * .62)) * k * (n === F ? 1.5 : 1), kind = kindOf(m);
    mark(g, kind, x, y, s); g.strokeStyle = `rgba(${earth},${a * .9})`; g.lineWidth = 2.4; g.stroke(); if (kind === 'none') { g.strokeStyle = `rgba(${ink},${a})`; g.lineWidth = 1.2; g.stroke(); } else { g.fillStyle = `rgba(${ink},${a})`; g.fill(); }
    if (n.id === picked) { g.beginPath(); g.arc(x, y, s * 1.2 + 6, 0, 7); g.lineWidth = 1.2; g.strokeStyle = `rgba(${ink},.95)`; g.stroke(); } }
  // names: the note looked at, the massifs, then the notes with the most links, each where there is room
  const boxes = [], [fl, , fw] = freeMap(), fits = (x, y, w, h) => { if (x < fl - 24 || x + w > fl + fw + 12 || y < 48 || y + h > H - 6 || boxes.some(b => x < b[0] + b[2] && x + w > b[0] && y < b[1] + b[3] && y + h > b[1])) return false; boxes.push([x, y, w, h]); return true; };
  const write = (t, x, y, font, color, h, o = {}) => { g.font = font; const w = g.measureText(t).width, X = o.mid ? x - w / 2 : o.must && x + w > fl + fw ? x - w - 24 : x; if (!fits(X - 5, y - h, w + 10, h + 5) && !o.must) return false; g.lineJoin = 'round'; g.lineWidth = 4; g.strokeStyle = `rgba(${earth},.82)`; g.strokeText(t, X, y); g.fillStyle = color; g.fillText(t, X, y); return true; };
  const titled = n => mem.byId.get(n.id).title; if (F) { const [x, y] = at(F); write(cutTitle(titled(F), 60), x + 12, y + 4, `600 13px ${FACE}`, `rgb(${ink})`, 13, { must: true }); }
  for (const m of world.massifs) { if (m.N.length < 4 && z < .75 || !m.N.some(n => on.has(n))) continue; const s = Math.round(Math.min(26, (12 + Math.sqrt(m.N.length) * 1.15) * clamp(z, .9, 1.25))); write(m.name, (m.x - cam.x) * z, (m.top - cam.y) * z - 12, `${s > 17 ? 300 : 400} ${s}px ${FACE}`, `rgba(${ink},${F && F.place !== m.name ? .5 : 1})`, s, { mid: true }); }
  const from = z > 2.4 ? 0 : z > 1.5 ? 1 : 3, S_ = [...on].filter(n => n !== F && (F ? near.has(n) : mem.words || n.deg >= from) && !off(...at(n), 0)).sort((a, b) => b.deg - a.deg || mem.byId.get(b.id).modifiedAt - mem.byId.get(a.id).modifiedAt); let left = F ? 14 : mem.words ? 26 : Math.round(12 + 26 * Math.min(1.6, z));
  for (const n of S_) { if (!left) break; const [x, y] = at(n); if (write(cutTitle(titled(n), F ? 46 : 34), x + 9, y + 4, `400 ${F ? 12.5 : 12}px ${FACE}`, day ? 'rgb(28,28,27)' : 'rgb(214,213,209)', 12)) left--; }
}

/* -- walked -- */
const under = (x, y) => { let best = null, d = 15; if (country && cam) for (const n of country.world.notes) { if (!isShown(mem.byId.get(n.id))) continue; const q = Math.hypot((n.x - cam.x) * cam.z - x, (n.y - cam.y) * cam.z - y); if (q < d) { d = q; best = n; } } return best; };
let drag = null; mcv.onpointerdown = e => { if (!cam || e.button) return; flight = null; drag = { x: e.offsetX, y: e.offsetY, cam, isMoved: false }; mcv.setPointerCapture(e.pointerId); };
mcv.onpointermove = e => { if (drag) { const dx = e.offsetX - drag.x, dy = e.offsetY - drag.y; if (Math.hypot(dx, dy) > 4) drag.isMoved = true; if (drag.isMoved) { isWalked = true; cam = { z: drag.cam.z, x: drag.cam.x - dx / drag.cam.z, y: drag.cam.y - dy / drag.cam.z }; css(mcv, { cursor: 'grabbing' }); draw_(); } return; } const id = under(e.offsetX, e.offsetY)?.id || null; css(mcv, { cursor: id ? 'pointer' : 'grab' }); if (id !== over) { over = id; draw_(); } };
mcv.onpointerleave = () => { if (over && !drag) { over = null; draw_(); } }; mcv.onpointercancel = () => { drag = null; };
mcv.onpointerup = e => { const was = drag; drag = null; css(mcv, { cursor: 'grab' }); if (!was || was.isMoved || !country) return; const n = under(e.offsetX, e.offsetY); if (n) return pick(n.id); if (picked) return shut(); const x = e.offsetX / cam.z + cam.x, y = e.offsetY / cam.z + cam.y, m = country.world.massifs.find(m => Math.hypot(m.x - x, m.y - y) < m.r - 20); if (m && cam.z < 1.6) go_(around(m.N, 46, 2.6)); else reach(); };
const zoom = (z, x, y) => { z = clamp(z, .25, 6); isWalked = true; cam = { z, x: x / cam.z + cam.x - x / z, y: y / cam.z + cam.y - y / z }; draw_(); };
/* Two fingers move the map, a wheel with notches zooms: a notch comes at once with a large step, fingers start with small ones, and a gesture stays what it began as. */
let wheel = { at: -1e9, isNotch: false };
mcv.addEventListener('wheel', e => { e.preventDefault(); if (!cam) return; flight = null; const u = e.deltaMode ? 16 : 1, dx = e.deltaX * u, dy = e.deltaY * u; wheel = { at: e.timeStamp, isNotch: e.timeStamp - wheel.at < 200 ? wheel.isNotch : !dx && Math.abs(dy) > 40 && !e.shiftKey };
  if (e.ctrlKey || wheel.isNotch) return zoom(cam.z * Math.exp(-dy * (e.ctrlKey ? .012 : .002)), e.offsetX, e.offsetY);
  isWalked = true; cam = { z: cam.z, x: cam.x + dx / cam.z, y: cam.y + dy / cam.z }; draw_(); }, { passive: false });
/* A pinch: Chrome sends it as a wheel with ctrlKey, WebKit as a gesture of its own. */
let pinched = 1; mcv.addEventListener('gesturestart', e => { e.preventDefault(); drag = null; flight = null; pinched = cam?.z || 1; }); mcv.addEventListener('gesturechange', e => { e.preventDefault(); if (!cam) return; const r = mcv.getBoundingClientRect(); zoom(pinched * e.scale, e.clientX - r.left, e.clientY - r.top); }); mcv.addEventListener('gestureend', e => e.preventDefault());
/* For the checks: where a note stands in the window, or all of them; null without a map. */
const seenAt = id => { if (!country || !cam) return null; const at = n => [(n.x - cam.x) * cam.z, (n.y - cam.y) * cam.z]; return id ? at(noteAt(id)) : country.world.notes.map(at); };
/* The big picture is let go with the room. */
function leaveMap() { over = null; flight = null; drag = null; mDrawn = mSize = ''; setTimeout(guard(() => { if (open !== 'memoire') mcv.width = mcv.height = 0; }), 400); }
