// attrs: data-webui-extension data-webui-extension-output data-webui-extension-status data-ext-id data-ext-capabilities data-ext-state data-ext-refused data-ext-denied
  var toast = host.toast;
  var extensionHost = null;

  function createExtensionHost(toast) {
    var PROTOCOL = 'webui-ext';
    var VERSION = 1;
    var MAX_INFLIGHT = 8;
    var MAX_TEXT = 65536;
    var MAX_PAYLOAD = 262144;
    var MAX_FIELD = 120;
    var CAPABILITIES = { readDocument: 1, writeSelection: 1, notify: 1 };
    var ID = /^[a-z0-9][a-z0-9._-]{0,63}$/;
    var BASE64 = /^[A-Za-z0-9+/]*={0,2}$/;
    var slots = [];
    var refused = 0;
    var handshakes = 0;
    var requests = 0;
    var served = 0;
    var denied = 0;
    var cancelled = 0;
    var badFrames = 0;
    var throttled = 0;
    var denials = {};

    function has(object, key) { return Object.prototype.hasOwnProperty.call(object, key); }

    function text(value, max) {
      var out = String(value === null || value === undefined ? '' : value).replace(/\s+/g, ' ').replace(/^ | $/g, '');
      return out.length > max ? out.slice(0, max) : out;
    }

    function tokens(value) {
      var raw = String(value || '').toLowerCase().split(/\s+/);
      var out = [];
      for (var i = 0; i < raw.length; i++) { if (raw[i]) { out.push(raw[i]); } }
      return out;
    }

    function words(value) {
      var raw = String(value || '').split(/\s+/);
      var out = [];
      for (var i = 0; i < raw.length; i++) { if (raw[i]) { out.push(raw[i]); } }
      return out;
    }

    function contains(list, value) {
      for (var i = 0; i < list.length; i++) { if (list[i] === value) { return true; } }
      return false;
    }

    function frameOrigin(frame) {
      var raw = frame.getAttribute('src') || '';
      if (!raw) { return null; }
      try {
        var url = new URL(raw, document.baseURI);
        if (url.protocol !== 'http:' && url.protocol !== 'https:') { return null; }
        return url.origin;
      } catch (e) { return null; }
    }

    function refuse(el, reason) {
      refused++;
      el.setAttribute('data-ext-state', 'refused');
      el.setAttribute('data-ext-refused', reason);
    }

    function wire(el) {
      if (el.__webuiExtension) { return; }
      el.__webuiExtension = true;
      var frame = el.querySelector('iframe');
      if (!frame) { refuse(el, 'no-frame'); return; }
      var id = String(el.getAttribute('data-ext-id') || '');
      if (!ID.test(id)) { refuse(el, 'bad-id'); return; }
      var origin = frameOrigin(frame);
      if (!origin) { refuse(el, 'bad-src'); return; }
      var sandbox = tokens(frame.getAttribute('sandbox'));
      if (!contains(sandbox, 'allow-scripts')) { refuse(el, 'no-scripts'); return; }
      if (contains(sandbox, 'allow-same-origin')) { refuse(el, 'same-origin'); return; }
      if (contains(sandbox, 'allow-top-navigation') || contains(sandbox, 'allow-top-navigation-by-user-activation') ||
          contains(sandbox, 'allow-popups') || contains(sandbox, 'allow-modals')) {
        refuse(el, 'over-granted');
        return;
      }
      var grants = {};
      var grantList = words(el.getAttribute('data-ext-capabilities'));
      for (var i = 0; i < grantList.length; i++) {
        if (has(CAPABILITIES, grantList[i])) { grants[grantList[i]] = 1; }
      }
      var slot = {
        el: el, frame: frame, id: id, origin: origin, grants: grants,
        port: null, state: 'idle', inflight: {}, denied: 0
      };
      el.setAttribute('data-ext-state', 'idle');
      el.setAttribute('data-ext-denied', '0');
      slots.push(slot);
      frame.addEventListener('load', function () { load(slot); });
      if (frame.contentWindow) { load(slot); }
    }

    function load(slot) {
      ping(slot);
    }

    function ping(slot) {
      var target = slot.frame.contentWindow;
      if (!target) { return; }
      try {
        target.postMessage({ webui: PROTOCOL, v: VERSION, kind: 'host-ping', id: slot.id }, '*');
      } catch (e) { }
    }

    function onMessage(event) {
      var slot = null;
      for (var i = 0; i < slots.length; i++) {
        if (slots[i].frame.contentWindow === event.source) { slot = slots[i]; break; }
      }
      if (!slot) { return; }
      var data = event.data;
      if (!data || data.webui !== PROTOCOL || data.v !== VERSION) { return; }
      if (event.origin !== 'null') { refused++; return; }
      if (data.kind !== 'hello') { return; }
      if (data.id !== slot.id) { refused++; return; }
      var want = typeof data.doc === 'string' ? data.doc.slice(0, 64) : '';
      if (!want) { refused++; return; }
      if (slot.port && slot.target === want) { return; }
      grant(slot, want);
    }

    function grant(slot, want) {
      var target = slot.frame.contentWindow;
      if (!target) { return; }
      if (slot.port) {
        try { slot.port.close(); } catch (e) { }
        slot.port = null;
      }
      slot.inflight = {};
      var channel = new MessageChannel();
      slot.port = channel.port1;
      slot.target = want;
      channel.port1.onmessage = function (event) { onPortMessage(slot, event.data); };
      handshakes++;
      slot.state = 'connected';
      slot.el.setAttribute('data-ext-state', 'connected');
      var capabilities = [];
      for (var name in slot.grants) {
        if (has(slot.grants, name)) { capabilities.push(name); }
      }
      capabilities.sort();
      try {
        target.postMessage({
          webui: PROTOCOL, v: VERSION, kind: 'grant', id: slot.id, capabilities: capabilities
        }, '*', [channel.port2]);
      } catch (e) {
        slot.port = null;
        slot.state = 'idle';
        slot.el.setAttribute('data-ext-state', 'idle');
      }
    }

    function onPortMessage(slot, data) {
      if (!data || data.webui !== PROTOCOL || data.v !== VERSION) { badFrames++; return; }
      if (data.kind === 'cancel') { cancel(slot, data.id); return; }
      if (data.kind !== 'request') { badFrames++; return; }
      var id = data.id;
      if (typeof id !== 'number' || id < 1 || id > 2147483647 || Math.floor(id) !== id) { badFrames++; return; }
      requests++;
      var method = data.method;
      if (typeof method !== 'string' || method.length > 64 || !has(CAPABILITIES, method) || !has(slot.grants, method)) {
        deny(slot, id, method);
        return;
      }
      if (has(slot.inflight, id)) { badFrames++; replyError(slot, id, { code: 'duplicate-id' }); return; }
      var count = 0;
      for (var key in slot.inflight) { if (has(slot.inflight, key)) { count++; } }
      if (count >= MAX_INFLIGHT) { throttled++; replyError(slot, id, { code: 'busy' }); return; }
      var record = { cancelled: false, timer: 0 };
      slot.inflight[id] = record;
      record.timer = setTimeout(function () { run(slot, id, method, data.params, data.payload); }, 0);
    }

    function deny(slot, id, method) {
      denied++;
      slot.denied++;
      slot.el.setAttribute('data-ext-denied', String(slot.denied));
      var name = typeof method === 'string' ? method.slice(0, 64) : 'invalid';
      var known = Object.prototype.hasOwnProperty.call(denials, name);
      var distinct = 0;
      for (var key in denials) { if (has(denials, key)) { distinct++; } }
      if (known) { denials[name] = denials[name] + 1; }
      else if (distinct < 32) { denials[name] = 1; }
      else { denials.other = (denials.other || 0) + 1; }
      replyError(slot, id, { code: 'undeclared-method', method: name });
    }

    function run(slot, id, method, params, payload) {
      var record = slot.inflight[id];
      if (!record) { return; }
      delete slot.inflight[id];
      if (record.cancelled) { return; }
      var outcome = invoke(slot, method, params, payload);
      if (outcome.ok) { served++; replyOk(slot, id, outcome.value); }
      else { replyError(slot, id, outcome.error); }
    }

    function cancel(slot, id) {
      if (typeof id !== 'number' || !has(slot.inflight, id)) { return; }
      var record = slot.inflight[id];
      record.cancelled = true;
      clearTimeout(record.timer);
      delete slot.inflight[id];
      cancelled++;
      replyError(slot, id, { code: 'cancelled' });
    }

    function invoke(slot, method, params, payload) {
      if (method === 'readDocument') { return { ok: true, value: readDocument() }; }
      if (method === 'writeSelection') { return writeSelection(slot, params, payload); }
      if (method === 'notify') { return notify(slot, params); }
      return { ok: false, error: { code: 'undeclared-method', method: String(method).slice(0, 64) } };
    }

    function param(params, name) {
      if (!params || typeof params !== 'object' || !has(params, name)) { return null; }
      var value = params[name];
      return typeof value === 'string' ? value : null;
    }

    function readDocument() {
      var headings = [];
      var found = document.querySelectorAll('h1,h2,h3,h4,h5,h6');
      for (var i = 0; i < found.length && headings.length < 32; i++) {
        headings.push({
          level: Number(String(found[i].tagName).charAt(1)),
          text: text(found[i].textContent, MAX_FIELD)
        });
      }
      var selection = null;
      try {
        var current = window.getSelection();
        if (current && current.rangeCount > 0 && !current.isCollapsed) { selection = text(String(current), 4096); }
      } catch (e) { selection = null; }
      return {
        title: text(document.title, 200),
        path: String(location.pathname).slice(0, 512),
        headings: headings,
        selection: selection,
        ready: String(document.readyState)
      };
    }

    function region(slot, target, attribute) {
      var id = target || slot.id;
      var found = document.querySelectorAll('[' + attribute + ']');
      for (var i = 0; i < found.length; i++) {
        if (found[i].getAttribute(attribute) === id) { return found[i]; }
      }
      return null;
    }

    function regionId(element) { return element && element.getAttribute ? element.getAttribute('data-webui-extension-output') || '' : ''; }

    function replaceSelection(body) {
      try {
        var current = window.getSelection();
        if (!current || current.rangeCount === 0 || current.isCollapsed) { return false; }
        var range = current.getRangeAt(0);
        var node = range.startContainer;
        var element = node && node.nodeType === 1 ? node : (node ? node.parentElement : null);
        if (!element || !element.closest || !element.closest('[contenteditable]')) { return false; }
        range.deleteContents();
        range.insertNode(document.createTextNode(body));
        return true;
      } catch (e) { return false; }
    }

    function decode(payload) {
      if (typeof payload !== 'string' || payload.length === 0 ||
          payload.length > Math.ceil(MAX_PAYLOAD * 4 / 3) + 4 || !BASE64.test(payload)) {
        return null;
      }
      try {
        var raw = atob(payload);
        if (raw.length > MAX_PAYLOAD) { return null; }
        var bytes = new Uint8Array(raw.length);
        for (var i = 0; i < raw.length; i++) { bytes[i] = raw.charCodeAt(i); }
        return bytes;
      } catch (e) { return null; }
    }

    function decodeText(bytes) {
      try {
        if (typeof TextDecoder !== 'function') { return null; }
        return new TextDecoder('utf-8').decode(bytes);
      } catch (e) { return null; }
    }

    function writeSelection(slot, params, payload) {
      var body = param(params, 'text');
      var markup = param(params, 'html');
      var target = param(params, 'target');
      var present = 0;
      if (body !== null) { present++; }
      if (markup !== null) { present++; }
      if (payload !== undefined && payload !== null) { present++; }
      if (present !== 1) { return { ok: false, error: { code: 'bad-params' } }; }
      if (target !== null && !ID.test(target)) { return { ok: false, error: { code: 'bad-target' } }; }
      if (body !== null && body.length > MAX_TEXT) { return { ok: false, error: { code: 'too-large' } }; }
      if (markup !== null && markup.length > MAX_TEXT) { return { ok: false, error: { code: 'too-large' } }; }
      var bytes = null;
      if (payload !== undefined && payload !== null) {
        bytes = decode(payload);
        if (bytes === null) { return { ok: false, error: { code: 'bad-payload' } }; }
      }
      var sink = region(slot, target, 'data-webui-extension-output');
      if (!sink) {
        if (body !== null && replaceSelection(body)) {
          return { ok: true, value: { written: body.length, target: 'selection' } };
        }
        return { ok: false, error: { code: 'no-target' } };
      }
      if (body !== null) {
        sink.textContent = body;
        return { ok: true, value: { written: body.length, target: regionId(sink) } };
      }
      if (bytes !== null) {
        var decoded = decodeText(bytes);
        if (decoded === null) { return { ok: false, error: { code: 'bad-payload' } }; }
        sink.textContent = decoded;
        return { ok: true, value: { written: decoded.length, target: regionId(sink), binary: bytes.length } };
      }
      var engine = window.WebUIEngine;
      var sanitize = engine && engine.sanitize;
      if (typeof sanitize !== 'function') {
        return { ok: false, error: { code: 'no-sanitizer' } };
      }
      var fragment;
      try { fragment = sanitize(markup, sink); }
      catch (e) { return { ok: false, error: { code: 'bad-markup' } }; }
      sink.appendChild(fragment);
      return { ok: true, value: { appended: true, sanitized: true, target: regionId(sink) } };
    }

    function notify(slot, params) {
      var body = param(params, 'text');
      if (body === null) { return { ok: false, error: { code: 'bad-params' } }; }
      if (body.length > 4096) { body = body.slice(0, 4096); }
      var status = region(slot, null, 'data-webui-extension-status');
      if (status) { status.textContent = body; }
      else if (typeof toast === 'function') { toast(body); }
      else { return { ok: false, error: { code: 'no-target' } }; }
      return { ok: true, value: { notified: true, target: status ? 'region' : 'toast' } };
    }

    function replyOk(slot, id, value) {
      post(slot, { webui: PROTOCOL, v: VERSION, kind: 'response', id: id, ok: true, result: value });
    }

    function replyError(slot, id, error) {
      post(slot, { webui: PROTOCOL, v: VERSION, kind: 'response', id: id, ok: false, error: error });
    }

    function post(slot, message) {
      if (!slot.port) { return; }
      try { slot.port.postMessage(message); } catch (e) { }
    }

    function snapshot() {
      var copy = {};
      for (var key in denials) { if (has(denials, key)) { copy[key] = denials[key]; } }
      return {
        version: VERSION,
        slots: slots.length,
        handshakes: handshakes,
        refused: refused,
        requests: requests,
        served: served,
        denied: denied,
        cancelled: cancelled,
        badFrames: badFrames,
        throttled: throttled,
        denials: copy
      };
    }

    function describe() {
      var out = [];
      for (var i = 0; i < slots.length; i++) {
        var grants = [];
        for (var name in slots[i].grants) { if (has(slots[i].grants, name)) { grants.push(name); } }
        out.push({
          id: slots[i].id, origin: slots[i].origin, state: slots[i].state,
          denied: slots[i].denied, capabilities: grants.sort()
        });
      }
      return out;
    }

    function scan() {
      var found = document.querySelectorAll('[data-webui-extension]');
      for (var i = 0; i < found.length; i++) { wire(found[i]); }
    }

    function onReady() { scan(); }

    function stop() {
      window.removeEventListener('message', onMessage);
      document.removeEventListener('DOMContentLoaded', onReady);
      for (var i = 0; i < slots.length; i++) {
        if (slots[i].port) { try { slots[i].port.close(); } catch (e) { } }
        slots[i].port = null;
      }
      slots = [];
      if (window.WebUIExtensions === api) {
        try { delete window.WebUIExtensions; } catch (e) { window.WebUIExtensions = undefined; }
      }
    }

    var api = { version: VERSION, scan: scan, stats: snapshot, slots: describe, stop: stop };
    window.WebUIExtensions = api;
    window.addEventListener('message', onMessage);
    if (document.readyState === 'loading') { document.addEventListener('DOMContentLoaded', onReady); }
    else { scan(); }
    return api;
  }
  var stopAfterPatch = window.WebUIEngine && window.WebUIEngine.on && typeof window.WebUIEngine.on.afterPatch === 'function'
    ? window.WebUIEngine.on.afterPatch(function () { if (extensionHost) { extensionHost.scan(); } })
    : null;
  extensionHost = createExtensionHost(toast);
  return function () {
    if (typeof stopAfterPatch === 'function') { stopAfterPatch(); stopAfterPatch = null; }
    if (extensionHost) { extensionHost.stop(); extensionHost = null; }
  };
