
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
