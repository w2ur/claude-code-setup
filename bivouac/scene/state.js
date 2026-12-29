// What the shell sends, checked and aged. Pure: no page, no clock of its own. Tested by work/state.test.mjs.
// check(raw) never throws: a part that is missing or wrong becomes null, and null is drawn as unknown.
const STATE = (() => {
  'use strict';
  const MIN = 60e3, H = 60 * MIN, STALE = 60e3, OLD = 30 * MIN, STATES = ['attend', 'travaille', 'repos', 'inconnu'];
  // The places a Mac may never have had, by the shell's words, and the part of the state each one shows.
  const PLACES = { limites: 'limits', taches: 'tasks', portrait: 'portrait' };
  const isObj = v => !!v && typeof v === 'object' && !Array.isArray(v), num = v => typeof v === 'number' && Number.isFinite(v);
  const text = v => typeof v === 'string' && v.trim() ? v.trim() : null;
  // French punctuation typed with ordinary spaces must not open or end a line: those spaces become no-break ones
  const glue = v => v && v.replace(/ (?=»|[?!:;]+(?:[\s»)….,]|$))/g, '\u00a0').replace(/« /g, '«\u00a0');

  // `wrong` collects the names of the parts that came with a wrong shape: names of fields only, never their content.
  function check(raw) {
    const wrong = [], bad = path => { if (!wrong.includes(path)) wrong.push(path); return null; };
    const opt = (v, ok, path) => v === undefined || v === null ? null : ok(v) ? v : bad(path);
    if (!isObj(raw)) return { wrong: ['state'], readAt: null, sessions: null, unknownWhy: 'réponse illisible', limits: null, tasks: null, unreadableTasks: 0, portrait: null, pitches: {}, absent: [] };
    const ms = (v, path) => opt(v, x => num(x) && x >= 0, path), str = (v, path) => text(opt(v, x => typeof x === 'string', path));
    // Labels and fields are kept to the letter: they are what is sent back, and what will run.
    const full = v => typeof v === 'string' && v.length > 0, isOption = o => isObj(o) && full(o.label) && [o.detail, o.preview].every(v => v === undefined || v === null || typeof v === 'string');
    const request = v => { const r = opt(v, isObj, 'sessions[].request'); if (!r) return null; const isTool = full(r.tool);
      if (!full(r.id) || !full(r.folder) || !Array.isArray(r.questions) || !Array.isArray(r.fields) || isTool === r.questions.length > 0 || !r.questions.every(q => isObj(q) && full(q.text) && typeof q.isMulti === 'boolean' && Array.isArray(q.options) && q.options.every(isOption)) || !r.fields.every(f => isObj(f) && full(f.name) && typeof f.value === 'string')) return bad('sessions[].request');
      return { id: r.id, folder: r.folder, tool: isTool ? r.tool : null, fields: r.fields.map(f => ({ name: f.name, value: f.value })), questions: r.questions.map(q => ({ text: q.text, isMulti: q.isMulti, options: q.options.map(o => ({ label: o.label, detail: o.detail || null, preview: o.preview || null })) })) }; };
    const seen = new Set();
    const session = (s, i) => {
      if (!isObj(s)) { bad('sessions[]'); s = {}; }
      let id = text(s.id) || (bad('sessions[].id'), `?${i}`); while (seen.has(id)) id += '?'; seen.add(id);
      const crew = opt(s.crew, Array.isArray, 'sessions[].crew'), ids = new Set();
      return {
        id, isReal: text(s.id) === id, name: text(s.name) || (bad('sessions[].name'), 'session sans nom'), folder: str(s.folder, 'sessions[].folder'), movedFrom: str(s.movedFrom, 'sessions[].movedFrom'),
        state: STATES.includes(s.state) ? s.state : (bad('sessions[].state'), 'inconnu'), sinceMs: ms(s.sinceMs, 'sessions[].sinceMs'),
        request: request(s.request), reason: str(s.reason, 'sessions[].reason'), ask: glue(str(s.ask, 'sessions[].ask')),
        endsWithQuestion: opt(s.endsWithQuestion, v => typeof v === 'boolean', 'sessions[].endsWithQuestion'),   // absent: its last message was not read
        // one unreadable subagent makes the whole crew unknown: a short count would look right
        crew: crew && (crew.every(a => isObj(a) && text(a.id) && typeof a.isDone === 'boolean' && !ids.has(a.id) && ids.add(a.id))
          ? crew.map(a => ({ id: a.id, name: text(a.name) || 'sans nom', model: text(a.model) || '', isDone: a.isDone })) : bad('sessions[].crew')),
      };
    };
    const limit = (v, path) => {
      if (v === undefined || v === null) return null; if (!isObj(v) || !num(v.percent) || v.percent < 0) return bad(path);
      return { percent: v.percent, resetsInMs: opt(v.resetsInMs, num, path + '.resetsInMs'), landing: opt(v.landing, x => num(x) && x >= 0 && x <= 100, path + '.landing'), fullEarlyMs: ms(v.fullEarlyMs, path + '.fullEarlyMs') };
    };
    const L = opt(raw.limits, isObj, 'limits'), read = L && ms(L.readMsAgo, 'limits.readMsAgo'), limits = !L ? null : read === null ? bad('limits.readMsAgo')
      : { readMsAgo: read, isOld: typeof L.isOld === 'boolean' ? L.isOld : (bad('limits.isOld'), true), five: limit(L.five, 'limits.five'), week: limit(L.week, 'limits.week') };
    let unreadable = Number.isInteger(raw.unreadableTasks) && raw.unreadableTasks >= 0 ? raw.unreadableTasks : bad('unreadableTasks'), tasks = opt(raw.tasks, Array.isArray, 'tasks');
    if (unreadable === null) tasks = null;
    // Places in the text, in order, one after the other. One wrong and the text is shown without any. What a link shows is kept to the letter: it is copied.
    const linksOf = k => { let at = 0; const L = opt(k.links, Array.isArray, 'tasks[].links') || [], all = text(k.text); return L.every(l => { const isGood = isObj(l) && Number.isInteger(l.start) && Number.isInteger(l.end) && l.start >= at && l.end > l.start && l.end <= all.length && text(l.target); at = l?.end; return isGood; }) ? L.map(l => ({ start: l.start, end: l.end, target: l.target, text: all.slice(l.start, l.end) })) : bad('tasks[].links') || []; };
    if (tasks) {
      const all = tasks, ids = new Set();
      tasks = all.filter(k => isObj(k) && text(k.id) && !ids.has(k.id) && text(k.text) && typeof k.isDone === 'boolean' && ids.add(k.id))
        .map(k => ({ id: k.id, text: glue(text(k.text)), links: linksOf(k), who: k.who === 'claude' ? 'Claude' : k.who === 'toi' ? 'toi' : 'inconnu', due: text(k.due), project: text(k.project), isDone: k.isDone,
          dueInDays: opt(k.dueInDays, Number.isInteger, 'tasks[].dueInDays'), addedMsAgo: ms(k.addedMsAgo, 'tasks[].addedMsAgo'), folder: str(k.folder, 'tasks[].folder') }));
      if (tasks.length < all.length) { bad('tasks[]'); unreadable += all.length - tasks.length; }
    }
    const P = opt(raw.portrait, isObj, 'portrait'), KINDS = { ajoute: ['after'], retire: ['before'], change: ['before', 'after'] };
    // one change not understood makes the sheets unknown: a short list would look whole. The text is kept as it is: the changes are looked for in it.
    const sheets = P && opt(P.sheets, Array.isArray, 'portrait.sheets'), isChange = c => isObj(c) && Object.hasOwn(KINDS, c.kind) && KINDS[c.kind].every(k => text(c[k])), isSheet = s => isObj(s) && text(s.date) && Array.isArray(s.changes) && s.changes.every(isChange) && Array.isArray(s.notes) && s.notes.every(x => typeof x === 'string');
    const portrait = P && {
      text: str(P.text, 'portrait.text') === null ? null : P.text, modifiedAt: opt(P.modifiedAt, num, 'portrait.modifiedAt'),
      sheets: sheets && (sheets.every(isSheet) ? sheets.map(s => ({ date: s.date, changes: s.changes.map(c => ({ kind: c.kind, before: c.before ?? null, after: c.after ?? null, source: text(c.source) })), notes: s.notes.map(glue) })) : bad('portrait.sheets')),
    };
    const list = opt(raw.sessions, Array.isArray, 'sessions');
    // Left out only on a list understood whole, and never over something to show: otherwise a part that is missing is unknown.
    const absent = (Array.isArray(raw.absent) && raw.absent.every(k => typeof k === 'string' && Object.hasOwn(PLACES, k)) ? raw.absent : bad('absent') || []).filter(k => raw[PLACES[k]] === undefined || raw[PLACES[k]] === null);
    return {
      readAt: opt(raw.readAt, num, 'readAt'), sessions: list && list.map(session), unknownWhy: str(raw.unknownWhy, 'unknownWhy') || (wrong.includes('sessions') ? 'réponse illisible' : null),
      limits, tasks, unreadableTasks: unreadable || 0, portrait, pitches: isObj(raw.pitches) ? raw.pitches : bad('pitches') || {}, absent, wrong,
    };
  }

  // The answers about documents: null when they cannot be read, and the scene says so.
  const documents = raw => !isObj(raw) || typeof raw.words !== 'string' || !Array.isArray(raw.rows) || !Number.isInteger(raw.found) || !Number.isInteger(raw.total) || !Array.isArray(raw.unread) || !raw.rows.every(d => isObj(d) && text(d.id) && text(d.title) && typeof d.place === 'string' && num(d.modifiedAt)) ? null
    : { words: raw.words, found: raw.found, total: raw.total, unread: raw.unread.filter(x => typeof x === 'string'), rows: raw.rows.map(d => ({ id: d.id, title: glue(d.title), place: d.place, group: d.group, modifiedAt: d.modifiedAt, isPlan: d.isPlan === true })) };
  const KINDS = ['project', 'feedback', 'reference', 'user'], strings = v => Array.isArray(v) && v.every(x => typeof x === 'string');
  // one note not understood makes the whole memory unknown: a map with a hole would look whole
  const memory = raw => !isObj(raw) || typeof raw.words !== 'string' || !strings(raw.found) || !strings(raw.unread) || !Array.isArray(raw.notes) || new Set(raw.notes.map(n => n?.id)).size !== raw.notes.length || !raw.notes.every(n => isObj(n) && text(n.id) && /\.md$/.test(n.id) && text(n.title) && text(n.place) && num(n.modifiedAt) && strings(n.links)) ? null
    : { words: raw.words, found: raw.found, unread: raw.unread, notes: raw.notes.map(n => ({ id: n.id, name: text(n.name), title: glue(n.title), about: text(n.about) && glue(n.about), place: n.place, kind: KINDS.includes(n.kind) ? n.kind : null, modifiedAt: n.modifiedAt, links: n.links })) };
  // A plan's row. One not understood makes them all unknown: a list with a hole would look whole.
  const count = v => Number.isInteger(v) && v >= 0, none = v => v === undefined || v === null;
  const planRow = p => !isObj(p) || !text(p.id) || typeof p.title !== 'string' || !num(p.modifiedAt) || !(none(p.seenAt) || num(p.seenAt)) || none(p.remarks) !== none(p.copied) || !none(p.remarks) && !(count(p.remarks) && count(p.copied) && p.copied <= p.remarks) || typeof p.isGone !== 'boolean' || !(none(p.session) || isObj(p.session) && text(p.session.id)) ? null
    : { id: p.id, title: glue(p.title) || p.id.split('/').pop(), project: text(p.project), session: p.session ? { id: p.session.id, name: text(p.session.name) } : null, modifiedAt: p.modifiedAt, seenAt: p.seenAt ?? null, remarks: p.remarks ?? null, copied: p.copied ?? null, isGone: p.isGone };
  const plans = raw => { if (!isObj(raw) || !Array.isArray(raw.gone) || !(none(raw.rows) || Array.isArray(raw.rows))) return null; const rows = raw.rows ? raw.rows.map(planRow) : null, gone = raw.gone.map(planRow), open = none(raw.open) ? null : planRow(raw.open); return (rows || []).includes(null) || gone.includes(null) || !none(raw.open) && !open ? null : { rows, gone, open, why: text(raw.why) }; };
  const remark = r => isObj(r) && text(r.id) && typeof r.quote === 'string' && r.quote && typeof r.before === 'string' && typeof r.after === 'string' && typeof r.hasTwin === 'boolean' && num(r.of) && count(r.place) && typeof r.text === 'string' && [r.copiedAt, r.batch].every(v => none(v) || num(v));
  const kept = raw => !isObj(raw) || typeof raw.plan !== 'string' || !Number.isInteger(raw.turn) || typeof raw.isKept !== 'boolean' ? null : { plan: raw.plan, turn: raw.turn, isKept: raw.isKept, why: text(raw.why) };
  const page = raw => { if (!isObj(raw) || !text(raw.id)) return null; const R = raw.remarks, isGood = none(R) || Array.isArray(R) && R.every(remark), plan = none(raw.plan) ? null : planRow(raw.plan);
    return { id: raw.id, title: text(raw.title), place: text(raw.place), modifiedAt: num(raw.modifiedAt) ? raw.modifiedAt : null, text: typeof raw.text === 'string' ? raw.text : null, why: text(raw.why), isCut: raw.isCut === true,
      plan, remarks: isGood && R ? R.map(({ id, quote, before, after, hasTwin, of, place, text, copiedAt, batch }) => ({ id, quote, before, after, hasTwin, of, place, text, copiedAt: copiedAt ?? null, batch: batch ?? null })) : null, remarksWhy: isGood ? text(raw.remarksWhy) : 'Les remarques déjà gardées n’ont pas pu être lues.' }; };

  // The same state, `now - at` later. Everything that ages does it here, so a shell that goes silent ends as « inconnu ».
  function view(st, at, now) {
    if (!st) return { isUnknown: true, why: 'aucune lecture reçue', sessions: [], limits: null, noLimit: { five: 'aucune lecture', week: 'aucune lecture' }, tasks: null, unreadableTasks: 0, portrait: null, absent: [] };
    const gone = Math.max(0, now - at), age = st.readAt === null ? null : now - st.readAt;
    const why = !st.sessions ? st.unknownWhy || (age === null ? 'aucune lecture' : 'raison inconnue') : age === null ? 'heure de lecture inconnue'
      : age > STALE ? `dernière lecture il y a ${coarse(age)}` : age < -STALE ? 'heure de lecture incohérente' : null;
    const L = st.limits, noLimit = { five: 'aucune lecture', week: 'aucune lecture' }; let limits = null;
    if (L) {
      const readMsAgo = L.readMsAgo + gone; limits = { readMsAgo, isOld: L.isOld || readMsAgo > OLD, five: null, week: null };
      for (const k of ['five', 'week']) {
        const v = L[k], left = v && v.resetsInMs !== null ? v.resetsInMs - gone : null;
        if (!v) noLimit[k] = limits.isOld ? `dernière lecture il y a ${coarse(readMsAgo)}` : 'absente de la dernière lecture'; else if (left !== null && left <= 0) noLimit[k] = 'remise à zéro passée'; else limits[k] = { ...v, resetsInMs: left };
      }
    }
    return { isUnknown: why !== null, why, sessions: why !== null ? [] : st.sessions.map(s => ({ ...s, sinceMs: s.sinceMs === null ? null : s.sinceMs + gone })), limits, noLimit, tasks: st.tasks, unreadableTasks: st.unreadableTasks, portrait: st.portrait, absent: st.absent };
  }

  const early = v => !!v && v.fullEarlyMs !== null && v.fullEarlyMs > 0;
  const sentence = v => early(v) ? `plein ${long(v.fullEarlyMs)} trop tôt` : v.landing === null ? 'rythme inconnu' : v.landing >= 99.5 ? 'plein après la remise à zéro' : `tu campes à ${Math.round(v.landing)} %`;
  const ago = ms => ms < MIN ? 'un instant' : ms < H ? `${Math.floor(ms / MIN)} min` : ms < 24 * H ? `${Math.floor(ms / H)} h ${String(Math.floor(ms % H / MIN)).padStart(2, '0')}` : `${Math.floor(ms / 24 / H)} j ${Math.floor(ms % (24 * H) / H)} h`;
  const coarse = ms => ms < MIN ? 'un instant' : ms < H ? `${Math.floor(ms / MIN)} min` : ms < 24 * H ? `${Math.floor(ms / H)} h` : `${Math.floor(ms / 24 / H)} j`;
  const long = ms => ms < MIN ? 'un instant' : ms >= H && ms < 10 * H ? ago(ms).replace(/ 00$/, '') : ms < 24 * H ? coarse(ms) : ago(ms).replace(/ 0 h$/, '');
  // The name of the note a link in a note leads to, or null when it leads elsewhere. The shell reads the same ones: scene/work/links.json.
  const noteNamed = to => { let t; try { t = decodeURIComponent(to.replace(/[?#].*$/, '')); } catch { return null; } t = t.replace(/^\.\//, ''); return !t.includes('/') && (/\.md$/i.test(t) || /#[^/]*\.md$/i.test(to)) ? t.replace(/\.md$/i, '').trim() || null : null; };
  return { check, view, documents, memory, page, plans, kept, noteNamed, glue, sentence, early, ago, coarse, STALE };
})();
