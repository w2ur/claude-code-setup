(() => {
'use strict';
const $ = s => document.querySelector(s), DEMO = window.BIVOUAC_DEMO || null;
const win = $('#win'), ui = $('#ui'), cv = $('#cv'), dead = $('#dead'), cx = cv.getContext('2d', { alpha: false }), M = ASSETS.map;
const clock = DEMO ? DEMO.clock : () => performance.now(), wall = DEMO ? DEMO.wall : () => Date.now();
const mq = matchMedia('(prefers-reduced-motion:reduce)'), dark = matchMedia('(prefers-color-scheme:dark)');
const clamp = (v, a = 0, b = 1) => v < a ? a : v > b ? b : v;
const el = (tag, cls, html) => { const e = document.createElement(tag); if (cls) e.className = cls; if (html) e.innerHTML = html; return e; };   // html: constants of this file only
const say = (tag, cls, text) => { const e = el(tag, cls); e.textContent = text; return e; };
const set = (e, v) => { if (e.textContent !== v) e.textContent = v; };
const css = (e, o) => { for (const k in o) { const v = typeof o[k] === 'number' ? o[k] + 'px' : o[k]; if (e.style[k] !== v) e.style[k] = v; } };
const { ago, coarse } = STATE;

/* ---- the shell ---- */
function post(m) { if (DEMO) return DEMO.post(m); const p = window.webkit?.messageHandlers?.bivouac; if (p) p.postMessage(m); }
const sent = new Map();
function report(message, kind = 'error') { const n = Date.now(); if (n - (sent.get(message) || 0) < 6e4) return; sent.set(message, n); post({ kind, message }); }
/* After an error the scene says « inconnu » until the shell sends a state and a whole frame of it could be drawn. */
let broken = false, alive = false, lastGood = -1e9;
function hide(why) { alive = false; dead.hidden = false; dead.classList.add('now'); dead.lastElementChild.textContent = why; }
function fail(e) { broken = true; hide('La scène a eu une erreur.'); report(String(e?.name || 'Error') + ' : ' + String(e?.message || e).slice(0, 200)); }
addEventListener('error', e => fail(e.error || e.message)); addEventListener('unhandledrejection', e => fail(e.reason));
const guard = f => (...a) => { try { return f(...a); } catch (e) { fail(e); } };
let data = null, due = true;
window.bivouac = {
  receive: guard(raw => { const s = STATE.check(raw); s.at = wall(); if (s.wrong.length) report('forme : ' + s.wrong.join(', '), 'shape'); data = s; due = true; if (broken) { broken = false; reset(); if (!set_) theme(wantsDay()); } }),
  place: k => ROOMS.answers.place(k), moved: () => ROOMS.answers.moved(), documents: raw => ROOMS.answers.documents(raw), memory: raw => ROOMS.answers.memory(raw), page: raw => ROOMS.answers.page(raw), plans: raw => ROOMS.answers.plans(raw), kept: raw => ROOMS.answers.kept(raw), leave: () => ROOMS.answers.leave(), copied: (id, ok) => ROOMS.answers.copied(id, ok), ask: id => ROOMS.answers.ask(id), answered: (id, how) => ROOMS.answers.answered(id, how),
  said: guard((id, text) => { if (typeof id !== 'string' || typeof text !== 'string') return; told = { id, text, until: performance.now() + 7000 }; set($('#live'), text); words(clock()); setTimeout(guard(() => words(clock())), 7100); }),
};

/* ---- light moves slowly: every level is a value that eases to its target and can be interrupted ---- */
const ease = k => k * k * k * (k * (6 * k - 15) + 10);
class Level {
  constructor(v = 0) { this.from = this.to = v; this.at = -1e9; this.dur = 1; }
  val(t) { return this.from + (this.to - this.from) * ease(clamp((t - this.at) / this.dur)); }
  go(to, t, dur) { if (to === this.to) return; this.from = this.val(t); this.to = to; this.at = t; this.dur = mq.matches ? 1 : dur; }
  moves(t) { return t - this.at < this.dur; }
}

/* ---- where a tent stands ----
   A pitch given by the shell is kept. Otherwise the session id is hashed to one of the eight; if it is taken, the next
   free one. The pitch is kept for as long as the session exists, and stays reserved after it leaves until somebody needs
   it. A ninth session is named in the line at the top; only if it waits does it take the pitch of another one: the one
   that has rested longest, else the one that has worked longest, else an unknown one. */
const N = M.pitch.length, homes = new Map(); let here = new Set(), sentHomes = '{}';
function hash(id) { let v = 2166136261; for (const c of '/*SALT*/' + id) v = Math.imul(v ^ c.charCodeAt(0), 16777619) >>> 0; v ^= v >>> 15; v = Math.imul(v, 0x2c1b3c6d) >>> 0; v ^= v >>> 12; return (v >>> 0) % N; }
function home(id) {
  if (homes.has(id)) return homes.get(id);
  const taken = new Set(homes.values());
  if (taken.size >= N) for (const [k, p] of homes) if (!recs.has(k) && !here.has(k)) { homes.delete(k); taken.delete(p); break; }
  if (taken.size >= N) return -1;
  let p = hash(id); while (taken.has(p)) p = (p + 3) % N;
  homes.set(id, p); return p;
}
function givenHomes(P, list) {   // sessions that are there first, then the reserved places
  const taken = new Set(homes.values()), ids = Object.keys(P); let isNew = false;
  for (const id of [...ids.filter(k => here.has(k)), ...(homes.size ? [] : ids.filter(k => !here.has(k)))]) { const p = P[id]; if (homes.has(id) || !Number.isInteger(p) || p < 0 || p >= N || taken.has(p)) continue; homes.set(id, p); taken.add(p); isNew = true; }
  if (isNew) sentHomes = JSON.stringify(P);
}

/* ---- follow the state ---- */
const pair = () => ({ five: new Level(), week: new Level() }), SIDES = ['five', 'week'];
const recs = new Map(), used = pair(), land = pair(), camp = pair(), seen = pair(), aged = new Level(), bad = pair(), unk = new Level(), hush = new Level();
const levelsOf = r => [r.pres, r.work, r.wait, r.blur, r.ring, ...r.lamps], common = [...SIDES.flatMap(k => [used[k], land[k], camp[k], seen[k], bad[k]]), aged, unk, hush];
let st = STATE.view(null, 0, 0), extra = [], fresh = true;
const jump = (L, v, t, first) => { if (first) { L.from = L.to = v; return; } if (Math.abs(v - L.to) > 1.5) L.go(v, t, 1600); else if (!L.moves(t)) L.from = L.to = v; else L.to = v; };
const drop = (id, r) => { recs.delete(id); r.btn?.remove(); r.q?.remove(); };
const RANK = { attend: 0, inconnu: 1, travaille: 2, repos: 3 };
function follow(t, snap) {
  st = STATE.view(data, data ? data.at : 0, wall()); const first = fresh; if (data) fresh = false;
  const list = st.sessions; here = new Set(list.map(s => s.id)); extra = []; if (list.length) givenHomes(data.pitches, list);
  const homeless = list.filter(s => s.state === 'attend' && !homes.has(s.id));
  if (homeless.length && new Set([...homes.keys()].filter(k => here.has(k)).concat(list.map(s => s.id))).size > N) for (const s of homeless) {
    if (home(s.id) >= 0) continue;
    const r = list.filter(q => q.state !== 'attend' && homes.has(q.id)).sort((a, b) => ['repos', 'travaille', 'inconnu'].indexOf(a.state) - ['repos', 'travaille', 'inconnu'].indexOf(b.state) || (b.sinceMs || 0) - (a.sinceMs || 0))[0]; if (!r) continue;
    const p = homes.get(r.id), o = recs.get(r.id); homes.delete(r.id); homes.set(s.id, p); if (o) drop(r.id, o);
  }
  for (const s of list) {
    let r = recs.get(s.id);
    if (!r) { const p = home(s.id); if (p < 0) { extra.push(s); continue; } for (const [id, o] of recs) if (o.p === p) drop(id, o); r = { p, pres: new Level(), work: new Level(), wait: new Level(), blur: new Level(s.state === 'inconnu' ? 1 : 0), ring: new Level(), lamps: Array.from({ length: 5 }, () => new Level()), slots: new Map() }; recs.set(s.id, r); }
    r.s = s; r.gone = false; const d = first ? 1 : 0, live = (s.crew || []).filter(c => !c.isDone), isKnown = s.state !== 'inconnu';
    // the light of a working tent grows with its subagents; each of them keeps its lamp
    r.pres.go(1, t, d || 1500); r.work.go(s.state === 'travaille' ? .72 + .28 * Math.min(1, .5 + .13 * live.length) : 0, t, d || 1900); r.wait.go(s.state === 'attend' ? 1 : 0, t, d || 2300);
    r.blur.go(isKnown ? 0 : 1, t, d || 1500); r.ring.go(isKnown && !s.crew ? 1 : 0, t, d || 1500);
    for (const id of r.slots.keys()) if (!live.some(c => c.id === id)) r.slots.delete(id);
    for (const c of live) if (!r.slots.has(c.id)) { const busy = new Set(r.slots.values()), i = [0, 1, 2, 3, 4].find(j => !busy.has(j)); if (i !== undefined) r.slots.set(c.id, i); }
    const on = new Set(isKnown ? r.slots.values() : []); r.lamps.forEach((L, i) => L.go(on.has(i) ? 1 : 0, t, d || 1500));
  }
  for (const [id, r] of recs) if (!here.has(id)) { r.gone = true; r.pres.go(0, t, 1300); for (const L of levelsOf(r).slice(1)) if (L !== r.blur) L.go(0, t, L === r.ring || r.lamps.includes(L) ? 1000 : 1300); if (!r.pres.moves(t)) drop(id, r); }
  unk.go(st.isUnknown ? 1 : 0, t, first || snap ? 1 : 1800); hush.go(list.some(s => s.state === 'attend') ? 1 : 0, t, first ? 1 : 2300);
  aged.go(st.limits?.isOld ? 1 : 0, t, first ? 1 : 1600);
  for (const k of SIDES) {
    const v = st.limits?.[k], isNew = first || seen[k].val(t) === 0; seen[k].go(v ? 1 : 0, t, first ? 1 : 1600); if (!v) continue;
    jump(used[k], clamp(v.percent, 0, 100), t, isNew); if (v.landing !== null) jump(land[k], v.landing, t, isNew || camp[k].val(t) === 0);
    camp[k].go(v.landing !== null ? 1 : 0, t, isNew ? 1 : 1600); bad[k].go(STATE.early(v) ? 1 : 0, t, isNew ? 1 : 1600);
  }
  const H_ = JSON.stringify(Object.fromEntries(homes)); if (!st.isUnknown && H_ !== sentHomes) { sentHomes = H_; post({ kind: 'pitches', pitches: JSON.parse(H_) }); }
}
function reset() { for (const [id, r] of recs) drop(id, r); fresh = true; hot = null; }

/* ---- the two ways up: the real outline of the rock, traced on the photograph, foot 0 %, top of the cap 100 %, one scale ---- */
const FOOT = M.foot, TOP = Math.min(...M.outline.l.map(p => p[1]), ...M.outline.r.map(p => p[1])) + .4;
const alt = pc => FOOT - (FOOT - TOP) * clamp(pc / 100), SIDE = { five: M.outline.l, week: M.outline.r };
function on(k, pc) { const P = SIDE[k], y = alt(pc); let i = 1; while (i < P.length - 1 && P[i][1] > y) i++; const a = P[i - 1], b = P[i], u = a[1] === b[1] ? 1 : clamp((a[1] - y) / (a[1] - b[1])); return [a[0] + (b[0] - a[0]) * u, a[1] + (b[1] - a[1]) * u, i]; }
function way(k, a, b) { const P = SIDE[k], A = on(k, a), B = on(k, b); cx.beginPath(); cx.moveTo(A[0], A[1]); for (let i = A[2]; i < B[2]; i++) cx.lineTo(P[i][0], P[i][1]); cx.lineTo(B[0], B[1]); }

/* ---- pictures ----
   One theme at a time. A picture is decoded when it is first needed, resampled once to device pixels, and the decoded
   original is let go. A new theme or a new size prepares a second set, takes its place when it is whole, and frees the first. */
let W = 1080, H = 720, D = 1, S = .4, X0 = 0, Y0 = 0, G = 1, sig = '', set_ = null, turn = 0;
const newSet = day => ({ day, k: S * D, pics: new Map(), asked: new Set() }), th = () => set_.day ? 'd' : 'n', FULL = new Set(['plate', 'blur']);
async function load(into, key) {   // key: the name without its theme letter
  if (into.asked.has(key)) return; into.asked.add(key);
  const i = new Image(); i.src = ASSETS.img[(into.day ? 'd' : 'n') + key]; try { await i.decode(); } catch { into.asked.delete(key); throw new Error('image ' + key); }
  const w = FULL.has(key) ? M.w : i.naturalWidth, h = FULL.has(key) ? M.h : i.naturalHeight, c = document.createElement('canvas'), isTent = key === 't';
  c.width = Math.max(1, Math.round(isTent ? w : w * into.k)); c.height = Math.max(1, Math.round(isTent ? h : h * into.k));
  const g = c.getContext('2d'); g.imageSmoothingQuality = 'high'; g.drawImage(i, 0, 0, c.width, c.height); c.w0 = w; c.h0 = h; into.pics.set(key, c); sig = '';
}
const free = s => { if (s) for (const c of s.pics.values()) c.width = c.height = 0; };
async function prepare(day) {
  const mine = ++turn, next = newSet(day), keys = new Set(['plate', 'blur', 't', ...(set_ ? [...set_.asked].filter(k => k[0] !== 'q') : [])]);
  await Promise.all([...keys].map(k => load(next, k))); if (mine !== turn) return free(next);
  free(set_); set_ = next; document.documentElement.classList.toggle('day', day); sig = ''; lastText = -1e9;
}
let missing = false;
function get(key) { const c = set_.pics.get(key); if (!c) { missing = true; load(set_, key).catch(fail); } return c; }
/* Out of focus, with the grain of « inconnu ». Drawn by going down to a few pixels and back: no filter, WebKit has none on a canvas. */
function unread(i) {
  const q = set_.pics.get('q' + i), src = q || get(String(i)); if (q || !src) return q;
  const mk = (w, h) => { const c = document.createElement('canvas'); c.width = Math.max(1, Math.round(w)); c.height = Math.max(1, Math.round(h)); const g = c.getContext('2d'); g.imageSmoothingQuality = 'high'; return [c, g]; };
  let [a, g] = mk(src.width, src.height); g.drawImage(src, 0, 0); g.globalCompositeOperation = 'source-atop'; g.fillStyle = set_.day ? 'rgba(158,158,156,.80)' : 'rgba(108,108,107,.80)'; g.fillRect(0, 0, a.width, a.height);
  const p = M.pitch[i], few = (p.right - p.left) * set_.k / 13, steps = Math.max(2, Math.round(Math.log2(few))), at = [];
  for (let n = 0; n < steps; n++) { at.push([a.width, a.height]); const [b, gb] = mk(a.width / 2, a.height / 2); gb.drawImage(a, 0, 0, b.width, b.height); a = b; }
  for (const [w, h] of at.reverse()) { const [b, gb] = mk(w, h); gb.drawImage(a, 0, 0, w, h); a = b; }
  g = a.getContext('2d'); g.globalCompositeOperation = 'source-atop'; let v = 7 + i; const cell = Math.max(1, Math.round(D * .8));
  for (let y = 0; y < a.height; y += cell) for (let x = 0; x < a.width; x += cell) { v = Math.imul(v, 1664525) + 1013904223 >>> 0; const n = (v >>> 16) / 65536 - .5; g.fillStyle = n > 0 ? `rgba(255,255,255,${(n * .13).toFixed(3)})` : `rgba(0,0,0,${(-n * .18).toFixed(3)})`; g.fillRect(x, y, cell, cell); }
  a.w0 = src.w0; a.h0 = src.h0; set_.pics.set('q' + i, a); set_.asked.add('q' + i); return a;
}

/* ---- frame ---- */
let refit = 0, wanted = false; const LOW = Math.max(...M.pitch.map(p => p.bottom));
const density = () => Math.min(3, devicePixelRatio || 1);
function layout() {
  W = win.clientWidth || 1; H = win.clientHeight || 1; D = density(); cv.width = Math.round(W * D); cv.height = Math.round(H * D);
  S = Math.max(W / M.w, H / M.h); X0 = (M.w - W / S) / 2; Y0 = Math.min(M.h - H / S, Math.max(24, LOW - (H - 160) / S));   // a wide window gives up the sky, then the peak, never the questions
  G = clamp(W / 1080, .70, 1.25); const f = clamp(1 + (G - 1) * .34, .92, 1.1);
  win.classList.toggle('slim', W < 900); win.style.setProperty('--g', G.toFixed(3)); win.style.setProperty('--f', f.toFixed(3)); win.style.setProperty('--fq', clamp(1 + (G - 1) * .72, .8, 1.18).toFixed(3));
  sig = ''; lastText = -1e9; if (set_ && set_.k !== S * D) { clearTimeout(refit); refit = setTimeout(() => theme(wanted), 160); }   // the theme asked for, which may still be loading, not the one on show
}
const sx = x => (x - X0) * S, sy = y => (y - Y0) * S;
function lay(c, x, y, a) {
  if (!c || a <= .003) return; const k = S * D, X = Math.round((x - X0) * k), Y = Math.round((y - Y0) * k); cx.globalAlpha = Math.min(1, a);
  if (set_.k === k) cx.drawImage(c, X, Y); else cx.drawImage(c, X, Y, Math.round(c.w0 * k), Math.round(c.h0 * k));
}
const pic = (key, x, y, a) => { if (a > .003) lay(get(key), x, y, a); };
const world = () => cx.setTransform(S * D, 0, 0, S * D, -X0 * S * D, -Y0 * S * D), device = () => cx.setTransform(1, 0, 0, 1, 0, 0);
function draw(t) {
  const day = set_.day, lit = day ? 'source-over' : 'lighter', u = unk.val(t), hs = hush.val(t), T = t / 1000; missing = false;
  cx.globalCompositeOperation = 'source-over'; device(); pic('plate', 0, 0, 1);
  if (u < 1) {
    world(); trail(t, 1 - u); device();
    const order = [...recs.values()].sort((a, b) => M.pitch[a.p].y - M.pitch[b.p].y);
    for (const r of order) {
      const p = M.pitch[r.p], i = r.p, [x, y] = p.box, pr = r.pres.val(t), k = r.wait.val(t), bl = r.blur.val(t);
      pic(String(i), x, y, pr * (1 - bl)); if (bl > .003) lay(unread(i), x, y, pr * bl);
      cx.globalCompositeOperation = lit;
      const br = mq.matches ? 0 : Math.sin(T * .82 + i * 1.9) * .6 + Math.sin(T * 1.37 + i * 4.3) * .4;      // a lamp, not a pulse
      pic('w' + i, x, y, r.work.val(t) * (1 - .10 * hs) * (1 + .07 * br) * (day ? 1 : 1 - .6 * k));
      r.lamps.forEach((L, j) => { const v = L.val(t) * (1 - .1 * hs) * (mq.matches ? .95 : .93 + .07 * Math.sin(T * 1.9 + i * 3 + j * 2.1)); if (v > .003) { pic(`l${i}${j}`, p.lamps[j][0], p.lamps[j][1], v); if (day) lantern(p, j, L.val(t)); } });
      pic('a' + i, x, y, k * (mq.matches ? 1 : 1 - .025 * (1 - br)));
      cx.globalCompositeOperation = 'source-over'; ring(p, r.ring.val(t) * pr);
    }
  }
  if (u > 0) pic('blur', 0, 0, u);
  cx.globalAlpha = 1; return !missing;
}
/* By day a flame alone is an orange dot: the lantern around it is drawn, foot, glass, cap and handle. */
function lantern(p, j, a) {
  if (a <= .003) return; const [, , w, , fx, fy] = p.lamps[j], m = w / 3.8, h = Math.max(.30 * m, 7.5 / S), b = h * .27, y = fy + .10 * m; world(); cx.globalAlpha = a;
  const g = cx.createRadialGradient(fx, y - h * .40, 0, fx, y - h * .40, h * .42); g.addColorStop(0, '#fff3cf'); g.addColorStop(.5, '#f6cd7c'); g.addColorStop(1, '#c08a3c');
  cx.fillStyle = 'rgba(0,0,0,.22)'; cx.beginPath(); cx.ellipse(fx, y, b * 1.5, b * .45, 0, 0, 7); cx.fill();
  cx.fillStyle = g; cx.fillRect(fx - b * .8, y - h * .66, b * 1.6, h * .56); cx.fillStyle = cx.strokeStyle = '#1d1c1a';
  cx.fillRect(fx - b, y - h * .14, b * 2, h * .15); cx.beginPath(); cx.moveTo(fx - b, y - h * .64); cx.lineTo(fx + b, y - h * .64); cx.lineTo(fx + b * .45, y - h * .82); cx.lineTo(fx - b * .45, y - h * .82); cx.fill();
  cx.lineWidth = h * .07; cx.beginPath(); cx.moveTo(fx - b * .8, y - h * .66); cx.lineTo(fx - b * .8, y - h * .1); cx.moveTo(fx + b * .8, y - h * .66); cx.lineTo(fx + b * .8, y - h * .1); cx.stroke();
  cx.lineWidth = h * .06; cx.beginPath(); cx.arc(fx, y - h * .80, b * .8, Math.PI, 0); cx.stroke(); device();
}
/* Subagents not read: the place of the first lamp, empty and dashed like a way not yet walked. */
function ring(p, a) {
  if (a <= .003) return; const [, , w, , fx, fy] = p.lamps[0], q = Math.max(w / 3.8 * .085, 3.6 / S); world(); cx.globalAlpha = a * .85; cx.strokeStyle = set_.day ? '#111' : '#e9e9e6'; cx.lineWidth = 1.1 / S; cx.beginPath(); for (let n = 0; n < 5; n++) { const o = n * 1.2566 - .3; cx.moveTo(fx + q * Math.cos(o), fy + q * Math.sin(o)); cx.arc(fx, fy, q, o, o + .75); } cx.stroke(); device();   // WebKit does not dash a circle
}
function trail(t, a) {
  const day = set_.day, c = day ? '0,0,0' : '255,255,255', px = clamp(W / 1080, .85, 1.25) / S, V = k => used[k].val(t), dim = 1 - .45 * aged.val(t), A = k => a * seen[k].val(t) * dim;
  cx.lineCap = 'butt'; cx.lineJoin = 'round';
  for (const k of SIDES) {
    const b = bad[k].val(t), v = V(k), cp = camp[k].val(t), Ld = land[k].val(t); if (A(k) <= .003) continue; cx.globalAlpha = A(k);
    cx.lineWidth = (1.35 + 1.15 * b) * px; cx.strokeStyle = `rgba(${c},${day ? .86 : .90})`; way(k, 0, v); cx.stroke();
    const to = cp > .003 ? Ld : 100, al = Math.max(cp, b);                                         // where it will stop: the camp, or the very top when it fills too early
    if (al > .003 && to > v) { cx.globalAlpha = A(k) * al; cx.setLineDash([(3 + 3 * b) * px, 3.6 * px]); cx.lineWidth = (1.2 + .5 * b) * px; cx.strokeStyle = `rgba(${c},${day ? .8 : .82})`; way(k, v, to); cx.stroke(); cx.setLineDash([]); }
  }
  const top = k => land[k].val(t) > 97 && camp[k].val(t) > .5 && seen[k].val(t) > .5;
  for (const k of SIDES) {
    const v = A(k) * camp[k].val(t), Ld = land[k].val(t), c = get('t'); if (v <= .003 || !c || k === 'five' && top('five') && top('week')) continue;   // one tent on the cap is enough
    const [lx, ly] = on(k, Ld), tw = 25 * px, h = tw * M.tent[1] / M.tent[0], inn = Ld > 97 ? 0 : tw * .30 * (k === 'week' ? 1 : -1); cx.globalAlpha = v; cx.drawImage(c, lx - tw / 2 - inn, ly - h * .86, tw, h);
  }
  for (const k of SIDES) { if (A(k) <= .003) continue; cx.globalAlpha = A(k); const [x, y] = on(k, V(k)); cx.fillStyle = `rgb(${day ? '8,8,8' : '250,250,248'})`; cx.beginPath(); cx.arc(x, y, (2.7 + .7 * bad[k].val(t)) * px, 0, 7); cx.fill(); }
}

/* ---- words ---- */
const WORD = { attend: 'attend', travaille: 'travaille', repos: 'au repos', inconnu: 'état inconnu' }, COL = [150, 118, 150, 134, 136, 136, 118, 150], LINES = M.pitch.map(p => p.bottom < LOW - 150 ? 3 : 2);
let lastText = -1e9, hot = null, told = { id: null, text: '', until: 0 }; const wish = new Map();
const isTold = id => told.id === id && told.until > performance.now();
const asks = el('div'), hov = el('div', '', '<h3></h3><div></div><ul></ul>'), unkEl = el('div', 'unk', '<h2>inconnu</h2><p></p>'), more = el('p', 'more'), note = el('p', 'more note'), bare = say('p', 'bare', 'Aucune session pour l’instant'); note.setAttribute('aria-hidden', 'true'); asks.id = 'asks'; hov.id = 'hov'; hov.hidden = unkEl.hidden = bare.hidden = true;
const lim = {}, lev = {}; for (const [k, name] of [['five', '5 heures'], ['week', 'Semaine']]) { const e = el('div', 'lim', '<p class="k"></p><p class="p"></p><p class="l"></p><p class="z"></p><p class="o"></p>'); e.id = k; e.firstChild.textContent = name; lim[k] = e; lev[k] = el('div', 'lev'); }
/*ROOMS*/
/*PLANS*/
/*MEMORY*/
/*ANSWER*/
const tents = el('div'); tents.id = 'tents'; ui.append(asks, lev.five, lev.week, lim.five, lim.week, unkEl, tents, bare, more, hov, room, note, bar);
if (!DEMO) addEventListener('contextmenu', e => { if (!String(getSelection())) e.preventDefault(); });
const go = s => post({ kind: 'open', session: s.id });
function show(id) { hot = id; words(clock()); }
const since = (s, lead = 'depuis ') => s.sinceMs === null ? '' : lead + ago(s.sinceMs), state = s => WORD[s.state] + (s.state === 'inconnu' ? '' : s.sinceMs === null ? ', durée inconnue' : ` depuis ${ago(s.sinceMs)}`);
const crewWords = s => s.state === 'inconnu' ? [] : !s.crew ? ['sous-agents : inconnu'] : [];
const lastWords = s => s.state !== 'repos' || s.endsWithQuestion === false ? [] : [s.endsWithQuestion ? 'son dernier message finit par une question' : 'dernier message : inconnu'];

function tentButton(id, r) {
  const b = r.btn = el('button', 's', '<span class="n"><b></b></span><i class="u">inconnu</i>'); b.type = 'button';   // tabIndex, here and below: without it Tab skips buttons and boxes in WebKit
  b.onpointerenter = () => show(id); b.onpointerleave = () => hot === id && show(null); b.onfocus = () => b.matches(':focus-visible') && show(id); b.onblur = () => hot === id && show(null); b.onclick = () => r.s.isReal && !isMoving_() && (isLow() && r.s.state === 'attend' && r.s.request ? answerTo(id) : go(r.s));
  // keep the reading order from left to right
  const x = M.pitch[r.p].x, next = [...recs.values()].filter(o => o.btn && o !== r && o.btn.parentNode && M.pitch[o.p].x > x).sort((a, c) => M.pitch[a.p].x - M.pitch[c.p].x)[0];
  tents.insertBefore(b, next ? next.btn : null);
}
/* A name takes the lines its place allows, then is cut between two words; the whole name is on hover. */
function fitName(b, name, width, lines) {
  const key = [name, width, lines, W].join('|'); if (b.key === key) return; b.key = key; b.textContent = name; b.style.maxHeight = 'none';
  const line = parseFloat(getComputedStyle(b).lineHeight) || 17, tooTall = () => b.offsetHeight > line * lines + 2; if (!tooTall()) return;
  let lo = 1, hi = name.length; while (lo < hi) { const m = lo + hi + 1 >> 1; b.textContent = name.slice(0, m).trimEnd() + '…'; if (tooTall()) hi = m - 1; else lo = m; }
  const cut = name.slice(0, lo), sp = cut.lastIndexOf(' '); b.textContent = (sp > lo * .5 && name[lo] !== ' ' ? cut.slice(0, sp) : cut).replace(/[\s,;:.]+$/, '') + '…';
}
const rg = document.createRange(), inkOf = e => { rg.selectNodeContents(e); let l = 1e9, r = 0; for (const q of rg.getClientRects()) { l = Math.min(l, q.left); r = Math.max(r, q.right); } return Math.max(0, r - l); };
const hit = (a, b, m = 6) => a && b && a.left < b.right + m && a.right > b.left - m && a.top < b.bottom + m && a.bottom > b.top - m;
function words(t) {
  lastText = t; const U = st.isUnknown;
  set(unkEl.children[1], U ? `Sessions non lues : ${st.why.replace(/\.+$/, '').replace(/(\d) /g, '$1\u00a0')}.` : ''); unkEl.hidden = !U;
  rooms(U);
  const waits = [...recs.entries()].filter(([, r]) => r.s.state === 'attend' && !r.gone || r.q && r.wait.val(t) > .01).sort((a, b) => (b[1].s.sinceMs || 0) - (a[1].s.sinceMs || 0)).slice(0, 3).sort((a, b) => M.pitch[a[1].p].x - M.pitch[b[1].p].x), shown = new Set(waits.map(w => w[0]));
  for (const [id, r] of recs) {
    if (!r.btn) tentButton(id, r);
    const p = M.pitch[r.p], b = r.btn, s = r.s, x0 = sx(p.left), x1 = sx(p.right), y0 = sy(p.top), y1 = sy(p.bottom), n = b.firstChild, live = (s.crew || []).filter(c => !c.isDone).length, most = COL[r.p] * Math.max(W / 1080, .82);
    css(b, { left: x0 - 4, top: y0 - 4, width: x1 - x0 + 8, height: y1 - y0 + 6 });
    b.classList.toggle('wait', s.state === 'attend'); b.classList.toggle('on', s.state === 'travaille'); b.children[1].hidden = s.state !== 'inconnu'; const isHere = isLow() && id === asking; b.classList.toggle('sel', isHere);
    b.setAttribute('aria-label', [`${s.name}, ${state(s)}`, `dossier ${s.folder || 'inconnu'}`, ...(live ? [`${live} sous-agent${live > 1 ? 's' : ''}`] : crewWords(s)), ...lastWords(s)].join(', ') + (isLow() && s.state === 'attend' && s.request ? '. Répondre' : '. Ouvrir le terminal'));
    css(n, { maxWidth: most, top: y1 - y0 + 9, visibility: '' }); fitName(n.firstChild, s.name, most, LINES[r.p]); css(n, { marginLeft: 0 });
    const w = inkOf(n.firstChild), mid = (x0 + x1) / 2; css(n, { marginLeft: clamp(mid, w / 2 + 14, W - w / 2 - 14) - mid });
    r.told = shown.has(id); b.tabIndex = 0; css(b, { visibility: r.gone || U ? 'hidden' : '' });
    const on = s.state === 'attend' && !r.gone;
    if (on && !r.q) { const q = r.q = el('div', 'ask', '<i class="v"></i><i class="h"></i><p class="who"></p><p class="q"></p><button type="button">Aller au terminal</button>'); q.setAttribute('role', 'group'); q.children[4].onclick = () => r.s.isReal && (r.s.request ? answerTo(id) : go(r.s)); asks.append(q); }
    if (r.q) { const q = r.q.children; if (on) { const why = s.ask || (s.reason ? s.reason[0].toUpperCase() + s.reason.slice(1) : ''); set(q[3], why); r.q.setAttribute('aria-label', s.ask ? `Question de ${s.name}` : `${s.name} attend`); } q[4].tabIndex = on && shown.has(id) ? 0 : -1; if (!shown.has(id)) r.q.style.display = 'none'; }
  }
  if (isLow()) lower(); else placeAsks(waits);
  bare.hidden = U || st.sessions.length > 0; css(bare, { top: ruleOf() });
  limitWords(U); detail(U); others(U); limitsAside(); levels(t);
}
/* sessions beyond the eight pitches: those that wait first, the longest wait first, each opens its terminal */
function others(U) {
  more.hidden = !extra.length || U; const all = [...extra].sort((a, b) => RANK[a.state] - RANK[b.state] || (a.state === 'attend' ? (b.sinceMs || 0) - (a.sinceMs || 0) : 0)), k = all.map(s => s.id + s.name + s.state).join('|');
  if (extra.length && more.key !== k) {
    more.key = k; const o = all.length, w = all.filter(s => s.state === 'attend').length; more.replaceChildren(`${o} autre${o > 1 ? 's' : ''} session${o > 1 ? 's' : ''}${o > 1 && w ? `, dont ${w} attend${w > 1 ? 'ent' : ''}` : ''} : `);   // the line may be cut: the count is not
    all.forEach((s, i) => { const b = say('span', s.state === 'attend' ? 'w' : '', `${s.name}, ${WORD[s.state]}`); b.setAttribute('role', 'button'); b.tabIndex = 0; b.onclick = () => s.isReal && go(s); b.onkeydown = e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); b.click(); } }; more.append(i ? ' ; ' : '', b); }); more.title = more.textContent;
  }
  // an answer whose session has no card on show (no tent, or a page being read) takes this line, or the click would look dead
  const isLoose = isTold(told.id) && !isTask(told.id) && (open || hov.hidden || (hot || told.id) !== told.id); note.hidden = !isLoose; if (isLoose) set(note, told.text);
  css(note, { left: 36 * G, maxWidth: W - 72 * G });
  css(more, { left: 36 * G, width: W * .4, opacity: isLoose ? '0' : '1', pointerEvents: isLoose ? 'none' : '' });
}
function limitWords(U) {
  for (const k of SIDES) {
    lim[k].hidden = st.absent.includes('limites'); const v = st.limits?.[k], c = lim[k].children, isOld = !!v && st.limits.isOld; set(c[1], v ? `${Math.floor(v.percent)} %` : 'inconnu'); set(c[2], v ? STATE.sentence(v) : '');
    set(c[3], !v ? st.noLimit[k] : v.resetsInMs === null ? 'remise à zéro : inconnu' : `remise à zéro dans ${ago(v.resetsInMs)}`); set(c[4], isOld ? `lu il y a ${coarse(st.limits.readMsAgo)}` : '');
    lim[k].classList.toggle('un', !v); lim[k].classList.toggle('bad', STATE.early(v)); lim[k].classList.toggle('old', isOld);
  }
  placeLimits(clock(), U);
}
/* A limit under the hover card or the line at the top steps aside whole: half-erased words read as a fault. */
function limitsAside() {
  const over = [...[[hov, 26], [note, -6], [more, -6]].filter(([e]) => !e.hidden).map(([e, m]) => { const r = e.getBoundingClientRect(); return { left: r.left - m, right: r.right + m, top: r.top - m, bottom: r.bottom + m }; })].filter(Boolean), isOver = e => over.some(z => hit(e.getBoundingClientRect(), z, 0));
  for (const k of SIDES) { const v = isOver(lim[k]); css(lim[k], { opacity: v ? '0' : '1' }); css(lev[k], { opacity: v || isOver(lev[k]) ? '0' : '1' }); }
}
/* The questions stand in the dark of the foreground, in the order of their tents. Each hangs from its own tent.
   A question is always whole. When it would touch the bottom it is set smaller, then wider if it is alone, then the whole
   line rises to the foot of the tents (the names it covers step aside); only after that does it scroll. */
