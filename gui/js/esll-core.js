window.WHA = (function () {
  const modules = {};
  const cache = {};
  const apiCache = {};
  const inFlight = {};
  let activeUserRequests = 0;
  let currentMod = 'audit';
  let jobGeneration = 0;

  const CACHE_TTL = {
    'system:overview': 300000,
    'system:overview_counts': 300000,
    'system:telemetry': 2500,
    'system:processes': 4000,
    'drivers:list': 300000,
    'drivers:problems': 300000,
    'drivers:backups': 300000,
    'programs:installed': 300000,
    'programs:quarantine_list': 300000,
    'programs:hangar_catalog': 300000,
    'storage:drives': 120000,
    'optimizer:clean_scan': 300000,
    'optimizer:startup_list': 300000,
    'optimizer:services_list': 300000,
    'optimizer:perf_read': 300000,
    'optimizer:debloat_list': 300000,
    'privacy:overview': 300000,
    'privacy:tracking_list': 300000,
    'privacy:ports': 300000,
    'privacy:permissions': 300000,
    'privacy:persistence': 300000,
    'automation:tasks_list': 300000,
    'automation:backups_list': 300000,
    'benchmark:history': 300000
  };

  const READ_ONLY_NO_CACHE = {
    'programs:leftovers': true,
    'programs:winget_updates': true,
    'programs:hangar_search': true,
    'system:dns_test': true,
    'system:open_location': true,
    'storage:reveal': true,
    'benchmark:cpu': true,
    'benchmark:memory': true,
    'benchmark:disk': true
  };

  function toast(msg) {
    if (!msg) return;
    let box = document.getElementById('wha-toast');
    if (!box) {
      box = document.createElement('div');
      box.id = 'wha-toast';
      box.setAttribute('role', 'status');
      box.className = 'wha-toast';
      document.body.appendChild(box);
    }
    box.textContent = msg;
    box.classList.add('show');
    clearTimeout(box._t);
    box._t = setTimeout(function () { box.classList.remove('show'); }, 2600);
  }

  function lang() {
    return window.WHA_LANG === 'ru' ? 'ru' : 'en';
  }

  function t(en, ru) {
    return lang() === 'ru' ? (ru || en) : en;
  }

  function esc(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }

  function fmtBytes(bytes) {
    const b = Number(bytes || 0);
    if (b < 1024) return b + ' B';
    if (b < 1048576) return (b / 1024).toFixed(1) + ' KB';
    if (b < 1073741824) return (b / 1048576).toFixed(1) + ' MB';
    return (b / 1073741824).toFixed(2) + ' GB';
  }

  function cacheKey(mod, action, args) {
    return mod + ':' + action + ':' + JSON.stringify(args || {});
  }

  function invalidateModuleCache(mod) {
    const prefix = mod + ':';
    Object.keys(apiCache).forEach(function (k) {
      if (k.indexOf(prefix) === 0) delete apiCache[k];
    });
    if (mod === 'system') {
      delete cache.ov;
      delete cache.ovCounts;
      delete cache.tel;
    } else if (mod === 'privacy') {
      delete cache.sec;
    } else if (mod === 'programs') {
      delete cache.programs;
    }
  }

  async function api(mod, action, args, opts) {
    const ma = mod + ':' + action;
    const ttl = CACHE_TTL[ma] || 0;
    const key = cacheKey(mod, action, args);
    const force = opts && opts.force;
    const isBg = opts && opts.bg;

    if (ttl > 0 && !force) {
      const hit = apiCache[key];
      if (hit && (Date.now() - hit.ts) < ttl) {
        return hit.data;
      }
      if (inFlight[key]) {
        return inFlight[key];
      }
    }

    if (!isBg) activeUserRequests++;
    const p = fetch('/api/mod/' + encodeURIComponent(mod) + '/' + encodeURIComponent(action), {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(args || {})
    })
      .then(function (r) { return r.json(); })
      .then(function (data) {
        if (ttl > 0 && data && data.ok !== false) {
          apiCache[key] = { ts: Date.now(), data: data };
        } else if (!ttl && !READ_ONLY_NO_CACHE[ma]) {
          invalidateModuleCache(mod);
        }
        return data;
      })
      .finally(function () {
        delete inFlight[key];
        if (!isBg) activeUserRequests = Math.max(0, activeUserRequests - 1);
      });

    if (ttl > 0) inFlight[key] = p;
    return p;
  }

  async function runJob(mod, action, args, logEl, onDone) {
    const generation = ++jobGeneration;
    if (logEl) {
      logEl.classList.remove('hidden');
      logEl.textContent = t('Starting job...', 'Запуск задачи...');
    }
    const start = await fetch('/api/job/start', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ mod: mod, action: action, args: args || {} })
    }).then(function (r) { return r.json(); });

    if (!start.ok) {
      if (logEl) logEl.textContent = 'Error: ' + (start.error || 'failed');
      if (onDone) onDone({ ok: false, error: start.error });
      return;
    }

    const jid = start.id;
    while (generation === jobGeneration) {
      await new Promise(resolve => setTimeout(resolve, 650));
      try {
        const st = await fetch('/api/job/status?id=' + encodeURIComponent(jid)).then(function (r) { return r.json(); });
        if (logEl && st.logs && st.logs.length) {
          logEl.textContent = st.logs.join('\n');
          logEl.scrollTop = logEl.scrollHeight;
        }
        if (st.done) {
          if (generation !== jobGeneration) return;
          if (onDone) onDone(st.result || { ok: false, error: st.error });
          return;
        }
      } catch (e) {
        if (generation !== jobGeneration) return;
        if (onDone) onDone({ ok: false, error: String(e) });
        return;
      }
    }
  }

  function registerModule(id, modObj) {
    modules[id] = modObj;
  }

  function switchModule(id, opts) {
    if (modules[currentMod] && modules[currentMod].leave) {
      try { modules[currentMod].leave(); } catch (e) { }
    }
    currentMod = id;
    if (id === 'programs' && opts && !['rem','quar'].includes(opts.tab)) opts = {};
    if (id === 'drivers' && opts && opts.tab === 'wu') opts = {};
    document.querySelectorAll('.mod-btn').forEach(function (b) {
      b.classList.toggle('active', b.getAttribute('data-mod') === id);
    });

    const isAudit = (id === 'audit');
    const auditEls = [
      document.querySelector('.stats'),
      document.querySelector('.bar'),
      document.querySelector('main.content'),
      document.querySelector('footer')
    ];
    auditEls.forEach(function (el) {
      if (el) el.classList.toggle('hidden', !isAudit);
    });
    const crit = document.getElementById('audit-criteria');
    if (crit && !isAudit) crit.classList.add('hidden');

    const modView = document.getElementById('mod-view');
    if (modView) {
      modView.classList.toggle('hidden', isAudit);
      if (!isAudit && modules[id] && modules[id].render) {
        const panel = document.createElement('div');
        modView.replaceChildren(panel);
        Promise.resolve(modules[id].render(panel, opts || {})).catch(err => {
          panel.textContent = t('Unable to load: ', 'Ошибка загрузки: ') + err.message;
        });
      }
    }
  }

  function refreshActiveModule() {
    if (currentMod !== 'audit' && modules[currentMod] && modules[currentMod].render) {
      const modView = document.getElementById('mod-view');
      if (modView) switchModule(currentMod);
    }
  }

  return {
    t: t,
    esc: esc,
    fmtBytes: fmtBytes,
    api: api,
    invalidate: invalidateModuleCache,
    runJob: runJob,
    cache: cache,
    toast: toast,
    registerModule: registerModule,
    switchModule: switchModule,
    refreshActiveModule: refreshActiveModule
  };
})();
