/* ==========================================================================
   Mordor — Frontend Application Controller
   Headerless Single-Workspace Shell + Loopback Relay Bridge
   ========================================================================== */

(function () {
  'use strict';

  const state = {
    profiles: [],
    activeProfileId: '',
    settings: {
      themeMode: 'dark',
      seedColor: 'cobalt-blue',
      confirmWrites: true,
      defaultChatMode: 'chat',
      defaultModel: 'gpt-5.4',
      customModelId: '',
      reasoningEffort: 'medium',
      webSearchEnabled: false,
      workspaceFolder: ''
    },
    ontologies: [],
    activeOntology: '',
    threads: [],
    activeThreadId: '',
    threadFilter: '',
    editingMsgIndex: null,
    connectionVerified: null,
    pendingConfirmResolve: null
  };

  const $ = (id) => document.getElementById(id);

  async function copyToClipboard(text) {
    const str = String(text ?? '');
    if (navigator.clipboard && navigator.clipboard.writeText) {
      try {
        await navigator.clipboard.writeText(str);
        return true;
      } catch { /* fallback below */ }
    }
    try {
      const ta = document.createElement('textarea');
      ta.value = str;
      ta.setAttribute('readonly', '');
      ta.style.position = 'fixed';
      ta.style.top = '-9999px';
      ta.style.left = '-9999px';
      document.body.appendChild(ta);
      ta.select();
      const ok = document.execCommand('copy');
      document.body.removeChild(ta);
      return Boolean(ok);
    } catch {
      return false;
    }
  }

  function esc(str) {
    if (str === null || str === undefined) return '';
    return String(str)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  let toastTimer = null;
  function toast(msg) {
    const el = $('snackbar');
    if (!el) return;
    el.textContent = msg;
    el.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => el.classList.remove('show'), 3000);
  }

  async function relayFetch(path, method = 'GET', bodyObj = null) {
    const opts = {
      method,
      headers: {
        'X-Mordor-Client': '1',
        'Accept': 'application/json'
      }
    };
    if (bodyObj !== null) {
      opts.headers['Content-Type'] = 'application/json';
      opts.body = JSON.stringify(bodyObj);
    }
    try {
      const resp = await fetch(path, opts);
      const text = await resp.text();
      try {
        return JSON.parse(text);
      } catch (_) {
        return { ok: resp.ok, status: resp.status, error: text || `HTTP ${resp.status}` };
      }
    } catch (err) {
      return { ok: false, status: 0, error: `Local relay unreachable: ${err.message}` };
    }
  }

  function askWriteConfirmation(summary, detailText) {
    return new Promise((resolve) => {
      state.pendingConfirmResolve = resolve;
      $('confirmModalSummary').textContent = summary;
      $('confirmModalDetails').textContent = detailText;
      $('confirmModalBackdrop').classList.add('open');
    });
  }

  async function palantirCall({ method = 'GET', path, query = null, body = null, profileId = '', skipConfirm = false }) {
    const upper = String(method || 'GET').toUpperCase();
    const isReadOnlyPost =
      upper === 'POST' &&
      (/\/objects\/[^/]+\/(search|aggregate)$/i.test(path) ||
       /\/objectSets\/loadObjects$/i.test(path) ||
       /\/actions\/[^/]+\/validate$/i.test(path));

    if (!skipConfirm && state.settings.confirmWrites && ['POST', 'PUT', 'PATCH', 'DELETE'].includes(upper) && !isReadOnlyPost) {
      const prof = getActiveProfile();
      const summary = `${upper} ${path} on ${prof ? prof.name : 'active Palantir instance'}`;
      const details = JSON.stringify({ method: upper, path, query, body }, null, 2);
      const approved = await askWriteConfirmation(summary, details);
      if (!approved) {
        return { ok: false, cancelled: true, status: 0, error: 'Cancelled by user.' };
      }
    }

    return await relayFetch('/api/palantir/request', 'POST', {
      profileId: profileId || state.activeProfileId,
      method: upper,
      path,
      query,
      body
    });
  }

  function getActiveProfile() {
    return state.profiles.find((p) => p.id === state.activeProfileId) || null;
  }

  /* ---- Theme & Dynamic Seed ---- */

  function applyThemeAndSeed() {
    let mode = state.settings.themeMode || 'dark';
    if (mode === 'system') {
      mode = window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark';
    }
    document.documentElement.setAttribute('data-theme', mode);
    document.documentElement.setAttribute('data-seed', state.settings.seedColor || 'cobalt-blue');

    document.querySelectorAll('#themeModePicker .chip').forEach((c) => {
      c.classList.toggle('selected', c.dataset.tmode === (state.settings.themeMode || 'dark'));
    });
    document.querySelectorAll('#seedColorPicker .seed-swatch').forEach((sw) => {
      sw.classList.toggle('active', sw.dataset.seed === (state.settings.seedColor || 'cobalt-blue'));
    });
    const cw = $('confirmWritesCheckbox');
    if (cw) cw.checked = Boolean(state.settings.confirmWrites);
  }

  async function saveSettingsPatch(patch) {
    Object.assign(state.settings, patch);
    applyThemeAndSeed();
    const res = await relayFetch('/api/settings', 'POST', patch);
    if (res.ok && res.settings) {
      Object.assign(state.settings, res.settings);
      applyThemeAndSeed();
    }
  }

  /* ---- Sidebar Instance Card & Settings Modal ---- */

  function renderSidebarInstanceCard() {
    const prof = getActiveProfile();
    const dot = $('sidebarStatusDot');
    const nameEl = $('sidebarInstanceName');
    const hostEl = $('sidebarInstanceHost');
    if (!dot || !nameEl || !hostEl) return;

    if (!prof) {
      dot.className = 'status-dot';
      nameEl.textContent = 'No Instance Connected';
      hostEl.textContent = 'Click to set URL & API token';
      return;
    }

    dot.className = 'status-dot ' + (state.connectionVerified === true ? 'connected' : 'warn');
    nameEl.textContent = prof.name;
    let hostLabel = prof.baseUrl.replace(/^https?:\/\//i, '');
    if (state.activeOntology) {
      hostLabel += ` · ${state.activeOntology}`;
    }
    hostEl.textContent = hostLabel;
  }

  function renderProfilesGrid() {
    const grid = $('profilesGrid');
    if (!grid) return;

    if (!state.profiles.length) {
      grid.innerHTML = `<div class="banner-box banner-info">No Palantir Foundry instances saved yet. Click <strong>+ Add Instance</strong> to connect your enrollment URL and Bearer token.</div>`;
      return;
    }

    grid.innerHTML = state.profiles.map((p) => {
      const isAct = p.id === state.activeProfileId;
      return `
        <div class="profile-card ${isAct ? 'active-profile' : ''}">
          <div class="profile-card-top">
            <strong>${esc(p.name)}</strong>
            ${isAct ? '<span class="badge ok">Active</span>' : '<span class="badge">Saved</span>'}
          </div>
          <div class="mono field-hint">${esc(p.baseUrl)}</div>
          <div class="field-hint">
            Token: <strong>${p.hasToken ? 'Sealed (DPAPI)' : 'Missing'}</strong> · Proxy: <strong>${esc(p.proxyMode || 'system')}</strong>
            ${p.defaultOntology ? ` · Ontology: <span class="mono">${esc(p.defaultOntology)}</span>` : ''}
          </div>
          <div class="profile-card-actions">
            ${!isAct ? `<button type="button" class="btn btn-filled btn-sm" data-act="select" data-id="${esc(p.id)}">Set Active</button>` : ''}
            <button type="button" class="btn btn-tonal btn-sm" data-act="test" data-id="${esc(p.id)}">Verify</button>
            <button type="button" class="btn btn-outlined btn-sm" data-act="edit" data-id="${esc(p.id)}">Edit</button>
            <button type="button" class="btn btn-danger btn-sm" data-act="delete" data-id="${esc(p.id)}">Remove</button>
          </div>
        </div>
      `;
    }).join('');

    grid.querySelectorAll('button[data-act]').forEach((btn) => {
      btn.onclick = async () => {
        const id = btn.dataset.id;
        const act = btn.dataset.act;
        if (act === 'select') {
          const res = await relayFetch('/api/profiles/select', 'POST', { id });
          if (res.ok) {
            state.profiles = res.profiles || state.profiles;
            state.activeProfileId = res.activeProfileId;
            state.connectionVerified = null;
            applyCachedOntologies(res.ontologies || []);
            renderSidebarInstanceCard();
            renderProfilesGrid();
            toast('Switched active Palantir instance.');
            if (window.MordorAgent && window.MordorAgent.onProfileChanged) {
              window.MordorAgent.onProfileChanged(res.models || [], res.usageLedger || null);
            }
            syncOntologies(true, false);
          }
        } else if (act === 'test') {
          toast('Verifying Palantir connection...');
          const res = await relayFetch('/api/palantir/test', 'POST', { profileId: id });
          if (res.ok) {
            if (id === state.activeProfileId) {
              state.connectionVerified = true;
              if (Array.isArray(res.ontologies)) applyCachedOntologies(res.ontologies);
            }
            renderSidebarInstanceCard();
            const cnt = Number(res.ontologyCount ?? res.ontologiesCount ?? 0);
            toast(`Verified (${res.latencyMs} ms) — ${cnt} ontology(s) visible.`);
          } else {
            if (id === state.activeProfileId) state.connectionVerified = false;
            renderSidebarInstanceCard();
            toast(`Failed: ${res.error || 'HTTP ' + res.status}`);
          }
        } else if (act === 'edit') {
          const p = state.profiles.find((x) => x.id === id);
          openProfileModal(p || null);
        } else if (act === 'delete') {
          const res = await relayFetch('/api/profiles/delete', 'POST', { id });
          if (res.ok) {
            state.profiles = res.profiles || [];
            state.activeProfileId = res.activeProfileId || '';
            state.connectionVerified = null;
            const nextProf = getActiveProfile();
            applyCachedOntologies(nextProf ? (nextProf.cachedOntologies || []) : []);
            renderSidebarInstanceCard();
            renderProfilesGrid();
            toast('Instance removed.');
            if (window.MordorAgent && window.MordorAgent.onProfileChanged) {
              window.MordorAgent.onProfileChanged(nextProf ? (nextProf.discoveredModels || []) : []);
            }
          }
        }
      };
    });
  }

  function openSettingsModal() {
    renderProfilesGrid();
    $('settingsModalBackdrop').classList.add('open');
  }

  function closeSettingsModal() {
    $('settingsModalBackdrop').classList.remove('open');
  }

  function openProfileModal(existing = null) {
    $('profileModalTitle').textContent = existing ? `Edit Instance — ${existing.name}` : 'Connect Palantir Instance';
    $('profIdInput').value = existing ? existing.id : '';
    $('profNameInput').value = existing ? existing.name : '';
    $('profUrlInput').value = existing ? existing.baseUrl : '';
    $('profTokenInput').value = '';
    $('profTokenInput').type = 'password';
    $('toggleTokenVisBtn').textContent = 'Show';
    $('profTokenStoredHint').textContent = existing && existing.hasToken
      ? 'Leave token blank to keep existing DPAPI-encrypted token, or paste a new one to rotate.'
      : 'Sealed locally under %LOCALAPPDATA%\\Mordor\\data via Windows DPAPI.';
    $('profProxyModeSelect').value = existing ? (existing.proxyMode || 'system') : 'system';
    $('profCustomProxyInput').value = existing ? (existing.customProxy || '') : '';
    $('profCustomProxyGroup').style.display = $('profProxyModeSelect').value === 'custom' ? 'flex' : 'none';
    $('profOntologyInput').value = existing ? (existing.defaultOntology || '') : '';
    $('profDefaultModelInput').value = existing ? (existing.defaultModel || '') : '';
    $('profileTestBanner').style.display = 'none';
    $('profileModalBackdrop').classList.add('open');
  }

  function closeProfileModal() {
    $('profileModalBackdrop').classList.remove('open');
  }

  async function testModalConnection() {
    const banner = $('profileTestBanner');
    banner.style.display = 'block';
    banner.className = 'banner-box banner-info';
    banner.textContent = 'Testing TLS handshake & Foundry API authentication...';

    const res = await relayFetch('/api/palantir/test', 'POST', {
      profileId: $('profIdInput').value || '',
      baseUrl: $('profUrlInput').value.trim(),
      token: $('profTokenInput').value.trim(),
      proxyMode: $('profProxyModeSelect').value,
      customProxy: $('profCustomProxyInput').value.trim()
    });

    if (res.ok) {
      banner.className = 'banner-box banner-ok';
      const whoStr = typeof res.user === 'string'
        ? res.user
        : (res.user && (res.user.username || res.user.givenName || res.user.id)) || '';
      const whoName = whoStr ? ` as ${whoStr}` : '';
      const cnt = Number(res.ontologyCount ?? res.ontologiesCount ?? 0);
      banner.textContent = `Connected${whoName} (${res.latencyMs} ms) — ${cnt} ontology(s) visible.`;
      if (Array.isArray(res.ontologies) && $('profIdInput').value === state.activeProfileId) {
        applyCachedOntologies(res.ontologies);
        state.connectionVerified = true;
        renderSidebarInstanceCard();
      }
    } else {
      banner.className = 'banner-box banner-err';
      banner.textContent = res.error || `Connection failed (HTTP ${res.status}).`;
    }
  }

  async function saveModalProfile() {
    const payload = {
      id: $('profIdInput').value || '',
      name: $('profNameInput').value.trim() || 'Palantir Instance',
      baseUrl: $('profUrlInput').value.trim(),
      token: $('profTokenInput').value.trim(),
      proxyMode: $('profProxyModeSelect').value,
      customProxy: $('profCustomProxyInput').value.trim(),
      defaultOntology: $('profOntologyInput').value.trim(),
      defaultModel: $('profDefaultModelInput').value.trim(),
      makeActive: true
    };
    if (!payload.baseUrl) {
      toast('Enter an HTTPS Palantir Foundry Base URL.');
      return;
    }
    const res = await relayFetch('/api/profiles/save', 'POST', payload);
    if (!res.ok) {
      const banner = $('profileTestBanner');
      banner.style.display = 'block';
      banner.className = 'banner-box banner-err';
      banner.textContent = res.error || 'Failed to save connection.';
      return;
    }
    state.profiles = res.profiles || [];
    state.activeProfileId = res.activeProfileId || '';
    state.connectionVerified = null;
    applyCachedOntologies(res.ontologies || []);
    closeProfileModal();
    renderSidebarInstanceCard();
    renderProfilesGrid();
    toast(`Saved "${payload.name}".`);
    if (window.MordorAgent && window.MordorAgent.onProfileChanged) {
      window.MordorAgent.onProfileChanged(res.models || []);
    }
    syncOntologies(true, !(res.ontologies && res.ontologies.length));
  }

  function applyCachedOntologies(list) {
    const prof = getActiveProfile();
    const sel = $('globalOntologySelect');
    const arr = Array.isArray(list) ? list : [];
    state.ontologies = arr;
    if (!prof) {
      state.activeOntology = '';
      if (sel) sel.innerHTML = '<option value="">(connect an instance first)</option>';
      return;
    }
    if (!arr.length) {
      state.activeOntology = prof.defaultOntology || '';
      if (sel) sel.innerHTML = '<option value="">(click refresh to sync ontologies)</option>';
      return;
    }
    const preferred = prof.defaultOntology || state.activeOntology || arr[0].apiName || arr[0].rid;
    if (sel) {
      sel.innerHTML = arr.map((o) => {
        const val = o.apiName || o.rid;
        const lbl = o.displayName ? `${o.displayName} (${val})` : val;
        return `<option value="${esc(val)}" ${val === preferred ? 'selected' : ''}>${esc(lbl)}</option>`;
      }).join('');
      state.activeOntology = sel.value || (arr[0].apiName || arr[0].rid);
    } else {
      state.activeOntology = preferred;
    }
  }

  async function syncOntologies(silent = false, force = true) {
    const prof = getActiveProfile();
    const sel = $('globalOntologySelect');
    if (!prof) {
      if (sel) sel.innerHTML = '<option value="">(connect an instance first)</option>';
      return;
    }
    // Stale-while-revalidate: skip immediate live call if not forced and cache is <10m old
    if (!force && state.ontologies.length && prof.ontologiesSyncedAt) {
      const ageMs = Date.now() - Date.parse(prof.ontologiesSyncedAt);
      if (Number.isFinite(ageMs) && ageMs >= 0 && ageMs < 600000) {
        state.connectionVerified = true;
        renderSidebarInstanceCard();
        return;
      }
    }
    const res = await relayFetch('/api/ontologies/sync', 'POST', { profileId: prof.id });
    if (!res.ok) {
      state.connectionVerified = false;
      renderSidebarInstanceCard();
      if (!silent) toast(res.error || 'Unable to load ontologies.');
      return;
    }
    state.connectionVerified = true;
    const list = Array.isArray(res.ontologies) ? res.ontologies : [];
    prof.cachedOntologies = list;
    prof.ontologiesSyncedAt = res.syncedAt || new Date().toISOString();
    applyCachedOntologies(list);
    if (!list.length && sel) {
      sel.innerHTML = '<option value="">(0 ontologies returned)</option>';
    }
    renderSidebarInstanceCard();
    if (!silent) toast(`Synced ${list.length} ontology(s) (${res.latencyMs || 0} ms).`);
  }

  /* ---- Conversations & Full Markdown Renderer ---- */

  function getOrCreateActiveThread() {
    let thr = state.threads.find((t) => t.id === state.activeThreadId);
    if (!thr) {
      thr = createNewThread();
    }
    return thr;
  }

  function createNewThread() {
    state.editingMsgIndex = null;
    const thr = {
      id: 'thr-' + Date.now(),
      title: 'New Conversation',
      updatedAt: new Date().toISOString(),
      mode: state.settings.defaultChatMode || 'chat',
      ctxRealIn: 0,
      tokensUsed: { promptTokens: 0, completionTokens: 0, totalTokens: 0, turns: 0 },
      messages: []
    };
    state.threads.unshift(thr);
    state.activeThreadId = thr.id;
    renderChatThreads();
    renderChatMessages();
    if (window.MordorAgent && window.MordorAgent.refreshCtxChip) {
      window.MordorAgent.refreshCtxChip();
    }
    return thr;
  }

  async function persistThreads() {
    await relayFetch('/api/chats/save', 'POST', { threads: state.threads.slice(0, 60) });
  }

  function renderChatThreads() {
    const box = $('chatThreadsList');
    if (!box) return;

    const q = (state.threadFilter || '').trim().toLowerCase();
    const visible = state.threads.filter((t) => !q || (t.title || '').toLowerCase().includes(q));

    if (!visible.length) {
      box.innerHTML = `<div class="field-hint" style="padding:10px 8px;">${q ? 'No matching chats.' : 'No saved conversations yet.'}</div>`;
      return;
    }

    box.innerHTML = visible.map((t) => `
      <div class="thread-row ${t.id === state.activeThreadId ? 'active' : ''}" data-tid="${esc(t.id)}">
        <button type="button" class="list-item-btn" data-select-tid="${esc(t.id)}">
          <span class="list-item-title">${esc(t.title || 'New Conversation')}</span>
          <span class="list-item-sub">${(t.messages || []).length} msg(s)</span>
        </button>
        <button type="button" class="thread-del-btn" data-del-tid="${esc(t.id)}" title="Delete conversation" aria-label="Delete conversation">&times;</button>
      </div>
    `).join('');

    box.querySelectorAll('button[data-select-tid]').forEach((btn) => {
      btn.onclick = () => {
        state.activeThreadId = btn.dataset.selectTid;
        state.editingMsgIndex = null;
        renderChatThreads();
        renderChatMessages();
        if (window.MordorAgent && window.MordorAgent.refreshCtxChip) {
          window.MordorAgent.refreshCtxChip();
        }
      };
    });

    box.querySelectorAll('button[data-del-tid]').forEach((btn) => {
      btn.onclick = async (e) => {
        e.stopPropagation();
        const delId = btn.dataset.delTid;
        state.threads = state.threads.filter((t) => t.id !== delId);
        if (state.activeThreadId === delId) {
          state.activeThreadId = state.threads.length ? state.threads[0].id : '';
          state.editingMsgIndex = null;
        }
        await persistThreads();
        renderChatThreads();
        renderChatMessages();
        if (window.MordorAgent && window.MordorAgent.refreshCtxChip) {
          window.MordorAgent.refreshCtxChip();
        }
      };
    });
  }

  function isSafeHref(url) {
    const u = String(url || '').trim();
    return /^(https?:\/\/|mailto:)/i.test(u);
  }

  function formatInlineMarkdown(raw) {
    const tokens = [];
    const stash = (html) => {
      const idx = tokens.length;
      tokens.push(html);
      return `\u0000MD${idx}\u0000`;
    };

    let src = String(raw || '');
    // Extract double-backtick and single-backtick inline code before escaping/formatting
    src = src.replace(/``([^`\n]+?)``/g, (_, code) => stash(`<code>${esc(code.trim())}</code>`));
    src = src.replace(/`([^`\n]+?)`/g, (_, code) => stash(`<code>${esc(code)}</code>`));

    // Extract markdown links [label](url) safely before italic/underscore passes
    src = src.replace(/\[([^\]]+)\]\(([^)\s]+(?:\([^)\s]*\)[^)\s]*)*)(?:\s+"([^"]*)")?\)/g, (full, label, href, title) => {
      const cleanHref = String(href || '').trim();
      if (!isSafeHref(cleanHref)) {
        return esc(label);
      }
      const titleAttr = title ? ` title="${esc(title)}"` : '';
      return stash(`<a class="md-link" href="${esc(cleanHref)}" target="_blank" rel="noopener noreferrer"${titleAttr}>${formatInlineMarkdown(label)}</a>`);
    });

    let safe = esc(src);
    // Bold + Italic
    safe = safe.replace(/\*\*\*([^*\n]+?)\*\*\*/g, '<strong><em>$1</em></strong>');
    // Bold (**text** and word-boundary __text__)
    safe = safe.replace(/\*\*([^*\n]+?)\*\*/g, '<strong>$1</strong>');
    safe = safe.replace(/(^|[^A-Za-z0-9_])__([^_\n]+?)__(?=$|[^A-Za-z0-9_])/g, '$1<strong>$2</strong>');
    // Strikethrough
    safe = safe.replace(/~~([^~\n]+?)~~/g, '<del>$1</del>');
    // Italic (*text* and word-boundary _text_)
    safe = safe.replace(/(^|[^*])\*([^*\n]+?)\*(?!\*)/g, '$1<em>$2</em>');
    safe = safe.replace(/(^|[^A-Za-z0-9_])_([^_\n]+?)_(?=$|[^A-Za-z0-9_])/g, '$1<em>$2</em>');

    // Restore stashed code & link tokens
    safe = safe.replace(/\u0000MD(\d+)\u0000/g, (_, i) => tokens[Number(i)] || '');
    return safe;
  }

  function splitTableCells(line) {
    let s = String(line || '').trim();
    if (s.startsWith('|')) s = s.slice(1);
    if (s.endsWith('|') && !s.endsWith('\\|')) s = s.slice(0, -1);
    const cells = [];
    let cur = '';
    let inCode = false;
    for (let i = 0; i < s.length; i++) {
      const ch = s[i];
      if (ch === '\\' && s[i + 1] === '|' && !inCode) {
        cur += '|';
        i++;
        continue;
      }
      if (ch === '`') {
        inCode = !inCode;
        cur += ch;
        continue;
      }
      if (ch === '|' && !inCode) {
        cells.push(cur.trim());
        cur = '';
      } else {
        cur += ch;
      }
    }
    cells.push(cur.trim());
    return cells;
  }

  function isTableDelimiterLine(line) {
    const t = String(line || '').trim();
    if (!t.includes('-')) return false;
    const cells = splitTableCells(t);
    if (!cells.length) return false;
    return cells.every((c) => /^:?-{3,}:?$/.test(c));
  }

  function renderCodeBlockHtml(lang, codeText) {
    const cleanLang = (lang || '').trim();
    return `
      <div class="md-code-block">
        <div class="md-code-head">
          <span class="md-code-lang">${esc(cleanLang || 'code')}</span>
          <button type="button" class="md-code-copy" data-copy-code="1" title="Copy code">Copy</button>
        </div>
        <pre><code>${esc(codeText)}</code></pre>
      </div>
    `;
  }

  function formatMarkdown(text) {
    const normalized = String(text || '').replace(/\r\n?/g, '\n');
    if (!normalized.trim()) return '';
    const lines = normalized.split('\n');
    const blocks = [];
    let i = 0;

    const isBlockStart = (idx) => {
      if (idx >= lines.length) return true;
      const ln = lines[idx];
      if (/^\s*$/.test(ln)) return true;
      if (/^\s*(```|~~~)/.test(ln)) return true;
      if (/^\s*#{1,6}\s+/.test(ln)) return true;
      if (/^\s*>\s?/.test(ln)) return true;
      if (/^\s*(?:[-*_]\s*){3,}$/.test(ln)) return true;
      if (/^\s*[-*+]\s+/.test(ln)) return true;
      if (/^\s*\d+[.)]\s+/.test(ln)) return true;
      if (ln.includes('|') && (idx + 1) < lines.length && isTableDelimiterLine(lines[idx + 1])) return true;
      return false;
    };

    while (i < lines.length) {
      const line = lines[i];

      // Blank line
      if (/^\s*$/.test(line)) {
        i++;
        continue;
      }

      // Fenced code block (``` or ~~~)
      const fenceMatch = line.match(/^\s*(```|~~~)\s*([A-Za-z0-9_+#.-]*)\s*$/);
      if (fenceMatch) {
        const fence = fenceMatch[1];
        const lang = fenceMatch[2] || '';
        i++;
        const codeLines = [];
        while (i < lines.length && !new RegExp(`^\\s*${fence}\\s*$`).test(lines[i])) {
          codeLines.push(lines[i]);
          i++;
        }
        if (i < lines.length) i++;
        blocks.push(renderCodeBlockHtml(lang, codeLines.join('\n')));
        continue;
      }

      // Markdown table (header + delimiter row + body rows)
      if (line.includes('|') && (i + 1) < lines.length && isTableDelimiterLine(lines[i + 1])) {
        const headers = splitTableCells(line);
        const delim = splitTableCells(lines[i + 1]);
        const aligns = delim.map((c) => {
          if (c.startsWith(':') && c.endsWith(':')) return 'center';
          if (c.endsWith(':')) return 'right';
          return 'left';
        });
        i += 2;
        const rows = [];
        while (i < lines.length && lines[i].includes('|') && !/^\s*$/.test(lines[i])) {
          rows.push(splitTableCells(lines[i]));
          i++;
        }
        const thHtml = headers.map((h, ci) => `<th style="text-align:${aligns[ci] || 'left'}">${formatInlineMarkdown(h)}</th>`).join('');
        const tbHtml = rows.map((r) => {
          const cols = Math.max(headers.length, r.length);
          const tds = [];
          for (let ci = 0; ci < cols; ci++) {
            tds.push(`<td style="text-align:${aligns[ci] || 'left'}">${formatInlineMarkdown(r[ci] || '')}</td>`);
          }
          return `<tr>${tds.join('')}</tr>`;
        }).join('');
        blocks.push(`<div class="md-table-wrap"><table class="md-table"><thead><tr>${thHtml}</tr></thead><tbody>${tbHtml}</tbody></table></div>`);
        continue;
      }

      // ATX Heading (# .. ######)
      const hMatch = line.match(/^\s*(#{1,6})\s+(.+?)\s*#*\s*$/);
      if (hMatch) {
        const lvl = hMatch[1].length;
        blocks.push(`<h${lvl} class="md-h md-h${lvl}">${formatInlineMarkdown(hMatch[2])}</h${lvl}>`);
        i++;
        continue;
      }

      // Horizontal Rule (---, ***, ___)
      if (/^\s*(?:[-*_]\s*){3,}$/.test(line)) {
        blocks.push('<hr class="md-hr" />');
        i++;
        continue;
      }

      // Blockquote (> ...)
      if (/^\s*>\s?/.test(line)) {
        const qLines = [];
        while (i < lines.length && /^\s*>\s?/.test(lines[i])) {
          qLines.push(lines[i].replace(/^\s*>\s?/, ''));
          i++;
        }
        blocks.push(`<blockquote class="md-quote">${formatMarkdown(qLines.join('\n'))}</blockquote>`);
        continue;
      }

      // Unordered / Ordered Lists (supports nested indentation + task checkboxes)
      const listStart = line.match(/^(\s*)(?:([-*+])|(\d+)[.)])\s+(.*)$/);
      if (listStart) {
        const items = [];
        while (i < lines.length) {
          const lm = lines[i].match(/^(\s*)(?:([-*+])|(\d+)[.)])\s+(.*)$/);
          if (lm) {
            const indent = lm[1].replace(/\t/g, '  ').length;
            const ordered = Boolean(lm[3]);
            items.push({ indent, ordered, text: lm[4] });
            i++;
          } else if (/^\s+$/.test(lines[i])) {
            // Allow single blank line if followed by another list item
            if ((i + 1) < lines.length && /^(\s*)(?:([-*+])|(\d+)[.)])\s+/.test(lines[i + 1])) {
              i++;
            } else {
              break;
            }
          } else if (items.length && /^\s{2,}\S/.test(lines[i]) && !/^\s*(```|~~~|#{1,6}\s|>)/.test(lines[i])) {
            items[items.length - 1].text += '\n' + lines[i].trim();
            i++;
          } else {
            break;
          }
        }
        let html = '';
        const stack = [];
        for (const it of items) {
          const tag = it.ordered ? 'ol' : 'ul';
          while (stack.length && it.indent < stack[stack.length - 1].indent) {
            html += `</li></${stack.pop().tag}>`;
          }
          if (!stack.length || it.indent > stack[stack.length - 1].indent) {
            stack.push({ tag, indent: it.indent });
            html += `<${tag} class="md-list">`;
          } else if (stack[stack.length - 1].tag !== tag) {
            html += `</li></${stack.pop().tag}><${tag} class="md-list">`;
            stack.push({ tag, indent: it.indent });
          } else {
            html += '</li>';
          }
          let body = it.text;
          let taskPrefix = '';
          const taskM = body.match(/^\[( |x|X)\]\s+([\s\S]*)$/);
          if (taskM && !it.ordered) {
            const checked = taskM[1].toLowerCase() === 'x';
            taskPrefix = `<input type="checkbox" class="md-task-box" disabled ${checked ? 'checked' : ''} /> `;
            body = taskM[2];
          }
          const formattedBody = body.split('\n').map((seg) => formatInlineMarkdown(seg)).join('<br/>');
          html += `<li>${taskPrefix}${formattedBody}`;
        }
        while (stack.length) {
          html += `</li></${stack.pop().tag}>`;
        }
        blocks.push(html);
        continue;
      }

      // Paragraph: gather lines until blank line or next block construct
      const pLines = [];
      while (i < lines.length && !isBlockStart(i)) {
        pLines.push(lines[i]);
        i++;
      }
      if (!pLines.length) {
        pLines.push(lines[i]);
        i++;
      }
      const pHtml = pLines.map((ln) => formatInlineMarkdown(ln)).join('<br/>');
      blocks.push(`<p class="md-p">${pHtml}</p>`);
    }

    return blocks.join('');
  }

  function formatMarkdownLite(text) {
    return formatMarkdown(text);
  }

  const ICON_COPY = '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="9" y="9" width="13" height="13" rx="2"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/></svg>';
  const ICON_CHECK = '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polyline points="20 6 9 17 4 12"/></svg>';
  const ICON_EDIT = '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 20h9"/><path d="M16.5 3.5a2.12 2.12 0 0 1 3 3L7 19l-4 1 1-4 12.5-12.5z"/></svg>';
  const ICON_REGEN = '<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polyline points="23 4 23 10 17 10"/><path d="M20.49 15a9 9 0 1 1-2.12-9.36L23 10"/></svg>';

  function flashButtonCopied(btn, origHtml) {
    btn.classList.add('copied');
    btn.innerHTML = `${ICON_CHECK}<span>Copied</span>`;
    setTimeout(() => {
      if (btn.isConnected) {
        btn.classList.remove('copied');
        btn.innerHTML = origHtml;
      }
    }, 1500);
  }

  function renderTraceHtml(trace, isLive) {
    if (!Array.isArray(trace) || !trace.length) return '';
    const running = trace.some((s) => s.status === 'running');
    const label = running
      ? `Running tool (${trace.length} step${trace.length === 1 ? '' : 's'})...`
      : `Executed ${trace.length} tool step${trace.length === 1 ? '' : 's'}`;
    return `
      <details class="agent-trace-details" ${isLive || running ? 'open' : ''}>
        <summary>${esc(label)}</summary>
        <div class="agent-trace-list">
          ${trace.map((s) => `
            <div class="agent-step-row ${s.status === 'running' ? 'step-running' : (s.ok === false ? 'step-err' : 'step-ok')}">
              <span class="agent-step-head mono">${esc(s.tool)} ${s.status === 'running' ? '(running...)' : (s.ok === false ? '(error)' : '✓')}${s.ms ? ` · ${s.ms}ms` : ''}</span>
              ${s.note ? `<div class="agent-step-note">${esc(s.note)}</div>` : ''}
              ${s.preview ? `<div class="agent-step-preview">${esc(s.preview)}</div>` : ''}
            </div>
          `).join('')}
        </div>
      </details>
    `;
  }

  function renderChatMessages() {
    const box = $('chatMessages');
    if (!box) return;
    const thr = state.threads.find((t) => t.id === state.activeThreadId);

    if (!thr || !thr.messages || !thr.messages.length) {
      const prof = getActiveProfile();
      box.innerHTML = `
        <div class="chat-hero">
          <img src="/logo.svg?v=1.3.0" alt="Mordor" class="hero-logo" width="54" height="54" />
          <h1 class="chat-hero-title">Mordor</h1>
          <p class="chat-hero-sub">
            ${prof
              ? `Connected to <strong>${esc(prof.name)}</strong>. Switch between <strong>Chat</strong>, <strong>Plan</strong>, and <strong>Agent</strong> in the toolbar below.`
              : 'Connect a Palantir Foundry instance from the sidebar or below to start chatting, planning, and running Agent tasks.'}
          </p>
          <div class="suggestion-grid">
            <div class="suggestion-card" data-hero-act="connect">
              <strong>${prof ? 'Connections &amp; Settings' : 'Connect Palantir Instance'}</strong>
              <span>${prof ? 'Manage tokens, ontologies, theme &amp; usage' : 'Set your Foundry HTTPS URL &amp; DPAPI-encrypted token'}</span>
            </div>
            <div class="suggestion-card" data-q="/whoami">
              <strong>/whoami</strong>
              <span>Verify active token &amp; inspect current Foundry identity</span>
            </div>
            <div class="suggestion-card" data-q="/ontologies">
              <strong>/ontologies</strong>
              <span>List accessible ontologies &amp; object API names</span>
            </div>
            <div class="suggestion-card" data-q="/spaces">
              <strong>/spaces</strong>
              <span>Browse Compass root spaces on the active enrollment</span>
            </div>
          </div>
        </div>
      `;

      box.querySelectorAll('.suggestion-card').forEach((card) => {
        card.onclick = () => {
          if (card.dataset.heroAct === 'connect') {
            if (getActiveProfile()) openSettingsModal();
            else openProfileModal(null);
            return;
          }
          if (card.dataset.q) {
            $('chatInput').value = card.dataset.q;
            sendChatMessage();
          }
        };
      });
      return;
    }

    const isBusy = Boolean(window.MordorAgent && window.MordorAgent.isBusy && window.MordorAgent.isBusy());
    const hasPriorUser = (index) => {
      for (let k = index - 1; k >= 0; k--) {
        if (thr.messages[k] && thr.messages[k].role === 'user') return true;
      }
      return false;
    };

    box.innerHTML = thr.messages.map((m, idx) => {
      const isUser = m.role === 'user';
      const isEditing = isUser && state.editingMsgIndex === idx;
      if (isEditing) {
        const editVal = (typeof m.rawPrompt === 'string' && m.rawPrompt.length) ? m.rawPrompt : (m.content || '');
        return `
          <div class="msg-row user msg-editing">
            <div class="msg-bubble msg-edit-bubble">
              <textarea class="msg-edit-textarea" data-edit-ta="${idx}" rows="3" placeholder="Edit your message...">${esc(editVal)}</textarea>
              <div class="msg-edit-bar">
                <span class="msg-edit-hint">Ctrl+Enter to rerun · Esc to cancel</span>
                <div class="msg-edit-btns">
                  <button type="button" class="btn btn-tonal btn-sm" data-cancel-edit="${idx}">Cancel</button>
                  <button type="button" class="btn btn-filled btn-sm" data-save-edit="${idx}" ${isBusy ? 'disabled' : ''}>Save &amp; Rerun</button>
                </div>
              </div>
            </div>
          </div>
        `;
      }

      const canRegen = !isUser && !m.live && !m.isCompactionSummary && hasPriorUser(idx);
      const actionBarHtml = !m.live ? `
        <div class="msg-footer ${isUser ? 'msg-footer-user' : 'msg-footer-assistant'}">
          <div class="msg-actions">
            <button type="button" class="msg-act-btn" data-copy-msg="${idx}" title="Copy ${isUser ? 'input' : 'output'}">
              ${ICON_COPY}<span>Copy</span>
            </button>
            ${isUser ? `
              <button type="button" class="msg-act-btn" data-edit-msg="${idx}" title="Edit input and rerun from here" ${isBusy ? 'disabled' : ''}>
                ${ICON_EDIT}<span>Edit</span>
              </button>` : ''}
            ${canRegen ? `
              <button type="button" class="msg-act-btn" data-regen-msg="${idx}" title="Regenerate response" ${isBusy ? 'disabled' : ''}>
                ${ICON_REGEN}<span>Regenerate</span>
              </button>` : ''}
          </div>
          ${(!isUser && m.meta) ? `<div class="msg-meta"><span>${esc(m.meta)}</span></div>` : ''}
        </div>
      ` : (m.meta ? `<div class="msg-meta"><span>${esc(m.meta)}</span></div>` : '');

      return `
        <div class="msg-row ${isUser ? 'user' : 'assistant'}">
          <div class="msg-bubble">
            ${!isUser ? renderTraceHtml(m.trace, m.live) : ''}
            <div class="msg-body${m.live ? ' msg-pending' : ''}">${formatMarkdown(m.content)}</div>
            ${!isUser && m.planReady ? `
              <div class="plan-action-bar">
                <span class="plan-action-lbl">Plan ready — switch to Agent Mode to execute?</span>
                <div class="plan-action-btns">
                  <button type="button" class="btn btn-filled btn-sm" data-exec-plan="${idx}">Execute in Agent Mode</button>
                  <button type="button" class="btn btn-tonal btn-sm" data-revise-plan="${idx}">Revise Plan</button>
                </div>
              </div>` : ''}
            ${actionBarHtml}
          </div>
        </div>
      `;
    }).join('');

    // Copy buttons (both user input and assistant output)
    box.querySelectorAll('button[data-copy-msg]').forEach((btn) => {
      const origHtml = btn.innerHTML;
      btn.onclick = async () => {
        const i = Number(btn.dataset.copyMsg);
        const msg = thr.messages[i];
        if (!msg) return;
        const rawText = (msg.role === 'user' && typeof msg.rawPrompt === 'string' && msg.rawPrompt.length)
          ? msg.rawPrompt
          : (msg.content || '');
        const ok = await copyToClipboard(rawText);
        if (ok) flashButtonCopied(btn, origHtml);
        else toast('Copy failed.');
      };
    });

    // Fenced code block Copy buttons
    box.querySelectorAll('button[data-copy-code]').forEach((btn) => {
      btn.onclick = async () => {
        const blk = btn.closest('.md-code-block');
        const codeEl = blk ? blk.querySelector('pre code') : null;
        const ok = await copyToClipboard(codeEl ? codeEl.textContent : '');
        if (ok) {
          btn.textContent = 'Copied';
          btn.classList.add('copied');
          setTimeout(() => {
            if (btn.isConnected) {
              btn.textContent = 'Copy';
              btn.classList.remove('copied');
            }
          }, 1500);
        }
      };
    });

    // Edit user input (inline editor)
    box.querySelectorAll('button[data-edit-msg]').forEach((btn) => {
      btn.onclick = () => {
        if (window.MordorAgent && window.MordorAgent.isBusy && window.MordorAgent.isBusy()) return;
        state.editingMsgIndex = Number(btn.dataset.editMsg);
        renderChatMessages();
      };
    });

    // Inline editor controls
    const editTa = box.querySelector('textarea[data-edit-ta]');
    if (editTa) {
      const idx = Number(editTa.dataset.editTa);
      const autoResize = () => {
        editTa.style.height = 'auto';
        editTa.style.height = Math.min(Math.max(editTa.scrollHeight, 72), 280) + 'px';
      };
      autoResize();
      editTa.focus();
      editTa.setSelectionRange(editTa.value.length, editTa.value.length);
      editTa.oninput = autoResize;
      const submitEdit = () => {
        const nextText = editTa.value.trim();
        if (!nextText) {
          toast('Message cannot be empty.');
          return;
        }
        state.editingMsgIndex = null;
        if (window.MordorAgent && window.MordorAgent.rerunFromMessage) {
          window.MordorAgent.rerunFromMessage(idx, nextText);
        }
      };
      editTa.addEventListener('keydown', (e) => {
        if (e.key === 'Escape') {
          e.preventDefault();
          state.editingMsgIndex = null;
          renderChatMessages();
        } else if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
          e.preventDefault();
          submitEdit();
        }
      });
      const cancelBtn = box.querySelector(`button[data-cancel-edit="${idx}"]`);
      if (cancelBtn) {
        cancelBtn.onclick = () => {
          state.editingMsgIndex = null;
          renderChatMessages();
        };
      }
      const saveBtn = box.querySelector(`button[data-save-edit="${idx}"]`);
      if (saveBtn) saveBtn.onclick = submitEdit;
    }

    // Regenerate assistant output
    box.querySelectorAll('button[data-regen-msg]').forEach((btn) => {
      btn.onclick = () => {
        const i = Number(btn.dataset.regenMsg);
        if (window.MordorAgent && window.MordorAgent.regenerateAssistantMessage) {
          window.MordorAgent.regenerateAssistantMessage(i);
        }
      };
    });

    box.querySelectorAll('button[data-exec-plan]').forEach((btn) => {
      btn.onclick = () => {
        const i = Number(btn.dataset.execPlan);
        if (window.MordorAgent && window.MordorAgent.executeApprovedPlan) {
          window.MordorAgent.executeApprovedPlan(i);
        }
      };
    });
    box.querySelectorAll('button[data-revise-plan]').forEach((btn) => {
      btn.onclick = () => {
        const inp = $('chatInput');
        if (inp) {
          inp.value = 'Revise this plan: ';
          inp.focus();
        }
      };
    });

    if (state.editingMsgIndex === null) {
      box.scrollTop = box.scrollHeight;
    }
  }

  /* ---- Condensed Slash Commands ---- */

  async function executeSlashCommand(raw) {
    const parts = raw.trim().split(/\s+/);
    const cmd = parts[0].toLowerCase();
    const arg = raw.trim().slice(parts[0].length).trim();

    if (cmd === '/help') {
      return {
        text: [
          '**Mordor Slash Commands:**',
          '- `/whoami` — Verify token and inspect `/api/v2/admin/users/getCurrent`',
          '- `/ontologies` — List accessible ontologies (`/api/v2/ontologies`)',
          '- `/spaces` — List Compass root spaces (`/api/v2/filesystem/spaces`)',
          '- `/actions` — List action & query types in the active ontology',
          '- `/objects <ObjectType>` — Preview objects for an ObjectType API name',
          '- `/sql <SELECT ...>` — Execute a Foundry SQL preview query',
          '- `/api <METHOD> <path>` — Send a direct `/api/v2/...` request (e.g. `/api GET /api/v2/ontologies`)',
          '- `/compact` — Summarize older turns to free context window space'
        ].join('\n'),
        meta: 'Slash Reference'
      };
    }

    if (cmd === '/whoami') {
      const res = await palantirCall({ method: 'GET', path: '/api/v2/admin/users/getCurrent', query: { preview: 'true' } });
      return {
        text: res.ok
          ? `**Current Foundry Identity:**\n\`\`\`json\n${JSON.stringify(res.data, null, 2)}\n\`\`\``
          : `**Error (${res.status}):** ${res.error}`,
        meta: `${res.latencyMs || 0} ms`
      };
    }

    if (cmd === '/ontologies') {
      const res = await palantirCall({ method: 'GET', path: '/api/v2/ontologies' });
      if (!res.ok) return { text: `**Failed:** ${res.error}`, meta: `HTTP ${res.status}` };
      const list = (res.data && res.data.data) || [];
      if (list.length && !state.activeOntology) {
        state.activeOntology = list[0].apiName || list[0].rid || '';
        renderSidebarInstanceCard();
      }
      return {
        text: `**Found ${list.length} Ontology(s):**\n` +
          (list.map((o) => `- **${o.displayName || o.apiName}** (\`${o.apiName || o.rid}\`)`).join('\n') || '(none)'),
        meta: `${res.latencyMs} ms`
      };
    }

    if (cmd === '/spaces') {
      const res = await palantirCall({ method: 'GET', path: '/api/v2/filesystem/spaces', query: { pageSize: '50' } });
      if (!res.ok) return { text: `**Spaces lookup failed:** ${res.error}`, meta: `HTTP ${res.status}` };
      const list = (res.data && res.data.data) || [];
      return {
        text: `**Compass Spaces (${list.length}):**\n` +
          (list.map((s) => `- **${s.displayName || s.path || s.rid}** (\`${s.rid || ''}\`)`).join('\n') || '(none)'),
        meta: `${res.latencyMs} ms`
      };
    }

    if (cmd === '/actions') {
      const ont = state.activeOntology || ($('globalOntologySelect') && $('globalOntologySelect').value) || getActiveProfile()?.defaultOntology;
      if (!ont) return { text: 'No active ontology selected. Run `/ontologies` or choose one in Settings first.', meta: 'Validation' };
      const [aRes, qRes] = await Promise.all([
        palantirCall({ method: 'GET', path: `/api/v2/ontologies/${encodeURIComponent(ont)}/actionTypes`, query: { pageSize: '50' } }),
        palantirCall({ method: 'GET', path: `/api/v2/ontologies/${encodeURIComponent(ont)}/queryTypes`, query: { pageSize: '50' } })
      ]);
      const acts = (aRes.ok && aRes.data && aRes.data.data) ? aRes.data.data : [];
      const qrys = (qRes.ok && qRes.data && qRes.data.data) ? qRes.data.data : [];
      return {
        text: [
          `**Ontology \`${ont}\` — ${acts.length} Action(s), ${qrys.length} Query Function(s):**`,
          acts.length ? '**Actions:** ' + acts.slice(0, 20).map((a) => `\`${a.apiName}\``).join(', ') : '**Actions:** (none)',
          qrys.length ? '**Queries:** ' + qrys.slice(0, 20).map((q) => `\`${q.apiName}\``).join(', ') : '**Queries:** (none)'
        ].join('\n'),
        meta: 'Ontology Capabilities'
      };
    }

    if (cmd === '/objects') {
      const ont = state.activeOntology || ($('globalOntologySelect') && $('globalOntologySelect').value) || getActiveProfile()?.defaultOntology;
      if (!ont || !arg) {
        return { text: 'Usage: `/objects <ObjectTypeApiName>` (run `/ontologies` first if no ontology is set).', meta: 'Validation' };
      }
      const res = await palantirCall({
        method: 'POST',
        path: `/api/v2/ontologies/${encodeURIComponent(ont)}/objects/${encodeURIComponent(arg)}/search`,
        body: { pageSize: 5 }
      });
      if (!res.ok) return { text: `**Object search failed:** ${res.error}`, meta: `HTTP ${res.status}` };
      return {
        text: `**Sample \`${arg}\` objects in \`${ont}\`:**\n\`\`\`json\n${JSON.stringify((res.data && res.data.data) || res.data, null, 2).slice(0, 5000)}\n\`\`\``,
        meta: `${res.latencyMs} ms`
      };
    }

    if (cmd === '/sql') {
      if (!arg) return { text: 'Usage: `/sql SELECT * FROM ... LIMIT 10`', meta: 'Validation' };
      const res = await palantirCall({
        method: 'POST',
        path: '/api/v2/sqlQueries/execute',
        query: { preview: 'true' },
        body: { query: arg }
      });
      return {
        text: res.ok
          ? `**SQL Response:**\n\`\`\`json\n${JSON.stringify(res.data, null, 2).slice(0, 5000)}\n\`\`\``
          : `**SQL Error:** ${res.error}`,
        meta: `${res.latencyMs || 0} ms`
      };
    }

    if (cmd === '/api' || cmd === '/get') {
      if (!arg) return { text: 'Usage: `/api GET /api/v2/ontologies`', meta: 'Validation' };
      let method = 'GET';
      let apiPath = arg;
      if (cmd === '/api') {
        const sub = arg.split(/\s+/);
        if (['GET', 'POST', 'PUT', 'PATCH', 'DELETE'].includes(sub[0].toUpperCase()) && sub[1]) {
          method = sub[0].toUpperCase();
          apiPath = arg.slice(sub[0].length).trim();
        }
      }
      const res = await palantirCall({ method, path: apiPath });
      if (res.cancelled) return { text: 'Request cancelled.', meta: 'Cancelled' };
      return {
        text: `**${method} \`${apiPath}\` (HTTP ${res.status}):**\n\`\`\`json\n${JSON.stringify(res.data || res.rawText || res.error, null, 2).slice(0, 5000)}\n\`\`\``,
        meta: `${res.latencyMs || 0} ms`
      };
    }

    return { text: `Unknown command \`${cmd}\`. Click **/ Commands** or run \`/help\`.`, meta: 'Slash Reference' };
  }

  async function sendChatMessage() {
    if (window.MordorAgent && window.MordorAgent.sendSmartMessage) {
      return await window.MordorAgent.sendSmartMessage();
    }
  }

  /* ---- Event Bindings ---- */

  function closeSlashMenu() {
    const menu = $('slashPopoverMenu');
    const btn = $('slashMenuBtn');
    if (menu) menu.hidden = true;
    if (btn) btn.setAttribute('aria-expanded', 'false');
  }

  function bindEvents() {
    $('brandHomeBtn').onclick = () => createNewThread();
    $('newChatBtn').onclick = () => createNewThread();

    $('quickThemeBtn').onclick = () => {
      const cur = document.documentElement.getAttribute('data-theme');
      saveSettingsPatch({ themeMode: cur === 'dark' ? 'light' : 'dark' });
    };

    $('openSettingsBtn').onclick = () => openSettingsModal();
    $('closeSettingsModalBtn').onclick = () => closeSettingsModal();
    $('settingsModalBackdrop').onclick = (e) => {
      if (e.target === $('settingsModalBackdrop')) closeSettingsModal();
    };

    $('sidebarInstanceBtn').onclick = () => {
      if (!state.profiles.length) openProfileModal(null);
      else openSettingsModal();
    };

    $('quickVerifyBtn').onclick = async () => {
      const prof = getActiveProfile();
      if (!prof) {
        openProfileModal(null);
        return;
      }
      toast(`Verifying ${prof.name}...`);
      const res = await relayFetch('/api/palantir/test', 'POST', { profileId: prof.id });
      if (res.ok) {
        state.connectionVerified = true;
        renderSidebarInstanceCard();
        if (Array.isArray(res.ontologies)) applyCachedOntologies(res.ontologies);
        renderSidebarInstanceCard();
        const cnt = Number(res.ontologyCount ?? res.ontologiesCount ?? 0);
        toast(`Connected (${res.latencyMs} ms) — ${cnt} ontology(s) visible.`);
      } else {
        state.connectionVerified = false;
        renderSidebarInstanceCard();
        toast(`Connection error: ${res.error || 'HTTP ' + res.status}`);
      }
    };

    $('addInstanceMainBtn').onclick = () => openProfileModal(null);
    $('closeProfileModalBtn').onclick = () => closeProfileModal();
    $('profileModalBackdrop').onclick = (e) => {
      if (e.target === $('profileModalBackdrop')) closeProfileModal();
    };
    $('profProxyModeSelect').onchange = (e) => {
      $('profCustomProxyGroup').style.display = e.target.value === 'custom' ? 'flex' : 'none';
    };
    $('toggleTokenVisBtn').onclick = () => {
      const inp = $('profTokenInput');
      inp.type = inp.type === 'password' ? 'text' : 'password';
      $('toggleTokenVisBtn').textContent = inp.type === 'password' ? 'Show' : 'Hide';
    };
    $('testProfileModalBtn').onclick = testModalConnection;
    $('saveProfileModalBtn').onclick = saveModalProfile;

    $('reloadOntologiesBtn').onclick = () => syncOntologies(false, true);
    $('globalOntologySelect').onchange = (e) => {
      state.activeOntology = e.target.value;
      renderSidebarInstanceCard();
    };

    document.querySelectorAll('#themeModePicker .chip').forEach((c) => {
      c.onclick = () => saveSettingsPatch({ themeMode: c.dataset.tmode });
    });
    document.querySelectorAll('#seedColorPicker .seed-swatch').forEach((sw) => {
      sw.onclick = () => saveSettingsPatch({ seedColor: sw.dataset.seed });
    });
    $('confirmWritesCheckbox').onchange = (e) => {
      saveSettingsPatch({ confirmWrites: e.target.checked });
    };

    // Write confirmation dialog
    $('cancelConfirmModalBtn').onclick = () => {
      $('confirmModalBackdrop').classList.remove('open');
      if (state.pendingConfirmResolve) state.pendingConfirmResolve(false);
      state.pendingConfirmResolve = null;
    };
    $('approveConfirmModalBtn').onclick = () => {
      $('confirmModalBackdrop').classList.remove('open');
      if (state.pendingConfirmResolve) state.pendingConfirmResolve(true);
      state.pendingConfirmResolve = null;
    };

    // Conversation rail search & clear
    $('threadSearchInput').oninput = (e) => {
      state.threadFilter = e.target.value || '';
      renderChatThreads();
    };
    $('clearChatsBtn').onclick = async () => {
      state.threads = [];
      state.activeThreadId = '';
      state.editingMsgIndex = null;
      await persistThreads();
      renderChatThreads();
      renderChatMessages();
      if (window.MordorAgent && window.MordorAgent.refreshCtxChip) {
        window.MordorAgent.refreshCtxChip();
      }
      toast('Cleared saved conversations.');
    };

    // Condensed "/" Commands popover
    $('slashMenuBtn').onclick = (e) => {
      e.stopPropagation();
      const menu = $('slashPopoverMenu');
      const nextOpen = menu.hidden;
      menu.hidden = !nextOpen;
      $('slashMenuBtn').setAttribute('aria-expanded', nextOpen ? 'true' : 'false');
    };

    document.querySelectorAll('#slashPopoverMenu .slash-item').forEach((item) => {
      item.onclick = () => {
        const cmd = item.dataset.cmd || '';
        const autoRun = item.dataset.run === '1';
        closeSlashMenu();
        if (cmd === '/compact' && window.MordorAgent && window.MordorAgent.compactConversation) {
          window.MordorAgent.compactConversation();
          return;
        }
        const inp = $('chatInput');
        inp.value = cmd;
        inp.focus();
        if (autoRun) {
          sendChatMessage();
        }
      };
    });

    document.addEventListener('click', (e) => {
      const anchor = document.querySelector('.slash-menu-anchor');
      if (anchor && !anchor.contains(e.target)) {
        closeSlashMenu();
      }
    });

    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') {
        closeSlashMenu();
      }
    });

    // Composer input & send
    $('sendChatBtn').onclick = sendChatMessage;
    $('chatInput').addEventListener('keydown', (e) => {
      if (e.key === 'Enter' && !e.shiftKey) {
        e.preventDefault();
        sendChatMessage();
      }
    });
    $('chatInput').addEventListener('input', () => {
      const el = $('chatInput');
      el.style.height = 'auto';
      el.style.height = Math.min(el.scrollHeight, 180) + 'px';
    });
  }

  /* ---- Expose MordorBridge for MordorAgent ---- */

  window.MordorBridge = {
    state,
    esc,
    toast,
    copyToClipboard,
    applyCachedOntologies,
    relayFetch,
    palantirCall,
    saveSettingsPatch,
    getActiveProfile,
    getOrCreateActiveThread,
    createNewThread,
    persistThreads,
    renderChatThreads,
    renderChatMessages,
    formatMarkdown,
    formatMarkdownLite,
    askWriteConfirmation,
    executeSlashCommand,
    openSettingsModal,
    openProfileModal
  };

  async function initApp() {
    bindEvents();
    const [st, ch] = await Promise.all([
      relayFetch('/api/state'),
      relayFetch('/api/chats')
    ]);

    if (st.ok) {
      state.profiles = st.profiles || [];
      state.activeProfileId = st.activeProfileId || '';
      Object.assign(state.settings, st.settings || {});
    }
    if (ch.ok) {
      state.threads = ch.threads || [];
      if (state.threads.length) state.activeThreadId = state.threads[0].id;
    }

    applyThemeAndSeed();
    applyCachedOntologies((st.ok && Array.isArray(st.ontologies)) ? st.ontologies : []);
    renderSidebarInstanceCard();
    renderProfilesGrid();
    renderChatThreads();
    renderChatMessages();

    // Run model init and ontology background sync concurrently without blocking UI interactivity
    const initTasks = [];
    if (window.MordorAgent && window.MordorAgent.init) {
      initTasks.push(window.MordorAgent.init(st.models || [], st.usageLedger || null));
    }
    if (state.profiles.length) {
      initTasks.push(syncOntologies(true, !(st.ontologies && st.ontologies.length)));
    }
    await Promise.all(initTasks);
  }

  window.addEventListener('DOMContentLoaded', initApp);
})();
