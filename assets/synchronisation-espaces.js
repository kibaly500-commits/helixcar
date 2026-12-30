/* Invalidation privée, regroupement des événements et protection des éditions. */
(function () {
  'use strict';
  var session = null, channels = [], timer = null, debounce = null, running = false;
  var context = null, epoch = 0, revision = 0, pending = false, currentPage = '';
  var dirty = new Set(), details = new Map(), lastRun = 0;
  var loaders = {
    'admin-dashboard': ['chargerAccueilAdmin', 'chargerMissionsUnifiees'], 'admin-clients': ['chargerClientsAdmin'],
    'admin-candidatures': ['loadCandidatures'], 'admin-professionnels': ['loadConvoyeursActifs'],
    'admin-metiers': ['chargerValidationMetiers'],
    'admin-planning': ['chargerPlanningHelixCar'],
    'admin-operations': ['chargerMissionsUnifiees'], 'admin-missions': ['loadMissions'], 'admin-autres-missions': ['loadMissions'], 'admin-opportunites': ['loadOpportunitesAdmin'],
    'admin-recompenses': ['loadRecompensesAdmin'], 'admin-facturation': ['loadFacturationAdmin'], 'admin-devis': ['loadDemandesDevis'],
    'admin-infos': ['chargerCentreInformationsAdmin'], 'admin-recontact': ['loadRecontacts'],
    'admin-acquisition': ['loadAcquisition'], 'admin-parametres': ['loadParametresAdmin'],
    'client-dashboard': ['loadDemandesClient', 'loadFideliteCarte', 'loadMissionsResumeClient'],
    'client-devis': ['hcChargerDevisClient'],
    'client-planning': ['chargerPlanningClient'], 'client-missions': ['loadMissionsClient'], 'client-infos': ['loadInfosClient'],
    'client-fidelite': ['loadFideliteClient'], 'client-notation': ['loadEvaluationsClient'],
    'client-profil': ['hcSyncProfilClient'],
    'convoyeur-dashboard': ['loadDashboardMissionsPreview', 'hcSyncStatsPartenaire'],
    'convoyeur-planning': ['chargerPlanningConvoyeur'], 'convoyeur-missions': ['loadMissionsConvoyeur'],
    'convoyeur-opportunites': ['loadOpportunitesPartenaire'],
    'convoyeur-historique': ['loadHistoriqueConvoyeur'],
    'convoyeur-facturation': ['loadFacturationConvoyeur'],
    'convoyeur-profil': ['hcSyncProfilPartenaire']
  };
  function page() { var el = document.querySelector('.page.active'); return el && el.id.replace(/^page-/, ''); }
  function role() { return typeof currentRole === 'string' ? currentRole : ''; }
  function editing() {
    var active = document.activeElement;
    return dirty.has(page()) || !!document.querySelector('.modal-overlay.open,dialog[open]') ||
      !!(active && active.matches('input,textarea,select,[contenteditable="true"],iframe')) ||
      (typeof _adminInfosBusy !== 'undefined' && _adminInfosBusy) ||
      (typeof _adminInfosCorrection !== 'undefined' && !!_adminInfosCorrection);
  }
  function visible() { return !document.hidden && navigator.onLine !== false && !!session && !!role(); }
  function detailKey(el) {
    var card = el.closest('[data-demande]'), group = el.closest('[data-groupe-demandes]');
    return page() + ':' + (el.id || (card ? card.dataset.demande : group ? group.dataset.groupeDemandes : '') + ':' + el.className);
  }
  function rememberDetails() {
    document.querySelectorAll('.page.active details').forEach(function (el) { details.set(detailKey(el), el.open); });
  }
  function restoreDetails() {
    document.querySelectorAll('.page.active details').forEach(function (el) {
      var key = detailKey(el); if (details.has(key) && el.open !== details.get(key)) el.open = details.get(key);
    });
  }
  function safe(cycle) {
    if (!cycle) return true;
    var ok = visible() && cycle.epoch === epoch && cycle.page === page() && cycle.revision === revision && !editing();
    if (!ok && cycle.epoch === epoch) pending = true;
    return ok;
  }
  function plan() {
    clearTimeout(timer);
    if (visible()) timer = setTimeout(function () { request(0); }, 10000);
  }
  window.hcSyncProfilClient = async function () {
    var cycle = context, rows = await chargerDemandesClient();
    if (!safe(cycle)) return;
    if (window._currentClient) {
      window._currentClient.demandes = rows;
      window._currentClient.profil = rows[0] || {};
      loadProfilClient();
    }
  };
  window.hcSyncProfilPartenaire = async function () {
    var cycle = context, conv = window._currentConvoyeur;
    if (!conv) return;
    var res = await sbAuth.from('convoyeurs').select('*').eq('id', conv.id).single();
    if (res.error || !res.data || !safe(cycle)) return;
    window._currentConvoyeur = res.data;
    remplirProfilConvoyeur(res.data);
    if (typeof chargerMesBadges === 'function') await chargerMesBadges();
  };
  window.hcSyncStatsPartenaire = async function () {
    var cycle = context, conv = window._currentConvoyeur;
    if (!conv) return;
    var res = await sbAuth.from('convoyeurs').select('id,note,nb_missions,km_total').eq('id', conv.id).single();
    if (res.error || !res.data || !safe(cycle) || window._currentConvoyeur !== conv) return;
    Object.assign(conv, res.data);
    var km = document.getElementById('conv-stat-km');
    if (km) km.textContent = (conv.km_total || 0).toLocaleString('fr-FR');
  };
  // Seuls ces textes dérivés peuvent changer dans une fiche ouverte.
  async function syncStatsDossier() {
    var target = document.getElementById('dossier-stats-note');
    if (role() !== 'admin' || !target || !target.closest('.modal-overlay.open')) return;
    var id = target.dataset.partenaireId, token = epoch, user = session && session.user.id;
    if (!id) return;
    var res = await sbAuth.from('convoyeurs').select('id,note,nb_missions,km_total').eq('id', id).single();
    if (res.error || !res.data || !visible() || token !== epoch || role() !== 'admin' ||
        !session || session.user.id !== user || document.getElementById('dossier-stats-note') !== target ||
        !target.closest('.modal-overlay.open')) return;
    var c = res.data;
    function set(id, value) {
      var el = document.getElementById(id);
      if (el && el.textContent !== String(value)) el.textContent = value;
    }
    set('dossier-stats-km', (c.km_total || 0) + ' km');
    // La moyenne exacte et le nombre de missions terminées proviennent de
    // leurs lectures respectives, pas des agrégats historiques non filtrés.
    // Ne pas reconstruire les sections pendant qu’un administrateur lit un avis.
    if(typeof chargerAvisPartenaire==='function'&&!target.closest('.modal-overlay').querySelector('#dossier-avis-liste details[open]')) await chargerAvisPartenaire(id);
    if(typeof chargerMissionsEffectueesPartenaire==='function'&&!target.closest('.modal-overlay').querySelector('#dossier-missions-liste details[open]')) await chargerMissionsEffectueesPartenaire(id);
    if (window._convoyeursActifsData && window._convoyeursActifsData[id]) Object.assign(window._convoyeursActifsData[id], c);
  }
  async function refresh() {
    clearTimeout(debounce); debounce = null;
    if (!visible()) { pending = true; return; }
    if (running) { pending = true; plan(); return; }
    if (editing()) {
      pending = true; running = true;
      try { await syncStatsDossier(); } catch (e) { /* Nouvelle tentative au prochain signal. */ }
      finally { running = false; plan(); }
      return;
    }
    running = true; pending = false; lastRun = Date.now(); rememberDetails();
    var cycle = { epoch: ++epoch, page: page(), revision: revision };
    var scroll = { x: window.scrollX, y: window.scrollY }, scrollChanged = false;
    function scrolled() { scrollChanged = true; }
    window.addEventListener('scroll', scrolled, { passive: true });
    try {
      var tasks = [];
      (loaders[cycle.page] || []).forEach(function (name) {
        if (typeof window[name] !== 'function') return;
        context = cycle;
        try { tasks.push(Promise.resolve(window[name](true))); }
        catch (e) { pending = true; }
        finally { context = null; }
      });
      if (role() === 'admin') {
        if (!['admin-dashboard','admin-infos'].includes(cycle.page) && typeof chargerCentreInformationsAdmin === 'function') tasks.push(chargerCentreInformationsAdmin(true));
        if (typeof majCompteursMenuAdmin === 'function') tasks.push(majCompteursMenuAdmin());
        if (typeof majBadgeDemandes === 'function') tasks.push(majBadgeDemandes(true));
        if (typeof majBadgeCandidatures === 'function') tasks.push(majBadgeCandidatures());
      }
      if (['client','convoyeur'].includes(role()) && typeof window.hcCompteursParcours === 'function') tasks.push(window.hcCompteursParcours());
      if (role() === 'convoyeur' && typeof chargerBadgesIdentite === 'function') tasks.push(chargerBadgesIdentite());
      if (typeof verifierAccesPartenaireEnCours === 'function' && role() === 'convoyeur') tasks.push(verifierAccesPartenaireEnCours());
      if (window.HCNotifications) tasks.push(window.HCNotifications.refresh());
      await Promise.allSettled(tasks);
      restoreDetails();
      if (safe(cycle) && !scrollChanged && window.scrollY !== scroll.y) window.scrollTo(scroll.x, scroll.y);
    } finally {
      window.removeEventListener('scroll', scrolled);
      running = false; plan();
      if (pending && !editing() && visible()) request(1000);
    }
  }
  function request(delay) {
    pending = true;
    if (!visible() || running) return;
    clearTimeout(debounce);
    debounce = setTimeout(refresh, delay == null ? 700 : delay);
  }
  function disconnect() {
    clearTimeout(timer); clearTimeout(debounce); timer = debounce = null; ++epoch;
    channels.forEach(function (c) { sbAuth.removeChannel(c); }); channels = [];
  }
  async function connect() {
    disconnect();
    if (!visible()) return;
    if (!sbAuth.channel) { plan(); request(0); return; }
    var expected = epoch;
    try {
      await sbAuth.realtime.setAuth(session.access_token);
      if (expected !== epoch || !visible()) return;
      var topics = ['hc:user:' + session.user.id];
      if (role() === 'admin') topics.push('hc:admin');
      if (role() === 'convoyeur') topics.push('hc:partenaires');
      topics.forEach(function (topic) {
        var channel = sbAuth.channel(topic, { config: { private: true } })
          .on('broadcast', { event: 'changed' }, function () { request(); })
          .subscribe(function (status) { if (status === 'SUBSCRIBED') request(); });
        channels.push(channel);
      });
    } catch (e) { /* Le contrôle périodique prend le relais. */ }
    plan(); request(0);
  }
  document.addEventListener('input', function (e) {
    ++revision;
    if (e.target.closest('.page.active') && !/recherche|filtre|search/i.test(e.target.id || '') && e.target.type !== 'search') dirty.add(page());
  }, true);
  document.addEventListener('change', function (e) {
    ++revision;
    if (e.target.closest('.page.active') && !/recherche|filtre|search/i.test(e.target.id || '')) dirty.add(page());
  }, true);
  document.addEventListener('toggle', function (e) { if (e.target.matches('details')) details.set(detailKey(e.target), e.target.open); }, true);
  document.addEventListener('focusout', function () { if (pending) request(500); });
  document.addEventListener('reset', function () { dirty.delete(page()); request(); }, true);
  document.addEventListener('visibilitychange', function () { if (document.hidden) disconnect(); else connect(); });
  window.addEventListener('offline', disconnect);
  window.addEventListener('online', connect);
  window.addEventListener('pageshow', function (e) { if (e.persisted) connect(); });
  window.addEventListener('pagehide', disconnect);
  window.addEventListener('hc:page', function () { currentPage = page(); dirty.delete(currentPage); ++revision; rememberDetails(); if (pending) request(); });
  window.addEventListener('hc:role-ready', connect);
  new MutationObserver(function () {
    restoreDetails();
    if (pending && !editing() && !running && Date.now() - lastRun > 1000) request();
  }).observe(document.getElementById('app') || document.body, { childList: true, subtree: true });

  // Après une écriture réussie : relecture immédiate, sans toucher au résultat HTTP.
  var originalFetch = window.fetch;
  window.fetch = function (input, options) {
    var url = typeof input === 'string' ? input : input && input.url || '';
    var method = (options && options.method || input && input.method || 'GET').toUpperCase();
    var isWrite = url.indexOf(SUPABASE_URL + '/') === 0 && method !== 'GET' && method !== 'OPTIONS' &&
      (!url.includes('/rpc/') || /\/(evaluer|enregistrer|valider|corriger|soumettre|accepter|refuser|publier|postuler|annuler|supprimer|confirmer|modifier|finaliser|decider|repondre|mettre)/.test(url));
    var startRevision = revision, startPage = page();
    return originalFetch.apply(this, arguments).then(function (response) {
      if (isWrite && response.ok) (response.status === 204 ? Promise.resolve(null) : response.clone().text().then(function (text) { return text.trim() ? JSON.parse(text) : null; })).then(function (body) {
        if (body === 0 || body === false || (Array.isArray(body) && !body.length) || (body && (body.ok === false || body.error))) return;
        if (startRevision === revision && startPage === page()) dirty.delete(startPage);
        request(300);
      }).catch(function () { request(300); });
      return response;
    });
  };
  window.HCSync = { capture: function () { return context; }, safe: safe, request: request, refresh: refresh,
    navigation: function () { ++epoch; ++revision; } };
  if (typeof sbAuth !== 'undefined' && sbAuth) {
    sbAuth.auth.onAuthStateChange(function (event, next) {
      setTimeout(function () {
        if (!next) { session = null; dirty.clear(); details.clear(); disconnect(); return; }
        var changed = !session || session.user.id !== next.user.id;
        session = next;
        if (changed) { dirty.clear(); details.clear(); }
        connect();
      }, 0);
    });
    sbAuth.auth.getSession().then(function (r) { if (!session) { session = r.data && r.data.session; connect(); } });
  }
  var topbar = document.querySelector('.topbar');
  if (topbar) {
    var button = document.createElement('button'); button.className = 'btn btn-sm btn-outline';
    button.textContent = 'Actualiser'; button.title = 'Les données se mettent aussi à jour automatiquement';
    button.addEventListener('click', function () { request(0); });
    // Le titre et les actions passent sur deux lignes si nécessaire sur mobile.
    topbar.style.flexWrap = 'wrap'; topbar.style.gap = '10px';
    var actions = topbar.querySelector('.topbar-actions') || topbar;
    actions.style.flexWrap = 'wrap';
    actions.appendChild(button);
  }
})();
