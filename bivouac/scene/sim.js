// Fake, deterministic data shared by the three mock-ups. Pure function of time:
// SIM.at(ms, scenario) always gives the same state, so a frame can be captured.
// Scenarios: 'normal' | 'calme' | 'plein' | 'inconnu'. Nothing here is real.
(() => {
  const MIN = 60e3, H = 60 * MIN;
  const S = (id, name, folder, base) => ({ id, name, folder, ...base });
  const JOBS = ['relire les tests', 'chercher les appels', 'écrire le correctif', 'vérifier la page', 'comparer les versions', 'lire la documentation', 'mesurer la durée', 'refaire la figure'];
  const MODELS = ['opus', 'sonnet', 'sonnet', 'haiku'];
  // Agents come and go on a fixed cycle; each has progress 0..1 (elapsed share, not a promise).
  function crew(seed, slots, t) {
    const out = [];
    for (let i = 0; i < slots; i++) {
      const life = 26e3 + ((seed * 7 + i * 13) % 5) * 7e3, gap = 5e3 + ((seed + i * 3) % 4) * 2e3, cycle = life + gap;
      const p = t + seed * 9100 + i * 8300, n = Math.floor(p / cycle), into = p - n * cycle;
      const k = (seed * 5 + i * 3 + n) % JOBS.length;
      out.push({ id: `${seed}-${i}-${n}`, slot: i, name: JOBS[k], model: MODELS[(seed + i + n) % 4], sinceMs: into, progress: Math.min(1, into / life), isDone: into >= life });
    }
    return out;
  }
  function at(t, scenario = 'normal') {
    const loop = t % 60e3;
    if (scenario === 'inconnu') return { t, scenario, isUnknown: true, unknownWhy: 'claude agents ne répond pas depuis 4 min', sessions: undefined, limits: { readMsAgo: 3 * H, five: undefined, week: undefined }, tasks: undefined, portrait: undefined };
    // state: 'attend' (needs the person) | 'travaille' | 'repos'
    let sessions = [
      S('a', 'Relire les branches de la nuit', 'atelier', { state: 'travaille', sinceMs: 14 * MIN + t, crew: crew(1, 3, t), beat: 0.9 }),
      S('b', 'Migration des livres', 'bibliotheque', loop > 12e3 && loop < 48e3
        ? { state: 'attend', sinceMs: loop - 12e3 + 4 * MIN, crew: [], ask: 'Je pousse les six commits sur main ? Les 554 tests passent.', beat: 0 }
        : { state: 'travaille', sinceMs: 6 * MIN + t, crew: crew(2, 1, t), beat: 0.6 }),
      S('c', 'Carte des étapes', 'voyages', { state: 'travaille', sinceMs: 41 * MIN + t, crew: crew(3, 2, t), beat: 0.5 }),
      S('d', 'Grille à seuil caché', 'grilles', { state: 'repos', sinceMs: 1.4 * H + t, crew: [], beat: 0 }),
      S('e', 'Comparer deux services', 'grilles', { state: 'repos', sinceMs: 3 * H + t, crew: [], beat: 0 }),
      S('f', "Brouillon de l'article", 'ecrits', { state: 'repos', sinceMs: 5.2 * H + t, crew: [], beat: 0 }),
    ];
    let five = { percent: 34 + (t / 60e3) * 0.6, resetsInMs: 2.6 * H - t, fullInMs: 3.4 * H, line: 'plein après la remise à zéro' };
    let week = { percent: 51, resetsInMs: 3 * 24 * H - t, fullInMs: 4.1 * 24 * H, landing: 77, line: 'tu campes à 77 %' };
    if (scenario === 'calme') sessions = sessions.slice(3).concat(S('a', 'Relire les branches de la nuit', 'atelier', { state: 'repos', sinceMs: 20 * MIN + t, crew: [], beat: 0 }));
    if (scenario === 'plein') {
      sessions = sessions.map((s, i) => i < 5 ? { ...s, state: i === 1 || i === 3 ? 'attend' : 'travaille', ask: i === 1 ? 'Je pousse les six commits sur main ? Les 554 tests passent.' : i === 3 ? 'Deux seuils conviennent à cette grille. Je garde le 7 ou je la rejette ?' : undefined, crew: i === 1 || i === 3 ? [] : crew(i + 1, 5, t), beat: 1 } : s)
        .concat(S('g', 'Mise à jour des dépendances', 'outils', { state: 'travaille', sinceMs: 2 * MIN + t, crew: crew(7, 4, t), beat: 1 }), S('h', 'Un nom de session vraiment très long qui ne tient jamais sur une seule ligne', 'atelier', { state: 'travaille', sinceMs: 9 * MIN + t, crew: crew(8, 2, t), beat: 0.7 }));
      five = { percent: 91 + (t / 60e3) * 2, resetsInMs: 1.1 * H - t, fullInMs: 0.35 * H, line: 'plein 45 min trop tôt' };
      week = { percent: 78, resetsInMs: 2.2 * 24 * H - t, fullInMs: 1.3 * 24 * H, landing: 100, line: 'plein 21 h trop tôt' };
    }
    const tasks = [
      { id: 't1', text: 'Relancer la vérification de la sauvegarde', who: 'toi', due: '18 juin', dueInDays: 3, project: 'outils' },
      { id: 't2', text: "Valider les couleurs de l'affiche", who: 'toi' },
      { id: 't3', text: "Relire la correction des alertes avant fusion", who: 'claude' },
      { id: 't4', text: 'Renouveler la connexion', who: 'toi', due: 'en retard, 12 juin', dueInDays: -3, project: 'outils' },
    ];
    return { t, scenario, isUnknown: false, sessions, limits: { readMsAgo: 40e3, five, week }, tasks, portrait: { percent: 95, propositions: 2 } };
  }
  const ago = ms => ms < MIN ? "à l'instant" : ms < H ? `${Math.floor(ms / MIN)} min` : ms < 24 * H ? `${Math.floor(ms / H)} h ${String(Math.floor(ms % H / MIN)).padStart(2, '0')}` : `${Math.floor(ms / 24 / H)} j ${Math.floor(ms % (24 * H) / H)} h`;
  window.SIM = { at, ago };
})();
