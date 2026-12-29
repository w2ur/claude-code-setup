// Invented states, in the shape of SceneState as Swift encodes it: nil fields are absent.
const MIN = 6e4, H = 60 * MIN;
export const session = (id, name, state, o = {}) => ({ id, name, folder: 'atelier', state, sinceMs: 5 * MIN, endsWithQuestion: false, crew: [], ...o });
export const PORTRAIT = { text: '# Camille\n\n- Marche le matin.\n- Répond aux lettres.\n\nAime les gares : toutes.\n', modifiedAt: Date.now() - 50 * H, sheets: [{ date: '2025-06-08', changes: [{ kind: 'change', before: 'Marche le matin.', after: 'Marche le soir.' }, { kind: 'retire', before: '- Répond aux lettres.' }, { kind: 'ajoute', after: 'Dessine des phares.', source: 'note du 7' }], notes: [] }] };
// Another Mac: Claude Code and nothing of the owner's.
export const bare = (o = {}) => { const { limits, tasks, portrait, ...S } = good(); return { ...S, absent: ['limites', 'taches', 'portrait'], ...o }; };
export const good = (o = {}) => ({
  readAt: Date.now() - 2000, sessions: [session('s1', 'Trier les photos du mur', 'travaille', { crew: [{ id: 'a1', name: 'relire les tests', model: 'opus', sinceMs: 1000, isDone: false }] }), session('s2', 'Traduire la notice', 'attend', { ask: 'Je garde la virgule ?' }), session('s3', 'Plan de la bibliothèque', 'repos')],
  limits: { readMsAgo: 40e3, isOld: false, five: { percent: 34, resetsInMs: 2 * H, landing: 60 }, week: { percent: 51, resetsInMs: 70 * H, landing: 100, fullEarlyMs: 21 * H } },
  tasks: [{ id: 't1', text: 'Tâche inventée', who: 'toi', folder: 'atelier', project: 'atelier', addedMsAgo: 50 * H, isDone: false }, { id: 't2', text: 'Autre tâche', who: 'claude', due: '25 déc.', dueInDays: 3, folder: 'Dev', isDone: false }], unreadableTasks: 0, portrait: PORTRAIT, pitches: {}, absent: [], ...o,
});
