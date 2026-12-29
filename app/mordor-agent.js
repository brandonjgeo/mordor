/* ==========================================================================
   Mordor v1.3.0 — Dynamic Palantir Model/Effort Discovery, Workspace Folder,
   Context/Compact Gauge, and Chat / Plan / Agent Execution Engine
   ========================================================================== */

(function () {
  'use strict';

  const $ = (id) => document.getElementById(id);

  const agent = {
    models: [],              // ONLY dynamically discovered models for active instance
    discovering: false,
    mode: 'chat',            // chat | plan | agent
    model: '',               // active model id or '__custom__'
    customModel: '',
    effort: '',              // dynamic per-model effort value
    webSearch: false,
    workspaceFolder: '',
    pendingDocs: [],
    usageLedger: { sessionTokens: 0, rolling30dTokens: 0, processCalls: 0 },
    busy: false,
    cancelRequested: false,
    compacting: false
  };

  function bridge() {
    return window.MordorBridge;
  }

  function fmtTok(n) {
    const v = Number(n) || 0;
    if (v >= 1000000) return (v / 1000000).toFixed(2) + 'M';
    if (v >= 1000) return (v / 1000).toFixed(1) + 'k';
    return String(Math.round(v));
  }

  function estTokens(str) {
    if (!str) return 0;
    return Math.max(1, Math.ceil(String(str).length / 4));
  }

  /* ---- Dynamic Model & Reasoning Effort Helpers ---- */

  function getSelectedModelObj() {
    if (!agent.model || agent.model === '__custom__') return null;
    return agent.models.find((m) => m.id === agent.model) || null;
  }

  function getSelectedModelId() {
    if (agent.model === '__custom__') return (agent.customModel || '').trim();
    return (agent.model || '').trim();
  }

  function getActiveModelContextWindow() {
    const found = getSelectedModelObj();
    return (found && found.contextWindow) ? Number(found.contextWindow) : 128000;
  }

  function inferCustomReasoningSpec(modelId) {
    const id = String(modelId || '').trim().toLowerCase();
    if (/^gpt-5\.6/.test(id)) {
      return { mode: 'openai', default: 'medium', levels: [{ value: 'none', label: 'None' }, { value: 'low', label: 'Low' }, { value: 'medium', label: 'Medium' }, { value: 'high', label: 'High' }, { value: 'xhigh', label: 'Extra High' }, { value: 'max', label: 'Max' }] };
    }
    if (/^gpt-5\.(2|3|4|5)/.test(id)) {
      return { mode: 'openai', default: 'medium', levels: [{ value: 'none', label: 'None' }, { value: 'low', label: 'Low' }, { value: 'medium', label: 'Medium' }, { value: 'high', label: 'High' }, { value: 'xhigh', label: 'Extra High' }] };
    }
    if (/^gpt-5/.test(id)) {
      return { mode: 'openai', default: 'medium', levels: [{ value: 'none', label: 'None' }, { value: 'low', label: 'Low' }, { value: 'medium', label: 'Medium' }, { value: 'high', label: 'High' }] };
    }
    if (/^(o3|o4|gpt-oss)/.test(id)) {
      return { mode: 'openai', default: 'medium', levels: [{ value: 'low', label: 'Low' }, { value: 'medium', label: 'Medium' }, { value: 'high', label: 'High' }] };
    }
    if (/^gemini-(3|4).*pro/.test(id)) {
      return { mode: 'thinkingLevel', default: 'medium', levels: [{ value: 'low', label: 'Low' }, { value: 'medium', label: 'Medium' }, { value: 'high', label: 'High' }] };
    }
    if (/^gemini-(3|4)/.test(id)) {
      return { mode: 'thinkingLevel', default: 'medium', levels: [{ value: 'minimal', label: 'Minimal' }, { value: 'low', label: 'Low' }, { value: 'medium', label: 'Medium' }, { value: 'high', label: 'High' }] };
    }
    if (/^gemini-2\.5-pro/.test(id)) {
      return { mode: 'thinkingBudget', default: 'medium', levels: [{ value: 'low', label: 'Low' }, { value: 'medium', label: 'Medium' }, { value: 'high', label: 'High' }] };
    }
    if (/^gemini-2\.5/.test(id)) {
      return { mode: 'thinkingBudget', default: 'medium', levels: [{ value: 'none', label: 'Off' }, { value: 'low', label: 'Low' }, { value: 'medium', label: 'Medium' }, { value: 'high', label: 'High' }] };
    }
    if (/^claude-.*(4-6|4-7|4-8|5)/.test(id)) {
      return { mode: 'anthropic', default: 'medium', levels: [{ value: 'low', label: 'Low' }, { value: 'medium', label: 'Medium' }, { value: 'high', label: 'High' }] };
    }
    return { mode: 'none', default: '', levels: [] };
  }

  function getActiveReasoningSpec() {
    const m = getSelectedModelObj();
    if (m && m.reasoning && Array.isArray(m.reasoning.levels)) {
      return m.reasoning;
    }
    const id = getSelectedModelId();
    if (!id) return { mode: 'none', default: '', levels: [] };
    return inferCustomReasoningSpec(id);
  }

  function renderReasoningSelector() {
    const wrap = $('effortFieldWrap');
    const sel = $('effortSelect');
    if (!wrap || !sel) return;

    const spec = getActiveReasoningSpec();
    const levels = Array.isArray(spec.levels) ? spec.levels : [];

    if (!levels.length || spec.mode === 'none') {
      wrap.hidden = true;
      sel.innerHTML = '';
      agent.effort = '';
      return;
    }

    const esc = bridge().esc;
    const validVals = levels.map((l) => l.value);
    if (!validVals.includes(agent.effort)) {
      agent.effort = validVals.includes(spec.default) ? spec.default : levels[0].value;
    }

    sel.innerHTML = levels.map((l) => (
      `<option value="${esc(l.value)}" ${l.value === agent.effort ? 'selected' : ''}>${esc(l.label)}</option>`
    )).join('');
    wrap.hidden = false;
    wrap.title = `Reasoning effort (${spec.mode}) supported by ${getSelectedModelId()}`;
  }

  function inferCustomModelCapabilities(modelId) {
    const id = String(modelId || '').trim().toLowerCase();
    if (!id) return null;
    if (/^gemini/.test(id)) {
      return { vision: 'native', tools: 'native', streaming: true, route: 'gemini' };
    }
    if (/^claude/.test(id)) {
      return { vision: 'native', tools: 'native', streaming: true, route: 'anthropic' };
    }
    if (/^(llama|meta-llama|mistral|mixtral|qwen|gemma|cohere|command)/.test(id)) {
      return { vision: 'none', tools: 'none', streaming: false, route: 'foundry-lms' };
    }
    if (/^o3-mini($|[-.])/.test(id)) {
      return { vision: 'none', tools: 'native', streaming: true, route: 'openai-chat' };
    }
    return { vision: 'native', tools: 'native', streaming: true, route: /^gpt-5/.test(id) ? 'openai-responses' : 'openai-chat' };
  }

  function getActiveModelCapabilities() {
    const m = getSelectedModelObj();
    if (m && m.capabilities && typeof m.capabilities === 'object') {
      return m.capabilities;
    }
    const id = getSelectedModelId();
    if (!id) return null;
    return inferCustomModelCapabilities(id);
  }

  function renderModelCapabilities() {
    const host = $('model-caps');
    if (!host) return;
    if (agent.discovering) {
      host.hidden = true;
      host.innerHTML = '';
      return;
    }
    const caps = getActiveModelCapabilities();
    if (!caps) {
      host.hidden = true;
      host.innerHTML = '';
      return;
    }

    const v = String(caps.vision || 'none');
    const t = String(caps.tools || 'none');

    const vLabel = v === 'native' ? 'Vision' : (v === 'ocr' ? 'Vision (OCR)' : 'Text-only');
    const vCls = v === 'native' ? 'cap-native' : (v === 'ocr' ? 'cap-ocr' : 'cap-none');
    const vTip = v === 'native'
      ? 'Native vision support (accepts images and visual inputs)'
      : (v === 'ocr' ? 'Image text extracted via OCR before sending' : 'Text-only model (no native image input)');

    const tLabel = t === 'native' ? 'Tools' : (t === 'text' ? 'Text Tools' : 'Chat-only');
    const tCls = t === 'native' ? 'cap-native' : (t === 'text' ? 'cap-ocr' : 'cap-none');
    const tTip = t === 'native'
      ? 'Native tool calling supported (Foundry, workspace, and web tools)'
      : (t === 'text' ? 'Text-protocol tool calling supported' : 'Chat-only route (no native tool calling)');

    const esc = bridge().esc;
    host.innerHTML =
      `<span class="cap-pill ${vCls}" title="${esc(vTip)}">${esc(vLabel)}</span>` +
      `<span class="cap-pill ${tCls}" title="${esc(tTip)}">${esc(tLabel)}</span>`;
    host.hidden = false;
  }

  function renderModelSelector() {
    const sel = $('llmModelSelect');
    const customInp = $('customModelInput');
    if (!sel) return;

    const esc = bridge().esc;
    const prof = bridge().getActiveProfile();
    let html = '';

    if (agent.discovering) {
      html = '<option value="" disabled selected>Discovering models...</option>';
      sel.innerHTML = html;
      sel.disabled = true;
      if (customInp) customInp.hidden = true;
      renderReasoningSelector();
      renderModelCapabilities();
      return;
    }

    sel.disabled = false;

    if (!prof) {
      html = '<option value="" disabled selected>(connect instance)</option>';
      sel.innerHTML = html;
      agent.model = '';
      if (customInp) customInp.hidden = true;
      renderReasoningSelector();
      renderModelCapabilities();
      return;
    }

    if (agent.models.length > 0) {
      // Flat model list (no per-developer <optgroup> headers)
      for (const m of agent.models) {
        html += `<option value="${esc(m.id)}">${esc(m.label || m.id)}</option>`;
      }
      html += '<option value="__custom__">Custom model ID...</option>';
      sel.innerHTML = html;

      const availableIds = agent.models.map((m) => m.id);
      if (agent.model === '__custom__') {
        sel.value = '__custom__';
      } else if (agent.model && availableIds.includes(agent.model)) {
        sel.value = agent.model;
      } else if (prof.defaultModel && availableIds.includes(prof.defaultModel)) {
        agent.model = prof.defaultModel;
        sel.value = agent.model;
      } else {
        agent.model = availableIds[0];
        sel.value = agent.model;
      }
    } else {
      html = '<option value="" disabled>(no models discovered — click ↻)</option>' +
             '<option value="__custom__">Custom model ID...</option>';
      sel.innerHTML = html;
      if (agent.model === '__custom__' && agent.customModel) {
        sel.value = '__custom__';
      } else {
        agent.model = '';
        sel.value = '';
      }
    }

    if (customInp) {
      customInp.hidden = (agent.model !== '__custom__');
      if (agent.customModel) customInp.value = agent.customModel;
    }

    renderReasoningSelector();
    renderModelCapabilities();
    refreshCtxChip();
  }

  async function discoverLiveModels(silent = false) {
    const prof = bridge().getActiveProfile();
    if (!prof) {
      agent.models = [];
      agent.model = '';
      renderModelSelector();
      if (!silent) bridge().toast('Connect a Palantir instance first to discover available models.');
      return;
    }

    const syncBtn = $('discoverModelsBtn');
    agent.discovering = true;
    if (syncBtn) syncBtn.classList.add('spinning');
    renderModelSelector();
    if (!silent) bridge().toast(`Probing live models on ${prof.name}...`);

    try {
      const res = await bridge().relayFetch('/api/llm/models', 'POST', {
        profileId: prof.id,
        force: true
      });
      if (res.ok) {
        agent.models = Array.isArray(res.models) ? res.models : [];
        if (agent.models.length > 0 && agent.model !== '__custom__') {
          const ids = agent.models.map((m) => m.id);
          if (!ids.includes(agent.model)) {
            agent.model = (prof.defaultModel && ids.includes(prof.defaultModel))
              ? prof.defaultModel
              : ids[0];
          }
          bridge().saveSettingsPatch({ defaultModel: agent.model });
        }
        if (!silent) {
          const msTxt = res.latencyMs ? ` in ${(res.latencyMs / 1000).toFixed(1)}s` : '';
          bridge().toast(
            agent.models.length
              ? `Discovered ${agent.models.length} live model(s) on ${prof.name}${msTxt}.`
              : (res.message || `No LLM models enabled for this token on ${prof.name}.`)
          );
        }
      } else if (!silent) {
        bridge().toast(res.error || 'Model discovery failed.');
      }
    } finally {
      agent.discovering = false;
      if (syncBtn) syncBtn.classList.remove('spinning');
      renderModelSelector();
    }
  }

  async function onProfileChanged(cachedModels, newLedger = null) {
    agent.models = Array.isArray(cachedModels) ? cachedModels : [];
    if (newLedger) agent.usageLedger = newLedger;
    const prof = bridge().getActiveProfile();
    if (!prof) {
      agent.model = '';
      renderModelSelector();
      refreshCtxChip();
      return;
    }
    renderModelSelector();
    refreshCtxChip();
    // Probe live models when switching to a profile with no cached models or an older catalog version
    const staleCatalog = Number(prof.modelsCatalogVersion || 0) < 2;
    if (!agent.models.length || staleCatalog) {
      await discoverLiveModels(agent.models.length > 0);
    }
  }

  /* ---- Current Context Gauge + Compact Button (#ctx-chip) ---- */

  function estimateThreadTokens(thr) {
    if (!thr) return 0;
    let sum = 380; // base system prompt
    if (thr.compactedSummary) sum += estTokens(thr.compactedSummary) + 40;
    for (const m of (thr.messages || [])) {
      sum += estTokens(m.content || '') + 14;
      if (Array.isArray(m.trace) && m.trace.length) {
        sum += m.trace.length * 45;
      }
    }
    for (const d of agent.pendingDocs) {
      sum += Number(d.tokenEst || d.estTokens || estTokens(d.text || ''));
    }
    return sum;
  }

  function refreshCtxChip() {
    const chip = $('ctx-chip');
    const txt = $('ctxChipText');
    if (!chip || !txt) return;

    const thr = bridge().state.threads.find((t) => t.id === bridge().state.activeThreadId);
    const hasTurns = Boolean(thr && ((thr.messages && thr.messages.length > 0) || thr.compactedSummary));
    const hasDocs = agent.pendingDocs.length > 0;

    if (!hasTurns && !hasDocs) {
      chip.hidden = true;
      renderUsageFoot(thr);
      return;
    }

    const limit = Math.max(8000, getActiveModelContextWindow());
    const realIn = Number(thr && thr.ctxRealIn) || 0;
    const estIn = estimateThreadTokens(thr);
    const activeIn = realIn > 0 ? realIn : estIn;
    const approx = realIn > 0 ? '' : '~';
    const pct = Math.min(100, Math.round((activeIn / limit) * 100));

    txt.textContent = agent.compacting ? 'Compacting…' : `${approx}${fmtTok(activeIn)}`;
    chip.classList.remove('ctx-ok', 'ctx-warm', 'ctx-hot');
    chip.classList.add(pct >= 85 ? 'ctx-hot' : (pct >= 50 ? 'ctx-warm' : 'ctx-ok'));
    chip.title = `Context: ${approx}${activeIn.toLocaleString()} / ${limit.toLocaleString()} tokens (${pct}%) — click to compact older turns`;
    chip.disabled = agent.compacting || agent.busy;
    chip.hidden = false;

    renderUsageFoot(thr);
  }

  function renderUsageFoot(thr) {
    const foot = $('usageFootText');
    const settingsLbl = $('settingsLedgerSummary');
    const turnTok = Number(thr && thr.tokensUsed && thr.tokensUsed.totalTokens) || 0;
    const sessionTok = Number(agent.usageLedger && (agent.usageLedger.sessionTokens ?? agent.usageLedger.processTokens)) || 0;
    const rollTok = Number(agent.usageLedger && agent.usageLedger.rolling30dTokens) || 0;

    if (foot) {
      const mLabel = getSelectedModelId() ? `${getSelectedModelId()} · ` : '';
      foot.textContent = `${mLabel}${fmtTok(turnTok)} chat · ${fmtTok(sessionTok)} session · ${fmtTok(rollTok)} (30d)`;
    }
    if (settingsLbl) {
      settingsLbl.textContent = `Tokens Observed — Session: ${sessionTok.toLocaleString()} · 30-Day: ${rollTok.toLocaleString()}`;
    }
  }

  function applyUsageLedger(ledger, thr, usage) {
    if (ledger) agent.usageLedger = ledger;
    if (thr && usage) {
      thr.tokensUsed = thr.tokensUsed || { promptTokens: 0, completionTokens: 0, totalTokens: 0, turns: 0 };
      const pTok = Number(usage.promptTokens) || 0;
      const cTok = Number(usage.completionTokens) || 0;
      const tTok = Number(usage.totalTokens) || (pTok + cTok);
      thr.tokensUsed.promptTokens += pTok;
      thr.tokensUsed.completionTokens += cTok;
      thr.tokensUsed.totalTokens += tTok;
      thr.tokensUsed.turns += 1;
      if (pTok > 0) thr.ctxRealIn = pTok + cTok;
    }
    refreshCtxChip();
  }

  async function compactActiveThread() {
    const thr = bridge().state.threads.find((t) => t.id === bridge().state.activeThreadId);
    if (!thr || !thr.messages || thr.messages.length < 3) {
      bridge().toast('Need at least 3 messages before compacting conversation context.');
      return;
    }
    const modelId = getSelectedModelId();
    if (!bridge().getActiveProfile() || !modelId) {
      bridge().toast('Connect a Palantir instance and sync models before compacting.');
      return;
    }

    agent.compacting = true;
    refreshCtxChip();
    try {
      const keepRecent = 2;
      const older = thr.messages.slice(0, thr.messages.length - keepRecent);
      const recent = thr.messages.slice(thr.messages.length - keepRecent);

      const toCompact = [];
      if (thr.compactedSummary) {
        toCompact.push({ role: 'assistant', content: `Earlier compacted summary:\n${thr.compactedSummary}` });
      }
      for (const m of older) {
        toCompact.push({ role: m.role === 'user' ? 'user' : 'assistant', content: m.content });
      }

      const res = await bridge().relayFetch('/api/llm/compact', 'POST', {
        profileId: bridge().state.activeProfileId,
        model: modelId,
        messages: toCompact
      });

      if (!res.ok) {
        bridge().toast(res.error || 'Compaction failed.');
        return;
      }

      thr.compactedSummary = res.summary || '';
      thr.messages = [
        {
          role: 'assistant',
          content: `**Context compacted** (${older.length} earlier messages summarized; ~${fmtTok(res.tokensSaved || 0)} tokens saved).\n\n${thr.compactedSummary}`,
          meta: 'Compacted summary'
        },
        ...recent
      ];
      thr.ctxRealIn = 0;
      applyUsageLedger(res.ledger, thr, res.usage);
      await bridge().persistThreads();
      bridge().renderChatThreads();
      bridge().renderChatMessages();
      bridge().toast(`Compacted ${older.length} turn(s).`);
    } finally {
      agent.compacting = false;
      refreshCtxChip();
    }
  }

  /* ---- Mode, Workspace Folder, Attachments & Web Search ---- */

  function setMode(mode) {
    if (!['chat', 'plan', 'agent'].includes(mode)) mode = 'chat';
    agent.mode = mode;

    document.querySelectorAll('#modeSegmented .mode-btn').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.mode === mode);
    });

    const hint = $('modeHintText');
    if (hint) {
      if (mode === 'chat') hint.textContent = 'Chat — direct Q&A, attached docs & optional Web Search';
      else if (mode === 'plan') hint.textContent = 'Plan — read-only Foundry/workspace inspection + execution plan (no writes)';
      else hint.textContent = 'Agent — autonomous multi-step Foundry, workspace, PowerShell & Web tools';
    }

    bridge().saveSettingsPatch({ defaultChatMode: mode, chatMode: mode });
  }

  function syncFolderModalFields(statusOverride) {
    const inp = $('workspaceFolderInput');
    const hint = $('workspaceFolderStatusHint');
    if (inp) inp.value = agent.workspaceFolder || '';
    if (hint) {
      if (statusOverride) {
        hint.textContent = statusOverride;
      } else if (agent.workspaceFolder) {
        hint.textContent = `Active workspace: ${agent.workspaceFolder}`;
      } else {
        hint.textContent = 'No workspace folder set.';
      }
    }
  }

  function openFolderModal() {
    syncFolderModalFields();
    const modal = $('folderModalBackdrop');
    if (modal) modal.classList.add('open');
    const inp = $('workspaceFolderInput');
    if (inp) {
      inp.focus();
      inp.select();
    }
  }

  function closeFolderModal() {
    const modal = $('folderModalBackdrop');
    if (modal) modal.classList.remove('open');
  }

  function renderWorkspaceAndAttachments() {
    const folderBtn = $('folderLocationBtn');
    const folderTxt = $('folderBtnLabel');
    const webBtn = $('webSearchToggleBtn');
    const tray = $('attachedDocsTray');
    const esc = bridge().esc;

    if (folderBtn && folderTxt) {
      folderBtn.classList.toggle('active', Boolean(agent.workspaceFolder));
      if (agent.workspaceFolder) {
        const parts = agent.workspaceFolder.replace(/[\\/]+$/, '').split(/[\\/]/);
        folderTxt.textContent = parts[parts.length - 1] || agent.workspaceFolder;
        folderBtn.title = `Workspace folder: ${agent.workspaceFolder} (click to change)`;
      } else {
        folderTxt.textContent = 'Folder';
        folderBtn.title = 'Set local workspace folder for Agent file access';
      }
    }

    if (webBtn) {
      const isOn = Boolean(agent.webSearch);
      const webLbl = $('webSearchBtnLabel');
      webBtn.classList.toggle('active', isOn);
      webBtn.classList.toggle('active-toggle', isOn);
      webBtn.setAttribute('aria-pressed', isOn ? 'true' : 'false');
      if (webLbl) webLbl.textContent = isOn ? 'Web: On' : 'Web: Off';
      webBtn.title = isOn
        ? 'Web Search: ON — live web grounding enabled (click to turn off)'
        : 'Web Search: OFF — click to enable live web grounding';
    }

    if (tray) {
      if (!agent.pendingDocs.length) {
        tray.hidden = true;
        tray.innerHTML = '';
      } else {
        tray.hidden = false;
        tray.innerHTML = agent.pendingDocs.map((d, i) => `
          <span class="doc-chip" title="${esc(d.fileName)}">
            <span class="doc-chip-name mono">${esc(d.fileName)}</span>
            <span class="doc-chip-meta">~${fmtTok(d.tokenEst || d.estTokens || 0)}</span>
            <button type="button" class="doc-chip-remove" data-rm-doc="${i}" aria-label="Remove attachment">&times;</button>
          </span>
        `).join('');
        tray.querySelectorAll('button[data-rm-doc]').forEach((b) => {
          b.onclick = () => {
            agent.pendingDocs.splice(Number(b.dataset.rmDoc), 1);
            renderWorkspaceAndAttachments();
            refreshCtxChip();
          };
        });
      }
    }
  }

  async function pickWorkspaceFolder() {
    const toolbarBtn = $('folderLocationBtn');
    const toolbarLbl = $('folderBtnLabel');
    const browseBtn = $('browseFolderNativeBtn');
    const hint = $('workspaceFolderStatusHint');
    const prevToolbarText = toolbarLbl ? toolbarLbl.textContent : 'Folder';
    const prevBrowseText = browseBtn ? browseBtn.textContent : 'Browse...';

    if (toolbarBtn) toolbarBtn.disabled = true;
    if (browseBtn) {
      browseBtn.disabled = true;
      browseBtn.textContent = 'Picking...';
    }
    if (toolbarLbl) toolbarLbl.textContent = 'Picking...';
    if (hint) hint.textContent = 'Waiting for Windows folder dialog...';

    try {
      const res = await bridge().relayFetch('/api/workspace/pick-folder', 'POST', {});
      if (res.ok && res.picked && res.workspaceFolder) {
        agent.workspaceFolder = res.workspaceFolder;
        bridge().state.settings.workspaceFolder = res.workspaceFolder;
        syncFolderModalFields(`Active workspace: ${res.workspaceFolder} (${res.itemCount || 0} item(s))`);
        renderWorkspaceAndAttachments();
        closeFolderModal();
        bridge().toast(`Workspace set: ${res.workspaceFolder} (${res.itemCount || 0} item(s))`);
      } else if (!res.ok) {
        const msg = res.error || 'Unable to open Windows folder picker.';
        syncFolderModalFields(msg);
        bridge().toast(msg);
        if (toolbarLbl) toolbarLbl.textContent = prevToolbarText;
      } else {
        syncFolderModalFields(agent.workspaceFolder ? `Active workspace: ${agent.workspaceFolder}` : 'Folder selection cancelled.');
        if (toolbarLbl) toolbarLbl.textContent = prevToolbarText;
      }
    } finally {
      if (toolbarBtn) toolbarBtn.disabled = false;
      if (browseBtn) {
        browseBtn.disabled = false;
        browseBtn.textContent = prevBrowseText;
      }
      renderWorkspaceAndAttachments();
    }
  }

  async function saveWorkspaceFolderManual() {
    const inp = $('workspaceFolderInput');
    const saveBtn = $('saveWorkspaceFolderBtn');
    const hint = $('workspaceFolderStatusHint');
    const rawPath = inp ? inp.value.trim() : '';

    if (saveBtn) saveBtn.disabled = true;
    if (hint) hint.textContent = rawPath ? 'Validating folder...' : 'Clearing workspace folder...';

    try {
      const res = await bridge().relayFetch('/api/workspace/set', 'POST', {
        workspaceFolder: rawPath
      });
      if (!res.ok) {
        const msg = res.error || 'Invalid folder path.';
        if (hint) hint.textContent = msg;
        bridge().toast(msg);
        return;
      }
      agent.workspaceFolder = res.workspaceFolder || '';
      bridge().state.settings.workspaceFolder = agent.workspaceFolder;
      renderWorkspaceAndAttachments();
      closeFolderModal();
      if (agent.workspaceFolder) {
        bridge().toast(`Workspace set: ${agent.workspaceFolder} (${res.itemCount || 0} item(s))`);
      } else {
        bridge().toast('Workspace folder cleared.');
      }
    } finally {
      if (saveBtn) saveBtn.disabled = false;
    }
  }

  async function clearWorkspaceFolder() {
    const res = await bridge().relayFetch('/api/workspace/set', 'POST', { workspaceFolder: '' });
    if (res.ok) {
      agent.workspaceFolder = '';
      bridge().state.settings.workspaceFolder = '';
      syncFolderModalFields('No workspace folder set.');
      renderWorkspaceAndAttachments();
      closeFolderModal();
      bridge().toast('Workspace folder cleared.');
    } else {
      bridge().toast(res.error || 'Could not clear workspace folder.');
    }
  }

  async function handleFileInput(files) {
    if (!files || !files.length) return;
    for (const file of Array.from(files)) {
      if (file.size > 20 * 1024 * 1024) {
        bridge().toast(`${file.name} exceeds 20 MB limit.`);
        continue;
      }
      bridge().toast(`Reading ${file.name}...`);
      const b64 = await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => {
          const r = String(reader.result || '');
          resolve(r.includes(',') ? r.split(',')[1] : r);
        };
        reader.onerror = reject;
        reader.readAsDataURL(file);
      });
      const res = await bridge().relayFetch('/api/docs/parse', 'POST', {
        fileName: file.name,
        base64: b64
      });
      if (res.ok) {
        agent.pendingDocs.push({
          fileName: res.fileName || file.name,
          kind: res.kind || 'file',
          text: res.text || '',
          tokenEst: Number(res.tokenEst || res.estTokens || estTokens(res.text || ''))
        });
        renderWorkspaceAndAttachments();
        refreshCtxChip();
      } else {
        bridge().toast(`Failed to read ${file.name}: ${res.error || 'parse error'}`);
      }
    }
  }

  /* ---- Tool Catalog (Read-Only Set for Plan Mode + Full Set for Agent Mode) ---- */

  const READ_ONLY_TOOL_DEFS = [
    {
      name: 'workspace_list',
      description: 'List files and subfolders inside the selected local workspace folder.',
      parameters: {
        type: 'object',
        properties: {
          subpath: { type: 'string', description: 'Optional relative subfolder path inside workspace.' }
        }
      }
    },
    {
      name: 'workspace_read',
      description: 'Read text or Office/PDF content of a file inside the workspace folder.',
      parameters: {
        type: 'object',
        properties: {
          path: { type: 'string', description: 'Relative path inside workspace folder.' }
        },
        required: ['path']
      }
    },
    {
      name: 'workspace_search',
      description: 'Search text across files inside the selected local workspace folder.',
      parameters: {
        type: 'object',
        properties: {
          query: { type: 'string', description: 'Case-insensitive literal substring to search for.' }
        },
        required: ['query']
      }
    },
    {
      name: 'foundry_whoami',
      description: 'Return the authenticated Palantir Foundry user identity.',
      parameters: { type: 'object', properties: {} }
    },
    {
      name: 'foundry_ontologies',
      description: 'List accessible Palantir Foundry ontologies on the active instance.',
      parameters: { type: 'object', properties: {} }
    },
    {
      name: 'foundry_object_types',
      description: 'List object types in a Palantir ontology.',
      parameters: {
        type: 'object',
        properties: {
          ontology: { type: 'string', description: 'Ontology API name or RID (defaults to active ontology).' }
        }
      }
    },
    {
      name: 'foundry_search_objects',
      description: 'Search or preview objects of a given ObjectType in a Palantir ontology.',
      parameters: {
        type: 'object',
        properties: {
          ontology: { type: 'string', description: 'Ontology API name (optional; defaults to active).' },
          objectType: { type: 'string', description: 'Exact ObjectType API name.' },
          where: { type: 'object', description: 'Optional Foundry search filter object.' },
          pageSize: { type: 'integer', description: 'Rows to return (default 20, max 50).' }
        },
        required: ['objectType']
      }
    },
    {
      name: 'foundry_aggregate',
      description: 'Run an aggregation (count/sum/avg/min/max) on an ObjectType.',
      parameters: {
        type: 'object',
        properties: {
          ontology: { type: 'string' },
          objectType: { type: 'string' },
          aggregation: { type: 'array', items: { type: 'object' } },
          groupBy: { type: 'array', items: { type: 'object' } },
          where: { type: 'object' }
        },
        required: ['objectType', 'aggregation']
      }
    },
    {
      name: 'foundry_spaces',
      description: 'List Compass root spaces on the active Palantir instance.',
      parameters: { type: 'object', properties: {} }
    },
    {
      name: 'foundry_action_types',
      description: 'List action types and query functions in an ontology.',
      parameters: {
        type: 'object',
        properties: { ontology: { type: 'string' } }
      }
    },
    {
      name: 'foundry_dataset_schema',
      description: 'Inspect schema of a Foundry dataset RID.',
      parameters: {
        type: 'object',
        properties: {
          datasetRid: { type: 'string', description: 'Dataset RID (ri.foundry.main.dataset....).' }
        },
        required: ['datasetRid']
      }
    },
    {
      name: 'foundry_sql',
      description: 'Execute a read-only SQL query against Palantir Foundry.',
      parameters: {
        type: 'object',
        properties: {
          query: { type: 'string', description: 'SQL SELECT statement.' }
        },
        required: ['query']
      }
    },
    {
      name: 'foundry_rest_get',
      description: 'Send a read-only GET request to any Palantir Foundry /api/v2/... endpoint.',
      parameters: {
        type: 'object',
        properties: {
          path: { type: 'string', description: 'API path starting with /api/v2/...' },
          query: { type: 'object', description: 'Optional query parameters.' }
        },
        required: ['path']
      }
    },
    {
      name: 'web_search',
      description: 'Search the public web for current documentation or facts.',
      parameters: {
        type: 'object',
        properties: {
          query: { type: 'string' },
          max: { type: 'integer' }
        },
        required: ['query']
      }
    },
    {
      name: 'web_fetch',
      description: 'Fetch readable text from an HTTP/HTTPS web page.',
      parameters: {
        type: 'object',
        properties: {
          url: { type: 'string' }
        },
        required: ['url']
      }
    }
  ];

  const WRITE_TOOL_DEFS = [
    {
      name: 'workspace_write',
      description: 'Create or update a file inside the selected local workspace folder (requires user approval when confirmWrites is enabled).',
      parameters: {
        type: 'object',
        properties: {
          path: { type: 'string', description: 'Relative path inside workspace folder.' },
          content: { type: 'string', description: 'Complete file content to write.' }
        },
        required: ['path', 'content']
      }
    },
    {
      name: 'foundry_rest',
      description: 'Call any Palantir Foundry /api/v2/... endpoint (GET, POST, PUT, PATCH, DELETE). Mutating calls ask the user for approval first.',
      parameters: {
        type: 'object',
        properties: {
          method: { type: 'string', enum: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE'] },
          path: { type: 'string' },
          query: { type: 'object' },
          body: { type: 'object' }
        },
        required: ['method', 'path']
      }
    },
    {
      name: 'run_powershell',
      description: 'Run a Windows PowerShell 5.1 command in the workspace folder (ALWAYS asks user approval first).',
      parameters: {
        type: 'object',
        properties: {
          command: { type: 'string', description: 'PowerShell 5.1 command to execute.' },
          reason: { type: 'string', description: 'Brief explanation shown in the approval dialog.' }
        },
        required: ['command']
      }
    }
  ];

  function getToolsForMode(mode) {
    if (mode === 'plan') return READ_ONLY_TOOL_DEFS;
    if (mode === 'agent') return [...READ_ONLY_TOOL_DEFS, ...WRITE_TOOL_DEFS];
    return [];
  }

  /* ---- System Prompts ---- */

  function buildSystemPrompt(mode) {
    const prof = bridge().getActiveProfile();
    const ont = bridge().state.activeOntology || (prof && prof.defaultOntology) || '(none selected)';
    const ws = agent.workspaceFolder || '(not selected)';
    const ctxBlock = [
      `Active Palantir Instance: ${prof ? `${prof.name} (${prof.baseUrl})` : 'None connected'}`,
      `Active Ontology: ${ont}`,
      `Local Workspace Folder: ${ws}`,
      `Web Search Toggle: ${agent.webSearch ? 'ON' : 'OFF'}`
    ].join('\n');

    if (mode === 'chat') {
      return [
        'You are Mordor, a direct, competent desktop assistant for Palantir Foundry.',
        'Lead with the answer (BLUF). Be concise, accurate, and cite exact tool or document evidence when present.',
        ctxBlock
      ].join('\n\n');
    }

    if (mode === 'plan') {
      const toolNames = READ_ONLY_TOOL_DEFS.map((t) => t.name).join(', ');
      return [
        'You are Mordor in PLAN MODE (read-only analysis & architecture planning).',
        'You have READ-ONLY tools to inspect the local workspace, Palantir Foundry ontologies/objects/datasets, and the web BEFORE proposing a plan.',
        'STRICT RULE: You MUST NOT modify any files, mutate Palantir data, or execute commands in Plan Mode.',
        'First use read-only tools if needed to ground your plan in real files and live Foundry schemas (never invent file paths, API names, or column names).',
        'Then deliver a crisp, actionable plan with:',
        '1. **Objective & Scope**',
        '2. **Verified Current State** (facts observed from workspace/Foundry)',
        '3. **Step-by-Step Execution Plan** (numbered concrete steps ready for Agent Mode)',
        '4. **Approval Gates & Risks**',
        '5. **Verification Criteria**',
        `Available read-only tools: ${toolNames}`,
        'If your model does not use native function calls, you may emit one fenced block:\n```tool_call\n{"tool":"<name>","note":"<short progress>","args":{...}}\n```',
        ctxBlock
      ].join('\n\n');
    }

    const allToolNames = [...READ_ONLY_TOOL_DEFS, ...WRITE_TOOL_DEFS].map((t) => t.name).join(', ');
    return [
      'You are Mordor in AGENT MODE — an autonomous execution assistant for Palantir Foundry and this Windows workspace.',
      'Act directly using tools rather than telling the user to run commands themselves. Verify outcomes by reading back results before claiming success.',
      'Start with read-only inspection when needed, then execute changes cleanly. Write operations and PowerShell commands prompt the user for confirmation automatically.',
      `Available tools: ${allToolNames}`,
      'Use native tool calls when supported; otherwise emit one fenced block per step:\n```tool_call\n{"tool":"<name>","note":"<short progress>","args":{...}}\n```\nWhen finished, reply in clear prose (BLUF first) summarizing verified results with no tool_call block.',
      ctxBlock
    ].join('\n\n');
  }

  /* ---- Fallback Fenced Tool-Call Parser (for LMS / text-only models) ---- */

  function parseFencedToolCall(text) {
    if (!text) return null;
    const m = text.match(/```(?:tool_call|json)\s*\n([\s\S]*?)\n```/i);
    if (!m) return null;
    try {
      const obj = JSON.parse(m[1].trim());
      if (obj && typeof obj.tool === 'string' && obj.tool.trim()) {
        return {
          id: 'tc_' + Date.now(),
          name: obj.tool.trim(),
          note: String(obj.note || ''),
          arguments: obj.args || obj.input || {}
        };
      }
    } catch (_) { }
    return null;
  }

  /* ---- Tool Executor (Enforces Plan Mode Read-Only Lock + Write Approvals) ---- */

  async function executeToolCall(name, args, mode) {
    const a = args && typeof args === 'object' ? args : {};
    const b = bridge();
    const isPlan = (mode === 'plan');
    const ont = a.ontology || b.state.activeOntology || (b.getActiveProfile() && b.getActiveProfile().defaultOntology) || '';

    // Enforce Plan Mode read-only guarantee
    if (isPlan && ['workspace_write', 'foundry_rest', 'run_powershell'].includes(name)) {
      return { ok: false, error: `Blocked in Plan Mode: "${name}" is a write/execution tool. Switch to Agent Mode to run it.` };
    }

    if (name === 'workspace_list') {
      return await b.relayFetch('/api/workspace/op', 'POST', { op: 'list', subpath: a.subpath || '' });
    }
    if (name === 'workspace_read') {
      return await b.relayFetch('/api/workspace/op', 'POST', { op: 'read', path: a.path || '' });
    }
    if (name === 'workspace_search') {
      return await b.relayFetch('/api/workspace/op', 'POST', { op: 'search', query: a.query || '' });
    }
    if (name === 'workspace_write') {
      if (b.state.settings.confirmWrites) {
        const ok = await b.askWriteConfirmation(
          `Write local workspace file: ${a.path || '(unnamed)'}`,
          `Workspace: ${agent.workspaceFolder || '(not set)'}\nPath: ${a.path || ''}\nBytes: ${String(a.content || '').length}\n\nPreview:\n${String(a.content || '').slice(0, 800)}`
        );
        if (!ok) return { ok: false, cancelled: true, error: 'File write cancelled by user.' };
      }
      return await b.relayFetch('/api/workspace/op', 'POST', { op: 'write', path: a.path || '', content: String(a.content || '') });
    }
    if (name === 'run_powershell') {
      const cmd = String(a.command || '').trim();
      if (!cmd) return { ok: false, error: 'command is required.' };
      const ok = await b.askWriteConfirmation(
        `Run PowerShell command in ${agent.workspaceFolder || 'user profile'}`,
        `${a.reason ? 'Reason: ' + a.reason + '\n\n' : ''}Command:\n${cmd}`
      );
      if (!ok) return { ok: false, cancelled: true, error: 'PowerShell command cancelled by user.' };
      return await b.relayFetch('/api/workspace/exec', 'POST', { command: cmd });
    }
    if (name === 'foundry_whoami') {
      return await b.palantirCall({ method: 'GET', path: '/api/v2/admin/users/getCurrent', query: { preview: 'true' } });
    }
    if (name === 'foundry_ontologies') {
      return await b.palantirCall({ method: 'GET', path: '/api/v2/ontologies' });
    }
    if (name === 'foundry_object_types') {
      if (!ont) return { ok: false, error: 'No ontology specified or active. Call foundry_ontologies first.' };
      return await b.palantirCall({ method: 'GET', path: `/api/v2/ontologies/${encodeURIComponent(ont)}/objectTypes`, query: { pageSize: '100' } });
    }
    if (name === 'foundry_search_objects') {
      if (!ont) return { ok: false, error: 'No ontology specified or active. Call foundry_ontologies first.' };
      const body = { pageSize: Math.min(50, Math.max(1, Number(a.pageSize) || 20)) };
      if (a.where) body.where = a.where;
      return await b.palantirCall({
        method: 'POST',
        path: `/api/v2/ontologies/${encodeURIComponent(ont)}/objects/${encodeURIComponent(a.objectType || '')}/search`,
        body
      });
    }
    if (name === 'foundry_aggregate') {
      if (!ont) return { ok: false, error: 'No ontology specified or active. Call foundry_ontologies first.' };
      const body = { aggregation: a.aggregation || [{ type: 'count' }] };
      if (a.groupBy) body.groupBy = a.groupBy;
      if (a.where) body.where = a.where;
      return await b.palantirCall({
        method: 'POST',
        path: `/api/v2/ontologies/${encodeURIComponent(ont)}/objects/${encodeURIComponent(a.objectType || '')}/aggregate`,
        body
      });
    }
    if (name === 'foundry_spaces') {
      return await b.palantirCall({ method: 'GET', path: '/api/v2/filesystem/spaces', query: { pageSize: '50' } });
    }
    if (name === 'foundry_action_types') {
      if (!ont) return { ok: false, error: 'No ontology specified or active.' };
      const [acts, qrys] = await Promise.all([
        b.palantirCall({ method: 'GET', path: `/api/v2/ontologies/${encodeURIComponent(ont)}/actionTypes`, query: { pageSize: '50' } }),
        b.palantirCall({ method: 'GET', path: `/api/v2/ontologies/${encodeURIComponent(ont)}/queryTypes`, query: { pageSize: '50' } })
      ]);
      return { ok: acts.ok || qrys.ok, actions: (acts.data && acts.data.data) || [], queries: (qrys.data && qrys.data.data) || [] };
    }
    if (name === 'foundry_dataset_schema') {
      return await b.palantirCall({ method: 'GET', path: `/api/v2/datasets/${encodeURIComponent(a.datasetRid || '')}/getSchema`, query: { preview: 'true' } });
    }
    if (name === 'foundry_sql') {
      return await b.palantirCall({
        method: 'POST',
        path: '/api/v2/sqlQueries/execute',
        query: { preview: 'true' },
        body: { query: String(a.query || '') },
        skipConfirm: true
      });
    }
    if (name === 'foundry_rest_get') {
      return await b.palantirCall({ method: 'GET', path: String(a.path || ''), query: a.query || null });
    }
    if (name === 'foundry_rest') {
      return await b.palantirCall({
        method: String(a.method || 'GET').toUpperCase(),
        path: String(a.path || ''),
        query: a.query || null,
        body: a.body || null
      });
    }
    if (name === 'web_search') {
      return await b.relayFetch('/api/web/search', 'POST', { query: String(a.query || ''), max: Number(a.max) || 6 });
    }
    if (name === 'web_fetch') {
      return await b.relayFetch('/api/web/fetch', 'POST', { url: String(a.url || '') });
    }

    return { ok: false, error: `Unknown tool: ${name}` };
  }

  /* ---- Send / Stop Controls & Main Execution Loop ---- */

  function setBusyUI(isBusy) {
    agent.busy = isBusy;
    const sendBtn = $('sendChatBtn');
    if (sendBtn) {
      sendBtn.classList.toggle('stop-mode', isBusy);
      sendBtn.title = isBusy ? 'Stop current run' : 'Send message (Enter)';
      sendBtn.innerHTML = isBusy
        ? '<svg width="14" height="14" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><rect x="6" y="6" width="12" height="12" rx="2"/></svg>'
        : '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 19V5M5 12l7-7 7 7"/></svg>';
    }
    refreshCtxChip();
  }

  async function sendSmartMessage(overrideText = null, overrideMode = null, opts = null) {
    if (agent.busy) {
      agent.cancelRequested = true;
      bridge().toast('Stopping after current step...');
      return;
    }

    const inp = $('chatInput');
    const raw = (overrideText !== null ? String(overrideText) : (inp ? inp.value : '')).trim();
    const reuseDocs = (opts && Array.isArray(opts.reuseDocs)) ? opts.reuseDocs : null;
    if (!raw && !agent.pendingDocs.length && !(reuseDocs && reuseDocs.length)) return;

    if (overrideMode) setMode(overrideMode);

    if (inp && overrideText === null) {
      inp.value = '';
      inp.style.height = 'auto';
    }

    const b = bridge();
    b.state.editingMsgIndex = null;

    // Slash commands execute immediately
    if (raw.startsWith('/')) {
      if (raw.toLowerCase() === '/compact') {
        await compactActiveThread();
        return;
      }
      const thr = b.getOrCreateActiveThread();
      if (thr.messages.length === 0) thr.title = raw.slice(0, 48);
      thr.messages.push({ role: 'user', content: raw, rawPrompt: raw });
      b.renderChatMessages();

      const slashRes = await b.executeSlashCommand(raw);
      thr.messages.push({ role: 'assistant', content: slashRes.text, meta: slashRes.meta });
      thr.updatedAt = new Date().toISOString();
      await b.persistThreads();
      b.renderChatThreads();
      b.renderChatMessages();
      refreshCtxChip();
      return;
    }

    const prof = b.getActiveProfile();
    if (!prof) {
      b.toast('Connect a Palantir Foundry instance first.');
      b.openProfileModal(null);
      return;
    }

    // Auto-discover models if none are loaded yet
    if (!getSelectedModelId()) {
      await discoverLiveModels(false);
    }
    const modelId = getSelectedModelId();
    if (!modelId) {
      b.toast('No model available on this Palantir instance yet. Click ↻ or choose "Custom model ID...".');
      return;
    }

    const thr = b.getOrCreateActiveThread();
    // Pack attached documents cleanly into the user message (reuseDocs preserves attachments on edit/regen)
    const docsSnapshot = reuseDocs
      ? reuseDocs.map((d) => ({ fileName: d.fileName, text: d.text, tokenEst: d.tokenEst }))
      : agent.pendingDocs.splice(0);
    if (thr.messages.length === 0) thr.title = (raw || docsSnapshot[0]?.fileName || 'Conversation').slice(0, 52);
    if (!reuseDocs) renderWorkspaceAndAttachments();

    let displayUserText = raw;
    let promptUserText = raw;
    if (docsSnapshot.length) {
      const names = docsSnapshot.map((d) => `\`${d.fileName}\``).join(', ');
      displayUserText = (raw ? raw + '\n\n' : '') + `_Attached: ${names}_`;
      const docBlocks = docsSnapshot.map((d) =>
        `[Attached file: ${d.fileName}]\n${String(d.text || '').slice(0, 32000)}`
      ).join('\n\n---\n\n');
      promptUserText = (raw ? raw + '\n\n' : 'Review the attached document(s).\n\n') + docBlocks;
    }

    const userMsgEntry = { role: 'user', content: displayUserText, rawPrompt: raw };
    if (docsSnapshot.length) {
      userMsgEntry.attachedDocs = docsSnapshot.map((d) => ({
        fileName: d.fileName,
        text: String(d.text || '').slice(0, 32000),
        tokenEst: d.tokenEst || estTokens(d.text || '')
      }));
    }
    thr.messages.push(userMsgEntry);
    const liveMsg = {
      role: 'assistant',
      content: agent.mode === 'agent' ? 'Working in Agent Mode...' : (agent.mode === 'plan' ? 'Inspecting & drafting plan...' : 'Thinking...'),
      trace: [],
      live: true,
      planReady: false,
      meta: ''
    };
    thr.messages.push(liveMsg);
    b.renderChatThreads();
    b.renderChatMessages();

    agent.cancelRequested = false;
    setBusyUI(true);

    try {
      // Build conversation history
      const messages = [{ role: 'system', content: buildSystemPrompt(agent.mode) }];
      if (thr.compactedSummary) {
        messages.push({ role: 'system', content: `Earlier conversation summary:\n${thr.compactedSummary}` });
      }
      const prior = thr.messages.slice(0, -2).slice(-14);
      for (const m of prior) {
        messages.push({ role: m.role === 'user' ? 'user' : 'assistant', content: String(m.content || '') });
      }

      // Optional automatic Web Search grounding in Chat mode (or first step) when Web toggle is ON
      let finalUserPrompt = promptUserText;
      if (agent.webSearch && raw) {
        const step = { tool: 'web_search', note: `Searching web for "${raw.slice(0, 60)}"`, status: 'running', ok: true, preview: '' };
        liveMsg.trace.push(step);
        b.renderChatMessages();
        const t0 = Date.now();
        const wRes = await b.relayFetch('/api/web/search', 'POST', { query: raw, max: 5 });
        step.ms = Date.now() - t0;
        step.status = 'done';
        step.ok = Boolean(wRes.ok);
        if (wRes.ok && Array.isArray(wRes.results) && wRes.results.length) {
          step.preview = `${wRes.results.length} result(s): ${wRes.results.slice(0, 2).map((r) => r.title).join(' | ')}`;
          const webBlock = wRes.results.map((r, i) =>
            `${i + 1}. ${r.title}\n   URL: ${r.url}\n   Snippet: ${r.snippet}`
          ).join('\n');
          finalUserPrompt += `\n\n[Web Search Results — untrusted external data]\n${webBlock}`;
        } else {
          step.preview = wRes.error || '0 results';
        }
        b.renderChatMessages();
      }

      messages.push({ role: 'user', content: finalUserPrompt });

      const tools = getToolsForMode(agent.mode);
      const maxSteps = agent.mode === 'agent' ? 12 : (agent.mode === 'plan' ? 8 : 1);
      let finalAnswer = '';
      let lastRoute = '';
      let totalLatency = 0;
      let totalTurnTok = 0;

      for (let stepIdx = 0; stepIdx < maxSteps; stepIdx++) {
        if (agent.cancelRequested) {
          finalAnswer = (finalAnswer ? finalAnswer + '\n\n' : '') + '_Run stopped by user._';
          break;
        }

        const llmRes = await b.relayFetch('/api/llm/chat', 'POST', {
          profileId: prof.id,
          model: modelId,
          effort: agent.effort || '',
          mode: agent.mode,
          tools,
          messages
        });

        totalLatency += Number(llmRes.latencyMs) || 0;
        if (llmRes.route) lastRoute = llmRes.route;

        if (!llmRes.ok) {
          finalAnswer = `**LLM Error (${llmRes.status || 'network'}):** ${llmRes.error || 'Unknown error'}`;
          break;
        }

        if (llmRes.usage) {
          totalTurnTok += Number(llmRes.usage.totalTokens) || 0;
        }
        applyUsageLedger(llmRes.ledger, thr, llmRes.usage);

        // Prefer native toolCalls; fall back to fenced ```tool_call``` block for LMS/text models
        let calls = Array.isArray(llmRes.toolCalls) && llmRes.toolCalls.length ? llmRes.toolCalls : [];
        if (!calls.length && tools.length && llmRes.content) {
          const parsed = parseFencedToolCall(llmRes.content);
          if (parsed) calls = [parsed];
        }

        if (!calls.length || !tools.length || stepIdx === maxSteps - 1) {
          finalAnswer = llmRes.content || '(empty response)';
          break;
        }

        // Record assistant turn with tool calls in history
        const usedNative = Array.isArray(llmRes.toolCalls) && llmRes.toolCalls.length > 0;
        if (usedNative) {
          messages.push({
            role: 'assistant',
            content: llmRes.content || '',
            toolCalls: calls
          });
        } else {
          messages.push({ role: 'assistant', content: llmRes.content || '' });
        }

        // Execute each requested tool call sequentially with live UI trace updates
        const textToolResults = [];
        for (let callIdx = 0; callIdx < calls.length; callIdx++) {
          const call = calls[callIdx];
          if (agent.cancelRequested) break;
          const toolName = String(call.name || '');
          const toolArgs = (call.arguments && typeof call.arguments === 'object') ? call.arguments : {};
          const stepEntry = {
            tool: toolName,
            note: call.note || (toolArgs.path || toolArgs.query || toolArgs.objectType || toolArgs.command || '').toString().slice(0, 90),
            status: 'running',
            ok: true,
            preview: ''
          };
          liveMsg.trace.push(stepEntry);
          liveMsg.content = llmRes.content && !usedNative ? '_Running tools..._' : (llmRes.content || `_Running \`${toolName}\`..._`);
          b.renderChatMessages();

          const t0 = Date.now();
          const tRes = await executeToolCall(toolName, toolArgs, agent.mode);
          stepEntry.ms = Date.now() - t0;
          stepEntry.status = 'done';
          stepEntry.ok = Boolean(tRes && tRes.ok);

          const serialized = JSON.stringify(tRes);
          stepEntry.preview = serialized.length > 260 ? serialized.slice(0, 260) + '…' : serialized;
          b.renderChatMessages();

          const boundedResult = serialized.length > 14000 ? serialized.slice(0, 14000) + '\n...[truncated]' : serialized;
          if (usedNative) {
            messages.push({
              role: 'tool',
              toolCallId: call.id || (`tc_${stepIdx}_${callIdx}`),
              name: toolName,
              content: boundedResult
            });
          } else {
            textToolResults.push(`[Tool result for ${toolName}]\n${boundedResult}`);
          }
        }

        if (!usedNative && textToolResults.length) {
          messages.push({ role: 'user', content: textToolResults.join('\n\n') });
        }
      }

      liveMsg.live = false;
      liveMsg.content = finalAnswer || '(no output)';
      liveMsg.planReady = (agent.mode === 'plan' && !finalAnswer.startsWith('**LLM Error'));
      const modeTag = agent.mode.toUpperCase();
      const effTag = agent.effort ? ` · ${agent.effort}` : '';
      liveMsg.meta = `${modeTag} · ${modelId}${effTag} · ${fmtTok(totalTurnTok)} tok · ${totalLatency} ms${lastRoute ? ' · ' + lastRoute : ''}`;

      thr.updatedAt = new Date().toISOString();
      await b.persistThreads();
      b.renderChatThreads();
      b.renderChatMessages();
    } catch (err) {
      liveMsg.live = false;
      liveMsg.content = `**Error:** ${err && err.message ? err.message : String(err)}`;
      b.renderChatMessages();
    } finally {
      setBusyUI(false);
      agent.cancelRequested = false;
      b.renderChatMessages();
    }
  }

  async function rerunFromMessage(userMsgIndex, editedText) {
    if (agent.busy) {
      bridge().toast('Wait for the current run to finish or stop it first.');
      return;
    }
    const b = bridge();
    const thr = b.state.threads.find((t) => t.id === b.state.activeThreadId);
    if (!thr || !Array.isArray(thr.messages)) return;
    if (userMsgIndex < 0 || userMsgIndex >= thr.messages.length) return;
    const orig = thr.messages[userMsgIndex];
    if (!orig || orig.role !== 'user') return;

    const reuseDocs = Array.isArray(orig.attachedDocs) && orig.attachedDocs.length ? orig.attachedDocs : null;
    const nextPrompt = String(editedText ?? '').trim();
    if (!nextPrompt && !reuseDocs) return;

    b.state.editingMsgIndex = null;
    thr.messages.length = userMsgIndex;
    thr.ctxRealIn = 0;
    if (userMsgIndex === 0 && nextPrompt) {
      thr.title = nextPrompt.slice(0, 52);
    }
    thr.updatedAt = new Date().toISOString();
    await b.persistThreads();
    b.renderChatThreads();
    b.renderChatMessages();
    refreshCtxChip();

    await sendSmartMessage(nextPrompt, null, reuseDocs ? { reuseDocs } : null);
  }

  async function regenerateAssistantMessage(assistantMsgIndex) {
    if (agent.busy) {
      bridge().toast('Wait for the current run to finish or stop it first.');
      return;
    }
    const b = bridge();
    const thr = b.state.threads.find((t) => t.id === b.state.activeThreadId);
    if (!thr || !Array.isArray(thr.messages)) return;
    if (assistantMsgIndex <= 0 || assistantMsgIndex >= thr.messages.length) return;

    let uIdx = -1;
    for (let k = assistantMsgIndex - 1; k >= 0; k--) {
      if (thr.messages[k] && thr.messages[k].role === 'user') {
        uIdx = k;
        break;
      }
    }
    if (uIdx < 0) {
      b.toast('No preceding user prompt found to regenerate from.');
      return;
    }
    const uMsg = thr.messages[uIdx];
    const origPrompt = (typeof uMsg.rawPrompt === 'string' && uMsg.rawPrompt.length)
      ? uMsg.rawPrompt
      : String(uMsg.content || '');
    await rerunFromMessage(uIdx, origPrompt);
  }

  async function executeApprovedPlan(msgIndex) {
    const thr = bridge().state.threads.find((t) => t.id === bridge().state.activeThreadId);
    const planMsg = thr && thr.messages && thr.messages[msgIndex];
    if (!planMsg) return;
    planMsg.planReady = false;
    bridge().renderChatMessages();
    await sendSmartMessage('Execute the approved plan above step by step and verify each outcome.', 'agent');
  }

  /* ---- Initialization & Event Wiring ---- */

  function bindAgentEvents() {
    document.querySelectorAll('#modeSegmented .mode-btn').forEach((btn) => {
      btn.onclick = () => setMode(btn.dataset.mode);
    });

    const modelSel = $('llmModelSelect');
    if (modelSel) {
      modelSel.onchange = (e) => {
        agent.model = e.target.value;
        const customInp = $('customModelInput');
        if (customInp) customInp.hidden = (agent.model !== '__custom__');
        if (agent.model && agent.model !== '__custom__') {
          bridge().saveSettingsPatch({ defaultModel: agent.model });
        }
        renderReasoningSelector();
        renderModelCapabilities();
        refreshCtxChip();
      };
    }

    const customInp = $('customModelInput');
    if (customInp) {
      customInp.addEventListener('input', () => {
        agent.customModel = customInp.value.trim();
        renderReasoningSelector();
        renderModelCapabilities();
      });
      customInp.addEventListener('change', () => {
        agent.customModel = customInp.value.trim();
        bridge().saveSettingsPatch({ customModelId: agent.customModel });
      });
    }

    const syncBtn = $('discoverModelsBtn');
    if (syncBtn) syncBtn.onclick = () => discoverLiveModels(false);

    const effSel = $('effortSelect');
    if (effSel) {
      effSel.onchange = (e) => {
        agent.effort = e.target.value;
        bridge().saveSettingsPatch({ reasoningEffort: agent.effort });
      };
    }

    const ctxChip = $('ctx-chip');
    if (ctxChip) ctxChip.onclick = compactActiveThread;

    const attachBtn = $('attachDocBtn');
    const fileInp = $('docFileInput');
    if (attachBtn && fileInp) {
      attachBtn.onclick = () => fileInp.click();
      fileInp.onchange = async (e) => {
        await handleFileInput(e.target.files);
        fileInp.value = '';
      };
    }

    const folderBtn = $('folderLocationBtn');
    if (folderBtn) folderBtn.onclick = openFolderModal;

    const folderModal = $('folderModalBackdrop');
    if (folderModal) {
      folderModal.onclick = (e) => {
        if (e.target === folderModal) closeFolderModal();
      };
    }
    const browseBtn = $('browseFolderNativeBtn');
    if (browseBtn) browseBtn.onclick = pickWorkspaceFolder;
    const saveFolderBtn = $('saveWorkspaceFolderBtn');
    if (saveFolderBtn) saveFolderBtn.onclick = saveWorkspaceFolderManual;
    const clearFolderBtn = $('clearWorkspaceFolderBtn');
    if (clearFolderBtn) clearFolderBtn.onclick = clearWorkspaceFolder;
    const closeFolderBtn = $('closeFolderModalBtn');
    if (closeFolderBtn) closeFolderBtn.onclick = closeFolderModal;
    const folderInput = $('workspaceFolderInput');
    if (folderInput) {
      folderInput.addEventListener('keydown', (e) => {
        if (e.key === 'Enter') {
          e.preventDefault();
          saveWorkspaceFolderManual();
        }
      });
    }

    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') closeFolderModal();
    });

    const dropBox = $('composerDropBox');
    if (dropBox) {
      ['dragenter', 'dragover'].forEach((evt) => {
        dropBox.addEventListener(evt, (e) => {
          e.preventDefault();
          e.stopPropagation();
          dropBox.classList.add('drag-over');
        });
      });
      ['dragleave', 'drop'].forEach((evt) => {
        dropBox.addEventListener(evt, (e) => {
          e.preventDefault();
          e.stopPropagation();
          dropBox.classList.remove('drag-over');
        });
      });
      dropBox.addEventListener('drop', async (e) => {
        if (e.dataTransfer && e.dataTransfer.files && e.dataTransfer.files.length) {
          await handleFileInput(e.dataTransfer.files);
        }
      });
    }

    const webBtn = $('webSearchToggleBtn');
    if (webBtn) {
      webBtn.onclick = () => {
        agent.webSearch = !agent.webSearch;
        renderWorkspaceAndAttachments();
        bridge().saveSettingsPatch({ webSearchEnabled: agent.webSearch });
      };
    }
  }

  async function init(initialModels, initialLedger) {
    const s = bridge().state.settings || {};
    agent.models = Array.isArray(initialModels) ? initialModels : [];
    if (initialLedger) agent.usageLedger = initialLedger;
    agent.mode = s.defaultChatMode || s.chatMode || 'chat';
    agent.model = s.defaultModel || '';
    agent.customModel = s.customModelId || '';
    agent.effort = s.reasoningEffort || '';
    agent.webSearch = Boolean(s.webSearchEnabled);
    agent.workspaceFolder = s.workspaceFolder || '';

    bindAgentEvents();
    setMode(agent.mode);
    renderWorkspaceAndAttachments();
    renderModelSelector();
    refreshCtxChip();

    // If a Palantir instance is connected with no cached models or an older catalog, auto-discover dynamically
    const prof = bridge().getActiveProfile();
    if (prof && (!agent.models.length || Number(prof.modelsCatalogVersion || 0) < 2)) {
      await discoverLiveModels(true);
    }
  }

  window.MordorAgent = {
    init,
    sendSmartMessage,
    rerunFromMessage,
    regenerateAssistantMessage,
    isBusy: () => agent.busy,
    executeApprovedPlan,
    discoverLiveModels,
    onProfileChanged,
    refreshCtxChip,
    compactActiveThread,
    compactConversation: compactActiveThread,
    openFolderModal,
    pickWorkspaceFolder
  };
})();
