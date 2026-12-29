
window.WebUIEngine = (function () {
  'use strict';

  var PERF_TIER = (function () {
    var memory = typeof navigator.deviceMemory === 'number' ? navigator.deviceMemory : null;
    var cores = typeof navigator.hardwareConcurrency === 'number' ? navigator.hardwareConcurrency : null;
    var constrained = (memory !== null && memory <= 2) || (cores !== null && cores <= 4);
    return constrained ? 'constrained' : 'full';
  })();
  try { document.documentElement.setAttribute('data-perf-tier', PERF_TIER); } catch (e) { }

  var ANCHOR_MODE = (function () {
    try {
      if (window.CSS && typeof CSS.supports === 'function'
          && CSS.supports('anchor-name: --webui-anchor')
          && typeof HTMLElement.prototype.showPopover === 'function') { return 'css'; }
    } catch (e) { }
    return 'js';
  })();
  try { document.documentElement.setAttribute('data-webui-anchor-mode', ANCHOR_MODE); } catch (e) { }

  var DEFAULTS = {
    wsUrl: null,
    wsReconnect: true,
    wsMaxReconnectDelay: 30000,
    wsPingInterval: 30000,
    wsPongTimeout: 60000,
    maxQueueSize: 1000,
    debounceInputMs: 300,
    debounceMaxWaitMs: 1000,
    optimisticSettleMs: 5000,
    logLevel: 'warn',
    renderToken: null,
    capabilities: null,
    persistence: null,
    maxFrameBytes: null,
    islandURLs: null,
    platform: null,
    keymap: null,
    devHUD: false,
  };

  var LOG_LEVELS = { debug: 0, info: 1, warn: 2, error: 3, silent: 4 };
  function readU16LE(bytes, at) { return bytes[at] | (bytes[at + 1] << 8); }
  function readU32LE(bytes, at) {
    return (bytes[at] | (bytes[at + 1] << 8) | (bytes[at + 2] << 16) | (bytes[at + 3] << 24)) >>> 0;
  }

  var afterPatchHooks = [];
  var beforePatchHooks = [];
  var readyHooks = [];
  var hookLog = null;

  var BEHAVIORS = {};

  function runHooks(hooks, arg) {
    for (var i = 0; i < hooks.length; i++) {
      try {
        hooks[i](arg);
      } catch (e) {
        if (hookLog) { hookLog.error('engine hook failed: ' + e); }
      }
    }
  }

  function addHook(hooks, fn) {
    if (typeof fn !== 'function') { return; }
    hooks.push(fn);
    return function () {
      var i = hooks.indexOf(fn);
      if (i !== -1) { hooks.splice(i, 1); }
    };
  }

  var dialogBridge = null;
  var popoverBridge = null;
  var anchorBridge = null;

  function nativeDialogSpec(el) {
    var node = el;
    while (node && node.nodeType === 1) {
      if (node.hasAttribute('data-component-id')) {
        var component = node.getAttribute('data-component-id');
        if (node.hasAttribute('data-events')) {
          var parts = (node.getAttribute('data-events') || '').split(',');
          for (var i = 0; i < parts.length; i++) {
            var name = parts[i].replace(/^\s+|\s+$/g, '');
            if (name) { return { component: component, event: name }; }
          }
          return null;
        }
        var single = node.getAttribute('data-event');
        return single ? { component: component, event: single } : null;
      }
      node = node.parentNode;
    }
    return null;
  }

  function createDialogBridge(log, sendEvent) {
    function warn(el, e) {
      log.warn('native dialog failed on ' + (el.id ? '#' + el.id : el.tagName) + ': ' + e);
    }

    function isModal(el) {
      try { return el.matches(':modal'); } catch (e) { return false; }
    }

    var invokerSupported = (function () {
      try { return typeof HTMLButtonElement !== 'undefined' && 'commandForElement' in HTMLButtonElement.prototype; } catch (e) { return false; }
    })();
    var invokerBound = false;

    function invokerFor(el) {
      if (!el.id) { return null; }
      var list = document.querySelectorAll('[commandfor]');
      for (var i = 0; i < list.length; i++) {
        if (list[i].getAttribute('commandfor') === el.id) { return list[i]; }
      }
      return null;
    }

    function onInvokerClick(e) {
      var node = e.target;
      while (node && node.nodeType === 1 && !node.hasAttribute('commandfor')) { node = node.parentNode; }
      if (!node || node.nodeType !== 1) { return; }
      var id = node.getAttribute('commandfor') || '';
      var dialog = id ? document.getElementById(id) : null;
      if (!dialog || dialog.tagName !== 'DIALOG') { return; }
      var command = node.getAttribute('command') || '';
      if (command === 'show-modal') {
        if (!isModal(dialog)) { promote(dialog); }
      } else if (command === 'close') {
        if (dialog.open) { try { dialog.close(); } catch (err) { } }
      }
    }

    function bindInvokers() {
      if (invokerBound || invokerSupported) { return; }
      invokerBound = true;
      document.addEventListener('click', onInvokerClick, true);
    }

    var opened = [];

    function dropOpened(el) {
      var i = opened.indexOf(el);
      if (i >= 0) { opened.splice(i, 1); }
    }

    function restoreOpener(el) {
      var opener = el.__webuiDialogOpener;
      el.__webuiDialogOpener = null;
      if (!opener || !opener.isConnected || typeof opener.focus !== 'function') { return; }
      var active = document.activeElement;
      if (active && active !== document.body && active !== document.documentElement && active.isConnected) { return; }
      try { opener.focus(); } catch (err) { }
    }

    function bind(el) {
      if (el.__webuiDialog) { return; }
      el.__webuiDialog = true;
      el.addEventListener('click', function (e) {
        if (e.target !== el) { return; }
        e.stopPropagation();
        el.close();
      });
      el.addEventListener('close', function () {
        var spec = nativeDialogSpec(el);
        if (spec && typeof sendEvent === 'function') {
          var closeId = el.getAttribute('data-dialog-close') || '';
          sendEvent(spec.component, spec.event, closeId ? { targetId: closeId } : {});
        }
        dropOpened(el);
        restoreOpener(el);
      });
    }

    function promote(el) {
      if (typeof el.showModal !== 'function') {
        if (!el.hasAttribute('open')) { el.setAttribute('open', ''); }
        return;
      }
      if (el.open) {
        if (isModal(el)) { return; }
        el.removeAttribute('open');
      }
      var active = document.activeElement;
      if (active && active !== el && active !== document.body && active !== document.documentElement) {
        el.__webuiDialogOpener = active;
      }
      try {
        el.showModal();
        if (opened.indexOf(el) < 0) { opened.push(el); }
      } catch (e) { warn(el, e); }
    }

    function syncNode(el) {
      if (!el || el.tagName !== 'DIALOG' || !el.hasAttribute('data-dialog')) { return; }
      if (el.closest && el.closest('[data-webui-island]')) { return; }
      bind(el);
      bindInvokers();
      if (!el.open && invokerFor(el)) { return; }
      promote(el);
    }

    function sync(target) {
      if (opened.length) {
        for (var k = opened.length - 1; k >= 0; k--) {
          if (!opened[k].isConnected) {
            var gone = opened[k];
            opened.splice(k, 1);
            restoreOpener(gone);
          }
        }
      }
      if (!target) { return; }
      if (typeof target.length === 'number' && !target.nodeType) {
        for (var i = 0; i < target.length; i++) { sync(target[i]); }
        return;
      }
      if (target.nodeType !== 1 && target.nodeType !== 9) { return; }
      if (target.nodeType === 1 && target.tagName === 'DIALOG' && target.hasAttribute('data-dialog')) { syncNode(target); }
      if (target.nodeType === 1 && target.closest) {
        var owner = target.closest('dialog[data-dialog]');
        if (owner && owner !== target) { syncNode(owner); }
      }
      var list = target.querySelectorAll('dialog[data-dialog]');
      for (var j = 0; j < list.length; j++) { syncNode(list[j]); }
    }

    return { bind: bind, sync: sync };
  }

  function createPopoverBridge(log) {
    function warn(el, e) {
      log.warn('native popover failed on ' + (el.id ? '#' + el.id : el.tagName) + ': ' + e);
    }

    var managed = [];

    function supports(el) {
      return typeof el.showPopover === 'function' && typeof el.hidePopover === 'function';
    }

    function isOpen(el) {
      try { return el.matches(':popover-open'); } catch (e) { return false; }
    }

    function namedByMarker(el) {
      if (!el.id) { return false; }
      var markers = document.querySelectorAll('[data-popover]');
      for (var i = 0; i < markers.length; i++) {
        if (markers[i] !== el && markers[i].getAttribute('data-popover') === el.id) { return true; }
      }
      return false;
    }

    function serverOpen(el) {
      return el.hasAttribute('data-popover') || namedByMarker(el);
    }

    function drop(el) {
      var at = managed.indexOf(el);
      if (at >= 0) { managed.splice(at, 1); }
      el.__webuiPopover = false;
    }

    function focusPanel(el) {
      if (typeof el.querySelectorAll !== 'function') { return; }
      var list = el.querySelectorAll('[data-focus-on-appear]');
      if (!list.length) { return; }
      var live = document.activeElement;
      if (live && live !== document.body && live !== document.documentElement) {
        var tag = live.tagName;
        var editing = tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' ||
          !!(live.isContentEditable || (live.closest && live.closest('[contenteditable]')));
        if (editing) { return; }
      }
      for (var i = 0; i < list.length; i++) {
        var candidate = list[i];
        if (candidate.hasAttribute('data-focus-into')) { continue; }
        if (!candidate.isConnected || typeof candidate.focus !== 'function') { continue; }
        try { candidate.focus({ preventScroll: true }); } catch (e) { }
        if (document.activeElement === candidate) { return; }
      }
    }

    function syncPanel(el) {
      if (!el || el.nodeType !== 1 || !el.hasAttribute('popover')) { return; }
      if (el.closest && el.closest('[data-webui-island]')) { return; }
      if (!supports(el)) { return; }
      if (serverOpen(el)) {
        el.__webuiPopover = true;
        if (managed.indexOf(el) < 0) { managed.push(el); }
        if (!isOpen(el)) {
          try { el.showPopover(); focusPanel(el); } catch (e) { warn(el, e); }
        }
        return;
      }
      if (isOpen(el) && el.__webuiPopover) {
        try { el.hidePopover(); } catch (e2) { warn(el, e2); }
      }
      drop(el);
    }

    function sync() {
      for (var k = managed.length - 1; k >= 0; k--) {
        var tracked = managed[k];
        if (!tracked || !tracked.isConnected) { managed.splice(k, 1); continue; }
        if (serverOpen(tracked)) { continue; }
        if (isOpen(tracked) && supports(tracked)) {
          try { tracked.hidePopover(); } catch (e) { warn(tracked, e); }
        }
        drop(tracked);
      }
      var list = document.querySelectorAll('[popover]');
      for (var j = 0; j < list.length; j++) { syncPanel(list[j]); }
    }

    return { sync: sync };
  }

  function createAnchorBridge(log) {
    var seq = 0;
    var fallback = 0;

    function popoverOpen(el) {
      try { return el.matches(':popover-open'); } catch (e) { return false; }
    }

    function anchorFor(panel) {
      var id = panel.getAttribute('data-anchor-to') || '';
      if (id) {
        var named = document.getElementById(id);
        if (named) { return named; }
      }
      if (panel.id) {
        var invoker = document.querySelector('[popovertarget="' + panel.id + '"]');
        if (invoker) { return invoker; }
      }
      return null;
    }

    function gapOf(panel) {
      var parts = (panel.getAttribute('data-anchor') || '').split(/\s+/);
      var gap = Number(parts[2]);
      return parts[2] !== undefined && parts[2] !== '' && !isNaN(gap) ? gap : 4;
    }

    function placeCSS(panel) {
      var anchor = anchorFor(panel);
      if (!anchor) { return false; }
      if (panel.hasAttribute('data-anchor-to') || anchor.parentNode !== panel.parentNode) {
        var name = anchor.__webuiAnchorName;
        if (!name) {
          seq += 1;
          name = '--webui-a' + seq;
          anchor.__webuiAnchorName = name;
          anchor.style.setProperty('anchor-name', name);
        }
        panel.style.setProperty('position-anchor', name);
      }
      var gap = gapOf(panel);
      if (gap !== 4) { panel.style.setProperty('--webui-anchor-gap', gap + 'px'); }
      panel.setAttribute('data-webui-anchor-mode', 'css');
      panel.setAttribute('data-webui-layer', panel.hasAttribute('popover') ? 'popover' : 'positioned');
      return true;
    }

    function bind(panel) {
      if (panel.__webuiAnchorBound) { return; }
      panel.__webuiAnchorBound = true;
      panel.addEventListener('toggle', function (e) {
        if (e && e.newState === 'open') { placeCSS(panel); }
        else {
          panel.removeAttribute('data-webui-anchor-mode');
          panel.removeAttribute('data-webui-layer');
        }
      });
    }

    function loadFallback() {
      if (fallback) { return; }
      fallback = 1;
      loadShim(log, '/ui/webui-anchor-fallback.js', function () {
        fallback = 2;
        var api = window.WebUIAnchorFallback;
        if (api && typeof api.attach === 'function') { api.attach(document); }
      }, 'anchor fallback unavailable; anchored panels stay unpositioned');
    }

    function sync() {
      var panels = document.querySelectorAll('[data-anchor]');
      if (!panels.length) { return; }
      if (ANCHOR_MODE === 'css') {
        for (var i = 0; i < panels.length; i++) {
          bind(panels[i]);
          if (popoverOpen(panels[i])) { placeCSS(panels[i]); }
        }
        return;
      }
      loadFallback();
      if (fallback === 2) {
        var api = window.WebUIAnchorFallback;
        if (api && typeof api.attach === 'function') { api.attach(document); }
      }
    }

    return { sync: sync };
  }

  function createLogger(level) {
    var min = LOG_LEVELS[level] || LOG_LEVELS.warn;
    return {
      debug: function (msg) { if (LOG_LEVELS.debug >= min) console.log('[WebUIEngine] ' + msg); },
      info:  function (msg) { if (LOG_LEVELS.info >= min)  console.info('[WebUIEngine] ' + msg); },
      warn:  function (msg) { if (LOG_LEVELS.warn >= min)  console.warn('[WebUIEngine] ' + msg); },
      error: function (msg) { if (LOG_LEVELS.error >= min) console.error('[WebUIEngine] ' + msg); },
    };
  }

  var _statusEl = null;
  var _statusText = null;
  var _statusTimer = null;
  var _statusState = 'reconnecting';
  function ensureStatus() {
    if (_statusEl || !document.body) { return; }
    if (document.querySelector('[data-webui-status]')) { return; }
    _statusEl = document.createElement('div');
    _statusEl.className = 'engine-status';
    _statusEl.setAttribute('role', 'status');
    _statusEl.style.display = 'none';
    var dot = document.createElement('span');
    dot.className = 'engine-status__dot';
    var text = document.createElement('span');
    text.className = 'engine-status__text';
    text.textContent = 'reconnecting\u2026';
    _statusEl.appendChild(dot);
    _statusEl.appendChild(text);
    _statusText = text;
    document.body.appendChild(_statusEl);
  }
  document.addEventListener('webui:disconnected', function () {
    ensureStatus();
    if (!_statusEl) { return; }
    if (_statusTimer) { clearTimeout(_statusTimer); }
    _statusTimer = setTimeout(function () {
      _statusEl.className = 'engine-status engine-status--visible';
      _statusEl.style.display = 'inline-flex';
    }, 400);
    updateStatusMirrors('reconnecting');
  });
  document.addEventListener('webui:connected', function () {
    if (_statusTimer) { clearTimeout(_statusTimer); _statusTimer = null; }
    if (_statusEl) {
      _statusEl.className = 'engine-status';
      _statusEl.style.display = 'none';
    }
    updateStatusMirrors('connected');
  });

  function updateStatusMirrors(state) {
    _statusState = state;
    var els = document.querySelectorAll('[data-webui-status]');
    for (var i = 0; i < els.length; i++) {
      els[i].setAttribute('data-webui-state', state);
    }
    if (_statusText) {
      _statusText.textContent = state === 'connected' ? 'connected' : 'reconnecting\u2026';
    }
  }


  var extState = 0;
  var bootSettled = false;
  var readyFired = false;
  var extStop = null;

  function registerBehavior(name, fn) {
    if (typeof name === 'string' && typeof fn === 'function') { BEHAVIORS[name] = fn; }
  }

  function settle(log) {
    if (extState !== 2 || !bootSettled || readyFired) { return; }
    readyFired = true;
    runHooks(readyHooks, document);
  }

  function loadShim(log, src, install, warning, failed) {
    var script = document.createElement('script');
    script.async = true;
    script.src = src;
    script.onload = function () {
      try { install(); } catch (error) { log.warn(warning + ' (' + error + ')'); }
    };
    script.onerror = function () {
      if (failed) { failed(); }
      log.warn(warning + ' (fetch failed)');
    };
    (document.head || document.documentElement).appendChild(script);
  }

  function refreshIslandRegions(nodes) {
    var api = window.WebUIEngineIslands;
    if (api && typeof api.refresh === 'function') { api.refresh(nodes); }
  }

  function handleBinaryFrame(bytes, log) {
    var api = window.WebUIEngineIslands;
    if (api && typeof api.binary === 'function') { api.binary(bytes, log); }
  }

  function unobserveIsland(el) {
    var api = window.WebUIEngineIslands;
    if (api && typeof api.unobserve === 'function') { api.unobserve(el); }
  }

  function bootIslandModule() {
    var api = window.WebUIEngineIslands;
    if (api && typeof api.boot === 'function') { api.boot(); }
  }

  function init(opts) {
    if (instance) {
      console.warn('[WebUIEngine] Already initialized');
      return;
    }

    var config = {};
    for (var key in DEFAULTS) {
      if (DEFAULTS.hasOwnProperty(key)) {
        config[key] = (opts && opts[key] !== undefined) ? opts[key] : DEFAULTS[key];
      }
    }

    var log = createLogger(config.logLevel);
    log.info('Initializing WebUI Engine v1.0');

    var stateStore = createStateStore(log);
    var fragmentPatcher = createFragmentPatcher(log);
    var router = createRouter(log);
    var handleMessage = createMessageDispatcher(log, fragmentPatcher, stateStore, router, config);
    var wsClient = createWSClient(log, handleMessage);
    window.ws_send_binary = function (header, payload) {
      return wsClient.sendBinary(header, payload);
    };
    var eventDelegator;
    var behaviors = createBehaviors(log, stateStore, function (id, t, d) { return eventDelegator.sendEvent(id, t, d); });
    eventDelegator = createEventDelegator(log, wsClient.send, fragmentPatcher, behaviors, router);
    dialogBridge = createDialogBridge(log, function (id, t, d) { return eventDelegator.sendEvent(id, t, d); });
    popoverBridge = createPopoverBridge(log);
    anchorBridge = createAnchorBridge(log);
    router.attachTransport(eventDelegator.sendNavigate);

    wsClient.reset(config);
    eventDelegator.reset(config);
    fragmentPatcher.setSettle(config.optimisticSettleMs);


    eventDelegator.mount();
    behaviors.mount();

    hookLog = log;
    beforePatchHooks.push(behaviors.capture);
    afterPatchHooks.push(behaviors.restore);
    afterPatchHooks.push(function (nodes) { if (dialogBridge) { dialogBridge.sync(nodes); } });
    afterPatchHooks.push(function () { if (popoverBridge) { popoverBridge.sync(); } });
    afterPatchHooks.push(function () { if (anchorBridge) { anchorBridge.sync(); } });
    afterPatchHooks.push(function () { updateStatusMirrors(_statusState); });
    wsClient.connect();

    var bootIslands = function () {
      ensureStatus();
      behaviors.apply(document);
      if (dialogBridge) { dialogBridge.sync(document); }
      if (popoverBridge) { popoverBridge.sync(); }
      if (anchorBridge) { anchorBridge.sync(); }
      if (config && config.capabilities && config.capabilities.indexOf('offline') !== -1 && navigator.serviceWorker) {
        navigator.serviceWorker.register('/ui/webui-shell.js', { scope: '/' }).catch(function () { });
      }
      window.addEventListener('online', function () {
        if (instance && instance.wsClient) { instance.wsClient.connect(); }
      });
      var capabilities = (config && config.capabilities) || [];
      if (capabilities.indexOf('input') !== -1 || document.querySelector('canvas[data-webui-gfx]')) {
        loadShim(log, '/ui/webui-abi-surface.js', function () {
          if (window.WebUIEngineGfx && typeof WebUIEngineGfx.attachAll === 'function') { WebUIEngineGfx.attachAll(); }
        }, 'surface asset unavailable; the input doors stay inert');
      }
      if (~capabilities.indexOf('sync') || ~capabilities.indexOf('storage')) {
        loadShim(log, '/ui/webui-abi-link.js', function () { }, 'no link; sync stays local');
      }
      if (config && config.devHUD === true && !window.WebUIEngineDevHUD) {
        loadShim(log, '/ui/webui-dev-hud.js', function () {
          var hud = window.WebUIEngineDevHUD;
          if (!hud || typeof hud.mount !== 'function') { throw 'no installer'; }
          hud.mount();
        }, 'dev hud unavailable; the page is unaffected');
      }
      bootIslandModule();
      bootSettled = true;
      settle(log);
    };

    var popstateHandler = function () { router.syncFromLocation(); };
    window.addEventListener('popstate', popstateHandler);

    var host = {
      behavior: function (name, fn) { return registerBehavior(name, fn); },
      on: function (target, type, fn, capture) {
        if (!target || typeof target.addEventListener !== 'function') { return; }
        try { target.addEventListener(type, fn, !!capture); } catch (e) { }
      },
      toast: function (message, tone) {
        var el = document.querySelector('[data-webui-toast]');
        if (!el) {
          el = document.createElement('div');
          el.setAttribute('data-webui-toast', '');
          el.setAttribute('role', 'status');
          (document.body || document.documentElement).appendChild(el);
        }
        if (tone) { el.setAttribute('data-tone', String(tone)); } else { el.removeAttribute('data-tone'); }
        el.textContent = String(message);
        if (el.__webuiTimer) { clearTimeout(el.__webuiTimer); }
        el.__webuiTimer = setTimeout(function () {
          if (el.parentNode) { el.parentNode.removeChild(el); }
        }, 2000);
      },
      copyText: function (text) {
        var area = document.createElement('textarea');
        area.value = String(text);
        area.setAttribute('readonly', '');
        area.style.position = 'fixed';
        area.style.opacity = '0';
        (document.body || document.documentElement).appendChild(area);
        var copied = false;
        try { area.select(); copied = document.execCommand('copy') !== false; } catch (e) { copied = false; }
        if (area.parentNode) { area.parentNode.removeChild(area); }
        return copied;
      },
      num: function (value) {
        var t = String(value).replace(/[,\s]/g, '');
        if (!t || isNaN(Number(t))) { return null; }
        return Number(t);
      },
      liveEngine: function () { return instance; },
      unreachable: function (message) { log.warn(message); },
      registerApi: function (name, value) {
        if (!name || !window.WebUIEngine || Object.prototype.hasOwnProperty.call(window.WebUIEngine, name)) { return; }
        window.WebUIEngine[name] = value;
      },
    };

    instance = {
      config: config,
      log: log,
      wsClient: wsClient,
      eventDelegator: eventDelegator,
      fragmentPatcher: fragmentPatcher,
      patch: fragmentPatcher.patch,
      behaviors: behaviors,
      stateStore: stateStore,
      popstateHandler: popstateHandler,
    };

    window.WebUIEngineHost = host;
    if (!extState) {
      if (window.WebUIEngineExt && typeof window.WebUIEngineExt.install === 'function') {
        try { extStop = window.WebUIEngineExt.install() || null; }
        catch (e) { log.warn('shard install failed: ' + e); }
      }
      extState = 2;
    }

    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', bootIslands);
    } else {
      bootIslands();
    }

    log.info('WebUI Engine initialized');
  }


  function destroy() {
    if (!instance) return;
    instance.log.info('Destroying WebUI Engine');
    if (instance.popstateHandler) {
      window.removeEventListener('popstate', instance.popstateHandler);
    }
    instance.wsClient.disconnect();
    instance.eventDelegator.unmount();
    instance.behaviors.destroy();
    instance.fragmentPatcher.reset();
    instance.stateStore.clear();
    if (window.WebUIEngineGfx && typeof WebUIEngineGfx.detachAll === 'function') {
      try { WebUIEngineGfx.detachAll(); } catch (e) { }
    }
    if (extStop) { try { extStop(); } catch (e) { } extStop = null; }
    if (window.WebUIEngineDevHUD && typeof window.WebUIEngineDevHUD.unmount === 'function') {
      try { window.WebUIEngineDevHUD.unmount(); } catch (e) { }
    }
    extState = 0;
    bootSettled = false;
    readyFired = false;
    dialogBridge = null;
    popoverBridge = null;
    anchorBridge = null;
    instance = null;
  }

  window.addEventListener('beforeunload', destroy);

  (function () {
    var mql = null;
    try { mql = window.matchMedia('(prefers-color-scheme: dark)'); } catch (e) { }
    var savedMode = null, savedScheme = null;
    try {
      savedMode = localStorage.getItem('webui-theme');
      savedScheme = localStorage.getItem('webui-scheme');
    } catch (e) { }
    var serverMode = document.documentElement.getAttribute('data-theme-mode') || document.documentElement.getAttribute('data-theme');
    var mode = (savedMode === 'light' || savedMode === 'dark' || savedMode === 'system')
      ? savedMode
      : (serverMode === 'light' || serverMode === 'dark' || serverMode === 'system') ? serverMode : 'system';
    var scheme = savedScheme || null;
    function prefersDark() {
      try { return !!(mql && mql.matches); } catch (e) { return false; }
    }
    function resolved() {
      return mode === 'system' ? (prefersDark() ? 'dark' : 'light') : mode;
    }

    function reflect() {
      var root = document.documentElement;
      root.setAttribute('data-theme', resolved());
      root.setAttribute('data-theme-mode', mode);
      if (scheme) {
        root.setAttribute('data-scheme', scheme);
      }
    }
    function press() {
      var modes = document.querySelectorAll('[data-theme-choice]');
      for (var i = 0; i < modes.length; i++) {
        modes[i].setAttribute('aria-pressed', modes[i].getAttribute('data-theme-choice') === mode ? 'true' : 'false');
      }
      var schemes = document.querySelectorAll('[data-scheme-choice]');
      for (var j = 0; j < schemes.length; j++) {
        schemes[j].setAttribute('aria-pressed', schemes[j].getAttribute('data-scheme-choice') === scheme ? 'true' : 'false');
      }
    }
    function announce() {
      try {
        document.dispatchEvent(new CustomEvent('webui:theme', {
          detail: { scheme: scheme, mode: mode }
        }));
      } catch (e) { }
    }
    function applyMode(next) {
      mode = next;
      try { localStorage.setItem('webui-theme', next); } catch (e) { }
      reflect();
      press();
      announce();
    }
    function applyScheme(next) {
      scheme = next;
      try { localStorage.setItem('webui-scheme', next); } catch (e) { }
      reflect();
      press();
      announce();
    }
    document.addEventListener('click', function (e) {
      var t = e.target;
      while (t && t !== document.documentElement && !(t.getAttribute &&
             (t.getAttribute('data-theme-choice') || t.getAttribute('data-scheme-choice')))) {
        t = t.parentNode;
      }
      if (!t || t === document.documentElement || !t.getAttribute) { return; }
      var nextScheme = t.getAttribute('data-scheme-choice');
      if (nextScheme) { applyScheme(nextScheme); return; }
      var next = t.getAttribute('data-theme-choice');
      if (next !== 'light' && next !== 'dark' && next !== 'system') { return; }
      applyMode(next);
    });
    if (mql && mql.addEventListener) {
      mql.addEventListener('change', function () {
        if (mode === 'system') { reflect(); announce(); }
      });
    }
    reflect();
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', press);
    } else {
      press();
    }
  })();


  function createWSClient(log, onMessage) {
    var ws = null;
    var reconnectTimer = null;
    var reconnectAttempts = 0;
    var messageQueue = [];
    var binaryQueue = [];
    var isConnected = false;
    var pingTimer = null;
    var pongTimer = null;
    var config = {};
    var destroyed = false;
    var opened = false;
    var failedOpens = 0;
    var resumePongTimer = null;
    var listeners = [];
    var RELOAD_AT_KEY = 'webui:reloadAt';
    var RELOAD_COOLDOWN_MS = 15000;
    var KERNEL_PROBE_URL = '/ui/webui-kernel.js';

    function addListener(target, type, handler) {
      if (!target || typeof target.addEventListener !== 'function') return;
      target.addEventListener(type, handler, false);
      listeners.push({ target: target, type: type, handler: handler });
    }

    function removeListeners() {
      for (var i = 0; i < listeners.length; i++) {
        try { listeners[i].target.removeEventListener(listeners[i].type, listeners[i].handler, false); } catch (e) { }
      }
      listeners = [];
    }

    function reloadWhenServerReachable() {
      var now = Date.now();
      try {
        var last = Number(sessionStorage.getItem(RELOAD_AT_KEY) || '0');
        if (last && now - last < RELOAD_COOLDOWN_MS) return;
      } catch (e) { }
      if (typeof fetch !== 'function') return;
      try {
        fetch(KERNEL_PROBE_URL, { method: 'HEAD', cache: 'no-store', credentials: 'same-origin' })
          .then(function (response) {
            if (!response || response.status >= 500) return;
            try { sessionStorage.setItem(RELOAD_AT_KEY, String(Date.now())); } catch (e) { }
            location.reload();
          }, function () { });
      } catch (e) { }
    }

    function onResume() {
      if (destroyed) return;
      if (!ws || ws.readyState !== WebSocket.OPEN) {
        if (reconnectTimer) { clearTimeout(reconnectTimer); reconnectTimer = null; }
        reconnectAttempts = 0;
        connect();
        return;
      }
      if (resumePongTimer) { clearTimeout(resumePongTimer); }
      var pingMsg = { type: 'ping' };
      if (config.renderToken) pingMsg.token = config.renderToken;
      transmit(JSON.stringify(pingMsg));
      resumePongTimer = setTimeout(function () {
        resumePongTimer = null;
        if (destroyed) return;
        log.warn('Resume ping timed out — reconnecting');
        if (ws) { var dead = ws; ws.onclose = null; try { dead.close(); } catch (e) { } ws = null; }
        isConnected = false;
        reconnectAttempts = 0;
        connect();
      }, 4000);
    }

    addListener(document, 'visibilitychange', function () {
      if (document.visibilityState === 'visible') onResume();
    });
    addListener(window, 'pageshow', function (event) {
      if (event && event.persisted) onResume();
    });

    function connect(url) {
      if (destroyed) return;
      if (typeof WebSocket === 'undefined') {
        log.warn('WebSocket is not available in this environment');
        return;
      }
      if (ws && (ws.readyState === WebSocket.OPEN || ws.readyState === WebSocket.CONNECTING)) return;

      var scheme = location.protocol === 'https:' ? 'wss://' : 'ws://';
      var wsUrl = url || config.wsUrl || scheme + location.host + '/ws';
      log.info('Connecting to ' + wsUrl);
      opened = false;
      try {
        ws = new WebSocket(wsUrl);
      } catch (err) {
        log.warn('WebSocket unavailable: ' + err);
        return;
      }
      ws.binaryType = 'arraybuffer';

      ws.onopen = function () {
        if (destroyed) return;
        log.info('Connected');
        opened = true;
        failedOpens = 0;
        isConnected = true;
        reconnectAttempts = 0;
        flush(messageQueue);
        flush(binaryQueue, 1);
        if (config.buildStamp) sendMessage({ type: 'hello', buildStamp: config.buildStamp });
        startPing();
        dispatchEvent('webui:connected', {});
      };

      ws.onmessage = function (e) {
        if (destroyed) return;
        if (e.data instanceof ArrayBuffer) {
          var inboundCap = Math.max(1048576, config.maxFrameBytes || 0);
          if (e.data.byteLength > inboundCap) {
            log.error('webui:binary-refused — a ' + e.data.byteLength + '-byte inbound frame exceeds the ' + inboundCap + '-byte budget; dropped');
            return;
          }
          handleBinaryFrame(new Uint8Array(e.data), log);
          return;
        }
        try {
          var msg = JSON.parse(e.data);
          if (msg && msg.type === 'pong') {
            if (pongTimer) { clearTimeout(pongTimer); pongTimer = null; }
            if (resumePongTimer) { clearTimeout(resumePongTimer); resumePongTimer = null; }
          }
          if (msg && msg.type === 'upgrade') { flush(messageQueue); flush(binaryQueue, 1); location.reload(); return; }
          onMessage(msg);
        } catch (err) {
          log.error('Failed to parse message: ' + err.message);
        }
      };

      ws.onclose = function () {
        if (destroyed) return;
        log.info('Disconnected');
        isConnected = false;
        stopPing();
        dispatchEvent('webui:disconnected', {});
        if (!opened) {
          failedOpens++;
          if (failedOpens >= 2) reloadWhenServerReachable();
        }
        if (config.wsReconnect) scheduleReconnect();
      };

      ws.onerror = function () {  };
    }

    function disconnect() {
      destroyed = true;
      stopPing();
      if (resumePongTimer) { clearTimeout(resumePongTimer); resumePongTimer = null; }
      removeListeners();
      if (reconnectTimer) { clearTimeout(reconnectTimer); reconnectTimer = null; }
      if (ws) {
        ws.onclose = null;
        ws.close();
        ws = null;
      }
      isConnected = false;
    }

    function scheduleReconnect() {
      if (reconnectTimer || destroyed) return;

      var baseDelay = Math.min(1000 * Math.pow(2, reconnectAttempts), config.wsMaxReconnectDelay);
      var jitter = 0.5 + Math.random();
      var delay = Math.round(baseDelay * jitter);
      reconnectAttempts++;
      log.info('Reconnecting in ' + delay + 'ms (attempt ' + reconnectAttempts + ')');
      reconnectTimer = setTimeout(function () {
        reconnectTimer = null;
        connect();
      }, delay);
    }

    function frameSize(text) {
      var bytes = 0;
      for (var i = 0; i < text.length; i++) {
        var code = text.charCodeAt(i);
        if (code < 0x80) { bytes += 1; }
        else if (code < 0x800) { bytes += 2; }
        else if (code >= 0xd800 && code <= 0xdbff) { bytes += 4; i++; }
        else { bytes += 3; }
      }
      return bytes;
    }

    function fitsBudget(frame) {
      if (!config.maxFrameBytes || config.maxFrameBytes <= 0) return true;
      var size = frameSize(frame);
      if (size <= config.maxFrameBytes) return true;
      log.error('webui:frame-too-large — a ' + size + '-byte frame exceeds the ' + config.maxFrameBytes + '-byte budget; not sent');
      return false;
    }

    function transmit(payload) {
      if (ws && ws.readyState === WebSocket.OPEN) {
        ws.send(payload);
        return true;
      }
      return false;
    }

    function sendMessage(data) {
      if (destroyed) return;
      var frame = JSON.stringify(data);
      if (!fitsBudget(frame)) return;
      if (transmit(frame)) return;
      if (messageQueue.length >= config.maxQueueSize) {
        messageQueue.shift();
      }
      messageQueue.push(frame);
      if (!reconnectTimer) connect();
    }

    function sendBinary(header, payload) {
      if (destroyed) return false;
      var headerBytes = header instanceof Uint8Array ? header : new Uint8Array(header || []);
      if (headerBytes.length !== 16) {
        log.error('webui:binary-refused — a header must be 16 bytes');
        return false;
      }
      var payloadBytes = payload instanceof Uint8Array ? payload : new Uint8Array(payload || []);
      var frame = new Uint8Array(16 + payloadBytes.length);
      frame.set(headerBytes, 0);
      frame.set(payloadBytes, 16);
      if (config.maxFrameBytes && config.maxFrameBytes > 0 && frame.length > config.maxFrameBytes) {
        log.error('webui:frame-too-large — a ' + frame.length + '-byte binary frame exceeds the ' + config.maxFrameBytes + '-byte budget; not sent');
        return false;
      }
      if (transmit(frame.buffer)) return true;
      if (binaryQueue.length >= config.maxQueueSize) {
        binaryQueue.shift();
      }
      binaryQueue.push(frame);
      if (!reconnectTimer) connect();
      return true;
    }

    function flush(list, binary) {
      while (list.length) {
        var item = list.shift();
        if (!transmit(binary ? item.buffer : item)) { list.unshift(item); break; }
      }
    }

    function startPing() {
      stopPing();
      pingTimer = setInterval(function () {
        if (ws && ws.readyState === WebSocket.OPEN) {
          var pingMsg = { type: 'ping' };
          if (config.renderToken) pingMsg.token = config.renderToken;
          transmit(JSON.stringify(pingMsg));

          if (pongTimer) clearTimeout(pongTimer);
          pongTimer = setTimeout(function () {
            log.warn('Pong timeout — reconnecting');
            if (ws) { ws.onclose = null; ws.close(); ws = null; }
            isConnected = false;
            scheduleReconnect();
          }, config.wsPongTimeout);
        }
      }, config.wsPingInterval);
    }

    function stopPing() {
      if (pingTimer) { clearInterval(pingTimer); pingTimer = null; }
      if (pongTimer) { clearTimeout(pongTimer); pongTimer = null; }
    }

    function reset(config_) {
      destroyed = false;
      config = config_;
      messageQueue = [];
      binaryQueue = [];
      reconnectAttempts = 0;
      failedOpens = 0;
    }

    return {
      connect: connect,
      disconnect: disconnect,
      send: sendMessage,
      sendMessage: sendMessage,
      sendBinary: sendBinary,
      reset: reset,
      isConnected: function () { return isConnected; },
    };
  }


  var EVENT_TYPES = ['click', 'input', 'change', 'submit', 'keydown', 'keyup', 'keypress', 'focus', 'blur', 'focusin', 'focusout', 'mouseover', 'mouseout', 'mousedown', 'mouseup', 'pointerdown', 'pointermove', 'pointerup', 'pointercancel', 'touchstart', 'touchmove', 'touchend', 'dragstart', 'drag', 'dragend', 'dragover', 'drop', 'copy', 'cut', 'paste', 'wheel', 'dblclick', 'contextmenu', 'animationend', 'transitionend'];
  var EVENT_CAPTURE_TYPES = ['pointerenter', 'pointerleave', 'dragenter', 'dragleave', 'scroll', 'play', 'pause', 'ended', 'timeupdate', 'loadedmetadata', 'error'];
  function createEventDelegator(log, sendMessage, fragmentPatcher, behaviors, router) {
    var inputTimers = {};
    var listeners = [];
    var config = {};

    function mount() {
      EVENT_TYPES.forEach(function (eventType) {
        var listener = function (e) { handleEvent(e); };
        document.addEventListener(eventType, listener, false);
        listeners.push({ type: eventType, listener: listener });
      });
      EVENT_CAPTURE_TYPES.forEach(function (eventType) {
        var listener = function (e) { handleEvent(e); };
        document.addEventListener(eventType, listener, true);
        listeners.push({ type: eventType, listener: listener });
      });
      log.debug('Event delegation mounted for: ' + EVENT_TYPES.concat(EVENT_CAPTURE_TYPES).join(', '));
    }

    function unmount() {
      listeners.forEach(function (entry) {
        document.removeEventListener(entry.type, entry.listener, false);
      });
      listeners = [];

      for (var key in inputTimers) {
        if (inputTimers.hasOwnProperty(key) && inputTimers[key].timer) {
          clearTimeout(inputTimers[key].timer);
        }
      }
      inputTimers = {};
      log.debug('Event delegation unmounted');
    }

    function applyPrediction(componentEl, componentId) {
      var raw = componentEl.getAttribute('data-optimistic');
      if (!raw) return;
      var pred;
      try {
        pred = JSON.parse(raw);
      } catch (e) {
        log.warn('invalid data-optimistic json on #' + componentId);
        return;
      }
      if (!Array.isArray(pred)) {
        log.warn('data-optimistic payload is not an array on #' + componentId);
        return;
      }
      fragmentPatcher.patch(pred, null, true);
    }

    function effectiveTypes(event) {
      var types = [event.type];
      if (event.type === 'focusin') types.push('focus');
      if (event.type === 'focusout') types.push('blur');
      return types;
    }

    function declaredEventSpec(el) {
      if (!el || typeof el.getAttribute !== 'function') return null;
      if (el.hasAttribute && el.hasAttribute('data-events')) {
        var raw = el.getAttribute('data-events') || '';
        var parts = raw.split(',');
        var names = [];
        for (var i = 0; i < parts.length; i++) {
          var name = parts[i].replace(/^\s+|\s+$/g, '');
          if (name) names.push(name);
        }
        return { names: names, multi: true };
      }
      var single = el.getAttribute('data-event');
      if (single) return { names: [single], multi: false };
      return null;
    }

    function specAccepts(spec, event) {
      if (!spec) return true;
      var types = effectiveTypes(event);
      for (var i = 0; i < types.length; i++) {
        if (spec.names.indexOf(types[i]) !== -1) return true;
      }
      return false;
    }

    function eventPath(event) {
      if (typeof event.composedPath === 'function') {
        return event.composedPath();
      }
      var path = [];
      var el = event.target;
      while (el && el !== document) {
        path.push(el);
        el = el.parentNode;
      }
      path.push(document);
      return path;
    }

    function findDropPassthroughComponent(event, nearest) {
      if (specAccepts(declaredEventSpec(nearest), event)) return nearest;
      var path = eventPath(event);
      var pastNearest = false;
      for (var i = 0; i < path.length; i++) {
        var current = path[i];
        if (!current || current.nodeType !== 1 || !current.hasAttribute) continue;
        if (!current.hasAttribute('data-component-id')) continue;
        if (!pastNearest) {
          if (current === nearest) pastNearest = true;
          continue;
        }
        if (current.hasAttribute('data-drop-passthrough') && specAccepts(declaredEventSpec(current), event)) {
          return current;
        }
      }
      return nearest;
    }

    function handleEvent(event) {
      if (event.type === 'keydown') {
        var keyBinding = keymapMatch(event, config);
        if (keyBinding) {
          event.preventDefault();
          var keyData = extractEventData(event, null);
          keyData.action = keyBinding.action;
          sendFrame(keyBinding.component, 'keymap', keyData);
          return;
        }
        if (event.isComposing || event.keyCode === 229) { return; }
      }

      if (event.type === 'keydown' && event.key === 'Escape') {
        behaviors.escape(event);
      }

      var componentEl = findComponent(event);
      if (!componentEl) {
        if (event.type === 'click' && router && router.interceptLink && router.interceptLink(event)) { return; }
        warnUnwiredControl(event);
        return;
      }
      if (event.type === 'dragover' || event.type === 'drop') {
        componentEl = findDropPassthroughComponent(event, componentEl);
      }

      var componentId = componentEl.getAttribute('data-component-id');
      if (!componentId) return;

      var declaredSpec = declaredEventSpec(componentEl);
      if (!specAccepts(declaredSpec, event)) return;
      var declaredEvent = declaredSpec ? (declaredSpec.multi ? ((event.type === 'focusin' && declaredSpec.names.indexOf('focus') !== -1) ? 'focus' : ((event.type === 'focusout' && declaredSpec.names.indexOf('blur') !== -1) ? 'blur' : event.type)) : declaredSpec.names[0]) : event.type;

      if (event.type === 'contextmenu') {
        event.preventDefault();
      }

      if (event.type === 'click') {
        var link = event.target.closest('a');
        if (link) {
          if (link.hasAttribute('download')) return;
          var href = link.getAttribute('href');
          if (href && href.startsWith('#')) return;
          if (link.getAttribute('target') === '_blank') return;
          if ((event.metaKey || event.ctrlKey || event.shiftKey) && href) return;
          event.preventDefault();
        }
      }

      if (event.type === 'keydown' && event.key === 'Enter') {
        var editTarget = event.target && (event.target.tagName === 'TEXTAREA' || event.target.isContentEditable);
        if (!editTarget && componentEl.getAttribute('data-prevent-enter') !== 'false') {
          event.preventDefault();
        }
      }

      if (event.type === 'submit') {
        var form = event.target && event.target.closest ? (event.target.closest('form') || event.target) : event.target;
        if (form && form.getAttribute('action') && form.method === 'post' && form.querySelector('input[type="file"]')) {
          return;
        }
        event.preventDefault();
        flushPendingInputs(form, componentId);
      }

      if (event.type === 'dragover' || event.type === 'drop') {
        event.preventDefault();
      }

      var eventData = extractEventData(event, componentEl);

      var actionEl = event.target;
      while (actionEl && actionEl !== componentEl && actionEl.nodeType === 1 && !actionEl.hasAttribute('data-action')) {
        actionEl = actionEl.parentNode;
      }
      if (actionEl && actionEl !== componentEl && actionEl.nodeType === 1) {
        var actionKey = actionEl.getAttribute('data-action');
        if (actionKey) { eventData.actionKey = actionKey; }
      }

      if (event.type === 'input') {
        debounceInput(componentId, event, eventData);
        return;
      }

      if (event.type === 'wheel' || event.type === 'scroll' || event.type === 'timeupdate') {
        throttleEvent(componentId, declaredEvent, eventData);
        return;
      }

      if (event.type === 'click') {
        applyPrediction(componentEl, componentId);
      }

      sendFrame(componentId, declaredEvent, eventData);
    }

    var throttled = {};

    function throttleEvent(componentId, eventType, eventData) {
      var key = componentId + ':' + eventType;
      throttled[key] = eventData;
      if (throttled[key + ':raf']) { return; }
      throttled[key + ':raf'] = true;
      var flushKey = key;
      var flush = function () {
        delete throttled[flushKey + ':raf'];
        var pending = throttled[flushKey];
        delete throttled[flushKey];
        if (pending) { sendFrame(componentId, eventType, pending); }
      };
      if (typeof window.requestAnimationFrame === 'function') {
        window.requestAnimationFrame(flush);
      } else {
        setTimeout(flush, 16);
      }
    }

    function sendFrame(componentId, eventType, eventData) {
      var eventMsg = {
        type: 'event',
        component: componentId,
        event: eventType,
        data: eventData,
      };
      if (config.renderToken) eventMsg.token = config.renderToken;
      sendMessage(eventMsg);
    }

    function sendNavigate(url, replace) {
      var navigateMsg = { type: 'navigate', url: url, replace: !!replace };
      if (config.renderToken) navigateMsg.token = config.renderToken;
      sendMessage(navigateMsg);
    }


    function findComponent(event) {
      var path = [];
      if (typeof event.composedPath === 'function') {
        path = event.composedPath();
      } else {
        var el = event.target;
        while (el && el !== document) {
          path.push(el);
          el = el.parentNode;
        }
        path.push(document);
      }

      var maxDepth = 20;
      for (var i = 0; i < path.length && maxDepth > 0; i++) {
        var current = path[i];
        if (current && current.hasAttribute && current.hasAttribute('data-component-id')) {
          return current;
        }
        maxDepth--;
      }

      var target = event.target;
      if (target && target.nodeType === 1) {
        var labels = null;
        try {
          if (target.labels && target.labels.length) {
            labels = target.labels;
          }
        } catch (e) {
          labels = null;
        }
        if ((!labels || !labels.length) && target.id) {
          labels = document.querySelectorAll('label[for="' + target.id + '"]');
        }
        if (labels && labels.length) {
          for (var j = 0; j < labels.length; j++) {
            if (labels[j].hasAttribute && labels[j].hasAttribute('data-component-id')) {
              return labels[j];
            }
          }
        }
      }
      return null;
    }

    function clickTargetData(target, componentEl) {
      var data = {};
      var owner = target;
      while (owner && owner !== componentEl && owner.nodeType === 1 && !owner.id) {
        owner = owner.parentNode;
      }
      if (owner && owner !== componentEl && owner.nodeType === 1 && owner.id) data.targetId = owner.id;
      if (target && typeof target.className === 'string' && target.className) data.targetClass = target.className;
      return data;
    }

    var UNWIRED_WARNED = (typeof WeakSet !== 'undefined') ? new WeakSet() : null;
    function warnUnwiredControl(event) {
      if (event.type !== 'click') return;
      var el = event.target;
      if (!el || el.nodeType !== 1) return;
      var tag = el.tagName;
      if (tag !== 'BUTTON' && !(el.getAttribute && el.getAttribute('role') === 'button')) return;
      if (el.hasAttribute('data-theme-choice') || el.hasAttribute('data-scheme-choice')) return;
      if (el.closest && el.closest('[data-webui-island]')) return;
      if (el.closest && el.closest('form[action]')) return;
      for (var k in BEHAVIORS) { if (el.hasAttribute(k)) return; }
      if (UNWIRED_WARNED && UNWIRED_WARNED.has(el)) return;
      if (UNWIRED_WARNED) UNWIRED_WARNED.add(el);
      log.warn('click on unwired control' + (el.id ? ' #' + el.id : ' <' + tag.toLowerCase() + '>') + ' — no data-component-id: wire it with onTap/onClick/controlAttributes.');
    }

    function extractEventData(event, componentEl) {
      var target = event.target;
      switch (event.type) {
        case 'click':
          var clickData = clickTargetData(target, componentEl);
          if (event.shiftKey) { clickData.shiftKey = true; }
          if (event.ctrlKey) { clickData.ctrlKey = true; }
          if (event.altKey) { clickData.altKey = true; }
          if (event.metaKey) { clickData.metaKey = true; }
          return clickData;

        case 'input':
        case 'change':
          if (target.type === 'checkbox' || target.type === 'radio') {
            return { value: target.value, checked: target.checked };
          }
          return { value: target.value || '' };

        case 'submit':
          return extractFormData(target);

        case 'keydown':
        case 'keyup':
        case 'keypress':
          return {
            key: event.key,
            code: event.code || '',
            ctrlKey: String(event.ctrlKey),
            shiftKey: String(event.shiftKey),
            altKey: String(event.altKey),
            metaKey: String(event.metaKey),
            repeat: !!event.repeat,
            isComposing: !!(event.isComposing || event.keyCode === 229),
          };

        case 'focus':
        case 'blur':
        case 'mouseover':
        case 'mouseout':
        case 'mousedown':
        case 'mouseup':
          return {};

        case 'pointerdown':
        case 'pointermove':
        case 'pointerup':
        case 'pointercancel':
        case 'pointerenter':
        case 'pointerleave':
        case 'dblclick':
        case 'contextmenu':
          return {
            x: (typeof event.clientX === 'number' && isFinite(event.clientX)) ? event.clientX : 0,
            y: (typeof event.clientY === 'number' && isFinite(event.clientY)) ? event.clientY : 0,
            button: (typeof event.button === 'number') ? event.button : 0,
            buttons: (typeof event.buttons === 'number') ? event.buttons : 0,
          };

        case 'touchstart':
        case 'touchmove':
        case 'touchend':
          var changedTouch = (event.changedTouches && event.changedTouches.length) ? event.changedTouches[0] : null;
          return {
            x: changedTouch && typeof changedTouch.clientX === 'number' ? changedTouch.clientX : 0,
            y: changedTouch && typeof changedTouch.clientY === 'number' ? changedTouch.clientY : 0,
            identifier: changedTouch && typeof changedTouch.identifier === 'number' ? changedTouch.identifier : 0,
            touches: (event.touches && event.touches.length) || 0,
          };

        case 'dragstart':
        case 'drag':
        case 'dragend':
        case 'dragenter':
        case 'dragover':
        case 'dragleave':
        case 'drop':
          return extractDragData(event.dataTransfer);

        case 'copy':
        case 'cut':
        case 'paste':
          return extractClipboardData(event.clipboardData);

        case 'wheel':
          return {
            deltaX: (typeof event.deltaX === 'number' && isFinite(event.deltaX)) ? event.deltaX : 0,
            deltaY: (typeof event.deltaY === 'number' && isFinite(event.deltaY)) ? event.deltaY : 0,
          };

        case 'scroll':
          return {
            scrollTop: target && typeof target.scrollTop === 'number' ? target.scrollTop : 0,
            scrollLeft: target && typeof target.scrollLeft === 'number' ? target.scrollLeft : 0,
          };

        case 'animationend':
          return { animationName: event.animationName || '' };

        case 'transitionend':
          return {
            propertyName: event.propertyName || '',
            elapsedTime: Number(event.elapsedTime) || 0,
          };

        case 'play':
        case 'pause':
        case 'ended':
        case 'timeupdate':
        case 'loadedmetadata':
        case 'error':
          return extractMediaData(target);

        default:
          return {};
      }
    }

    function extractDragData(dt) {
      var data = {};
      var files = [];
      if (dt) {
        var types = dt.types || [];
        for (var i = 0; i < types.length; i++) {
          var type = types[i];
          if (typeof type !== 'string') { continue; }
          try { data[type] = dt.getData(type) || ''; } catch (e) { }
        }
        var list = dt.files || [];
        for (var j = 0; j < list.length; j++) {
          var f = list[j];
          files.push({ name: f.name, size: f.size, type: f.type });
        }
      }
      return { data: data, files: files };
    }

    function extractClipboardData(cd) {
      var text = null;
      var html = null;
      var data = {};
      var count = 0;
      if (cd && typeof cd.getData === 'function') {
        var types = [];
        try { types = cd.types || []; } catch (e) { types = []; }
        for (var i = 0; i < types.length; i++) {
          var type = types[i];
          if (typeof type !== 'string' || type.indexOf('text/') !== 0) { continue; }
          try {
            data[type] = cd.getData(type) || '';
            count++;
          } catch (e) { }
        }
        try { text = cd.getData('text/plain') || null; } catch (e) { }
        try { html = cd.getData('text/html') || null; } catch (e) { }
        if (text !== null && !data['text/plain']) { data['text/plain'] = text; count++; }
        if (html !== null && !data['text/html']) { data['text/html'] = html; count++; }
      }
      var out = { text: text, html: html };
      if (count) { out.data = data; }
      return out;
    }

    function extractMediaData(el) {
      var duration = el && typeof el.duration === 'number' && isFinite(el.duration) ? el.duration : 0;
      var currentTime = el && typeof el.currentTime === 'number' && isFinite(el.currentTime) ? el.currentTime : 0;
      var readyState = el && typeof el.readyState === 'number' ? el.readyState : 0;
      var code = null;
      if (el && el.error && typeof el.error.code === 'number') { code = el.error.code; }
      return { currentTime: currentTime, duration: duration, readyState: readyState, code: code };
    }

    function extractFormData(form) {
      if (!form || typeof form.elements === 'undefined') return {};
      var data = {};
      for (var i = 0; i < form.elements.length; i++) {
        var el = form.elements[i];
        if (!el.name || el.disabled) continue;
        if (el.type === 'checkbox' || el.type === 'radio') {
          if (el.checked) {
            data[el.name] = el.value;
          }
        } else if (el.type === 'select-multiple') {
          var values = [];
          for (var j = 0; j < el.options.length; j++) {
            if (el.options[j].selected) values.push(el.options[j].value);
          }
          data[el.name] = values.join(',');
        } else if (el.type === 'file') {

          continue;
        } else {
          data[el.name] = el.value;
        }
      }
      return data;
    }

    function debounceInput(componentId, event, eventData) {
      var fieldKey = event.target.name || event.target.id || '';
      var key = componentId + ':' + fieldKey;
      var now = Date.now();

      if (!inputTimers[key]) {
        inputTimers[key] = { timer: null, data: eventData, eventType: event.type, lastSent: now, el: event.target, flush: null };
      }
      var entry = inputTimers[key];
      entry.data = eventData;
      entry.eventType = event.type;
      entry.el = event.target;

      entry.flush = function () {
        if (entry.timer) {
          clearTimeout(entry.timer);
          entry.timer = null;
        }
        entry.flush = null;
        entry.lastSent = Date.now();
        sendFrame(componentId, entry.eventType, entry.data);
      };

      if (now - entry.lastSent >= config.debounceMaxWaitMs) {
        entry.flush();
        return;
      }

      if (entry.timer) {
        clearTimeout(entry.timer);
      }
      entry.timer = setTimeout(entry.flush, config.debounceInputMs);
    }

    function flushPendingInputs(formEl, componentId) {
      for (var key in inputTimers) {
        var entry = inputTimers[key];
        if (!entry || !entry.timer || !entry.flush) continue;
        var sameField = formEl && entry.el && formEl.contains && formEl.contains(entry.el);
        var sameComponent = componentId && key.indexOf(componentId + ':') === 0;
        if (sameField || sameComponent) {
          entry.flush();
        }
      }
    }

    function reset(config_) {
      config = config_;
    }

    return { mount: mount, unmount: unmount, reset: reset, sendNavigate: sendNavigate, sendEvent: sendFrame };
  }


  var LOST_ANCHOR_WARNED = {};
  var REPLACEMENT_ID_WARNED = {};
  var NO_KEY_WARNED = {};

  document.addEventListener('document', function (e) {
    var msg = e && e.detail;
    if (!msg) { return; }
    var root = document.documentElement;
    if (!root) { return; }
    if (msg.lang !== undefined && msg.lang !== null) { root.lang = String(msg.lang); }
    if (msg.dir !== undefined && msg.dir !== null) { root.dir = String(msg.dir); }
  });

  function createCleanMorph(log) {
    var radioMorphPlans = null;

    function owns(object, key) {
      return Object.prototype.hasOwnProperty.call(object, key);
    }

    function cloneValue(value, kind) {
      if (kind === 'select') { return Array.isArray(value) ? value.slice() : []; }
      return value;
    }

    function equalValue(a, b, kind) {
      if (kind === 'select') {
        var left = Array.isArray(a) ? a.slice().sort() : [];
        var right = Array.isArray(b) ? b.slice().sort() : [];
        if (left.length !== right.length) { return false; }
        for (var i = 0; i < left.length; i++) { if (left[i] !== right[i]) { return false; } }
        return true;
      }
      return a === b;
    }

    function formScope(el) {
      var form = null;
      try { form = el.form || (el.closest ? el.closest('form') : null); } catch (e) { form = null; }
      if (!form) { return ''; }
      return form.id || form.getAttribute('name') || '';
    }

    function tagType(el) {
      var type = el.getAttribute ? (el.getAttribute('type') || '') : '';
      return String(el.tagName || '') + ':' + type;
    }

    function controlKind(el) {
      if (!el || el.nodeType !== 1) { return null; }
      var tag = el.tagName;
      if (tag === 'INPUT') {
        var type = (el.getAttribute('type') || 'text').toLowerCase();
        if (type === 'file') { return 'file'; }
        if (type === 'checkbox') { return 'checkbox'; }
        if (type === 'radio') { return 'radio'; }
        return 'text';
      }
      if (tag === 'TEXTAREA') { return 'textarea'; }
      if (tag === 'SELECT') { return 'select'; }
      if (tag === 'DETAILS') { return 'details'; }
      if (el.hasAttribute && el.hasAttribute('contenteditable')) {
        var editable = el.getAttribute('contenteditable');
        if (editable !== null && String(editable).toLowerCase() !== 'false') { return 'contenteditable'; }
      }
      return null;
    }

    function controlKey(el) {
      if (el.id) { return 'id:' + el.id; }
      var name = el.getAttribute ? (el.getAttribute('name') || '') : '';
      var scope = formScope(el);
      if (scope && name) {
        if (el.type === 'radio') { return 'fn:' + scope + '|' + name + '|' + (el.value || ''); }
        return 'fn:' + scope + '|' + name;
      }
      var key = el.getAttribute ? el.getAttribute('data-webui-key') : null;
      if (key) { return 'k:' + key; }
      var ancestor = el.closest ? el.closest('[data-webui-key]') : null;
      if (ancestor) {
        var ancestorKey = ancestor.getAttribute('data-webui-key');
        if (ancestorKey) {
          if (name) { return 'ak:' + ancestorKey + '|' + name; }
          return 'ak:' + ancestorKey + '|' + tagType(el);
        }
      }
      return null;
    }

    function radioGroupKey(el) {
      var name = el.getAttribute ? (el.getAttribute('name') || '') : '';
      return 'rg:' + formScope(el) + '|' + name;
    }

    function isFocused(el, kind) {
      var active = null;
      try { active = document.activeElement; } catch (e) { active = null; }
      if (!active) { return false; }
      if (active === el) { return true; }
      if (kind === 'contenteditable' && el.contains) { return el.contains(active); }
      return false;
    }

    function skipsRestore(el) {
      return !!(el.hasAttribute && el.hasAttribute('data-no-restore'));
    }

    function warnNoKey(el, kind) {
      var label = kind + '|' + tagType(el);
      if (!NO_KEY_WARNED[label]) {
        NO_KEY_WARNED[label] = true;
        log.debug('clean morph: control without a stable controlKey (' + label + ') cannot restore across replacements');
      }
    }

    function serverSelectValues(node) {
      var out = [];
      var options = node.querySelectorAll ? node.querySelectorAll('option') : (node.options || []);
      for (var i = 0; i < options.length; i++) {
        if (options[i].hasAttribute && options[i].hasAttribute('selected')) { out.push(options[i].value); }
      }
      if (!node.multiple && !out.length && options.length) { out.push(options[0].value); }
      return out;
    }

    function defaultSelectValues(select) {
      var out = [];
      var options = select.options || [];
      for (var i = 0; i < options.length; i++) {
        if (options[i].defaultSelected) { out.push(options[i].value); }
      }
      if (!select.multiple && !out.length && options.length) { out.push(options[0].value); }
      return out;
    }

    function liveSelectValues(select) {
      var out = [];
      var options = select.options || [];
      for (var i = 0; i < options.length; i++) {
        if (options[i].selected) { out.push(options[i].value); }
      }
      return out;
    }

    function applySelectValues(select, values) {
      var list = Array.isArray(values) ? values : [];
      var options = select.options || [];
      for (var i = 0; i < options.length; i++) {
        options[i].selected = list.indexOf(options[i].value) !== -1;
      }
    }

    function serverValue(node, kind) {
      if (!node) { return null; }
      if (kind === 'text') {
        if (!node.getAttribute) { return ''; }
        var attr = node.getAttribute('value');
        return attr === null ? '' : attr;
      }
      if (kind === 'textarea' || kind === 'contenteditable') {
        return node.textContent === null || node.textContent === undefined ? '' : node.textContent;
      }
      if (kind === 'checkbox' || kind === 'radio') {
        return !!(node.hasAttribute && node.hasAttribute('checked'));
      }
      if (kind === 'select') { return serverSelectValues(node); }
      if (kind === 'details') { return !!(node.hasAttribute && node.hasAttribute('open')); }
      return null;
    }

    function readBefore(el, kind) {
      if (el.__webuiServer !== undefined) { return cloneValue(el.__webuiServer, kind); }
      if (kind === 'text' || kind === 'textarea') {
        return el.defaultValue === undefined ? '' : el.defaultValue;
      }
      if (kind === 'checkbox' || kind === 'radio') { return !!el.defaultChecked; }
      if (kind === 'select') { return defaultSelectValues(el); }
      if (kind === 'contenteditable') { return el.textContent || ''; }
      if (kind === 'details') { return !!el.open; }
      return null;
    }

    function readLive(el, kind) {
      if (kind === 'text' || kind === 'textarea') { return el.value; }
      if (kind === 'checkbox' || kind === 'radio') { return !!el.checked; }
      if (kind === 'select') { return liveSelectValues(el); }
      if (kind === 'contenteditable') { return el.textContent || ''; }
      if (kind === 'details') { return !!el.open; }
      return null;
    }

    function setTextValue(el, value) {
      var next = value === null || value === undefined ? '' : String(value);
      try {
        if (el.value !== next) { el.value = next; }
      } catch (e) {
        log.warn('Could not set value for ' + (el.id || el.name || 'input') + ': ' + e);
      }
    }

    function writeLive(el, kind, value) {
      if (kind === 'text' || kind === 'textarea') { setTextValue(el, value); return; }
      if (kind === 'checkbox' || kind === 'radio') { el.checked = !!value; return; }
      if (kind === 'select') { applySelectValues(el, value); return; }
      if (kind === 'contenteditable') {
        el.textContent = value === null || value === undefined ? '' : String(value);
        return;
      }
      if (kind === 'details') { el.open = !!value; return; }
    }

    function caretOffset(el) {
      var selection = null;
      try { selection = window.getSelection ? window.getSelection() : null; } catch (e) { selection = null; }
      if (!selection || selection.rangeCount === 0) { return null; }
      var range = selection.getRangeAt(0);
      if (!el.contains(range.startContainer)) { return null; }
      var pre = range.cloneRange();
      pre.selectNodeContents(el);
      try { pre.setEnd(range.startContainer, range.startOffset); } catch (e) { return null; }
      return pre.toString().length;
    }

    function setCaretOffset(el, offset) {
      if (typeof offset !== 'number') { return; }
      var selection = null;
      try { selection = window.getSelection ? window.getSelection() : null; } catch (e) { return; }
      if (!selection) { return; }
      var range = document.createRange();
      var walker = document.createTreeWalker(el, typeof NodeFilter === 'undefined' ? 4 : NodeFilter.SHOW_TEXT, null);
      var remaining = offset;
      var node = null;
      while ((node = walker.nextNode())) {
        if (remaining <= node.data.length) { range.setStart(node, remaining); break; }
        remaining -= node.data.length;
      }
      if (!node) { range.selectNodeContents(el); }
      range.collapse(true);
      try { selection.removeAllRanges(); selection.addRange(range); } catch (e) { }
    }

    function captureSelection(el) {
      var rec = {};
      try {
        rec.selectionStart = el.selectionStart;
        rec.selectionEnd = el.selectionEnd;
      } catch (e) { }
      return rec;
    }

    function restoreSelection(el, rec) {
      if (!rec || rec.selectionStart === undefined || rec.selectionStart === null) { return; }
      try {
        if (typeof el.setSelectionRange === 'function') {
          el.setSelectionRange(rec.selectionStart, rec.selectionEnd === undefined ? rec.selectionStart : rec.selectionEnd);
        }
      } catch (e) { }
    }

    function schedulePending(el, kind, server, live) {
      el.__webuiPending = {
        kind: kind,
        serverValue: cloneValue(server, kind),
        liveValue: cloneValue(live, kind)
      };
      if (el.__webuiPendingBound) { return; }
      el.__webuiPendingBound = true;
      el.addEventListener('compositionstart', function () { el.__webuiComposing = true; });
      el.addEventListener('compositionend', function () { el.__webuiComposing = false; });
      el.addEventListener('blur', function () {
        var pending = el.__webuiPending;
        el.__webuiPending = null;
        if (!pending || el.__webuiComposing) { return; }
        var now = readLive(el, pending.kind);
        if (equalValue(now, pending.liveValue, pending.kind)) {
          writeLive(el, pending.kind, pending.serverValue);
          el.__webuiServer = cloneValue(pending.serverValue, pending.kind);
        }
      });
    }

    function clearPending(el) {
      el.__webuiPending = null;
    }

    function makePlan(el, source, kind) {
      var incoming = serverValue(source, kind);
      var before = readBefore(el, kind);
      var live = readLive(el, kind);
      var dirty = !equalValue(live, before, kind);
      var focused = isFocused(el, kind);
      var decision = 'adopt';
      if (focused) { decision = 'keep'; }
      else if (dirty && !equalValue(incoming, before, kind)) { decision = 'adopt'; }
      else if (dirty) { decision = 'keep'; }
      var plan = {
        kind: kind,
        serverValue: incoming,
        serverValueBefore: before,
        dirty: dirty,
        focused: focused,
        decision: decision,
        liveValue: cloneValue(live, kind),
        pendingServerValue: focused ? cloneValue(incoming, kind) : null
      };
      if (kind === 'text' || kind === 'textarea') {
        var sel = captureSelection(el);
        plan.selectionStart = sel.selectionStart;
        plan.selectionEnd = sel.selectionEnd;
      }
      if (kind === 'contenteditable') { plan.caret = caretOffset(el); }
      return plan;
    }

    function applyControl(el, plan) {
      var kind = plan.kind;
      if (kind === 'text' || kind === 'textarea') {
        if (kind === 'textarea') {
          try { el.defaultValue = plan.serverValue === null ? '' : String(plan.serverValue); } catch (e) { }
        }
        if (plan.decision === 'adopt') {
          setTextValue(el, plan.serverValue);
        } else if (el.value !== plan.liveValue) {
          setTextValue(el, plan.liveValue);
        }
        if (plan.focused) { restoreSelection(el, plan); }
        el.__webuiServer = plan.serverValue === null ? '' : plan.serverValue;
        if (plan.focused) { schedulePending(el, kind, plan.serverValue, plan.liveValue); }
        else { clearPending(el); }
        return;
      }
      if (kind === 'checkbox' || kind === 'radio') {
        el.checked = plan.decision === 'keep' ? !!plan.liveValue : !!plan.serverValue;
        el.__webuiServer = !!plan.serverValue;
        if (plan.focused) { schedulePending(el, kind, plan.serverValue, plan.liveValue); }
        return;
      }
      if (kind === 'select') {
        writeLive(el, kind, plan.decision === 'keep' ? plan.liveValue : plan.serverValue);
        el.__webuiServer = cloneValue(plan.serverValue, kind);
        if (plan.focused) { schedulePending(el, kind, plan.serverValue, plan.liveValue); }
        return;
      }
      if (kind === 'contenteditable') {
        if (plan.decision === 'adopt') {
          var text = plan.serverValue === null || plan.serverValue === undefined ? '' : String(plan.serverValue);
          if (el.textContent !== text) { el.textContent = text; }
        } else if (plan.focused && plan.caret !== null && plan.caret !== undefined) {
          setCaretOffset(el, plan.caret);
        }
        el.__webuiServer = plan.serverValue === null || plan.serverValue === undefined ? '' : plan.serverValue;
        if (plan.focused) { schedulePending(el, kind, plan.serverValue, plan.liveValue); }
        return;
      }
      if (kind === 'details') {
        el.open = plan.decision === 'keep' ? !!plan.liveValue : !!plan.serverValue;
        el.__webuiServer = !!plan.serverValue;
        return;
      }
    }

    function applyServerDirect(el, source, kind) {
      if (kind === 'file') { return; }
      var incoming = serverValue(source, kind);
      if (kind === 'textarea') {
        try { el.defaultValue = incoming === null ? '' : String(incoming); } catch (e) { }
      }
      writeLive(el, kind, incoming);
      el.__webuiServer = cloneValue(incoming, kind);
    }

    function controlsIn(root) {
      var out = [];
      if (!root) { return out; }
      var selector = 'input, textarea, select, details, [contenteditable]';
      if (root.nodeType === 1 && root.matches && root.matches(selector)) { out.push(root); }
      if (root.querySelectorAll) {
        var list = root.querySelectorAll(selector);
        for (var i = 0; i < list.length; i++) { out.push(list[i]); }
      }
      return out;
    }

    function beginMorph(targetRoot, incomingRoot) {
      radioMorphPlans = null;
      var controls = controlsIn(targetRoot);
      var targetRadios = [];
      for (var i = 0; i < controls.length; i++) {
        if (controlKind(controls[i]) === 'radio') { targetRadios.push(controls[i]); }
      }
      if (!targetRadios.length) { return; }
      var incomingRadios = [];
      var incomingControls = controlsIn(incomingRoot);
      for (var j = 0; j < incomingControls.length; j++) {
        if (controlKind(incomingControls[j]) === 'radio') { incomingRadios.push(incomingControls[j]); }
      }
      var groups = {};
      var groupOrder = [];
      for (var r = 0; r < targetRadios.length; r++) {
        var radio = targetRadios[r];
        var groupKey = radioGroupKey(radio);
        var group = groups[groupKey];
        if (!group) {
          group = { radios: [], incoming: [], anyFocused: false, anyDirty: false };
          groups[groupKey] = group;
          groupOrder.push(groupKey);
        }
        var before = readBefore(radio, 'radio');
        var live = readLive(radio, 'radio');
        var dirty = !equalValue(live, before, 'radio');
        if (isFocused(radio, 'radio')) { group.anyFocused = true; }
        if (dirty) { group.anyDirty = true; }
        group.radios.push({ el: radio, live: live, before: before, dirty: dirty });
      }
      for (var k = 0; k < incomingRadios.length; k++) {
        var incoming = incomingRadios[k];
        var incomingGroup = radioGroupKey(incoming);
        if (groups[incomingGroup]) { groups[incomingGroup].incoming.push(incoming); }
      }
      radioMorphPlans = new Map();
      for (var gi = 0; gi < groupOrder.length; gi++) {
        var current = groups[groupOrder[gi]];
        var decision = (current.anyFocused || current.anyDirty) ? 'keep' : 'adopt';
        for (var ri = 0; ri < current.radios.length; ri++) {
          var entry = current.radios[ri];
          var entryKey = controlKey(entry.el);
          var sourceRadio = null;
          for (var si = 0; si < current.incoming.length; si++) {
            var candidate = current.incoming[si];
            if (entryKey && controlKey(candidate) === entryKey) { sourceRadio = candidate; break; }
            if (entry.el.value === candidate.value) { sourceRadio = candidate; }
          }
          var serverChecked = sourceRadio ? !!(sourceRadio.hasAttribute && sourceRadio.hasAttribute('checked')) : false;
          radioMorphPlans.set(entry.el, {
            kind: 'radio',
            serverValue: serverChecked,
            serverValueBefore: entry.before,
            dirty: entry.dirty,
            focused: isFocused(entry.el, 'radio'),
            decision: decision,
            liveValue: entry.live,
            pendingServerValue: null
          });
        }
      }
    }

    function endMorph() {
      radioMorphPlans = null;
    }

    function planFor(target, source, kind) {
      if (kind === 'radio' && radioMorphPlans && radioMorphPlans.has(target)) {
        return radioMorphPlans.get(target);
      }
      return makePlan(target, source, kind);
    }

    function saveInputState(root) {
      var state = { controls: {}, radios: {}, scrollers: [], focusId: null };
      if (!root) { return state; }
      var controls = controlsIn(root);
      var radioGroups = {};
      var radioOrder = [];
      var active = null;
      try { active = document.activeElement; } catch (e) { active = null; }
      for (var i = 0; i < controls.length; i++) {
        var el = controls[i];
        if (skipsRestore(el)) { continue; }
        if (el.type === 'file') { continue; }
        var kind = controlKind(el);
        if (!kind || kind === 'file') { continue; }
        var key = controlKey(el);
        if (!key) { warnNoKey(el, kind); continue; }
        if (kind === 'radio') {
          var groupKey = radioGroupKey(el);
          var group = radioGroups[groupKey];
          if (!group) {
            group = { anyFocused: false, anyDirty: false, checked: {}, focusedKey: null };
            radioGroups[groupKey] = group;
            radioOrder.push(groupKey);
          }
          var radioBefore = readBefore(el, kind);
          var radioLive = readLive(el, kind);
          var radioDirty = !equalValue(radioLive, radioBefore, kind);
          var radioFocused = isFocused(el, kind);
          if (radioFocused) { group.anyFocused = true; group.focusedKey = key; }
          if (radioDirty) { group.anyDirty = true; }
          group.checked[key] = radioLive;
          continue;
        }
        var before = readBefore(el, kind);
        var live = readLive(el, kind);
        var dirty = !equalValue(live, before, kind);
        var focused = isFocused(el, kind);
        if (!dirty && !focused) { continue; }
        var rec = {
          kind: kind,
          key: key,
          value: live,
          live: live,
          before: before,
          dirty: dirty,
          focused: focused
        };
        if (kind === 'text' || kind === 'textarea') {
          var sel = captureSelection(el);
          rec.selectionStart = sel.selectionStart;
          rec.selectionEnd = sel.selectionEnd;
        }
        if (kind === 'contenteditable') { rec.caret = caretOffset(el); }
        state.controls[key] = rec;
      }
      for (var rg = 0; rg < radioOrder.length; rg++) {
        var radioGroup = radioGroups[radioOrder[rg]];
        if (radioGroup.anyFocused || radioGroup.anyDirty) {
          state.radios[radioOrder[rg]] = radioGroup;
        }
      }
      if (active && root.contains && root.contains(active)) {
        var tag = active.tagName;
        var isForm = tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT';
        if (!isForm && active.id) { state.focusId = active.id; }
      }
      var scrollers = root.querySelectorAll ? root.querySelectorAll('[data-scroll-key], [id]') : [];
      for (var s = 0; s < scrollers.length; s++) {
        var scroller = scrollers[s];
        if (scroller.tagName === 'TEXTAREA') { continue; }
        if (!scroller.scrollTop && !scroller.scrollLeft) { continue; }
        var scrollKey = scroller.getAttribute('data-scroll-key') || scroller.id;
        if (!scrollKey) { continue; }
        state.scrollers.push({
          key: scrollKey,
          sTop: scroller.scrollTop,
          sLeft: scroller.scrollLeft,
          html: scroller.innerHTML
        });
      }
      if (root.scrollTop || root.scrollLeft) {
        state.scrollers.push({
          key: '__root',
          sTop: root.scrollTop,
          sLeft: root.scrollLeft,
          html: root.innerHTML
        });
      }
      return state;
    }

    function restoreInputState(fragmentId, state) {
      if (!state) { return; }
      var root = document.getElementById(fragmentId);
      if (!root) { return; }
      restoreInputStateIn(root, state, fragmentId);
    }

    function restoreInputStateIn(root, state, fragmentId) {
      if (!state || !root) { return; }
      var controls = controlsIn(root);
      var focusRadio = null;
      for (var i = 0; i < controls.length; i++) {
        var el = controls[i];
        if (skipsRestore(el)) { continue; }
        if (el.type === 'file') { continue; }
        var kind = controlKind(el);
        if (!kind || kind === 'file') { continue; }
        var key = controlKey(el);
        if (!key) { continue; }
        if (kind === 'radio') {
          var group = state.radios[radioGroupKey(el)];
          if (!group) { continue; }
          var radioServer = serverValue(el, kind);
          var radioChoice = radioServer;
          if (group.anyFocused || group.anyDirty) {
            if (owns(group.checked, key)) { radioChoice = !!group.checked[key]; }
          }
          el.checked = !!radioChoice;
          el.__webuiServer = !!radioServer;
          if (group.focusedKey === key) { focusRadio = el; }
          continue;
        }
        var saved = state.controls[key];
        if (!saved || saved.kind !== kind) { continue; }
        var server = serverValue(el, kind);
        var adopt = true;
        if (saved.focused) { adopt = false; }
        else if (saved.dirty) { adopt = !equalValue(server, saved.before, kind); }
        if (kind === 'text' || kind === 'textarea') {
          if (kind === 'textarea') {
            try { el.defaultValue = server === null ? '' : String(server); } catch (e) { }
          }
          if (!adopt && saved.value !== undefined && el.value !== saved.value) {
            try {
              el.value = saved.value;
            } catch (e) {
              log.warn('Could not restore value for ' + (el.id || el.name || 'input') + ': ' + e);
            }
          } else if (adopt && el.value !== server) {
            setTextValue(el, server);
          }
          if (saved.focused) {
            if (typeof el.focus === 'function') { try { el.focus(); } catch (e) { } }
            restoreSelection(el, saved);
            schedulePending(el, kind, server, saved.value);
          }
          el.__webuiServer = server === null ? '' : server;
          continue;
        }
        if (kind === 'checkbox') {
          el.checked = adopt ? !!server : !!saved.value;
          el.__webuiServer = !!server;
          if (saved.focused) {
            if (typeof el.focus === 'function') { try { el.focus(); } catch (e) { } }
            schedulePending(el, kind, server, saved.value);
          }
          continue;
        }
        if (kind === 'select') {
          applySelectValues(el, adopt ? server : saved.value);
          el.__webuiServer = cloneValue(server, kind);
          if (saved.focused) {
            if (typeof el.focus === 'function') { try { el.focus(); } catch (e) { } }
            schedulePending(el, kind, server, saved.value);
          }
          continue;
        }
        if (kind === 'contenteditable') {
          var text = adopt ? server : saved.value;
          var next = text === null || text === undefined ? '' : String(text);
          if (el.textContent !== next) { el.textContent = next; }
          el.__webuiServer = server === null || server === undefined ? '' : server;
          if (saved.focused) {
            if (typeof el.focus === 'function') { try { el.focus(); } catch (e) { } }
            if (saved.caret !== null && saved.caret !== undefined) { setCaretOffset(el, saved.caret); }
            schedulePending(el, kind, server, saved.value);
          }
          continue;
        }
        if (kind === 'details') {
          el.open = adopt ? !!server : !!saved.value;
          el.__webuiServer = !!server;
          continue;
        }
      }
      if (focusRadio && typeof focusRadio.focus === 'function') {
        try { focusRadio.focus(); } catch (e) { }
      }
      if (state.focusId) {
        var focusEl = document.getElementById(state.focusId);
        if (focusEl && typeof focusEl.focus === 'function') { try { focusEl.focus(); } catch (e) { } }
      }
      if (state.scrollers && state.scrollers.length) {
        for (var s = 0; s < state.scrollers.length; s++) {
          var rec = state.scrollers[s];
          var target = null;
          if (rec.key === '__root') {
            target = root;
          } else {
            var pool = root.querySelectorAll ? root.querySelectorAll('[data-scroll-key], [id]') : [];
            for (var p = 0; p < pool.length; p++) {
              if (pool[p].id === rec.key || pool[p].getAttribute('data-scroll-key') === rec.key) {
                target = pool[p];
                break;
              }
            }
            if (!target) { target = document.getElementById(rec.key); }
          }
          if (!target) { continue; }
          if (target.innerHTML !== rec.html) { continue; }
          target.scrollTop = rec.sTop;
          target.scrollLeft = rec.sLeft;
        }
      }
    }

    return {
      controlKind: controlKind,
      controlKey: controlKey,
      serverValue: serverValue,
      skipsRestore: skipsRestore,
      beginMorph: beginMorph,
      endMorph: endMorph,
      planFor: planFor,
      applyControl: applyControl,
      applyServerDirect: applyServerDirect,
      saveInputState: saveInputState,
      restoreInputState: restoreInputState,
      restoreInputStateIn: restoreInputStateIn
    };
  }

  function createFragmentPatcher(log) {
    var stateRestore = createCleanMorph(log);
    var lastSeq = -1;
    var pending = {};
    var settleMs = 5000;
    var transitionInFlight = false;
    var callbackPending = false;
    var queued = [];

    var OPS = { replace: 1, append: 1, text: 1, morph: 1, setAttr: 1, removeAttr: 1, setStyle: 1, toggleClass: 1, setProp: 1, reorder: 1, remove: 1 };
    var COALESCE = { replace: 1, morph: 1, text: 1 };

    function patch(fragments, seq, optimistic) {
      if (!fragments || !fragments.length) return;

      if (seq !== undefined && seq !== null) {
        if (seq <= lastSeq) {
          log.warn('Dropping duplicate/out-of-order update seq=' + seq + ' (last=' + lastSeq + ')');
          return;
        }
        lastSeq = seq;
      }

      log.debug('Patching ' + fragments.length + ' fragment(s)' + (seq !== undefined ? ' seq=' + seq : ''));

      if (optimistic) {
        applyFragments(fragments, true);
        return;
      }
      enqueue(fragments);
    }

    function enqueue(fragments) {
      for (var i = 0; i < fragments.length; i++) {
        var f = fragments[i];
        var coalesced = false;
        if (owns(COALESCE, f.op === undefined || f.op === null ? 'replace' : String(f.op))) {
          for (var j = 0; j < queued.length; j++) {
            if (queued[j].id === f.id) { queued[j] = f; coalesced = true; break; }
          }
        }
        if (!coalesced) { queued.push(f); }
      }
      flush(false);
    }

    function flush(waited) {
      if (!queued.length) return;
      if (callbackPending) return;
      var batch = queued;
      queued = [];
      if (!waited && !transitionInFlight && wantsTransition(batch)) {
        runTransition(batch);
        return;
      }
      applyFragments(batch, false);
    }

    function wantsTransition(fragments) {
      if (PERF_TIER === 'constrained') return false;
      if (typeof document.startViewTransition !== 'function') return false;
      var mm = (typeof window.matchMedia === 'function') ? window.matchMedia : null;
      if (mm && mm('(prefers-reduced-motion: reduce)').matches) return false;
      for (var i = 0; i < fragments.length; i++) {
        var f = fragments[i];
        if (f && f.op !== undefined && f.op !== null && f.op !== 'replace' && f.op !== 'morph' && f.op !== 'remove') return false;
        if (f && f.transition === false) return false;
        var el = f && f.id ? regionElement(f.id) : null;
        if (el && el.closest && el.closest('[data-webui-transition="off"]')) return false;
      }
      return true;
    }

    function runTransition(fragments) {
      transitionInFlight = true;
      callbackPending = true;
      var started = false;
      var done = function () { transitionInFlight = false; callbackPending = false; flush(true); };
      try {
        var vt = document.startViewTransition(function () {
          applyFragments(fragments, false);
          callbackPending = false;
          flush(true);
        });
        started = true;
        var fin = vt && vt.finished;
        if (fin && typeof fin.then === 'function') {
          fin.then(done, done);
        } else {
          transitionInFlight = false;
          callbackPending = false;
        }
      } catch (e) {
        started = false;
      }
      if (!started) {
        transitionInFlight = false;
        callbackPending = false;
        applyFragments(fragments, false);
        flush(true);
      }
    }

    function fragmentValid(f, op) {
      if (!f.id) { return false; }
      switch (op) {
        case 'replace':
        case 'append':
        case 'morph': return typeof f.html === 'string';
        case 'text': return f.text !== undefined && f.text !== null;
        case 'setAttr':
        case 'setStyle':
        case 'setProp': return typeof f.name === 'string' && f.name.length > 0 && f.value !== undefined && f.value !== null;
        case 'removeAttr':
        case 'toggleClass': return typeof f.name === 'string' && f.name.length > 0;
        case 'reorder': return Array.isArray(f.order);
        case 'remove': return true;
        default: return false;
      }
    }

    function applyFragments(fragments, optimistic) {
      if (beforePatchHooks.length) { runHooks(beforePatchHooks, fragments); }
      var changed = [];
      var removedAny = false;
      for (var i = 0; i < fragments.length; i++) {
        var f = fragments[i];
        if (!f) { continue; }
        var op = (f.op === undefined || f.op === null) ? 'replace' : String(f.op);
        if (!owns(OPS, op)) {
          log.warn('Unknown fragment op "' + op + '" for #' + f.id + ' \u2014 skipped');
          continue;
        }
        if (!fragmentValid(f, op)) {
          if (optimistic) { continue; }
          log.warn('Invalid fragment at index ' + i);
          continue;
        }
        var existed = (op === 'replace' || op === 'morph' || op === 'remove') ? !!regionElement(f.id) : false;
        if (optimistic) {
          if (op === 'replace' || op === 'morph') { armPending(f.id); }
        } else {
          clearPending(f.id);
        }
        var node = null;
        try {
          switch (op) {
            case 'text':
              setTextContent(f.id, f.text === undefined || f.text === null ? '' : String(f.text));
              node = document.getElementById(f.id);
              break;
            case 'append':
              node = appendChildFragment(f.id, f.html, f.before);
              break;
            case 'morph':
              node = morphElement(f.id, f.html);
              break;
            case 'setAttr':
              node = setAttrOp(f.id, f.name, f.value);
              break;
            case 'removeAttr':
              node = removeAttrOp(f.id, f.name);
              break;
            case 'setStyle':
              node = setStyleOp(f.id, f.name, f.value);
              break;
            case 'toggleClass':
              node = toggleClassOp(f.id, f.name, f.force);
              break;
            case 'setProp':
              node = setPropOp(f.id, f.name, f.value);
              break;
            case 'reorder':
              node = reorderOp(f.id, f.order);
              break;
            case 'remove':
              node = removeOp(f.id);
              break;
            default:
              replaceElement(f.id, f.html);
              node = regionElement(f.id);
              break;
          }
        } catch (e) {
          log.warn('Fragment op "' + op + '" failed for #' + f.id + ': ' + e);
        }
        if (node) { changed.push(node); }
        else if (existed) { removedAny = true; }
      }
      if (changed.length || removedAny) { refreshIslandRegions(changed); }
      runHooks(afterPatchHooks, changed);
    }

    function setTextContent(id, value, scope) {
      var el = regionElement(id, scope);
      if (!el) { log.warn('Element not found: #' + id); return; }
      if (el.textContent === value) { return; }
      if (el.childNodes.length === 1 && el.firstChild.nodeType === 3) {
        el.firstChild.data = value;
        return;
      }
      el.textContent = value;
    }

    function appendChildFragment(id, html, before, scope) {
      var container = regionElement(id, scope);
      if (!container) { log.warn('Element not found: #' + id); return null; }
      var fragment = sanitizeFragment(html, container);
      hoistShardFallback(fragment);
      var first = fragment.firstChild;
      if (!first) { return null; }
      if (first.nodeType === 1 && first.id && document.getElementById(first.id)) {
        return null;
      }
      var anchor = null;
      if (before) {
        anchor = regionElement(before, scope);
        if (anchor && !container.contains(anchor)) { anchor = null; }
        if (!anchor) { log.warn('append anchor #' + before + ' not found in #' + id + ' — appended at the end'); }
      }
      if (anchor) { container.insertBefore(fragment, anchor); }
      else { container.appendChild(fragment); }
      return first.nodeType === 1 ? first : container;
    }

    function armPending(id) {
      var el = regionElement(id);
      if (!el) return;
      clearPending(id);
      pending[id] = { html: el.outerHTML, timer: null };
      var record = pending[id];
      record.timer = setTimeout(function () {
        if (!pending[id]) return;
        var saved = pending[id].html;
        delete pending[id];
        replaceElement(id, saved);
        log.warn('optimistic patch for #' + id + ' rolled back (no confirmation)');
      }, settleMs);
    }

    function clearPending(id) {
      var record = pending[id];
      if (!record) return;
      if (record.timer) clearTimeout(record.timer);
      delete pending[id];
    }

    function isShardFallbackLink(node) {
      return !!node && node.tagName === 'LINK' && !!node.dataset
        && Object.prototype.hasOwnProperty.call(node.dataset, 'webuiShardFallback');
    }

    function headHasHref(href) {
      var head = document.head;
      if (!head) { return false; }
      var links = head.querySelectorAll('link[href]');
      for (var i = 0; i < links.length; i++) {
        if (links[i].getAttribute('href') === href) { return true; }
      }
      return false;
    }

    function hoistShardFallback(fragment) {
      if (!fragment || !fragment.querySelectorAll) { return; }
      var links = fragment.querySelectorAll('link');
      for (var i = 0; i < links.length; i++) {
        var link = links[i];
        if (!isShardFallbackLink(link)) { continue; }
        var href = link.getAttribute('href');
        if (link.parentNode) { link.parentNode.removeChild(link); }
        if (!href || headHasHref(href)) { continue; }
        var head = document.head || document.documentElement;
        if (head) { head.appendChild(link); }
      }
    }

    function sanitizeFragment(html, el) {
      var range = document.createRange();
      range.selectNode(el);
      var frag = range.createContextualFragment(html);
      var offenders = Array.prototype.slice.call(frag.querySelectorAll('*'));
      var pendingTemplates = Array.prototype.slice.call(frag.querySelectorAll('template'));
      while (pendingTemplates.length) {
        var t = pendingTemplates.shift();
        pendingTemplates = pendingTemplates.concat(Array.prototype.slice.call(t.content.querySelectorAll('template')));
        offenders = offenders.concat(Array.prototype.slice.call(t.content.querySelectorAll('*')));
      }
      for (var i = 0; i < offenders.length; i++) {
        var node = offenders[i];
        if (tagRefused(node)) {
          if (node.parentNode) { node.parentNode.removeChild(node); }
          continue;
        }
        var attrs = node.attributes;
        for (var j = attrs.length - 1; j >= 0; j--) {
          var name = attrs[j].name;
          if (attrNameRefused(node, name)) {
            node.removeAttribute(name);
            continue;
          }
          if (attrValueRefused(name, node.getAttribute(name))) {
            if (String(name).toLowerCase() === 'style') { node.removeAttribute(name); }
            else { node.setAttribute(name, ''); }
          }
        }
      }
      return frag;
    }

    function scopeAllows(scope, el) {
      if (!el) { return false; }
      if (el === document.documentElement || el === document.body) { return false; }
      var region = el.closest ? el.closest('[data-webui-island]') : null;
      if (region) {
        var owned = false;
        for (var r = 0; r < scope.length; r++) {
          if (scope[r] === region) { owned = true; break; }
        }
        if (!owned) { return false; }
      }
      for (var i = 0; i < scope.length; i++) {
        var root = scope[i];
        if (!root) { continue; }
        if (el === root) { return true; }
        if (root.contains && root.contains(el)) { return true; }
      }
      return false;
    }

    function scopeOwnsRoot(scope, el) {
      for (var i = 0; i < scope.length; i++) {
        if (scope[i] === el) { return true; }
      }
      return false;
    }

    function regionElement(id, scope) {
      if (!id) { return null; }
      var el = document.getElementById(id);
      if (!el) {
        var escaped = String(id).replace(/["\\]/g, '\\$&');
        el = document.querySelector('[data-component-id="' + escaped + '"]');
      }
      if (!el) { return null; }
      if (scope && !scopeAllows(scope, el)) { return null; }
      return el;
    }

    function replaceElement(id, html, scope) {
      var el = regionElement(id, scope);
      if (!el) {
        log.warn('Element not found: #' + id);
        return;
      }

      var fragment = sanitizeFragment(html, el);
      hoistShardFallback(fragment);

      if (!fragment.firstChild) {
        el.remove();
        log.debug('Removed #' + id);
        return;
      }

      var root = fragment.firstElementChild || null;
      if (!root) {
        var rootKids = fragment.childNodes;
        for (var ri = 0; ri < rootKids.length; ri++) {
          if (rootKids[ri].nodeType === 1) { root = rootKids[ri]; break; }
        }
      }
      if (root && root.id !== id) {
        root.setAttribute('id', id);
        if (!REPLACEMENT_ID_WARNED[id]) {
          REPLACEMENT_ID_WARNED[id] = true;
          log.warn('Replacement for #' + id + ' lacked id="' + id + '" on its root — re-stamped id on the replacement root');
        }
      }

      if (el.hasAttribute && el.hasAttribute('data-component-id')) {
        var anchor = null;
        if (el.nodeType === 1) anchor = el.getAttribute('data-component-id');
        var nt = fragment.firstChild.nodeType;
        var wired = nt === 1 && fragment.firstChild.hasAttribute && fragment.firstChild.hasAttribute('data-component-id');
        if (!wired && anchor && !LOST_ANCHOR_WARNED[anchor]) {
          LOST_ANCHOR_WARNED[anchor] = true;
          log.warn('Patch for #' + id + ' dropped routing anchor data-component-id=' + anchor + ' — its events are no longer routed');
        }
      }

      var savedState = stateRestore.saveInputState(el);

      unobserveIsland(el);
      var oldIslands = el.querySelectorAll ? el.querySelectorAll('[data-webui-island]') : [];
      for (var oi = 0; oi < oldIslands.length; oi++) { unobserveIsland(oldIslands[oi]); }
      if (el.__webuiIslandTimer) { clearTimeout(el.__webuiIslandTimer); el.__webuiIslandTimer = null; }

      el.parentNode.replaceChild(fragment, el);

      stateRestore.restoreInputState(id, savedState);

      log.debug('Replaced #' + id);
    }
    var ATOMIC_TAGS = { CANVAS: 1, VIDEO: 1, AUDIO: 1, IFRAME: 1, OBJECT: 1, EMBED: 1 };
    var BOOL_PROPS = { checked: 1, disabled: 1, readOnly: 1, selected: 1, hidden: 1, open: 1, indeterminate: 1, muted: 1 };
    var NUM_PROPS = { volume: 1, currentTime: 1, scrollTop: 1, scrollLeft: 1 };
    var PROP_NAMES = { value: 1, checked: 1, disabled: 1, readOnly: 1, selected: 1, hidden: 1, open: 1, textContent: 1, scrollTop: 1, scrollLeft: 1, indeterminate: 1, muted: 1, volume: 1, currentTime: 1 };

    function owns(object, key) {
      return Object.prototype.hasOwnProperty.call(object, key);
    }

    function childKey(node) {
      if (node.nodeType !== 1) { return null; }
      if (node.id) { return 'i:' + node.id; }
      var key = node.getAttribute('data-webui-key');
      return key ? 'k:' + key : null;
    }

    function lisKeep(sequence) {
      var count = sequence.length;
      var tails = [];
      var previous = [];
      for (var i = 0; i < count; i++) {
        var low = 0;
        var high = tails.length;
        while (low < high) {
          var mid = (low + high) >> 1;
          if (sequence[tails[mid]] < sequence[i]) { low = mid + 1; } else { high = mid; }
        }
        previous[i] = low > 0 ? tails[low - 1] : -1;
        tails[low] = i;
      }
      var keep = [];
      for (var k = 0; k < count; k++) { keep[k] = false; }
      var at = tails.length ? tails[tails.length - 1] : -1;
      while (at !== -1) { keep[at] = true; at = previous[at]; }
      return keep;
    }

    function reorderChildren(parent, desired) {
      var position = new Map();
      var kids = parent.childNodes;
      var i;
      for (i = 0; i < kids.length; i++) { position.set(kids[i], i); }
      var sequence = [];
      var nodes = [];
      for (i = 0; i < desired.length; i++) {
        var at = position.get(desired[i]);
        if (at === undefined) { continue; }
        sequence.push(at);
        nodes.push(desired[i]);
      }
      var keep = lisKeep(sequence);
      var anchor = null;
      for (i = nodes.length - 1; i >= 0; i--) {
        if (keep[i]) { anchor = nodes[i]; continue; }
        parent.insertBefore(nodes[i], anchor);
        anchor = nodes[i];
      }
    }

    function syncAttributes(target, source) {
      var incoming = Object.create(null);
      var i;
      for (i = 0; i < source.attributes.length; i++) {
        var attribute = source.attributes[i];
        incoming[attribute.name] = attribute.value;
      }
      for (i = target.attributes.length - 1; i >= 0; i--) {
        var name = target.attributes[i].name;
        if (name === 'id' || name === 'data-component-id') { continue; }
        if (!owns(incoming, name)) { target.removeAttribute(name); }
      }
      for (var key in incoming) {
        if (target.getAttribute(key) === incoming[key]) { continue; }
        target.setAttribute(key, incoming[key]);
      }
    }

    function morphChildren(target, source) {
      if (ATOMIC_TAGS[target.tagName]) { return; }
      var keyed = Object.create(null);
      var elements = [];
      var texts = [];
      var current = [];
      var kids = target.childNodes;
      var i;
      for (i = 0; i < kids.length; i++) {
        var kid = kids[i];
        if (kid.nodeType === 1) {
          elements.push(kid);
          current.push(kid);
          var key = childKey(kid);
          if (key) { keyed[key] = kid; }
        } else if (kid.nodeType === 3) {
          texts.push(kid);
          current.push(kid);
        }
      }
      var used = new Set();
      var desired = [];
      var elementAt = 0;
      var textAt = 0;
      var sourceKids = Array.prototype.slice.call(source.childNodes);
      for (i = 0; i < sourceKids.length; i++) {
        var incoming = sourceKids[i];
        if (incoming.nodeType === 3) {
          var text = texts[textAt++];
          if (text && !used.has(text)) { used.add(text); }
          else { text = document.createTextNode(incoming.data); target.appendChild(text); }
          if (text.data !== incoming.data) { text.data = incoming.data; }
          desired.push(text);
          continue;
        }
        if (incoming.nodeType !== 1) { continue; }
        var match = null;
        var incomingKey = childKey(incoming);
        if (incomingKey && keyed[incomingKey] && !used.has(keyed[incomingKey])) { match = keyed[incomingKey]; }
        if (!match) {
          var candidate = elements[elementAt++];
          if (candidate && !used.has(candidate) && candidate.tagName === incoming.tagName) { match = candidate; }
        }
        if (match && match.tagName === incoming.tagName) {
          used.add(match);
          morphInto(match, incoming);
          desired.push(match);
          continue;
        }
        var fresh = incoming.cloneNode(true);
        if (match && match.parentNode === target) {
          used.add(match);
          target.replaceChild(fresh, match);
        } else {
          target.appendChild(fresh);
        }
        desired.push(fresh);
      }
      for (i = 0; i < current.length; i++) {
        if (!used.has(current[i]) && current[i].parentNode === target) { target.removeChild(current[i]); }
      }
      reorderChildren(target, desired);
    }

    function morphInto(target, source) {
      var kind = stateRestore.controlKind(target);
      if (kind === 'contenteditable') {
        var skipEditable = stateRestore.skipsRestore(target);
        var editablePlan = skipEditable ? null : stateRestore.planFor(target, source, kind);
        syncAttributes(target, source);
        if (editablePlan) { stateRestore.applyControl(target, editablePlan); }
        else { stateRestore.applyServerDirect(target, source, kind); }
        return;
      }
      if (kind === 'file') {
        syncAttributes(target, source);
        return;
      }
      var skip = stateRestore.skipsRestore(target);
      var plan = null;
      if (kind && !skip) { plan = stateRestore.planFor(target, source, kind); }
      syncAttributes(target, source);
      if (kind === 'textarea') {
        if (plan) { stateRestore.applyControl(target, plan); }
        else if (kind && skip) { stateRestore.applyServerDirect(target, source, kind); }
        return;
      }
      morphChildren(target, source);
      if (plan) { stateRestore.applyControl(target, plan); }
      else if (kind && skip) { stateRestore.applyServerDirect(target, source, kind); }
    }

    function morphElement(id, html, scope) {
      var el = regionElement(id, scope);
      if (!el) { log.warn('Element not found: #' + id); return null; }
      var fragment = sanitizeFragment(html, el);
      hoistShardFallback(fragment);
      var first = fragment.firstChild;
      if (!first) { el.remove(); log.debug('Removed #' + id); return null; }
      if (first.nodeType !== 1) { el.parentNode.replaceChild(fragment, el); return regionElement(id, scope); }
      if (first.tagName !== el.tagName) { replaceElement(id, html, scope); return regionElement(id, scope); }
      stateRestore.beginMorph(el, first);
      morphInto(el, first);
      stateRestore.endMorph();
      return el;
    }

    function islandMorphInto(el, html) {
      var fragment = sanitizeFragment(html, el);
      hoistShardFallback(fragment);
      var first = fragment.firstChild;
      if (!first) {
        while (el.firstChild) { el.removeChild(el.firstChild); }
        return el;
      }
      if (first.nodeType !== 1) {
        while (el.firstChild) { el.removeChild(el.firstChild); }
        el.appendChild(fragment);
        return el;
      }
      if (first.id && first.id === el.id && first.tagName === el.tagName) {
        stateRestore.beginMorph(el, first);
        morphInto(el, first);
        stateRestore.endMorph();
        return el;
      }
      stateRestore.beginMorph(el, fragment);
      morphChildren(el, fragment);
      stateRestore.endMorph();
      return el;
    }

    function decodeBinaryOps(bytes) {
      if (!bytes || bytes.length < 3 || bytes.length > 1048576 || bytes[0] !== 1) { return null; }
      var count = readU16LE(bytes, 1);
      if (count < 1 || count > 1024) { return null; }
      var at = 3;
      var ops = [];
      function u8() {
        if (at + 1 > bytes.length) { return -1; }
        var value = bytes[at];
        at += 1;
        return value;
      }
      function u16() {
        if (at + 2 > bytes.length) { return -1; }
        var value = readU16LE(bytes, at);
        at += 2;
        return value;
      }
      function u32() {
        if (at + 4 > bytes.length) { return -1; }
        var value = readU32LE(bytes, at);
        at += 4;
        return value;
      }
      function utf8(start, length) {
        try {
          return new TextDecoder('utf-8', { fatal: true }).decode(bytes.subarray(start, start + length));
        } catch (e) {
          return null;
        }
      }
      function string16() {
        var length = u16();
        if (length < 0 || at + length > bytes.length) { return null; }
        var text = utf8(at, length);
        at += length;
        return text;
      }
      function id16() {
        var length = u16();
        if (length <= 0 || length > 256 || at + length > bytes.length) { return null; }
        var text = utf8(at, length);
        at += length;
        return text;
      }
      function string32() {
        var length = u32();
        if (length < 0 || length > 1048576 || at + length > bytes.length) { return null; }
        var text = utf8(at, length);
        at += length;
        return text;
      }
      for (var i = 0; i < count; i++) {
        var code = u8();
        if (code < 0) { return null; }
        var id = id16();
        if (id === null) { return null; }
        var op = { code: code, id: id };
        if (code === 1 || code === 2 || code === 4) {
          op.html = string32();
          if (op.html === null) { return null; }
          if (code === 2) {
            var beforeLength = u16();
            if (beforeLength < 0) { return null; }
            if (beforeLength === 65535) {
              op.before = null;
            } else {
              if (at + beforeLength > bytes.length) { return null; }
              op.before = utf8(at, beforeLength);
              if (op.before === null) { return null; }
              at += beforeLength;
            }
          }
        } else if (code === 3) {
          op.text = string32();
          if (op.text === null) { return null; }
        } else if (code === 5) {
          op.name = string16();
          op.value = string32();
          if (op.name === null || op.value === null || !attrNameValid(op.name)) { return null; }
        } else if (code === 7) {
          op.name = string16();
          op.value = string32();
          if (op.name === null || op.value === null || !styleNameValid(op.name)) { return null; }
        } else if (code === 9) {
          op.name = string16();
          op.value = string32();
          if (op.name === null || op.value === null) { return null; }
        } else if (code === 6) {
          op.name = string16();
          if (op.name === null || !attrNameValid(op.name)) { return null; }
        } else if (code === 8) {
          op.name = string16();
          var force = u8();
          if (op.name === null || force < 0 || force > 2) { return null; }
          op.force = force === 2 ? undefined : force === 1;
        } else if (code === 10) {
          var orderCount = u16();
          if (orderCount < 0 || orderCount > 4096) { return null; }
          op.order = [];
          for (var k = 0; k < orderCount; k++) {
            var childId = id16();
            if (childId === null) { return null; }
            op.order.push(childId);
          }
        } else if (code !== 11) {
          return null;
        }
        ops.push(op);
      }
      if (at !== bytes.length) { return null; }
      return ops;
    }

    function applyBinaryOps(bytes, scope) {
      var ops = decodeBinaryOps(bytes);
      if (!ops) { return { applied: 0, refused: 0, malformed: true }; }
      var applied = 0;
      var refused = 0;
      var changed = [];
      var removedAny = false;
      for (var i = 0; i < ops.length; i++) {
        var op = ops[i];
        var node = null;
        var accepted = false;
        try {
          if (op.code === 1) {
            var target = regionElement(op.id, scope);
            if (target && !(scope && scopeOwnsRoot(scope, target))) { replaceElement(op.id, op.html, scope); accepted = true; node = regionElement(op.id, scope); }
          } else if (op.code === 2) {
            node = appendChildFragment(op.id, op.html, op.before, scope);
            accepted = !!node;
          } else if (op.code === 3) {
            if (regionElement(op.id, scope)) { setTextContent(op.id, op.text, scope); accepted = true; node = regionElement(op.id, scope); }
          } else if (op.code === 4) {
            var morphTarget = regionElement(op.id, scope);
            if (morphTarget && !(scope && scopeOwnsRoot(scope, morphTarget))) { node = morphElement(op.id, op.html, scope); accepted = true; }
          } else if (op.code === 5) {
            node = setAttrOp(op.id, op.name, op.value, scope);
            accepted = !!node;
          } else if (op.code === 6) {
            node = removeAttrOp(op.id, op.name, scope);
            accepted = !!node;
          } else if (op.code === 7) {
            node = setStyleOp(op.id, op.name, op.value, scope);
            accepted = !!node;
          } else if (op.code === 8) {
            node = toggleClassOp(op.id, op.name, op.force, scope);
            accepted = !!node;
          } else if (op.code === 9) {
            node = setPropOp(op.id, op.name, op.value, scope);
            accepted = !!node;
          } else if (op.code === 10) {
            node = reorderOp(op.id, op.order, scope);
            accepted = !!node;
          } else if (op.code === 11) {
            var doomed = regionElement(op.id, scope);
            if (doomed && !(scope && scopeOwnsRoot(scope, doomed))
                && doomed !== document.body && doomed !== document.documentElement) {
              doomed.remove(); accepted = true; removedAny = true;
            }
          }
        } catch (error) {
          accepted = false;
          node = null;
          log.warn('dom_apply op ' + op.code + ' on #' + op.id + ' failed: ' + error);
        }
        if (accepted) { applied++; if (node) { changed.push(node); } }
        else { refused++; }
      }
      if (changed.length || removedAny) { refreshIslandRegions(changed); runHooks(afterPatchHooks, changed); }
      return { applied: applied, refused: refused, malformed: false };
    }

    function surgicalTarget(id, scope) {
      var el = regionElement(id, scope);
      if (!el) { log.warn('Element not found: #' + id); }
      return el;
    }

    function setAttrOp(id, name, value, scope) {
      var el = surgicalTarget(id, scope);
      if (!el) { return null; }
      if (attrNameRefused(el, name)) { log.warn('setAttr refused ' + name + ' on #' + id); return null; }
      if (attrValueRefused(name, value)) { log.warn('setAttr refused an unsafe ' + name + ' on #' + id); return null; }
      el.setAttribute(name, value);
      return el;
    }

    function removeAttrOp(id, name, scope) {
      var el = surgicalTarget(id, scope);
      if (!el) { return null; }
      el.removeAttribute(name);
      return el;
    }

    function setStyleOp(id, name, value, scope) {
      var el = surgicalTarget(id, scope);
      if (!el) { return null; }
      if (STYLE_URL.test(value)) { log.warn('setStyle refused an unsafe url on #' + id); return null; }
      try { el.style.setProperty(name, value); } catch (e) { log.warn('setStyle failed on #' + id + ': ' + e); return null; }
      return el;
    }

    function toggleClassOp(id, name, force, scope) {
      var el = surgicalTarget(id, scope);
      if (!el) { return null; }
      if (/\s/.test(name)) { log.warn('toggleClass refused a whitespace class on #' + id); return null; }
      try {
        if (force === undefined || force === null) { el.classList.toggle(name); }
        else { el.classList.toggle(name, !!force); }
      } catch (e) { log.warn('toggleClass failed on #' + id + ': ' + e); return null; }
      return el;
    }

    function setPropOp(id, name, value, scope) {
      var el = surgicalTarget(id, scope);
      if (!el) { return null; }
      if (!owns(PROP_NAMES, name)) { log.warn('setProp refused property "' + name + '" on #' + id); return null; }
      var next = value;
      if (owns(BOOL_PROPS, name)) { next = !(value === 'false' || value === '0' || value === ''); }
      else if (owns(NUM_PROPS, name)) {
        next = Number(value);
        if (isNaN(next)) { log.warn('setProp refused a non-numeric ' + name + ' on #' + id); return null; }
      } else { next = String(value); }
      try { el[name] = next; } catch (e) { log.warn('setProp failed on #' + id + ': ' + e); return null; }
      return el;
    }

    function reorderOp(id, order, scope) {
      var el = surgicalTarget(id, scope);
      if (!el) { return null; }
      var desired = [];
      for (var i = 0; i < order.length; i++) {
        var child = document.getElementById(order[i]);
        if (!child || child.parentNode !== el) { log.warn('reorder: #' + order[i] + ' is not a child of #' + id + ' \u2014 skipped'); continue; }
        desired.push(child);
      }
      if (desired.length) { reorderChildren(el, desired); }
      return el;
    }

    function removeOp(id) {
      var el = surgicalTarget(id);
      if (!el) { return null; }
      el.remove();
      return null;
    }




    function reset() {
      lastSeq = -1;
      for (var id in pending) {
        if (pending.hasOwnProperty(id) && pending[id].timer) {
          clearTimeout(pending[id].timer);
        }
      }
      pending = {};
      queued = [];
      transitionInFlight = false;
      callbackPending = false;
    }

    function setSettle(ms) {
      settleMs = ms;
    }

    return {
      patch: patch,
      reset: reset,
      setSettle: setSettle,
      sanitize: sanitizeFragment,
      saveState: stateRestore.saveInputState,
      restoreState: stateRestore.restoreInputStateIn,
      morphInto: islandMorphInto,
      binary: applyBinaryOps
    };
  }
  function isSafeUrl(url) {
    return !UNSAFE_PROTOCOLS.test(stripUrlControlChars(url));
  }
  var HTML_BLOCKED_TAGS = { script: 1, style: 1, iframe: 1, object: 1, embed: 1, base: 1, meta: 1, link: 1 };
  var SHARD_LINK = /^\/__assets\/css\.[0-9a-f]{64}$/;
  var URL_ATTRS = ['href', 'src', 'action', 'formaction', 'xlink:href', 'srcset', 'poster', 'background', 'dynsrc'];
  var STYLE_URL = /url\s*\(\s*['"]?\s*(javascript|vbscript):/i;

  function shardLinkAllowed(node) {
    var rel = node.getAttribute('rel');
    var href = node.getAttribute('href');
    if (rel === null || href === null) { return false; }
    if (String(rel).replace(/^[\t\n\f\r ]+|[\t\n\f\r ]+$/g, '').toLowerCase() !== 'stylesheet') { return false; }
    return SHARD_LINK.test(href);
  }

  function tagRefused(node) {
    var tag = String(node.localName || node.tagName || '').toLowerCase();
    if (!Object.prototype.hasOwnProperty.call(HTML_BLOCKED_TAGS, tag)) { return false; }
    if (tag === 'link' && shardLinkAllowed(node)) { return false; }
    return true;
  }

  function attrNameRefused(el, name) {
    var lower = String(name).toLowerCase();
    if (lower === 'srcdoc' || lower === 'ping' || /^on/i.test(lower)) { return true; }
    return lower === 'data' && !!el && String(el.tagName || '').toUpperCase() === 'OBJECT';
  }

  function attrValueRefused(name, value) {
    var lower = String(name).toLowerCase();
    if (lower === 'srcset') { return !srcsetSafe(value); }
    if (URL_ATTRS.indexOf(lower) !== -1) { return !isSafeUrl(value); }
    return lower === 'style' && STYLE_URL.test(String(value));
  }

  function srcsetSafe(value) {
    var candidates = String(value).split(',');
    for (var i = 0; i < candidates.length; i++) {
      var candidate = candidates[i].replace(/^[\t\n\f\r ]+|[\t\n\f\r ]+$/g, '');
      if (!candidate) { continue; }
      var parts = candidate.split(/[\t\n\f\r ]+/);
      if (!parts[0] || !isSafeUrl(parts[0])) { return false; }
    }
    return true;
  }

  function attrNameValid(name) {
    return typeof name === 'string' && /^[-A-Za-z_:][A-Za-z0-9_.:-]*$/.test(name);
  }

  function styleNameValid(name) {
    return typeof name === 'string' && /^[A-Za-z_-][A-Za-z0-9_-]*$/.test(name) && /[A-Za-z_]/.test(name);
  }


  var UNSAFE_PROTOCOLS = /^(javascript|data|vbscript):/i;

  function stripUrlControlChars(url) {
    return String(url).replace(/[\u0000-\u001F\u007F]/g, '').replace(/^ +| +$/g, '');
  }


  function createRouter(log) {
    var lastReportedRoute = location.pathname + location.search;
    var sendNavigateImpl = null;

    function attachTransport(sendNavigateFn) { sendNavigateImpl = sendNavigateFn; }

    function navigate(url, replace) {
      if (!url) { return; }
      var clean = stripUrlControlChars(url);
      if (!isSafeUrl(clean)) { log.warn('Router.navigate: blocked unsafe URL'); return; }
      var target;
      try { target = new URL(clean, location.href); }
      catch (e) { return; }
      if (target.origin !== location.origin) {
        if (replace) { location.replace(target.href); } else { location.assign(target.href); }
        return;
      }
      var route = target.pathname + target.search;
      try {
        if (replace) { history.replaceState(null, '', route); } else { history.pushState(null, '', route); }
      } catch (e) { return; }
      lastReportedRoute = route;
      if (sendNavigateImpl) { sendNavigateImpl(route, !!replace); }
    }

    function syncFromLocation() {
      var route = location.pathname + location.search;
      if (route === lastReportedRoute) { return; }
      lastReportedRoute = route;
      if (sendNavigateImpl) { sendNavigateImpl(route, false); }
    }

    function interceptLink(event) {
      if (!event || event.type !== 'click' || event.defaultPrevented) { return false; }
      if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return false; }
      var link = event.target && event.target.closest ? event.target.closest('a[href]') : null;
      if (!link) { return false; }
      if (link.hasAttribute('download')) { return false; }
      var target = link.getAttribute('target');
      if (target && target !== '_self') { return false; }
      var href = link.getAttribute('href');
      if (!href || href.charAt(0) === '#') { return false; }
      var clean = stripUrlControlChars(href);
      if (!isSafeUrl(clean)) { return false; }
      var resolved;
      try { resolved = new URL(clean, location.href); }
      catch (e) { return false; }
      if (resolved.origin !== location.origin) { return false; }
      if (resolved.protocol !== 'http:' && resolved.protocol !== 'https:') { return false; }
      event.preventDefault();
      navigate(resolved.href, false);
      return true;
    }

    function redirect(url, replace) {
      if (!url) return;
      var clean = stripUrlControlChars(url);
      if (!isSafeUrl(clean)) { log.warn('Router.redirect: blocked unsafe URL'); return; }
      if (replace) location.replace(clean);
      else location.href = clean;
    }

    function reload() { location.reload(); }

    return {
      navigate: navigate, syncFromLocation: syncFromLocation, interceptLink: interceptLink,
      attachTransport: attachTransport, redirect: redirect, reload: reload,
    };
  }

  function createStateStore(log) {
    var store = Object.create(null);
    var subscribers = Object.create(null);

    var PROTO_DENY = ['__proto__', 'constructor', 'prototype'];

    function isSafeKey(key) {
      return PROTO_DENY.indexOf(key) === -1;
    }

    function get(path) {
      if (!path) return undefined;
      var parts = path.split('.');
      var current = store;
      for (var i = 0; i < parts.length; i++) {
        if (current === undefined || current === null) return undefined;
        if (!isSafeKey(parts[i])) return undefined;
        current = current[parts[i]];
      }
      return current;
    }

    function set(path, value) {
      if (!path) return;
      var parts = path.split('.');

      for (var i = 0; i < parts.length; i++) {
        if (!isSafeKey(parts[i])) {
          log.warn('State.set: denied key "' + parts[i] + '" in path "' + path + '"');
          return;
        }
      }
      var current = store;
      for (var i = 0; i < parts.length - 1; i++) {
        if (!current[parts[i]] || typeof current[parts[i]] !== 'object') {
          current[parts[i]] = {};
        }
        current = current[parts[i]];
      }
      current[parts[parts.length - 1]] = value;
      notify(path, value);
    }

    function subscribe(path, callback) {
      if (!path || typeof callback !== 'function') return function () {};
      if (!subscribers[path]) subscribers[path] = [];
      subscribers[path].push(callback);
      return function () {
        var subs = subscribers[path];
        if (subs) {
          var idx = subs.indexOf(callback);
          if (idx !== -1) subs.splice(idx, 1);
        }
      };
    }

    function notify(path, value) {
      var subs = subscribers[path];
      if (subs) {

        var copy = subs.slice();
        for (var i = 0; i < copy.length; i++) {
          try { copy[i](value, path); } catch (e) { log.error('State subscriber error: ' + e.message); }
        }
      }
    }

    function clear() { store = Object.create(null); subscribers = Object.create(null); }

    return { get: get, set: set, subscribe: subscribe, clear: clear };
  }

  function createMessageDispatcher(log, fragmentPatcher, stateStore, router, config) {
    return function handleMessage(msg) {
      if (!msg || !msg.type) {
        log.warn('Received message without type');
        return;
      }

      switch (msg.type) {
        case 'update':
          fragmentPatcher.patch(msg.fragments, msg.seq);
          break;

        case 'navigate':
          router.navigate(msg.url, msg.replace === true);
          break;

        case 'redirect':
          router.redirect(msg.url, msg.replace === true);
          break;

        case 'state':
          if (msg.path) stateStore.set(msg.path, msg.value);
          break;

        case 'reload':
          router.reload();
          break;

        case 'error':
          log.error('Server error [' + (msg.code || 'UNKNOWN') + ']: ' + (msg.message || 'No message'));
          break;

        case 'pong': break;

        case 'token':
          if (msg.token) config.renderToken = msg.token;
          break;

        default:
          dispatchEvent(msg.type, msg);
          break;
      }
    };
  }
  function installStateBindings(stateStore) {
    function bindValue(value) {
      if (value === undefined || value === null) { return ''; }
      return String(value);
    }

    function bindTruth(value) {
      return !(value === undefined || value === null || value === false || value === 0 || value === '' || value === '0' || value === 'false');
    }

    function applyBinding(el, kind, name, value) {
      if (kind === 'text') {
        var text = bindValue(value);
        if (el.textContent !== text) { el.textContent = text; }
        return;
      }
      if (kind === 'attr') {
        var attribute = bindValue(value);
        if (attrNameRefused(el, name) || attrValueRefused(name, attribute)) { return; }
        if (!attribute) { el.removeAttribute(name); return; }
        if (el.getAttribute(name) !== attribute) { el.setAttribute(name, attribute); }
        return;
      }
      if (kind === 'class') {
        try { el.classList.toggle(name, bindTruth(value)); } catch (e) { }
        return;
      }
      var css = bindValue(value);
      if (STYLE_URL.test(css)) { css = ''; }
      try {
        if (!css) { el.style.removeProperty(name); }
        else { el.style.setProperty(name, css); }
      } catch (e) { }
    }

    function bindPairs(spec, kind) {
      var pairs = [];
      var parts = String(spec || '').split(',');
      for (var i = 0; i < parts.length; i++) {
        var part = parts[i].replace(/^ +| +$/g, '');
        if (!part) { continue; }
        if (kind === 'text') { pairs.push(['', part]); continue; }
        var colon = part.indexOf(':');
        if (colon <= 0) { continue; }
        var name = part.slice(0, colon).replace(/^ +| +$/g, '');
        var path = part.slice(colon + 1).replace(/^ +| +$/g, '');
        if (!name || !path) { continue; }
        pairs.push([name, path]);
      }
      return pairs;
    }

    function bindingWriter(el, kind, name) {
      return function (value) { applyBinding(el, kind, name, value); };
    }

    function bindState(el, kind) {
      var pairs = bindPairs(el.getAttribute('data-bind-' + kind), kind);
      if (!pairs.length) { return; }
      var marks = el.__webuiBindings || (el.__webuiBindings = Object.create(null));
      for (var i = 0; i < pairs.length; i++) {
        var name = pairs[i][0];
        var path = pairs[i][1];
        var key = kind + '|' + name + '|' + path;
        if (!marks[key]) { marks[key] = stateStore.subscribe(path, bindingWriter(el, kind, name)); }
        applyBinding(el, kind, name, stateStore.get(path));
      }
    }

    BEHAVIORS['data-bind-text'] = function (el) { bindState(el, 'text'); };
    BEHAVIORS['data-bind-attr'] = function (el) { bindState(el, 'attr'); };
    BEHAVIORS['data-bind-class'] = function (el) { bindState(el, 'class'); };
    BEHAVIORS['data-bind-style'] = function (el) { bindState(el, 'style'); };
  }

    function platformIsMac(hint) {
      if (typeof hint === 'string' && hint) {
        var h = hint.toLowerCase();
        return h === 'macos' || h === 'mac' || h === 'darwin' || h === 'macintel';
      }
      try {
        if (navigator.userAgentData && typeof navigator.userAgentData.platform === 'string') {
          return /mac/i.test(navigator.userAgentData.platform);
        }
      } catch (e) { }
      try { return /mac/i.test(navigator.platform || ''); } catch (e) { return false; }
    }

    function keymapMods(names, mac) {
      var set = { shift: false, control: false, option: false, command: false };
      for (var i = 0; i < names.length; i++) {
        var name = names[i];
        if (name === 'primary' || name === 'mod') { set[mac ? 'command' : 'control'] = true; }
        else if (name === 'shift') { set.shift = true; }
        else if (name === 'control' || name === 'ctrl') { set.control = true; }
        else if (name === 'option' || name === 'alt') { set.option = true; }
        else if (name === 'command' || name === 'meta' || name === 'cmd') { set.command = true; }
      }
      return set;
    }

    function keymapMatch(event, config) {
      var table = config && config.keymap;
      if (!table || !table.length) { return null; }
      if (event.isComposing || event.keyCode === 229) { return null; }
      if (event.defaultPrevented) { return null; }
      if (event.target && event.target.closest && event.target.closest('[data-webui-island]')) { return null; }
      var t = event.target;
      var tag = t && t.tagName ? String(t.tagName).toUpperCase() : '';
      var editable = tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' ||
        !!(t && (t.isContentEditable || (t.closest && t.closest('[contenteditable]'))));
      var mac = platformIsMac(config.platform);
      var pressed = {
        shift: !!event.shiftKey,
        control: !!event.ctrlKey,
        option: !!event.altKey,
        command: !!event.metaKey,
      };
      for (var i = 0; i < table.length; i++) {
        var binding = table[i];
        if (!binding) { continue; }
        if (editable && binding.ignoresEditable !== true) { continue; }
        var want = keymapMods(binding.mods || [], mac);
        if (want.shift !== pressed.shift || want.control !== pressed.control ||
            want.option !== pressed.option || want.command !== pressed.command) { continue; }
        if (binding.code) {
          if (event.code !== binding.code) { continue; }
        } else if (binding.key) {
          var typed = String(event.key || '');
          var expected = String(binding.key);
          if (typed.length === 1 && expected.length === 1) {
            if (typed.toLowerCase() !== expected.toLowerCase()) { continue; }
          } else if (typed !== expected) {
            continue;
          }
        } else {
          continue;
        }
        return binding;
      }
      return null;
    }

  function dispatchEvent(name, detail) {
    try {
      document.dispatchEvent(new CustomEvent(name, { detail: detail }));
    } catch (e) {  }
  }

  var instance = null;

  function createBehaviors(log, stateStore, sendEvent) {
    var followMemo = {};
    var scrollMemo = {};
    var openMemo = {};
    var focusMemo = null;
    var openerMemo = {};
    var removalMemo = null;
    var mounted = false;

    installStateBindings(stateStore);

    function warn(name, el, e) {
      log.warn('behavior ' + name + ' failed on ' + (el.id ? '#' + el.id : el.tagName) + ': ' + e);
    }

    function bind(el, name, fn) {
      var marks = el.__webuiBound || (el.__webuiBound = {});
      if (marks[name]) { return; }
      marks[name] = true;
      try { fn(el); } catch (e) { warn(name, el, e); }
    }

    function each(root, name) {
      var out = [];
      if (!root || (root.nodeType !== 1 && root.nodeType !== 9)) { return out; }
      if (root.nodeType === 1 && root.hasAttribute(name)) { out.push(root); }
      var list = root.querySelectorAll('[' + name + ']');
      for (var i = 0; i < list.length; i++) { out.push(list[i]); }
      return out;
    }

    function applyOne(el, name) {
      if (el.closest && el.closest('[data-webui-island]')) { return; }
      bind(el, name, BEHAVIORS[name]);
    }

    function applyAll(root) {
      for (var name in BEHAVIORS) {
        if (!BEHAVIORS.hasOwnProperty(name)) { continue; }
        var els = each(root, name);
        for (var i = 0; i < els.length; i++) { applyOne(els[i], name); }
      }
    }

    function nativeLayerOpen() {
      try { return !!document.querySelector(':popover-open'); } catch (e) { return false; }
    }

    function followReverse(el) {
      try {
        var style = window.getComputedStyle ? window.getComputedStyle(el) : null;
        return !!style && style.flexDirection === 'column-reverse';
      } catch (e) { return false; }
    }

    function gap(el) {
      if (followReverse(el)) { return -el.scrollTop; }
      return el.scrollHeight - el.scrollTop - el.clientHeight;
    }

    function scrollToBottom(el) {
      if (followReverse(el)) { el.scrollTop = 0; }
      else { el.scrollTop = el.scrollHeight; }
    }



    BEHAVIORS['data-follow'] = function (el) {
      if (el.getAttribute('data-follow') === 'off') { return; }
      var id = el.id;
      el.addEventListener('scroll', function () {
        if (gap(el) <= 24) { el.removeAttribute('data-follow-state'); }
        else { el.setAttribute('data-follow-state', 'away'); }
      }, { passive: true });
      if (!id) { return; }
      var memo = followMemo[id];
      if (memo === undefined) {
        followMemo[id] = gap(el) <= 24;
        if (followMemo[id]) { scrollToBottom(el); }
        return;
      }
      if (memo) { scrollToBottom(el); }
      else { el.setAttribute('data-follow-state', 'away'); }
    };

    BEHAVIORS['data-reading-keys'] = function (el) {
      el.addEventListener('keydown', function (e) {
        if (!el.contains(document.activeElement)) { return; }
        var handled = true;
        if (e.key === 'ArrowUp') { el.scrollTop = Math.max(0, el.scrollTop - 40); }
        else if (e.key === 'PageUp') { el.scrollTop = Math.max(0, el.scrollTop - el.clientHeight); }
        else if (e.key === 'Home') { el.scrollTop = 0; }
        else if (e.key === 'End') { el.scrollTop = el.scrollHeight; }
        else if (e.key === 'Escape') {
          if (nativeLayerOpen()) { return; }
          el.scrollTop = el.scrollHeight;
        } else { handled = false; }
        if (handled) { e.preventDefault(); }
      });
    };

    BEHAVIORS['data-scroll-key'] = function (el) {
      var key = el.getAttribute('data-scroll-key');
      if (!key) { return; }
      el.addEventListener('scroll', function () { scrollMemo[key] = { top: el.scrollTop, html: el.innerHTML }; }, { passive: true });
      var saved = scrollMemo[key];
      if (saved !== undefined) {
        if (typeof saved === 'number') { el.scrollTop = saved; }
        else if (saved.html === el.innerHTML) { el.scrollTop = saved.top; }
      }
    };

    BEHAVIORS['data-scroll-to'] = function (el) {
      el.addEventListener('click', function (e) {
        var id = el.getAttribute('data-scroll-to') || '';
        if (!id) {
          e.preventDefault();
          try { window.scrollTo({ top: 0, behavior: 'smooth' }); }
          catch (err) { window.scrollTo(0, 0); }
          return;
        }
        var target = document.getElementById(id);
        if (!target) { return; }
        e.preventDefault();
        try { target.scrollIntoView({ behavior: 'smooth', block: 'start' }); }
        catch (err) { target.scrollIntoView(); }
        target.setAttribute('data-scroll-flash', '');
        if (target.__webuiFlash) { clearTimeout(target.__webuiFlash); }
        target.__webuiFlash = setTimeout(function () {
          target.removeAttribute('data-scroll-flash');
          target.__webuiFlash = null;
        }, 1400);
      });
    };

    function noteOpener(target) {
      var el = target && target.closest ? target.closest('[data-focus-return]') : null;
      if (!el || !el.id) { return; }
      openerMemo[el.id] = el.getAttribute('data-focus-return') || el.id;
    }

    function onOpenerClick(e) { noteOpener(e.target); }

    function onOpenerKey(e) {
      var k = e.key;
      if (k !== 'Enter' && k !== ' ' && k !== 'Spacebar') { return; }
      noteOpener(e.target);
    }

    BEHAVIORS['data-dialog'] = function (el) {
      if (el.tagName !== 'DIALOG') { return; }
      if (dialogBridge) { dialogBridge.bind(el); }
    };

    BEHAVIORS['data-key-activate'] = function (el) {
      var tag = el.tagName;
      if (tag === 'BUTTON' || tag === 'INPUT' || tag === 'A') { return; }
      el.addEventListener('keydown', function (e) {
        if (e.isComposing || e.keyCode === 229) { return; }
        var key = e.key;
        if (key !== 'Enter' && key !== ' ' && key !== 'Spacebar') { return; }
        if (e.defaultPrevented) { return; }
        e.preventDefault();
        if (typeof el.click === 'function') { el.click(); }
      });
    };

    BEHAVIORS['data-submit-on-enter'] = function (el) {
      el.addEventListener('keydown', function (e) {
        if (e.isComposing || e.keyCode === 229) { return; }
        if (e.key !== 'Enter') { return; }
        if (el.getAttribute('data-prevent-enter') === 'false') { return; }
        var mode = el.getAttribute('data-submit-on-enter') || '';
        var submit = false;
        if (mode === 'plain') { submit = !e.shiftKey; }
        else if (mode === 'meta') { submit = e.metaKey || e.ctrlKey; }
        else { submit = !e.shiftKey && el.tagName !== 'TEXTAREA'; }
        if (!submit) { return; }
        var form = el.form || (el.closest ? el.closest('form') : null);
        if (!form) { return; }
        e.preventDefault();
        if (typeof form.requestSubmit === 'function') { form.requestSubmit(); }
        else { form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true })); }
      });
    };

    function toastDeclaredEvent(el) {
      var nodes = [el];
      var inner = el.querySelectorAll ? el.querySelectorAll('[data-component-id]') : [];
      for (var i = 0; i < inner.length; i++) { nodes.push(inner[i]); }
      for (var j = 0; j < nodes.length; j++) {
        var node = nodes[j];
        if (!node.hasAttribute('data-component-id')) { continue; }
        if (node.hasAttribute('data-events')) {
          var parts = (node.getAttribute('data-events') || '').split(',');
          for (var k = 0; k < parts.length; k++) {
            var name = parts[k].replace(/^\s+|\s+$/g, '');
            if (name) { return { component: node.getAttribute('data-component-id'), event: name }; }
          }
          continue;
        }
        var single = node.getAttribute('data-event');
        if (single) { return { component: node.getAttribute('data-component-id'), event: single }; }
      }
      return null;
    }

    function fireDismissControl(el) {
      var control = el.querySelector ? el.querySelector('button[data-dismiss], a[data-dismiss], [role=button][data-dismiss]') : null;
      var target = control || el;
      target.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
    }

    BEHAVIORS['data-toast-expire'] = function (el) {
      if (el.__webuiExpire) { clearTimeout(el.__webuiExpire); el.__webuiExpire = null; }
      var ms = parseInt(el.getAttribute('data-toast-expire') || '', 10);
      if (!(ms > 0)) { return; }
      el.__webuiExpire = setTimeout(function () {
        el.__webuiExpire = null;
        if (!el.isConnected) { return; }
        var spec = toastDeclaredEvent(el);
        if (spec && typeof sendEvent === 'function') {
          var targetId = el.id || '';
          sendEvent(spec.component, spec.event, targetId ? { targetId: targetId } : {});
        } else {
          fireDismissControl(el);
        }
        if (el.isConnected && el.parentNode) { el.parentNode.removeChild(el); }
      }, ms);
    };

    BEHAVIORS['data-focus-on-appear'] = function (el) {
      if (el.hasAttribute('data-focus-into')) { return; }
      if (!el.isConnected || typeof el.focus !== 'function') { return; }
      var live = document.activeElement;
      if (live && (live === el || (el.contains && el.contains(live)))) { return; }
      var modal = el.querySelector ? el.querySelector('dialog[open]') : null;
      if (modal && modal.contains(live)) { return; }
      var owner = live && live.closest ? live.closest('dialog[open]') : null;
      if (owner && owner !== el && !(el.contains && el.contains(owner))) { return; }
      if (live && live !== document.body && live !== document.documentElement) {
        var tag = live.tagName;
        var editing = tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' ||
          !!(live.isContentEditable || (live.closest && live.closest('[contenteditable]')));
        if (editing) { return; }
      }
      try { el.focus({ preventScroll: true }); } catch (e) { }
      if (typeof el.setSelectionRange !== 'function') { return; }
      var at = String(el.value || '').length;
      try { el.setSelectionRange(at, at); } catch (e2) { }
    };


    BEHAVIORS['data-preserve-open'] = function (el) {
      if (el.tagName !== 'DETAILS' || !el.id) { return; }
      if (openMemo[el.id] !== undefined) { el.open = openMemo[el.id]; }
    };

    var dragItem = null;
    var dndItem = null;
    var dndGroup = '';
    var dndTarget = null;
    var dndLine = null;

    function reorderDeclaredEvent(el) {
      if (!el || !el.hasAttribute || !el.hasAttribute('data-component-id')) { return null; }
      var single = el.getAttribute('data-event');
      if (single) { return { component: el.getAttribute('data-component-id'), event: single }; }
      var parts = (el.getAttribute('data-events') || '').split(',');
      for (var i = 0; i < parts.length; i++) {
        var name = parts[i].replace(/^\s+|\s+$/g, '');
        if (name) { return { component: el.getAttribute('data-component-id'), event: name }; }
      }
      return null;
    }

    function reorderChildrenIDs(el) {
      var ids = [];
      for (var i = 0; i < el.children.length; i++) {
        if (el.children[i].nodeType === 1 && el.children[i].id) { ids.push(el.children[i].id); }
      }
      return ids;
    }

    function reorderCardsMap(board) {
      var map = {};
      var bodies = board.querySelectorAll ? board.querySelectorAll('[data-drop-input]') : [];
      for (var i = 0; i < bodies.length; i++) {
        var body = bodies[i];
        if (!body.id) { continue; }
        map[body.id] = reorderChildrenIDs(body);
      }
      return map;
    }

    function reorderSync(board, writeOrder, writeCards) {
      if (!board) { return; }
      var orderIDs = reorderChildrenIDs(board);
      var cardsMap = reorderCardsMap(board);
      if (writeOrder) {
        var orderInput = document.getElementById(board.getAttribute('data-reorder') || '');
        if (orderInput) {
          orderInput.value = orderIDs.join(',');
          orderInput.dispatchEvent(new Event('change', { bubbles: true }));
        }
      }
      if (writeCards) {
        var first = board.querySelector ? board.querySelector('[data-drop-input]') : null;
        var cardsInput = first ? document.getElementById(first.getAttribute('data-drop-input') || '') : null;
        if (cardsInput) {
          cardsInput.value = JSON.stringify(cardsMap);
          cardsInput.dispatchEvent(new Event('change', { bubbles: true }));
        }
      }
      var spec = reorderDeclaredEvent(board);
      if (spec && typeof sendEvent === 'function') {
        sendEvent(spec.component, spec.event, { order: orderIDs, cards: cardsMap });
      }
    }

    BEHAVIORS['data-reorder'] = function (el) {
      function mark() {
        for (var i = 0; i < el.children.length; i++) {
          if (el.children[i].id) { el.children[i].draggable = true; }
        }
      }
      mark();
      el.addEventListener('dragstart', function (e) {
        var item = e.target.closest ? e.target.closest('[id]') : null;
        if (item && item.parentNode === el) { dragItem = item; }
      });
      el.addEventListener('dragend', function () { dragItem = null; });
      el.addEventListener('dragover', function (e) { if (dragItem) { e.preventDefault(); } });
      el.addEventListener('drop', function (e) {
        if (!dragItem) { return; }
        e.preventDefault();
        var over = e.target.closest ? e.target.closest('[id]') : null;
        if (!over || over.parentNode !== el) { over = null; }
        if (over === dragItem) { over = null; }
        if (over) {
          var box = over.getBoundingClientRect();
          el.insertBefore(dragItem, e.clientY > box.top + box.height / 2 ? over.nextSibling : over);
        } else {
          el.appendChild(dragItem);
        }
        dragItem = null;
        mark();
        reorderSync(el, true, true);
      });
    };

    function dndLineRemove() {
      if (dndLine && dndLine.parentNode) { dndLine.parentNode.removeChild(dndLine); }
      dndLine = null;
    }

    function dndClear() {
      if (dndItem) { dndItem.removeAttribute('data-dragging'); }
      if (dndTarget) { dndTarget.removeAttribute('data-drop-active'); }
      dndLineRemove();
      dndItem = null;
      dndGroup = '';
      dndTarget = null;
    }

    function dndPlaceLine(target, y) {
      var kids = target.children;
      var ref = null;
      var last = null;
      for (var i = 0; i < kids.length; i++) {
        var kid = kids[i];
        if (!kid.id || kid === dndItem) { continue; }
        if (kid.getClientRects().length === 0) { continue; }
        var box = kid.getBoundingClientRect();
        if (!ref && y < box.top + box.height / 2) { ref = kid; }
        last = kid;
      }
      var lineY;
      if (ref) { lineY = ref.getBoundingClientRect().top; }
      else if (last) { lineY = last.getBoundingClientRect().bottom; }
      else { lineY = target.getBoundingClientRect().top; }
      var host = target.getBoundingClientRect();
      if (!dndLine) {
        dndLine = document.createElement('div');
        dndLine.className = 'webui-drop-line';
        dndLine.style.position = 'fixed';
        dndLine.style.height = '2px';
        dndLine.style.zIndex = '2147483647';
        dndLine.style.pointerEvents = 'none';
        dndLine.style.background = 'var(--accent, #4f8cff)';
        dndLine.style.borderRadius = '1px';
        document.body.appendChild(dndLine);
      }
      dndLine.style.left = host.left + 'px';
      dndLine.style.width = host.width + 'px';
      dndLine.style.top = lineY + 'px';
      return ref;
    }

    function dndOnDragStart(e) {
      var target = e.target;
      if (!target || !target.closest) { return; }
      var source = target.closest('[data-drag-source]');
      if (!source) { return; }
      var node = target;
      while (node && node.parentNode !== source) { node = node.parentNode; }
      if (!node || node === source || !node.id) { return; }
      dndItem = node;
      dndGroup = source.getAttribute('data-drag-source') || '';
      node.setAttribute('data-dragging', '');
      if (e.dataTransfer) {
        try {
          e.dataTransfer.setData('application/x-webui-drag', JSON.stringify({ group: dndGroup, id: node.id }));
          e.dataTransfer.setData('text/plain', node.id);
          e.dataTransfer.effectAllowed = 'move';
        } catch (err) { }
      }
    }

    function dndOnDragOver(e) {
      if (!dndItem) { return; }
      var target = e.target && e.target.closest ? e.target.closest('[data-drop-target]') : null;
      if (!target || target.getAttribute('data-drop-target') !== dndGroup) {
        dndLineRemove();
        if (dndTarget) { dndTarget.removeAttribute('data-drop-active'); dndTarget = null; }
        return;
      }
      e.preventDefault();
      if (e.dataTransfer) { e.dataTransfer.dropEffect = 'move'; }
      if (dndTarget !== target) {
        if (dndTarget) { dndTarget.removeAttribute('data-drop-active'); }
        dndTarget = target;
        target.setAttribute('data-drop-active', '');
      }
      dndPlaceLine(target, e.clientY);
    }

    function dndOnDragLeave(e) {
      if (!dndItem || !dndTarget) { return; }
      var target = e.target && e.target.closest ? e.target.closest('[data-drop-target]') : null;
      if (!target || target !== dndTarget) { return; }
      if (e.relatedTarget && target.contains(e.relatedTarget)) { return; }
      dndLineRemove();
      target.removeAttribute('data-drop-active');
      dndTarget = null;
    }

    function dndOnDrop(e) {
      if (!dndItem) { return; }
      var target = e.target && e.target.closest ? e.target.closest('[data-drop-target]') : null;
      if (!target || target.getAttribute('data-drop-target') !== dndGroup) { dndClear(); return; }
      e.preventDefault();
      var ref = dndPlaceLine(target, e.clientY);
      var moved = dndItem;
      if (ref) { target.insertBefore(moved, ref); }
      else { target.appendChild(moved); }
      dndClear();
      var board = target.closest ? target.closest('[data-reorder]') : null;
      if (board) {
        reorderSync(board, true, true);
        return;
      }
      var inputID = target.getAttribute('data-drop-input') || '';
      if (!inputID) { return; }
      var input = document.getElementById(inputID);
      if (!input) { return; }
      var group = target.getAttribute('data-drop-target') || '';
      var map = {};
      var containers = document.querySelectorAll('[data-drop-target]');
      for (var i = 0; i < containers.length; i++) {
        var box = containers[i];
        if (box.getAttribute('data-drop-target') !== group || !box.id) { continue; }
        map[box.id] = reorderChildrenIDs(box);
      }
      input.value = JSON.stringify(map);
      input.dispatchEvent(new Event('change', { bubbles: true }));
    }

    function dndOnDragEnd() { dndClear(); }

    BEHAVIORS['data-drag-source'] = function (el) {
      for (var i = 0; i < el.children.length; i++) {
        if (el.children[i].id) { el.children[i].draggable = true; }
      }
    };



    function syncFollow() {
      var list = document.querySelectorAll('[data-follow]');
      for (var i = 0; i < list.length; i++) {
        var el = list[i];
        var id = el.id;
        if (!id || el.getAttribute('data-follow') === 'off') { continue; }
        if (el.closest && el.closest('[data-webui-island]')) { continue; }
        if (followMemo[id] === true) {
          scrollToBottom(el);
          el.removeAttribute('data-follow-state');
        } else if (followMemo[id] === false) {
          el.setAttribute('data-follow-state', 'away');
        }
      }
    }

    function capture(fragments) {
      var replaced = false;
      for (var i = 0; i < fragments.length; i++) {
        var op = fragments[i] && fragments[i].op;
        if (op === undefined || op === null || op === 'replace' || op === 'morph' || op === 'remove') { replaced = true; }
      }
      var list = document.querySelectorAll('[data-follow]');
      for (var a = 0; a < list.length; a++) {
        if (list[a].id) { followMemo[list[a].id] = gap(list[a]) <= 24; }
      }
      if (!replaced) { return; }
      list = document.querySelectorAll('[data-scroll-key]');
      for (var b = 0; b < list.length; b++) {
        var key = list[b].getAttribute('data-scroll-key');
        if (key) { scrollMemo[key] = { top: list[b].scrollTop, html: list[b].innerHTML }; }
      }
      list = document.querySelectorAll('details[data-preserve-open]');
      for (var c = 0; c < list.length; c++) {
        if (list[c].id) { openMemo[list[c].id] = !!list[c].open; }
      }
      var active = document.activeElement;
      var decl = active && active.closest ? active.closest('[data-focus-return]') : null;
      focusMemo = decl ? { active: active, target: decl.getAttribute('data-focus-return') || decl.id } : null;
      removalMemo = [];
      var holders = document.querySelectorAll('[data-focus-return]');
      for (var r = 0; r < holders.length; r++) {
        if (holders[r].id) { removalMemo.push(holders[r].id); }
      }
    }

    function restoreRemovedOpener() {
      var recorded = removalMemo;
      removalMemo = null;
      if (!recorded) { return; }
      var active = document.activeElement;
      if (active && active !== document.body && active !== document.documentElement && active.isConnected) { return; }
      for (var i = 0; i < recorded.length; i++) {
        var id = recorded[i];
        if (document.getElementById(id)) { continue; }
        var opener = openerMemo[id];
        if (!opener) { continue; }
        var target = document.getElementById(opener);
        if (!target || typeof target.focus !== 'function') { continue; }
        try { target.focus(); } catch (e) { }
      }
    }

    function restore(nodes) {
      for (var i = 0; i < nodes.length; i++) { applyAll(nodes[i]); }
      syncFollow();
      restoreRemovedOpener();
      var memo = focusMemo;
      focusMemo = null;
      if (!memo || !memo.target) { return; }
      if (memo.active && memo.active.isConnected) { return; }
      var target = document.getElementById(memo.target);
      if (target && target.focus) { try { target.focus(); } catch (e) { } }
    }

    function mount() {
      if (mounted) { return; }
      mounted = true;
      document.addEventListener('click', onOpenerClick, true);
      document.addEventListener('keydown', onOpenerKey, true);
      document.addEventListener('dragstart', dndOnDragStart, true);
      document.addEventListener('dragover', dndOnDragOver, false);
      document.addEventListener('dragleave', dndOnDragLeave, false);
      document.addEventListener('drop', dndOnDrop, false);
      document.addEventListener('dragend', dndOnDragEnd, true);
    }

    function destroy() {
      if (mounted) {
        document.removeEventListener('click', onOpenerClick, true);
        document.removeEventListener('keydown', onOpenerKey, true);
        document.removeEventListener('dragstart', dndOnDragStart, true);
        document.removeEventListener('dragover', dndOnDragOver, false);
        document.removeEventListener('dragleave', dndOnDragLeave, false);
        document.removeEventListener('drop', dndOnDrop, false);
        document.removeEventListener('dragend', dndOnDragEnd, true);
      }
      mounted = false;
      dndClear();
      dragItem = null;
      followMemo = {};
      scrollMemo = {};
      openMemo = {};
      focusMemo = null;
      openerMemo = {};
      removalMemo = null;
    }

    return {
      mount: mount,
      apply: applyAll,
      capture: capture,
      restore: restore,
      escape: function () { },
      destroy: destroy,
    };
  }


  return {
    init: init,
    destroy: destroy,
    perfTier: PERF_TIER,




    on: {
      afterPatch: function (fn) { return addHook(afterPatchHooks, fn); },
      ready: function (fn) { return addHook(readyHooks, fn); },
    },

    sanitize: function (html, el) {
      if (!instance) { return null; }
      return instance.fragmentPatcher.sanitize(html, el);
    },

    _reset: function () { instance = null; },
    _getInstance: function () { return instance; },
  };
})();

(function () {
  var meta = document.querySelector('meta[name="webui-config"]');
  if (!meta) return;
  var raw = meta.getAttribute('content');
  if (!raw) return;
  var cfg;
  try { cfg = JSON.parse(raw); } catch (e) { return; }
  window.WebUIEngine.init(cfg);
})();