let askFit = {};
const groundOf = () => Math.max(...M.pitch.map(p => sy(p.bottom))), ruleOf = () => Math.round(groundOf() + 8 + 2 * 13 * clamp(1 + (G - 1) * .34, .92, 1.1) * 1.32 + 9 * G);   // under the names of the nearest tents
function placeAsks(waits) {
  const n = waits.length; if (!n) return; const m = 36 * G, gap = 34 * G, room = W - 2 * m;
  let w = Math.min(470 * Math.max(G, .82), (room - (n - 1) * gap) / n); const fs = (n === 3 ? (W < 920 ? 15.6 : 16.5) : n === 2 ? 20 : 22) * clamp(1 + (G - 1) * .8, .8, 1.2);
  const ground = groundOf(); let rule = ruleOf();
  const key = [W, H, ...waits.map(([, r]) => r.q.children[3].textContent)].join('|');
  if (askFit.key !== key) {
    waits.forEach(([, r]) => { r.q.style.display = ''; r.q.classList.toggle('slim', w < 260); });
    const bh = waits[0][1].q.children[4].offsetHeight, end = H - Math.max(12, 22 * G) - 10 * G - bh, F = askFit = { key, w, lift: 0, sizes: [] }, tall = (q, z) => { css(q, { width: F.w, maxHeight: 'none', fontSize: z.toFixed(2) + 'px' }); return q.offsetHeight; };
    const over = z => Math.max(...waits.map(([, r]) => tall(r.q.children[3], z))) - (end - rule);
    const z0 = Math.max(13, fs * .74); if (n === 1 && over(z0) > 0) F.w = Math.min(room, 680 * G); if (n === 1 && over(13) > 0) F.w = room; const more = over(z0); if (more > 0) F.lift = Math.min(Math.ceil(more), Math.max(0, Math.floor(rule - ground - 10)));
    for (const [, r] of waits) { let z = fs; const q = r.q.children[3], free = end - rule + F.lift; while (tall(q, z) > free && z > 13) z = Math.max(13, z - .5); F.sizes.push([z, tall(q, z) > free ? free : 0]); }
  }
  w = askFit.w; rule -= askFit.lift;
  const ax = waits.map(([, r]) => { const p = M.pitch[r.p]; return Math.round(sx((p.left + p.right) / 2)); }), X = ax.map(a => clamp(a - (n === 1 ? w * .14 : w * .3), m, W - m - w));
  for (let i = 1; i < n; i++) X[i] = Math.max(X[i], X[i - 1] + w + gap); X[n - 1] = Math.min(X[n - 1], W - m - w); for (let i = n - 2; i >= 0; i--) X[i] = Math.min(X[i], X[i + 1] - w - gap);
  const spans = [];
  waits.forEach(([, r], i) => {
    const q = r.q.children, s = r.s, x = Math.round(X[i]), a = ax[i], x0 = Math.min(x, a), x1 = Math.max(x + w, a + 1), over = X.filter((v, j) => j !== i && x0 < v + w && x1 > v).length;
    const lv = rule - 6 * over, top = Math.min(lv, Math.round(sy(M.pitch[r.p].bottom)) + 7); spans.push({ left: x0, right: x1, top: lv, bottom: H });   // a line that has to pass above another question runs a little higher
    css(r.q, { left: 0, top: 0 }); r.q.classList.toggle('slim', w < 260); css(q[0], { left: a, top, height: lv - top }); css(q[1], { left: x0, top: lv, width: x1 - x0 });
    if (s.state === 'attend' && !r.gone) {
      const g = 14 * G, fits = () => q[2].offsetWidth + q[4].offsetWidth + g <= w, verb = s.ask || !s.reason ? ' attend' : ','; css(q[2], { maxWidth: 'none' }); set(q[2], s.name + (s.sinceMs === null ? (verb === ',' ? '' : verb) : `${verb} ${since(s)}`)); set(q[4], s.request ? 'Répondre' : 'Aller au terminal');
      if (!fits() && !s.request) set(q[4], 'Terminal');
      if (!fits() && s.sinceMs !== null) set(q[2], `${s.name}${verb === ',' ? '' : verb}, ${ago(s.sinceMs)}`);
      if (!fits()) set(q[2], s.name);                                                                 // gold and the lamp still say that it waits
      css(q[2], { maxWidth: Math.floor(w - q[4].offsetWidth - g) });
    }
    const y = rule + 7 * G, bh = q[4].offsetHeight, [z, most] = askFit.sizes[i]; css(q[4], { left: x + w - q[4].offsetWidth, top: y }); css(q[2], { left: x, top: y + (bh - q[2].offsetHeight) / 2 });
    css(q[3], { left: x, top: y + bh + 3 * G, width: w, fontSize: z.toFixed(2) + 'px', maxHeight: most || 'none' }); q[3].classList.toggle('roll', !!most); if (most) q[3].tabIndex = 0; else q[3].removeAttribute('tabindex');
  });
  for (const r of recs.values()) if (r.btn && !r.told) {   // a name under a question steps aside; the name of one that waits too goes above its tent, or nothing would say who waits
    const e = r.btn.firstChild, b = e.getBoundingClientRect(), o = tents.getBoundingClientRect(); if (!spans.some(v => hit({ left: b.left - o.left, right: b.right - o.left, top: b.top - o.top, bottom: b.bottom - o.top }, v, 0))) continue;
    if (r.s.state !== 'attend') { css(e, { visibility: 'hidden' }); continue; }
    const tent = r.btn.getBoundingClientRect().top; let y = tent - b.height - 2;
    for (const q of [...recs.values()].filter(v => v !== r && v.btn && v.btn.firstChild.style.visibility !== 'hidden').map(v => v.btn.firstChild.getBoundingClientRect()).sort((a, c) => c.top - a.top)) if (hit({ left: b.left, right: b.right, top: y, bottom: y + b.height }, q, 0)) y = q.top - b.height - 1;
    css(e, { top: y - tent });
  }
}
/* A limit is read on its own slope: the level line goes from the climber straight out to the margin, the words stand on it.
   A limit that is not known has left its slope: it says so in its margin. When nothing is known both stand at the top right. */
