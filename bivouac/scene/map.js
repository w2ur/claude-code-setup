// The memory seen from above: notes [{ id, place, links: [id], … }] become a country, the same for the same notes.
// A massif for each project, the largest in the middle; a note stands higher the more notes it is linked with; linked notes are drawn together.
// world and relief are pure, tested by work/map.test.mjs. contours and shade make what the canvas draws.
const MAP = (() => {
  'use strict';
  const hash = s => { let h = 2166136261; for (const c of s) h = Math.imul(h ^ c.codePointAt(0), 16777619); return h >>> 0; };
  const lat = (x, y) => { let h = Math.imul(x, 374761393) + Math.imul(y, 668265263); h = Math.imul(h ^ h >>> 13, 1274126177); return ((h ^ h >>> 16) >>> 0) / 4294967296; };
  const noise = (x, y) => { const i = Math.floor(x), j = Math.floor(y), s = t => t * t * (3 - 2 * t), u = s(x - i), v = s(y - j); return (lat(i, j) * (1 - u) + lat(i + 1, j) * u) * (1 - v) + (lat(i, j + 1) * (1 - u) + lat(i + 1, j + 1) * u) * v; };
  const fbm = (x, y) => noise(x, y) * .55 + noise(x * 2.1 + 7, y * 2.1) * .28 + noise(x * 4.3, y * 4.3 + 3) * .17;
  /* The place of each note: springs along the links, every note pushing the others of its massif away, all of it held to the middle. Then the massifs in a spiral. */
  function world(notes) {
    const by = new Map(notes.map(n => [n.id, { ...n, deg: 0, near: new Set() }])), E = [];
    for (const n of by.values()) for (const l of n.links) { const m = by.get(l); if (m && m !== n && !n.near.has(m)) { n.near.add(m); m.near.add(n); n.deg++; m.deg++; E.push([n, m]); } }
    const G = new Map(); for (const n of by.values()) (G.get(n.place) || G.set(n.place, []).get(n.place)).push(n);
    const massifs = [...G].map(([name, N]) => ({ name, N })).sort((a, b) => b.N.length - a.N.length || a.name.localeCompare(b.name));
    for (const g of massifs) {
      const N = g.N.sort((a, b) => b.deg - a.deg || hash(a.id) - hash(b.id)), S = 30;
      N.forEach((n, i) => { const a = i * 2.39996 + hash(g.name) % 7, r = S * .92 * Math.sqrt(i); n.x = Math.cos(a) * r * 1.15; n.y = Math.sin(a) * r * .9; });
      const T = Math.round(Math.min(260, Math.max(12, 6e7 / N.length ** 2)));   // fewer turns for a very large one, or the page would be held
      for (let t = 0; t < T; t++) { const k = 1 - t / T;
        for (let i = 0; i < N.length; i++) { const a = N[i]; const q = a.deg ? 1 : 1.5; a.fx = -a.x * .017 * q; a.fy = -a.y * .023 * q; }
        for (let i = 0; i < N.length; i++) for (let j = i + 1; j < N.length; j++) { const a = N[i], b = N[j]; let dx = a.x - b.x, dy = a.y - b.y, d = dx * dx + dy * dy || 1; if (d < 14400) { const f = 520 / d; dx *= f; dy *= f; a.fx += dx; a.fy += dy; b.fx -= dx; b.fy -= dy; } }
        for (const [a, b] of E) if (a.place === g.name && b.place === g.name) { const dx = b.x - a.x, dy = b.y - a.y, d = Math.hypot(dx, dy) || 1, f = (d - 46) * .05 / Math.sqrt(Math.min(a.deg, b.deg)); a.fx += dx / d * f; a.fy += dy / d * f; b.fx -= dx / d * f; b.fy -= dy / d * f; }
        for (const a of N) { const m = Math.hypot(a.fx, a.fy) || 1, c = Math.min(m, 14 * k + .5) / m; a.x += a.fx * c; a.y += a.fy * c; } }
      let cx = 0, cy = 0; for (const n of N) { cx += n.x / N.length; cy += n.y / N.length; } for (const n of N) { n.x -= cx; n.y -= cy; } g.r = Math.max(...N.map(n => Math.hypot(n.x, n.y))) + 46;
    }
    const put = []; for (const g of massifs) { let ok = false; for (let i = 0; !ok; i++) { const a = i * .35 + .4, r = i * 1.6; g.x = Math.cos(a) * r * 1.25; g.y = Math.sin(a) * r; ok = put.every(p => Math.hypot(p.x - g.x, p.y - g.y) > p.r + g.r - 8); } put.push(g); for (const n of g.N) { n.x += g.x; n.y += g.y; } g.top = Math.min(...g.N.map(n => n.y)); }
    const A = [...by.values()]; if (!A.length) return { notes: A, by, E, massifs, box: [-300, -200, 300, 200] };
    const x0 = Math.min(...A.map(n => n.x)) - 130, y0 = Math.min(...A.map(n => n.y)) - 130, x1 = Math.max(...A.map(n => n.x)) + 130, y1 = Math.max(...A.map(n => n.y)) + 130;
    return { notes: A, by, E, massifs, box: [x0, y0, x1, y1] };
  }
  /* Heights on a grid of C: a hill for each note, its foot bent by noise so that none is round, then ridges cut in the whole. */
  function relief(W, C = 5) {
    const [x0, y0, x1, y1] = W.box, w = Math.ceil((x1 - x0) / C) + 1, h = Math.ceil((y1 - y0) / C) + 1, F = new Float32Array(w * h);
    for (const n of W.notes) { const H = .42 + .5 * Math.pow(n.deg, .72), s = 31 + 5.5 * Math.sqrt(n.deg), R = Math.ceil(s * 3.2 / C), ci = Math.round((n.x - x0) / C), cj = Math.round((n.y - y0) / C);
      for (let j = Math.max(0, cj - R); j <= Math.min(h - 1, cj + R); j++) for (let i = Math.max(0, ci - R); i <= Math.min(w - 1, ci + R); i++) { const px = x0 + i * C, py = y0 + j * C, a = (fbm(px / 85, py / 85) - .5) * 95, b = (fbm(px / 85 + 40, py / 85) - .5) * 95, dx = px + a - n.x, dy = py + b - n.y; F[j * w + i] += H * Math.exp(-(dx * dx + dy * dy) / (2 * s * s)); } }
    for (let j = 0; j < h; j++) for (let i = 0; i < w; i++) { const v = F[j * w + i]; const X = i * C, Y = j * C, r = 1 - Math.abs(2 * fbm(X / 170 + 9, Y / 170) - 1), q = 1 - Math.abs(2 * fbm(X / 62, Y / 62 + 5) - 1); F[j * w + i] = Math.pow(v, 1.12) * (.42 + .62 * r * r + .17 * q * q); }
    return { F, w, h, C, x0, y0 };
  }
  /* One level line, by marching squares. */
  function contours(R, level) {
    const { F, w, h, C, x0, y0 } = R, p = new Path2D(), L = (a, b) => (level - a) / (b - a);
    for (let j = 0; j < h - 1; j++) for (let i = 0; i < w - 1; i++) { const a = F[j * w + i], b = F[j * w + i + 1], c = F[(j + 1) * w + i + 1], d = F[(j + 1) * w + i], k = (a > level) | (b > level) << 1 | (c > level) << 2 | (d > level) << 3; if (!k || k === 15) continue;
      const X = x0 + i * C, Y = y0 + j * C, T = [X + L(a, b) * C, Y], r = [X + C, Y + L(b, c) * C], B = [X + L(d, c) * C, Y + C], l = [X, Y + L(a, d) * C], s = (m, n) => { p.moveTo(m[0], m[1]); p.lineTo(n[0], n[1]); };
      if (k === 1 || k === 14) s(l, T); else if (k === 2 || k === 13) s(T, r); else if (k === 3 || k === 12) s(l, r); else if (k === 4 || k === 11) s(r, B); else if (k === 6 || k === 9) s(T, B); else if (k === 7 || k === 8) s(l, B); else if (k === 5) { s(l, B); s(T, r); } else { s(l, T); s(r, B); } }
    return p;
  }
  /* The ground lit from the upper left, one pixel for each cell. */
  function shade(R, isDay) {
    const { F, w, h } = R, c = document.createElement('canvas'); c.width = w; c.height = h; const g = c.getContext('2d'), I = g.createImageData(w, h);
    for (let j = 0; j < h; j++) for (let i = 0; i < w; i++) { const q = j * w + i, v = F[q], gx = F[q + (i < w - 1)] - F[q - (i > 0)], gy = F[Math.min(h - 1, j + 1) * w + i] - F[Math.max(0, j - 1) * w + i], z = .27, m = Math.hypot(gx, gy, z), light = (gx * .62 + gy * .5 + z * .6) / m, on = Math.min(1, Math.max(0, (v - .12) / .5)), up = Math.min(1, v / 5);
      const t = isDay ? 206 + on * ((light - .6) * 105 + up * 26) : 13 + on * (Math.max(0, light) * 40 + (light - .6) * 26 + up * 34 - 6), k = q * 4; I.data[k] = I.data[k + 1] = I.data[k + 2] = Math.max(isDay ? 60 : 5, Math.min(isDay ? 244 : 170, t)); I.data[k + 3] = 255; }
    g.putImageData(I, 0, 0); return c;
  }
  return { world, relief, contours, shade };
})();
