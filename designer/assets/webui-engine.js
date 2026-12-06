
window.WebUIEngine = (function () {
  'use strict';

  var PERF_TIER = (function () {
    var memory = typeof navigator.deviceMemory === 'number' ? navigator.deviceMemory : null;
    var cores = typeof navigator.hardwareConcurrency === 'number' ? navigator.hardwareConcurrency : null;
    var constrained = (memory !== null && memory <= 2) || (cores !== null && cores <= 4);
    return constrained ? 'constrained' : 'full';
  })();
  try { document.documentElement.setAttribute('data-perf-tier', PERF_TIER); } catch (e) { }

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
  };

  var LOG_LEVELS = { debug: 0, info: 1, warn: 2, error: 3, silent: 4 };
  var EVENT_TYPES = ['click', 'input', 'change', 'submit', 'keydown', 'keyup', 'keypress', 'focus', 'blur', 'focusin', 'focusout', 'mouseover', 'mouseout', 'mousedown', 'mouseup', 'pointerdown', 'pointermove', 'pointerup', 'pointercancel', 'touchstart', 'touchmove', 'touchend', 'dragstart', 'drag', 'dragend', 'dragover', 'drop', 'copy', 'cut', 'paste', 'wheel', 'dblclick', 'contextmenu', 'animationend', 'transitionend'];
  var EVENT_CAPTURE_TYPES = ['pointerenter', 'pointerleave', 'dragenter', 'dragleave', 'scroll', 'play', 'pause', 'ended', 'timeupdate', 'loadedmetadata', 'error'];
  var LOST_ANCHOR_WARNED = {};
  var LOST_OPEN_WARNED = {};
  var RETAINED_OPEN = {};
  var THEME_PRESS = null;

  var afterPatchHooks = [];
  var beforePatchHooks = [];
  var readyHooks = [];
  var hookLog = null;

  function runHooks(hooks, arg) {
    for (var i = 0; i < hooks.length; i++) {
      try {
        hooks[i](arg);
      } catch (e) {
        if (hookLog) { hookLog.error('engine hook failed: ' + e); }
      }
    }
  }

  (function () {
    var mql = null;
    try { mql = window.matchMedia('(prefers-color-scheme: dark)'); } catch (e) { }
    var savedMode = null, savedScheme = null;
    try {
      savedMode = localStorage.getItem('webui-theme');
      savedScheme = localStorage.getItem('webui-scheme');
    } catch (e) { }
    var serverMode = document.documentElement.getAttribute('data-theme');
    var mode = (savedMode === 'light' || savedMode === 'dark' || savedMode === 'system')
      ? savedMode
      : (serverMode === 'light' || serverMode === 'dark' || serverMode === 'system') ? serverMode : 'system';
    var scheme = savedScheme || null;

    function reflect() {
      var root = document.documentElement;
      root.setAttribute('data-theme', mode);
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
    THEME_PRESS = press;
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', press);
    } else {
      press();
    }
  })();

  function createLogger(level) {
    var min = LOG_LEVELS[level] || LOG_LEVELS.warn;
    return {
      debug: function (msg) { if (LOG_LEVELS.debug >= min) console.log('[WebUIEngine] ' + msg); },
      info:  function (msg) { if (LOG_LEVELS.info >= min)  console.info('[WebUIEngine] ' + msg); },
      warn:  function (msg) { if (LOG_LEVELS.warn >= min)  console.warn('[WebUIEngine] ' + msg); },
      error: function (msg) { if (LOG_LEVELS.error >= min) console.error('[WebUIEngine] ' + msg); },
    };
  }

  function createWSClient(log, onMessage) {
    var ws = null;
    var reconnectTimer = null;
    var reconnectAttempts = 0;
    var messageQueue = [];
    var isConnected = false;
    var pingTimer = null;
    var pongTimer = null;
    var config = {};
    var destroyed = false;

    function connect(url) {
      if (destroyed) return;
      if (typeof WebSocket === 'undefined') {
        log.warn('WebSocket is not available in this environment');
        return;
      }
      if (ws && (ws.readyState === WebSocket.OPEN || ws.readyState === WebSocket.CONNECTING)) return;

      var wsUrl = url || config.wsUrl || 'ws://' + location.host + '/ws';
      log.info('Connecting to ' + wsUrl);
      ws = new WebSocket(wsUrl);

      ws.onopen = function () {
        if (destroyed) return;
        log.info('Connected');
        isConnected = true;
        reconnectAttempts = 0;
        flushQueue();
        startPing();
        dispatchEvent('webui:connected', {});
      };

      ws.onmessage = function (e) {
        if (destroyed) return;
        try {
          var msg = JSON.parse(e.data);
          if (msg && msg.type === 'pong' && pongTimer) {
            clearTimeout(pongTimer);
            pongTimer = null;
          }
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
        if (config.wsReconnect) scheduleReconnect();
      };

      ws.onerror = function () {  };
    }

    function disconnect() {
      destroyed = true;
      stopPing();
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

    function send(data) {
      if (destroyed) return;
      var frame = JSON.stringify(data);
      if (!fitsBudget(frame)) return;
      if (ws && ws.readyState === WebSocket.OPEN) {
        ws.send(frame);
      } else {
        if (messageQueue.length >= config.maxQueueSize) {
          messageQueue.shift();
        }
        messageQueue.push(frame);
        if (!reconnectTimer) connect();
      }
    }

    function flushQueue() {
      while (messageQueue.length > 0) {
        var item = messageQueue.shift();
        if (ws && ws.readyState === WebSocket.OPEN) {
          ws.send(item);
        } else {
          messageQueue.unshift(item);
          break;
        }
      }
    }

    function startPing() {
      stopPing();
      pingTimer = setInterval(function () {
        if (ws && ws.readyState === WebSocket.OPEN) {
          var pingMsg = { type: 'ping' };
          if (config.renderToken) pingMsg.token = config.renderToken;
          ws.send(JSON.stringify(pingMsg));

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
      reconnectAttempts = 0;
    }

    return {
      connect: connect,
      disconnect: disconnect,
      send: send,
      reset: reset,
      isConnected: function () { return isConnected; },
    };
  }

  function createEventDelegator(log, send, fragmentPatcher, behaviors) {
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
      if (event.type === 'keydown') {
        var treeRow = event.target && event.target.closest && event.target.closest('.tree--interactive [role=treeitem]');
        if (treeRow && (event.key === 'Enter' || event.key === ' ')) {
          event.preventDefault();
          treeRow.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
          return;
        }
      }
      if (event.type === 'keydown' && event.key === 'Enter' && !event.shiftKey) {
        var editTarget = event.target;
        if (editTarget && editTarget.tagName === 'TEXTAREA' && editTarget.closest('form.composer')) {
          event.preventDefault();
          var form = editTarget.closest('form.composer');
          if (typeof form.requestSubmit === 'function') {
            form.requestSubmit();
          } else {
            form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }));
          }
          return;
        }
      }

      if (event.type === 'keydown' && event.key === 'Escape') {
        behaviors.escape(event);
      }

      var componentEl = findComponent(event);
      if (!componentEl) {
        warnUnwiredControl(event);
        return;
      }

      var componentId = componentEl.getAttribute('data-component-id');
      if (!componentId) return;

      var declaredEvent = componentEl.getAttribute('data-event');
      if (declaredEvent && effectiveTypes(event).indexOf(declaredEvent) === -1) return;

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
        throttleEvent(componentId, declaredEvent || event.type, eventData);
        return;
      }

      if (event.type === 'click') {
        applyPrediction(componentEl, componentId);
      }

      sendFrame(componentId, declaredEvent || event.type, eventData);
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
      send(eventMsg);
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
      if (el.closest && el.closest('form[action]')) return;
      for (var k in BEHAVIORS) { if (el.hasAttribute(k)) return; }
      if (UNWIRED_WARNED && UNWIRED_WARNED.has(el)) return;
      if (UNWIRED_WARNED) UNWIRED_WARNED.add(el);
      log.warn('click on unwired control' + (el.id ? ' #' + el.id : ' <' + tag.toLowerCase() + '>') + ' — no data-component-id in the path, no server handler. wire it with onTap/onClick/controlAttributes.');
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
        send({
          type: 'event',
          component: componentId,
          event: entry.eventType,
          data: entry.data,
        });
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

    return { mount: mount, unmount: unmount, reset: reset };
  }

  function createFragmentPatcher(log) {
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
        if (node) { changed.push(node); }
        else if (existed) { removedAny = true; }
      }
      if (changed.length || removedAny) { refreshIslandRegions(changed); runHooks(afterPatchHooks, changed); }
    }

    function setTextContent(id, value) {
      var el = regionElement(id);
      if (!el) { log.warn('Element not found: #' + id); return; }
      if (el.textContent === value) { return; }
      if (el.childNodes.length === 1 && el.firstChild.nodeType === 3) {
        el.firstChild.data = value;
        return;
      }
      el.textContent = value;
    }

    function appendChildFragment(id, html, before) {
      var container = regionElement(id);
      if (!container) { log.warn('Element not found: #' + id); return null; }
      var fragment = sanitizeFragment(html, container);
      var first = fragment.firstChild;
      if (!first) { return null; }
      if (first.nodeType === 1 && first.id && document.getElementById(first.id)) {
        return null;
      }
      var anchor = null;
      if (before) {
        anchor = regionElement(before);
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

    var URL_ATTRS = ['href', 'src', 'action', 'formaction', 'xlink:href'];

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
        if (node.tagName === 'SCRIPT') {
          node.parentNode.removeChild(node);
          continue;
        }
        var attrs = node.attributes;
        for (var j = attrs.length - 1; j >= 0; j--) {
          var name = attrs[j].name;
          if (/^on/i.test(name)) {
            node.removeAttribute(name);
            continue;
          }
          var lower = name.toLowerCase();
          if (URL_ATTRS.indexOf(lower) !== -1 && !isSafeUrl(node.getAttribute(name))) {
            node.setAttribute(name, '');
          }
        }
      }
      return frag;
    }

    function regionElement(id) {
      if (!id) { return null; }
      var el = document.getElementById(id);
      if (el) { return el; }
      var escaped = String(id).replace(/["\\]/g, '\\$&');
      return document.querySelector('[data-component-id="' + escaped + '"]');
    }

    function replaceElement(id, html) {
      var el = regionElement(id);
      if (!el) {
        log.warn('Element not found: #' + id);
        return;
      }

      var fragment = sanitizeFragment(html, el);

      if (!fragment.firstChild) {
        el.remove();
        log.debug('Removed #' + id);
        return;
      }

      if (el.hasAttribute && el.hasAttribute('data-component-id')) {
        var anchor = null;
        if (el.nodeType === 1) anchor = el.getAttribute('data-component-id');
        var nt = fragment.firstChild.nodeType;
        var wired = nt === 1 && fragment.firstChild.hasAttribute && fragment.firstChild.hasAttribute('data-component-id');
        if (!wired && anchor && !LOST_ANCHOR_WARNED[anchor]) {
          LOST_ANCHOR_WARNED[anchor] = true;
          log.warn('Patch for #' + id + ' dropped routing anchor data-component-id=' + anchor + ' — events on this region are no longer delivered');
        }
      }

      var savedState = saveInputState(el);

      if (_islandObserver) {
        _islandObserver.unobserve(el);
        var oldIslands = el.querySelectorAll ? el.querySelectorAll('[data-webui-island]') : [];
        for (var oi = 0; oi < oldIslands.length; oi++) { _islandObserver.unobserve(oldIslands[oi]); }
      }
      if (el.__webuiIslandTimer) { clearTimeout(el.__webuiIslandTimer); el.__webuiIslandTimer = null; }

      el.parentNode.replaceChild(fragment, el);

      restoreInputState(id, savedState);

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
      var sourceKids = source.childNodes;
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
      syncAttributes(target, source);
      morphChildren(target, source);
    }

    function morphElement(id, html) {
      var el = regionElement(id);
      if (!el) { log.warn('Element not found: #' + id); return null; }
      var fragment = sanitizeFragment(html, el);
      var first = fragment.firstChild;
      if (!first) { el.remove(); log.debug('Removed #' + id); return null; }
      if (first.nodeType !== 1) { el.parentNode.replaceChild(fragment, el); return regionElement(id); }
      if (first.tagName !== el.tagName) { replaceElement(id, html); return regionElement(id); }
      morphInto(el, first);
      return el;
    }

    function surgicalTarget(id) {
      var el = regionElement(id);
      if (!el) { log.warn('Element not found: #' + id); }
      return el;
    }

    function setAttrOp(id, name, value) {
      var el = surgicalTarget(id);
      if (!el) { return null; }
      if (/^on/i.test(name)) { log.warn('setAttr refused event handler "' + name + '" on #' + id); return null; }
      var lower = String(name).toLowerCase();
      if (lower === 'srcdoc') { log.warn('setAttr refused srcdoc on #' + id); return null; }
      if (URL_ATTRS.indexOf(lower) !== -1 && !isSafeUrl(value)) { log.warn('setAttr refused an unsafe url in ' + name + ' on #' + id); return null; }
      el.setAttribute(name, value);
      return el;
    }

    function removeAttrOp(id, name) {
      var el = surgicalTarget(id);
      if (!el) { return null; }
      el.removeAttribute(name);
      return el;
    }

    function setStyleOp(id, name, value) {
      var el = surgicalTarget(id);
      if (!el) { return null; }
      if (/url\s*\(\s*['"]?\s*(javascript|vbscript):/i.test(value)) { log.warn('setStyle refused an unsafe url on #' + id); return null; }
      try { el.style.setProperty(name, value); } catch (e) { log.warn('setStyle failed on #' + id + ': ' + e); return null; }
      return el;
    }

    function toggleClassOp(id, name, force) {
      var el = surgicalTarget(id);
      if (!el) { return null; }
      if (/\s/.test(name)) { log.warn('toggleClass refused a whitespace class on #' + id); return null; }
      try {
        if (force === undefined || force === null) { el.classList.toggle(name); }
        else { el.classList.toggle(name, !!force); }
      } catch (e) { log.warn('toggleClass failed on #' + id + ': ' + e); return null; }
      return el;
    }

    function setPropOp(id, name, value) {
      var el = surgicalTarget(id);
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

    function reorderOp(id, order) {
      var el = surgicalTarget(id);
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



    function inputStateKey(el, index) {
      var form = el.form || (el.closest ? el.closest('form') : null);
      var scope = form ? (form.id || form.getAttribute('name') || '') : '';
      return scope + '|' + (el.id || el.name || index);
    }

    function skipsRestore(el) {
      return !!(el.hasAttribute && el.hasAttribute('data-no-restore'));
    }

    function saveInputState(root) {
      var state = {};
      var inputs = root.querySelectorAll('input, textarea, select');
      var active = null;
      try { active = document.activeElement; } catch (e) { active = null; }
      for (var i = 0; i < inputs.length; i++) {
        var el = inputs[i];
        if (skipsRestore(el)) continue;
        var key = inputStateKey(el, i);
        var record = { value: el.value };
        if (el.type === 'checkbox' || el.type === 'radio') {
          record.checked = el.checked;
        }
        try {
          record.selectionStart = el.selectionStart;
          record.selectionEnd = el.selectionEnd;
        } catch (e) { }
        if (active === el) record.focused = true;
        state[key] = record;
        saveScroll(el, el.id || el.name || String(i), state);
      }
      var scrollers = root.querySelectorAll('div, section, ul, ol, main, aside, nav, [tabindex]');
      for (var j = 0; j < scrollers.length; j++) {
        var sc = scrollers[j];
        if (sc.tagName === 'TEXTAREA') continue;
        saveScroll(sc, sc.id || sc.name || '', state);
      }
      saveScroll(root, '__root', state);
      if (active && root.contains(active)) {
        var tag = active.tagName;
        var isForm = tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT';
        if (!isForm && active.id) {
          state['focus:' + active.id] = { focus: true };
        }
      }
      if (root.tagName === 'DETAILS') {
        state['details:r'] = { open: !!root.open };
      }
      var detailsAll = root.querySelectorAll('details');
      for (var d = 0; d < detailsAll.length; d++) {
        state['details:' + detailsKey(detailsAll[d], d)] = { open: !!detailsAll[d].open };
      }
      return state;
    }

    function detailsKey(el, index) {
      if (el.getAttribute) {
        var k = el.getAttribute('data-webui-key');
        if (k) return 'k:' + k;
        if (el.id) return 'id:' + el.id;
      }
      return 'i:' + index;
    }

    function findDroppedDetail(stateKey) {
      var dk = stateKey.slice(8);
      if (dk.indexOf('k:') === 0) {
        var v = dk.slice(2);
        if (!v || v.indexOf('"') >= 0 || v.indexOf('\\') >= 0) return null;
        try { return document.querySelector('[data-webui-key="' + v + '"]'); } catch (e) { return null; }
      }
      if (dk.indexOf('id:') === 0) return document.getElementById(dk.slice(3));
      return null;
    }

    function retainOpen(fragmentId, stateKey, open) {
      var box = RETAINED_OPEN[fragmentId] || (RETAINED_OPEN[fragmentId] = {});
      box[stateKey] = open;
      var keys = Object.keys(box);
      if (keys.length > 400) {
        var oldest = keys[0];
        delete box[oldest];
        log.debug('evicted retained open state for #' + fragmentId + ' (' + oldest + ')');
      }
    }

    function saveScroll(el, key, state) {
      if (!key) return;
      if (!el.scrollTop && !el.scrollLeft) return;
      state['scroll:' + key] = { sTop: el.scrollTop, sLeft: el.scrollLeft };
    }


    function safeSetSelectionRange(el, start, end) {
      try {
        if (typeof el.setSelectionRange === 'function') {
          el.setSelectionRange(start, end);
        }
      } catch (e) { }
    }

    function restoreInputState(fragmentId, state) {
      if (!state) return;
      var root = document.getElementById(fragmentId);
      if (!root) return;
      var inputs = root.querySelectorAll('input, textarea, select');
      var focusTarget = null;
      var focusState = null;
      for (var i = 0; i < inputs.length; i++) {
        var el = inputs[i];
        if (skipsRestore(el)) continue;
        var key = inputStateKey(el, i);
        var saved = state[key];
        if (saved) {
          if (saved.value !== undefined && el.value !== saved.value) {
            el.value = saved.value;
          }
          if (saved.checked !== undefined && (el.type === 'checkbox' || el.type === 'radio')) {
            el.checked = saved.checked;
          }
          if (saved.selectionStart !== undefined && saved.selectionEnd !== undefined) {
            safeSetSelectionRange(el, saved.selectionStart, saved.selectionEnd);
          }
          if (saved.focused) {
            focusTarget = el;
            focusState = saved;
          }
        }
        var scrollKey = 'scroll:' + (el.id || el.name || String(i));
        if (state[scrollKey]) {
          el.scrollTop = state[scrollKey].sTop;
          el.scrollLeft = state[scrollKey].sLeft;
        }
      }
      for (var sk in state) {
        if (sk.indexOf('scroll:') !== 0) continue;
        var targetId = sk.slice(7);
        if (targetId === '__root') {
          root.scrollTop = state[sk].sTop;
          root.scrollLeft = state[sk].sLeft;
          continue;
        }
        var target = document.getElementById(targetId);
        if (target) {
          target.scrollTop = state[sk].sTop;
          target.scrollLeft = state[sk].sLeft;
        }
      }
      for (var fk in state) {
        if (fk.indexOf('focus:') !== 0) continue;
        var focusEl = document.getElementById(fk.slice(6));
        if (focusEl && typeof focusEl.focus === 'function') {
          try { focusEl.focus(); } catch (e) { }
        }
        break;
      }
      if (focusTarget && typeof focusTarget.focus === 'function') {
        try {
          focusTarget.focus();
          if (focusState && focusState.selectionStart !== undefined && focusState.selectionEnd !== undefined) {
            safeSetSelectionRange(focusTarget, focusState.selectionStart, focusState.selectionEnd);
          }
        } catch (e) { }
      }
      var restoredOpen = {};
      if (root.tagName === 'DETAILS' && state['details:r']) {
        restoredOpen['details:r'] = true;
        if (!!root.open !== !!state['details:r'].open) { root.open = !!state['details:r'].open; }
      }
      var detailsNow = root.querySelectorAll('details');
      for (var dn = 0; dn < detailsNow.length; dn++) {
        var det = detailsNow[dn];
        var dk = 'details:' + detailsKey(det, dn);
        var rec = state[dk];
        if (!rec) continue;
        restoredOpen[dk] = true;
        if (!!det.open !== !!rec.open) { det.open = !!rec.open; }
      }
      var retained = RETAINED_OPEN[fragmentId];
      if (retained) {
        for (var rk in retained) {
          if (restoredOpen[rk]) { delete retained[rk]; continue; }
          var rel = findDroppedDetail(rk);
          if (!rel) continue;
          if (!!rel.open !== !!retained[rk]) { rel.open = !!retained[rk]; }
          delete retained[rk];
        }
        if (!Object.keys(retained).length) delete RETAINED_OPEN[fragmentId];
      }
      for (var ok in state) {
        if (ok.indexOf('details:') !== 0 || restoredOpen[ok]) continue;
        var dk2 = ok.slice(8);
        if (dk2.indexOf('k:') === 0 || dk2.indexOf('id:') === 0) {
          retainOpen(fragmentId, ok, !!state[ok].open);
          continue;
        }
        if (!state[ok].open) continue;
        var warnKey = fragmentId + '|' + ok;
        if (!LOST_OPEN_WARNED[warnKey]) {
          LOST_OPEN_WARNED[warnKey] = true;
          log.warn('Patch for #' + fragmentId + ' dropped a row with captured open state (' + ok + ') — the state cannot be restored');
        }
      }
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

    return { patch: patch, reset: reset, setSettle: setSettle, sanitize: sanitizeFragment };
  }

  var UNSAFE_PROTOCOLS = /^(javascript|data|vbscript):/i;

  function stripUrlControlChars(url) {
    return String(url).replace(/[\u0000-\u001F\u007F]/g, '').replace(/^ +| +$/g, '');
  }

  function isSafeUrl(url) {
    return !UNSAFE_PROTOCOLS.test(stripUrlControlChars(url));
  }

  function createRouter(log) {
    return {
      navigate: function (url) {
        if (!url) return;
        var clean = stripUrlControlChars(url);
        if (!isSafeUrl(clean)) { log.warn('Router.navigate: blocked unsafe URL'); return; }
        history.pushState(null, '', clean);
      },

      redirect: function (url, replace) {
        if (!url) return;
        var clean = stripUrlControlChars(url);
        if (!isSafeUrl(clean)) { log.warn('Router.redirect: blocked unsafe URL'); return; }
        if (replace) location.replace(clean);
        else location.href = clean;
      },

      reload: function () { location.reload(); },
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
          restoreModalFocus();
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

        case 'pong':

          break;

        case 'token':
          if (msg.token) config.renderToken = msg.token;
          break;

        default:
          log.warn('Unknown message type: ' + msg.type);
          break;
      }
    };
  }

  function dispatchEvent(name, detail) {
    try {
      document.dispatchEvent(new CustomEvent(name, { detail: detail }));
    } catch (e) {  }
  }

  var instance = null;

  var modalFocus = null;
  var modalDeclared = null;
  function focusablesIn(root) {
    var sel = 'button, [href], input, select, textarea, [tabindex], summary';
    var list = [];
    var all = root.querySelectorAll(sel);
    for (var i = 0; i < all.length; i++) {
      var el = all[i];
      if (!el.disabled && el.getAttribute('tabindex') !== '-1') list.push(el);
    }
    return list;
  }
  function declaredReturnIn(root) {
    var el = root.querySelector('[data-focus-return]');
    if (!el) { return null; }
    return el.getAttribute('data-focus-return') || el.id || null;
  }
  function restoreModalFocus() {
    if (document.querySelector('.modal-overlay')) { return; }
    if (!modalFocus && !modalDeclared) { return; }
    var opener = modalFocus;
    var declared = modalDeclared;
    modalFocus = null;
    modalDeclared = null;
    var target = declared ? document.getElementById(declared) : null;
    if (target && typeof target.focus === 'function') {
      try { target.focus(); return; } catch (e) { }
    }
    if (opener && typeof opener.focus === 'function') {
      try { opener.focus(); } catch (e) { }
    }
  }
  document.addEventListener('focusout', function (e) {
    var from = e.target;
    var to = e.relatedTarget;
    if (!from || !from.closest) return;
    var fromModal = from.closest('.modal-overlay');
    var toModal = to && to.closest ? to.closest('.modal-overlay') : null;
    if (!fromModal && toModal) { modalFocus = from; modalDeclared = declaredReturnIn(toModal); }
  }, true);
  document.addEventListener('keydown', function (e) {
    if (e.key !== 'Tab') return;
    if (!e.target || !e.target.closest) return;
    var modal = e.target.closest('.modal-overlay');
    if (!modal) return;
    var f = focusablesIn(modal);
    if (!f.length) return;
    if (e.shiftKey && e.target === f[0]) { e.preventDefault(); f[f.length - 1].focus(); }
    else if (!e.shiftKey && e.target === f[f.length - 1]) { e.preventDefault(); f[0].focus(); }
  }, true);

  var _islandSanitize = null;
  var _islandConfig = null;
  var islandModules = {};
  var islandLoading = {};
  var _islandObserver = null;
  var islandRegionSeq = 0;
  function buildImports(module) {
    var imports = {};
    var declared = WebAssembly.Module.imports(module);
    for (var i = 0; i < declared.length; i++) {
      var imp = declared[i];
      var bucket = imports[imp.module] || (imports[imp.module] = {});
      bucket[imp.name] = function () { return 0; };
    }
    return imports;
  }
  function instantiateIsland(module) {
    return WebAssembly.instantiate(module, buildImports(module)).then(function (result) {
      var inst = result && result.instance ? result.instance : result;
      return inst.exports;
    });
  }
  function ensureIslandMemory(exports) {
    var target = 8 * 1024 * 1024;
    if (!exports.memory || exports.memory.buffer.byteLength >= target) { return; }
    var grow = exports.memory.grow;
    if (typeof grow !== 'function') { return; }
    var pages = Math.ceil((target - exports.memory.buffer.byteLength) / 65536);
    try { grow(pages); } catch (e) { }
  }
  function islandState(el, state) {
    el.setAttribute('data-webui-island-state', state);
  }
  function islandRegionID(el) {
    if (!el.__webuiIslandRegion) {
      el.__webuiIslandRegion = 'r' + (++islandRegionSeq);
    }
    return el.__webuiIslandRegion;
  }
  function islandPatch(el, mod, outPtr, outLen) {
    if (!outPtr || outLen === 0) { islandState(el, 'unmapped'); return false; }
    var html = new TextDecoder().decode(new Uint8Array(mod.memory.buffer, outPtr, outLen));
    while (el.firstChild) { el.removeChild(el.firstChild); }
    if (_islandSanitize) {
      el.appendChild(_islandSanitize(html, el));
    } else {
      el.innerHTML = html;
    }
    islandState(el, 'mounted');
    return true;
  }
  function islandRender(el, name) {
    var mod = islandModules[name];
    if (!mod || !mod.exports || !mod.exports.webui_render_region) {
      islandState(el, 'unmapped');
      return false;
    }
    var args = {};
    try { args = JSON.parse(el.getAttribute('data-webui-args') || '{}'); } catch (e) { }
    if (el.getAttribute('data-webui-island-resize') === 'true') {
      var measured = Math.round(el.getBoundingClientRect().width);
      args.width = measured;
      el.__webuiIslandWidth = measured;
    }
    var payload = new TextEncoder().encode(JSON.stringify({ name: name, args: args, region: islandRegionID(el) }));
    if (payload.length > 65536) { islandState(el, 'unmapped'); return false; }
    var ptr = mod.exports.webui_input_ptr();
    new Uint8Array(mod.memory.buffer, ptr, payload.length).set(payload);
    var outPtr = mod.exports.webui_render_region(ptr, payload.length);
    var outLen = mod.exports.webui_frame_len();
    return islandPatch(el, mod, outPtr, outLen);
  }
  function dispatchIslandAction(el, action, value) {
    var region = el.closest('[data-webui-island]');
    if (!region || region.getAttribute('data-webui-island-state') !== 'mounted') { return false; }
    var mod = islandModules[region.getAttribute('data-webui-island')];
    if (!mod || !mod.exports || !mod.exports.webui_dispatch_event) { return false; }
    var request = { region: islandRegionID(region), action: action };
    if (value !== null) { request.value = value; }
    var payload = new TextEncoder().encode(JSON.stringify(request));
    if (payload.length > 65536) { return false; }
    var ptr = mod.exports.webui_input_ptr();
    new Uint8Array(mod.memory.buffer, ptr, payload.length).set(payload);
    var outPtr = mod.exports.webui_dispatch_event(ptr, payload.length);
    var outLen = mod.exports.webui_frame_len();
    if (!outPtr || outLen === 0) { return false; }
    return islandPatch(region, mod, outPtr, outLen);
  }
  function wireIslandActions() {
    document.addEventListener('click', function (e) {
      var t = e.target;
      if (!t || !t.closest) { return; }
      var el = t.closest('[data-island-action]');
      if (!el) { return; }
      if (dispatchIslandAction(el, el.getAttribute('data-island-action'), null)) { e.preventDefault(); }
    }, true);
    document.addEventListener('input', function (e) {
      var t = e.target;
      if (!t || !t.closest) { return; }
      var el = t.closest('[data-island-action]');
      if (!el) { return; }
      dispatchIslandAction(el, el.getAttribute('data-island-action'), t.value == null ? '' : String(t.value));
    }, true);
  }
  function loadIsland(name) {
    if (islandModules[name]) { return Promise.resolve(islandModules[name]); }
    if (islandLoading[name]) { return islandLoading[name]; }
    var url = (_islandConfig && _islandConfig.islandURLs && _islandConfig.islandURLs[name]) || ('/__assets/webui-' + name + '.wasm');
    islandLoading[name] = fetch(url)
      .then(function (r) { if (!r.ok) { throw new Error('island fetch ' + r.status); } return r; })
      .then(function (res) {
        if (typeof WebAssembly.compileStreaming === 'function' && res && res.body) {
          return WebAssembly.compileStreaming(Promise.resolve(res));
        }
        return res.arrayBuffer().then(function (bytes) { return new WebAssembly.Module(bytes); });
      })
      .then(instantiateIsland)
      .then(function (exports) {
        if (!exports) { return null; }
        if (typeof exports._start === 'function') {
          try { exports._start(); } catch (e) { }
        }
        ensureIslandMemory(exports);
        islandModules[name] = { exports: exports, memory: exports.memory };
        return islandModules[name];
      })
      .catch(function (err) {
        islandLoading[name] = null;
        if (err && err.message) {
          _islandLog('island ' + name + ' unavailable (' + err.message + '); page stays server-rendered', 'warn');
        }
        return null;
      });
    return islandLoading[name];
  }
  function mountAllIslands() {
    var regions = document.querySelectorAll('[data-webui-island]');
    for (var i = 0; i < regions.length; i++) {
      (function (el) {
        var name = el.getAttribute('data-webui-island');
        if (!name) { return; }
        if (_islandConfig && _islandConfig.capabilities && _islandConfig.capabilities.indexOf(name) === -1) {
          islandState(el, 'unmapped');
          return;
        }
        loadIsland(name).then(function (mod) {
          if (mod) { islandRender(el, name); }
          else { islandState(el, 'unmapped'); }
        });
      })(regions[i]);
    }
  }
  function wireIslandInputs() {
    document.addEventListener('input', function (e) {
      var t = e.target;
      if (!t || !t.getAttribute) { return; }
      var regionId = t.getAttribute('data-island-input');
      if (!regionId) { return; }
      var region = document.getElementById(regionId);
      if (!region || !region.getAttribute) { return; }
      var name = region.getAttribute('data-webui-island');
      if (!name || !islandModules[name]) { return; }
      var args = {};
      try { args = JSON.parse(region.getAttribute('data-webui-args') || '{}'); } catch (err) { }
      args.value = t.value;
      region.setAttribute('data-webui-args', JSON.stringify(args));
      islandRender(region, name);
    });
  }
  function scheduleIslandRerender(el, name) {
    if (el.__webuiIslandTimer) { clearTimeout(el.__webuiIslandTimer); }
    el.__webuiIslandTimer = setTimeout(function () {
      el.__webuiIslandTimer = null;
      if (!el.isConnected) { return; }
      if (el.getAttribute('data-webui-island-state') !== 'mounted') { return; }
      var width = Math.round(el.getBoundingClientRect().width);
      if (width <= 0 || width === el.__webuiIslandWidth) { return; }
      islandRender(el, name);
    }, 120);
  }
  function observeIslandRegions() {
    if (typeof ResizeObserver !== 'function') { return; }
    if (!_islandObserver) {
      _islandObserver = new ResizeObserver(function (entries) {
        for (var i = 0; i < entries.length; i++) {
          var el = entries[i].target;
          if (el.getAttribute('data-webui-island-state') !== 'mounted') { continue; }
          var name = el.getAttribute('data-webui-island');
          if (!name || !islandModules[name]) { continue; }
          var width = Math.round(el.getBoundingClientRect().width);
          if (width <= 0 || width === el.__webuiIslandWidth) { continue; }
          scheduleIslandRerender(el, name);
        }
      });
    }
    var regions = document.querySelectorAll('[data-webui-island][data-webui-island-resize="true"]');
    for (var j = 0; j < regions.length; j++) { _islandObserver.observe(regions[j]); }
  }
  function refreshIslandRegions(nodes) {
    var found = [];
    for (var i = 0; i < nodes.length; i++) {
      var node = nodes[i];
      if (!node || node.nodeType !== 1) { continue; }
      if (node.hasAttribute && node.hasAttribute('data-webui-island')) { found.push(node); }
      if (node.querySelectorAll) {
        var inner = node.querySelectorAll('[data-webui-island]');
        for (var j = 0; j < inner.length; j++) { found.push(inner[j]); }
      }
    }
    for (var k = 0; k < found.length; k++) {
      var el = found[k];
      var name = el.getAttribute('data-webui-island');
      if (!name) { continue; }
      if (_islandConfig && _islandConfig.capabilities && _islandConfig.capabilities.indexOf(name) === -1) {
        islandState(el, 'unmapped');
        continue;
      }
      if (islandModules[name]) {
        islandRender(el, name);
      } else {
        loadIsland(name).then((function (target, islandName) {
          return function (mod) {
            if (mod) { islandRender(target, islandName); }
            else { islandState(target, 'unmapped'); }
          };
        })(el, name));
      }
      if (el.getAttribute('data-webui-island-resize') === 'true' && _islandObserver) {
        _islandObserver.observe(el);
      }
    }
  }
  function _islandLog(msg, level) {
    try {
      if (level === 'warn') { console.warn('[WebUIEngine] ' + msg); }
      else { console.log('[WebUIEngine] ' + msg); }
    } catch (e) { }
  }

  var _statusEl = null;
  var _statusText = null;
  var _statusTimer = null;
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
    var els = document.querySelectorAll('[data-webui-status]');
    for (var i = 0; i < els.length; i++) {
      els[i].setAttribute('data-webui-state', state);
    }
    if (_statusText) {
      _statusText.textContent = state === 'connected' ? 'connected' : 'reconnecting\u2026';
    }
  }


  var BEHAVIORS = {};

  function createBehaviors(log, stateStore) {
    var followMemo = {};
    var draftMemo = {};
    var scrollMemo = {};
    var openMemo = {};
    var focusMemo = null;
    var openerMemo = {};
    var removalMemo = null;
    var layers = [];
    var dismissEls = [];
    var dismissWatch = null;
    var mounted = false;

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


    function gap(el) {
      return el.scrollHeight - el.scrollTop - el.clientHeight;
    }

    function fire(el) {
      el.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
    }

    function isControl(el) {
      var tag = el.tagName;
      return tag === 'BUTTON' || tag === 'A' || tag === 'INPUT' || tag === 'SELECT' ||
        tag === 'TEXTAREA' || el.getAttribute('role') === 'button';
    }

    function onScreen(el) {
      return !!el.isConnected && el.getClientRects().length > 0;
    }

    function topLayer() {
      var live = [];
      for (var i = 0; i < layers.length; i++) { if (onScreen(layers[i])) { live.push(layers[i]); } }
      layers = live;
      return live.length ? live[live.length - 1] : null;
    }

    function layerIndex(el) {
      for (var i = 0; i < layers.length; i++) { if (layers[i] === el) { return i; } }
      return -1;
    }

    function addLayer(el) {
      if (layerIndex(el) === -1) { layers.push(el); }
    }

    function dropLayer(el) {
      var at = layerIndex(el);
      if (at !== -1) { layers.splice(at, 1); }
    }

    function openHolder(el) {
      if (el.hasAttribute('data-open')) { return el; }
      return el.closest ? el.closest('[data-open]') : null;
    }

    function drawerHolder(el) {
      var up = el.parentElement;
      while (up && up !== document.documentElement) {
        if (up.id) {
          var toggles = up.querySelectorAll('[data-drawer-toggle]');
          for (var i = 0; i < toggles.length; i++) {
            if (toggles[i].getAttribute('data-drawer-toggle') === up.id) { return up; }
          }
        }
        up = up.parentElement;
      }
      return null;
    }

    function dismissGate(el) {
      var open = openHolder(el);
      if (open) { return { open: true }; }
      if (drawerHolder(el)) { return { open: false }; }
      return null;
    }

    function watchDismiss() {
      if (dismissWatch || typeof MutationObserver !== 'function') { return; }
      dismissWatch = new MutationObserver(syncDismiss);
      dismissWatch.observe(document, { attributes: true, subtree: true, attributeFilter: ['data-open'] });
    }

    function syncDismiss() {
      for (var i = 0; i < dismissEls.length; i++) {
        var el = dismissEls[i];
        if (!el.isConnected) { continue; }
        var gate = dismissGate(el);
        if (!gate) {
          if (el.__webuiArmed) { dropLayer(el); }
          continue;
        }
        if (gate.open) { el.__webuiArmed = true; addLayer(el); }
        else if (el.__webuiArmed) { dropLayer(el); }
      }
    }

    function closeLayer(el) {
      if (el.hasAttribute('data-open')) { el.removeAttribute('data-open'); return; }
      var holder = el.closest ? el.closest('[data-open]') : null;
      if (holder) { holder.removeAttribute('data-open'); return; }
      if (el.tagName === 'DETAILS') { el.open = false; return; }
      fire(el.querySelector('button[data-dismiss], a[data-dismiss], [role=button][data-dismiss]') || el);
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
        if (followMemo[id]) { el.scrollTop = el.scrollHeight; }
        return;
      }
      if (memo) { el.scrollTop = el.scrollHeight; }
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
          if (topLayer()) { return; }
          el.scrollTop = el.scrollHeight;
        } else { handled = false; }
        if (handled) { e.preventDefault(); }
      });
    };

    BEHAVIORS['data-scroll-key'] = function (el) {
      var key = el.getAttribute('data-scroll-key');
      if (!key) { return; }
      el.addEventListener('scroll', function () { scrollMemo[key] = el.scrollTop; }, { passive: true });
      if (scrollMemo[key] !== undefined) { el.scrollTop = scrollMemo[key]; }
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

    BEHAVIORS['data-draft-id'] = function (el) {
      var key = 'webui-draft:' + el.getAttribute('data-draft-id');
      if (!el.value) {
        try {
          var saved = sessionStorage.getItem(key);
          if (saved) { el.value = saved; }
        } catch (e) { }
      }
      el.addEventListener('input', function () {
        try { sessionStorage.setItem(key, el.value); } catch (e) { }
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

    BEHAVIORS['data-focus-return'] = function () { };

    BEHAVIORS['data-dismiss'] = function (el) {
      if (isControl(el)) { return; }
      if (!el.__webuiDismiss) { el.__webuiDismiss = true; dismissEls.push(el); }
      var gate = dismissGate(el);
      if (gate && gate.open) { el.__webuiArmed = true; addLayer(el); }
      else if (!gate && onScreen(el)) { addLayer(el); }
      watchDismiss();
    };


    BEHAVIORS['data-theme-choice'] = function () { if (THEME_PRESS) { THEME_PRESS(); } };

    BEHAVIORS['data-preserve-open'] = function (el) {
      if (el.tagName !== 'DETAILS' || !el.id) { return; }
      if (openMemo[el.id] !== undefined) { el.open = openMemo[el.id]; }
    };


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
        if (!attribute) { el.removeAttribute(name); return; }
        if (el.getAttribute(name) !== attribute) { el.setAttribute(name, attribute); }
        return;
      }
      if (kind === 'class') {
        try { el.classList.toggle(name, bindTruth(value)); } catch (e) { }
        return;
      }
      var css = bindValue(value);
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

    function syncFollow() {
      var list = document.querySelectorAll('[data-follow]');
      for (var i = 0; i < list.length; i++) {
        var el = list[i];
        var id = el.id;
        if (!id || el.getAttribute('data-follow') === 'off') { continue; }
        if (el.closest && el.closest('[data-webui-island]')) { continue; }
        if (followMemo[id] === true) {
          el.scrollTop = el.scrollHeight;
          el.removeAttribute('data-follow-state');
        } else if (followMemo[id] === false) {
          el.setAttribute('data-follow-state', 'away');
        }
      }
    }

    function syncDrafts() {
      var list = document.querySelectorAll('[data-draft-id]');
      for (var i = 0; i < list.length; i++) {
        var el = list[i];
        if (!el.id || (el.closest && el.closest('[data-webui-island]'))) { continue; }
        var identity = el.getAttribute('data-draft-id');
        var prior = draftMemo[el.id];
        var seed = el.getAttribute('data-draft-value');
        if (prior !== undefined && prior !== identity && seed !== null) {
          el.value = seed;
          try { sessionStorage.setItem('webui-draft:' + identity, seed); } catch (e) { }
        } else if (!el.value) {
          try {
            var saved = sessionStorage.getItem('webui-draft:' + identity);
            if (saved) { el.value = saved; }
          } catch (e) { }
        }
        draftMemo[el.id] = identity;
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
      var drafts = document.querySelectorAll('[data-draft-id]');
      for (var d = 0; d < drafts.length; d++) {
        if (drafts[d].id) { draftMemo[drafts[d].id] = drafts[d].getAttribute('data-draft-id'); }
      }
      if (!replaced) { return; }
      list = document.querySelectorAll('[data-scroll-key]');
      for (var b = 0; b < list.length; b++) {
        var key = list[b].getAttribute('data-scroll-key');
        if (key) { scrollMemo[key] = list[b].scrollTop; }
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
      syncDrafts();
      var memo = focusMemo;
      focusMemo = null;
      if (!memo || !memo.target) { return; }
      if (memo.active && memo.active.isConnected) { return; }
      var target = document.getElementById(memo.target);
      if (target && target.focus) { try { target.focus(); } catch (e) { } }
    }

    function escape(e) {
      var target = e.target;
      var overlay = target && target.closest ? target.closest('.modal-overlay') : null;
      if (overlay) {
        var control = overlay.querySelector('[data-dismiss]');
        if (control) { fire(control); }
        restoreModalFocus();
        return;
      }
      var top = topLayer();
      if (top) { closeLayer(top); }
    }

    function onDocClick(e) {
      if (e.target && e.target.closest && e.target.closest('[data-drawer-toggle]')) { return; }
      var top = topLayer();
      if (top && !top.contains(e.target)) { closeLayer(top); }
    }


    function mount() {
      if (mounted) { return; }
      mounted = true;
      document.addEventListener('click', onDocClick);
      document.addEventListener('click', onOpenerClick, true);
      document.addEventListener('keydown', onOpenerKey, true);
    }

    function destroy() {
      if (mounted) {
        document.removeEventListener('click', onDocClick);
        document.removeEventListener('click', onOpenerClick, true);
        document.removeEventListener('keydown', onOpenerKey, true);
      }
      mounted = false;
      layers = [];
      dismissEls = [];
      if (dismissWatch) { dismissWatch.disconnect(); dismissWatch = null; }
      followMemo = {};
      draftMemo = {};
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
      escape: escape,
      destroy: destroy,
    };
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

  function loadExt(log) {
    if (extState) { return; }
    extState = 1;
    var failed = function (why) {
      extState = 2;
      log.warn('behavior extension unavailable (' + why + '); the main asset\'s behaviors are all this page has');
      settle(log);
    };
    var install = function () {
      var ext = window.WebUIEngineExt;
      if (!ext || typeof ext.install !== 'function') { failed('no installer'); return; }
      try {
        extStop = ext.install(registerBehavior) || null;
      } catch (e) {
        failed('install threw: ' + e);
        return;
      }
      extState = 2;
      if (instance) { instance.behaviors.apply(document); }
      settle(log);
    };
    if (window.WebUIEngineExt) { install(); return; }
    var script = document.createElement('script');
    script.async = true;
    script.src = '/ui/webui-engine-ext.js';
    script.onload = install;
    script.onerror = function () { failed('fetch failed'); };
    (document.head || document.documentElement).appendChild(script);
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
    var behaviors = createBehaviors(log, stateStore);
    var eventDelegator = createEventDelegator(log, wsClient.send, fragmentPatcher, behaviors);

    wsClient.reset(config);
    eventDelegator.reset(config);
    fragmentPatcher.setSettle(config.optimisticSettleMs);

    _islandSanitize = fragmentPatcher.sanitize;
    _islandConfig = config;

    eventDelegator.mount();
    behaviors.mount();

    hookLog = log;
    beforePatchHooks.push(behaviors.capture);
    afterPatchHooks.push(behaviors.restore);
    wsClient.connect();

    var bootIslands = function () {
      ensureStatus();
      behaviors.apply(document);
      if (_islandConfig && _islandConfig.capabilities && _islandConfig.capabilities.indexOf('offline') !== -1 && navigator.serviceWorker) {
        navigator.serviceWorker.register('/ui/webui-shell.js', { scope: '/' }).catch(function () { });
      }
      window.addEventListener('online', function () {
        if (instance && instance.wsClient) { instance.wsClient.connect(); }
      });
      wireIslandInputs(); wireIslandActions(); mountAllIslands(); observeIslandRegions();
      bootSettled = true;
      settle(log);
    };
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', bootIslands);
    } else {
      bootIslands();
    }

    var lastReportedRoute = location.pathname + location.search;
    var popstateHandler = function () {
      var route = location.pathname + location.search;
      if (route === lastReportedRoute) { return; }
      lastReportedRoute = route;
      wsClient.send({ type: 'navigate', url: route });
    };
    window.addEventListener('popstate', popstateHandler);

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

    loadExt(log);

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
    if (extStop) { try { extStop(); } catch (e) { } extStop = null; }
    extState = 0;
    bootSettled = false;
    readyFired = false;
    instance = null;
  }

  window.addEventListener('beforeunload', destroy);

  return {
    init: init,
    destroy: destroy,
    perfTier: PERF_TIER,

    on: {
      afterPatch: function (fn) { if (typeof fn === 'function') { afterPatchHooks.push(fn); } },
      ready: function (fn) { if (typeof fn === 'function') { readyHooks.push(fn); } },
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