let limSig = '';
function placeLimits(t, U = st.isUnknown) {
  const m = 36 * G, P = { five: on('five', used.five.val(t)), week: on('week', used.week.val(t)) }, has = k => !U && !!st.limits?.[k];
  const k = [U, has('five'), has('week'), ...P.five, ...P.week, W, H, lim.five.offsetHeight, lim.week.offsetHeight, lim.week.offsetWidth].map(v => typeof v === 'number' ? v.toFixed(1) : v).join(); if (k === limSig) return; limSig = k;
  for (const n of SIDES) {
    lev[n].style.display = has(n) ? '' : 'none'; if (U) { css(lim[n], { left: 'auto', right: n === 'week' ? m : m + lim.week.offsetWidth + 40 * G, top: 70 * G }); continue; }
    css(lim[n], n === 'five' ? { left: m, right: 'auto' } : { right: m, left: 'auto' }); const p = P[n], h = lim[n].offsetHeight; if (!has(n)) { css(lim[n], { top: sy(alt(52)) - h }); continue; }
    const y = Math.round(sy(p[1])), x = sx(p[0]), up = y - h - 5 >= Math.max(44 * G, DEMO ? 0 : 46), w = lim[n].offsetWidth, x0 = n === 'five' ? m : W - m - w;
    // on a gentle slope the words would run into the ridge: they go up a little, and the line starts after them; too far from the line they would say nothing, and stay
    const ridge = Math.min(1e9, ...SIDE[n].filter(q => sx(q[0]) > x0 - 10 && sx(q[0]) < x0 + w + 10).map(q => sy(q[1]))); let top = up ? y - h - 5 : Math.max(y + 6, 46); const free = Math.max(46, ridge - 4 - h); if (top > free && top - free < 60 * G) top = free;
    const past = y > top - 3 && y < top + h + 3 ? w + 12 : 0; css(lim[n], { top }); if (y < 40) lev[n].style.display = 'none';   // it would strike through the words of the two buttons at the top
    css(lev[n], n === 'five' ? { top: y, left: m + past, width: Math.max(0, x - 7 - m - past) } : { top: y, left: x + 7, width: Math.max(0, W - m - x - 7 - past) });
  }
}
function detail(U) {
  const id = hot || (isTold(told.id) ? told.id : null), r = id && recs.get(id), on_ = r && !r.gone && !U && !open; hov.hidden = !on_; if (!on_) return;
  const s = r.s, p = M.pitch[r.p], live = (s.crew || []).filter(c => !c.isDone), crew = live.length > 7 ? live.slice(0, 6) : live, [h3, box, ul] = hov.children;
  const L = isTold(id) ? [told.text] : [`${state(s)}, dossier ${s.folder || 'inconnu'}`, ...lastWords(s), ...crewWords(s)];
  while (box.childElementCount < L.length) box.append(el('p')); while (box.childElementCount > L.length) box.lastChild.remove(); L.forEach((x, i) => set(box.children[i], x)); set(h3, s.name);
  const rows = crew.map(c => [c.name, c.model]); if (live.length > crew.length) rows.push([`et ${live.length - crew.length} autres`, '']); ul.hidden = !rows.length || isTold(id);
  while (ul.childElementCount < rows.length) ul.append(el('li', '', '<span></span><i style="font-style:normal"></i>')); while (ul.childElementCount > rows.length) ul.lastChild.remove(); rows.forEach((x, i) => x.forEach((v, j) => set(ul.children[i].children[j], v)));
  const x = Math.round(sx((p.left + p.right) / 2)), foot = sy(p.top) - 12, w = hov.offsetWidth, h = hov.offsetHeight;
  const lit = l => [...recs.values()].filter(o => o !== r && o.s.state === 'attend').filter(o => { const q = M.pitch[o.p]; return hit({ left: l, right: l + w, top: foot - h, bottom: foot }, { left: sx(q.left), right: sx(q.right), top: sy(q.top), bottom: sy(q.bottom) }, 14); }).length, left = x + w > W - 16 || x - w > 14 && lit(x) > lit(x - w);
  for (const o of recs.values()) if (o !== r && o.btn) { const q = M.pitch[o.p], c = (sx(q.left) + sx(q.right)) / 2, y = sy(q.bottom) + 9; if (hit({ left: c - 40, right: c + 40, top: y, bottom: y + 20 }, { left: (left ? x - w : x) - 10, right: (left ? x : x + w) + 10, top: foot - h, bottom: foot + 8 }, 0)) css(o.btn.firstChild, { visibility: 'hidden' }); }
  hov.classList.toggle('lft', left); hov.style.setProperty('--drop', '8px'); css(hov, { left: left ? x - w : x, top: foot - h });
}
function levels(t) { // what follows the light, every frame
  unkEl.style.opacity = unk.val(t); placeLimits(t);
  for (const r of recs.values()) { if (r.btn) r.btn.children[1].style.opacity = r.blur.val(t).toFixed(3); if (r.q) { const k = clamp((r.wait.val(t) - .3) / .7), v = k > .01 && r.told; r.q.style.opacity = k.toFixed(3); r.q.style.display = v ? '' : 'none'; } const n = r.btn && r.btn.firstChild; if (n) n.style.opacity = r.q && r.told && !isLow() ? (1 - clamp((r.wait.val(t) - .3) / .7)).toFixed(3) : ''; }
}

/* ---- run ---- */
const born = performance.now(); let last = 0, lastFollow = -1e9, cost = [], draws = 0;
function frame(n) {
  rest = 0; if (broken || !set_) return; if (density() !== D) layout();   // moved to another screen: same size, so no resize is heard
  const t = clock(), a = performance.now(), gap = a - lastGood > 5000;   // back after a pause: what is stale is said at once
  if (due || gap || t - lastFollow > 950) { due = false; lastFollow = t; follow(t, gap); lastText = -1e9; }
  if (!data && a - born < 1200 && !alive) return;                                                     // the first state is on its way
  if (gap || t - lastText > 950 || lastText < 0) words(t); else levels(t);
  // draw only when the light changed enough to be seen; lamps breathe slowly, so a scene without a transition needs fewer frames
  const R = [...recs.values()], all = common.concat(...R.map(levelsOf)), isMoving = all.some(L => L.moves(t)), breathes = R.some(r => r.work.to || r.wait.to) && !DEMO?.frozen && !mq.matches;
  const k = [set_.day, ...R.map(r => r.p), ...all.map(L => L.val(t).toFixed(L.to > 1 ? 1 : 3))].join() + (breathes ? (isMoving ? n : Math.floor(n / 90)) : '');
  rest = isMoving || due || !alive ? 0 : breathes ? 75 : 200;
  let isWhole = true; if (k !== sig) { sig = k; isWhole = draw(t); if (!isWhole) sig = ''; draws++; cost.push(performance.now() - a); if (cost.length > 240) cost.shift(); }
  if (isWhole) { lastGood = performance.now(); if (!alive) { alive = true; dead.hidden = true; } }
}
let rest = 0;   // ms to sleep before the next frame: 0 while the light changes, a little when lamps only breathe, more when all is still
function tick(n) { if (rest) setTimeout(() => requestAnimationFrame(tick), rest); else requestAnimationFrame(tick); if (document.hidden || n - last < (mq.matches ? 1000 : 32)) return; last = n; try { frame(n); } catch (e) { fail(e); } }
// A picture that no longer moves on must not look alive. Two late ticks in a row: on the way back from a hidden window,
// WebKit runs the overdue tick before it says that the page is visible, and one alone would report a healthy scene as dead.
let late = 0;
setInterval(() => { late = alive && !document.hidden && performance.now() - lastGood > 3000 ? late + 1 : 0; if (late > 1) { hide('La scène ne répond plus.'); report('image arrêtée'); } }, 1000);
document.addEventListener('visibilitychange', () => { last = 0; if (!document.hidden) guard(frame)(performance.now()); });

const wantsDay = () => DEMO ? DEMO.isDay : !dark.matches, theme = day => prepare(wanted = day).catch(fail);
guard(() => {
  layout(); new ResizeObserver(guard(() => { layout(); if (alive && !broken) frame(performance.now()); })).observe(win); requestAnimationFrame(tick);
  if (DEMO) theme(DEMO.isDay).then(guard(() => { DEMO.attach({ receive: window.bivouac.receive, reset, follow: () => { due = false; follow(clock()); }, redraw: () => { words(clock()); sig = ''; }, theme }); }));
  else { dark.addEventListener('change', () => theme(wantsDay())); theme(wantsDay()); post({ kind: 'ready' }); }
  Object.defineProperty(window.bivouac, 'test', { value: { get isAlive() { return alive; }, get isReady() { return alive && !missing && !due && sig !== ''; }, get cost() { return cost; }, get draws() { return draws; }, get pixels() { return set_ ? [...set_.pics.values()].reduce((a, c) => a + c.width * c.height, 0) : 0; }, homes, map: id => seenAt(id), shows: () => ({ isUnknown: st.isUnknown, alive }) } });
})();
})();
