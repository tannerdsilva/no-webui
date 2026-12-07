(function () {
  'use strict';
  if (window.WebUIABIEditor) { return; }

  var VERSION = '1.0.0';
  var BATCH_MS = 90;
  var PRESENCE_MS = 45;
  var REMOTE_TTL_MS = 6000;
  var HEADER_BYTES = 16;
  var LANE_DURABLE = 0;
  var LANE_PRESENCE = 1;
  var LANE_CONTROL = 3;
  var KIND_HELLO = 4;
  var KIND_HELLO_ACK = 5;
  var KIND_REFUSED = 6;
  var PEER_COLORS = ['#e11d48', '#7c3aed', '#0891b2', '#ca8a04', '#db2777', '#059669'];
  var CARET_COLOR = '#1d4ed8';
  var SELECTION_COLOR = 'rgba(37,99,235,0.20)';

  var mounts = [];

  function roomHash(room) {
    var hash = 2166136261;
    for (var i = 0; i < room.length; i++) {
      hash ^= room.charCodeAt(i);
      hash = Math.imul(hash, 16777619) >>> 0;
    }
    return hash >>> 0;
  }

  function nowMs() {
    return (typeof performance !== 'undefined' && performance.now) ? performance.now() : Date.now();
  }

  function moduleFor(state) {
    var engine = window.WebUIEngine;
    if (!engine || !engine.graphics || typeof engine.graphics.module !== 'function') { return null; }
    var mod = engine.graphics.module(state.name);
    if (!mod || mod.dead || !mod.exports) { return null; }
    return mod;
  }

  function moduleString(mod, pointer) {
    if (!pointer || !mod.exports || !mod.exports.memory) { return null; }
    var memory = mod.exports.memory.buffer;
    if (pointer + 4 > memory.byteLength) { return null; }
    var length = new DataView(memory, pointer, 4).getUint32(0, true);
    if (length === 0 || pointer + 4 + length > memory.byteLength) { return null; }
    return new TextDecoder().decode(new Uint8Array(memory, pointer + 4, length));
  }

  function request(state, payload) {
    var mod = moduleFor(state);
    if (!mod || typeof mod.exports.webui_editor_call !== 'function') { return null; }
    if (typeof mod.exports.webui_alloc !== 'function' || typeof mod.exports.webui_free !== 'function') { return null; }
    var bytes = new TextEncoder().encode(JSON.stringify(payload));
    var pointer = 0;
    try { pointer = mod.exports.webui_alloc(bytes.length); } catch (error) { return null; }
    if (!pointer) { return null; }
    new Uint8Array(mod.exports.memory.buffer, pointer, bytes.length).set(bytes);
    var output = 0;
    try {
      output = mod.exports.webui_editor_call(pointer, bytes.length);
    } finally {
      try { mod.exports.webui_free(pointer); } catch (cleanup) { }
    }
    var text = moduleString(mod, output);
    if (!text) { return null; }
    try { return JSON.parse(text); } catch (error) { return null; }
  }

  function hexToBytes(text) {
    if (typeof text !== 'string' || text.length % 2 !== 0) { return null; }
    var out = new Uint8Array(text.length / 2);
    for (var i = 0; i < out.length; i++) {
      var high = text.charCodeAt(i * 2);
      var low = text.charCodeAt(i * 2 + 1);
      var a = high >= 97 ? high - 87 : high >= 65 ? high - 55 : high - 48;
      var b = low >= 97 ? low - 87 : low >= 65 ? low - 55 : low - 48;
      if (a < 0 || a > 15 || b < 0 || b > 15) { return null; }
      out[i] = (a << 4) | b;
    }
    return out;
  }

  function bytesToHex(bytes) {
    var table = '0123456789abcdef';
    var out = '';
    for (var i = 0; i < bytes.length; i++) {
      out += table.charAt(bytes[i] >> 4) + table.charAt(bytes[i] & 15);
    }
    return out;
  }

  function stamp() {
    return Date.now() >>> 0;
  }

  function peerColor(peer) {
    return PEER_COLORS[peer % PEER_COLORS.length];
  }

  function setText(state, name, value) {
    if (!state.labels[name]) { return; }
    if (state.labels[name].textContent !== value) { state.labels[name].textContent = value; }
  }

  function updateLabels(state) {
    var reply = state.reply;
    if (!reply || !reply.doc) { return; }
    setText(state, 'caret', reply.caret.block + ':' + reply.caret.offset);
    setText(state, 'words', reply.doc.words + ' words');
    setText(state, 'digest', reply.doc.digest.slice(0, 8));
    setText(state, 'meta', reply.doc.characters + ' chars · ' + reply.doc.blocks.length + ' blocks');
    var peers = Object.keys(state.remotes).length;
    setText(state, 'remote', peers === 0 ? 'no peers' : peers + ' peer' + (peers === 1 ? '' : 's'));
  }

  function overlaySize(state) {
    var canvas = state.overlay;
    if (!canvas) { return { width: 0, height: 0, dpr: 1 }; }
    var dpr = window.devicePixelRatio || 1;
    var width = canvas.clientWidth || canvas.parentElement.clientWidth || 0;
    var height = canvas.clientHeight || canvas.parentElement.clientHeight || 0;
    var pixelWidth = Math.max(1, Math.round(width * dpr));
    var pixelHeight = Math.max(1, Math.round(height * dpr));
    if (canvas.width !== pixelWidth) { canvas.width = pixelWidth; }
    if (canvas.height !== pixelHeight) { canvas.height = pixelHeight; }
    return { width: width, height: height, dpr: dpr };
  }

  function paintOverlay(state) {
    var canvas = state.overlay;
    if (!canvas) { return; }
    var context = canvas.getContext('2d');
    if (!context) { return; }
    var size = overlaySize(state);
    context.setTransform(size.dpr, 0, 0, size.dpr, 0, 0);
    context.clearRect(0, 0, size.width, size.height);
    var reply = state.reply;
    if (!reply || !reply.caret) { return; }

    if (reply.selection && !reply.selection.collapsed && reply.selection.rects) {
      context.fillStyle = SELECTION_COLOR;
      for (var i = 0; i < reply.selection.rects.length; i++) {
        var rect = reply.selection.rects[i];
        context.fillRect(rect.x, rect.y, rect.width, rect.height);
      }
    }

    var peers = state.remotes;
    var cutoff = Date.now() - REMOTE_TTL_MS;
    for (var key in peers) {
      if (!Object.prototype.hasOwnProperty.call(peers, key)) { continue; }
      var remote = peers[key];
      if (remote.at < cutoff) { delete peers[key]; continue; }
      context.fillStyle = peerColor(remote.peer);
      context.fillRect(remote.x, remote.y, 2, remote.height || 17);
      context.fillRect(remote.x, remote.y - 3, 18, 2);
      context.font = '10px system-ui,-apple-system,sans-serif';
      context.textBaseline = 'bottom';
      context.fillText('#' + remote.peer, remote.x + 3, remote.y - 5);
    }

    var caret = reply.caret;
    context.fillStyle = CARET_COLOR;
    context.fillRect(caret.x, caret.y, 2, caret.height);
    state.caretRect = { x: caret.x, y: caret.y, height: caret.height };
  }

  function schedulePaint(state) {
    if (state.paintQueued) { return; }
    state.paintQueued = true;
    var run = function () {
      state.paintQueued = false;
      paintOverlay(state);
    };
    if (window.requestAnimationFrame) { window.requestAnimationFrame(run); }
    else { setTimeout(run, 16); }
  }

  function writeHeader(bytes, lane, msgKind, flags, seq, hash) {
    bytes[0] = 2;
    bytes[1] = lane;
    bytes[2] = msgKind;
    bytes[3] = flags;
    bytes[4] = (hash >>> 24) & 255;
    bytes[5] = (hash >>> 16) & 255;
    bytes[6] = (hash >>> 8) & 255;
    bytes[7] = hash & 255;
    var high = Math.floor(seq / 4294967296);
    var low = seq >>> 0;
    bytes[8] = (high >>> 24) & 255;
    bytes[9] = (high >>> 16) & 255;
    bytes[10] = (high >>> 8) & 255;
    bytes[11] = high & 255;
    bytes[12] = (low >>> 24) & 255;
    bytes[13] = (low >>> 16) & 255;
    bytes[14] = (low >>> 8) & 255;
    bytes[15] = low & 255;
  }

  function sendFrame(state, lane, msgKind, payload) {
    if (!state.ws || state.ws.readyState !== 1) { return false; }
    var frame = new Uint8Array(HEADER_BYTES + payload.length);
    writeHeader(frame, lane, msgKind, 0, state.seq++, state.roomHash);
    frame.set(payload, HEADER_BYTES);
    state.ws.send(frame);
    state.framesSent++;
    return true;
  }

  function sendHello(state) {
    var payload = new Uint8Array(5);
    payload[0] = (state.peer >>> 24) & 255;
    payload[1] = (state.peer >>> 16) & 255;
    payload[2] = (state.peer >>> 8) & 255;
    payload[3] = state.peer & 255;
    payload[4] = 1;
    sendFrame(state, LANE_CONTROL, KIND_HELLO, payload);
  }

  function connect(state) {
    if (state.ws || typeof WebSocket === 'undefined') { return; }
    var scheme = window.location.protocol === 'https:' ? 'wss://' : 'ws://';
    try { state.ws = new WebSocket(scheme + window.location.host + '/ws'); } catch (error) { state.ws = null; return; }
    state.ws.binaryType = 'arraybuffer';
    state.ws.onopen = function () {
      state.connected = true;
      sendHello(state);
      flushBatch(state);
      sendPresence(state, true);
    };
    state.ws.onclose = function () {
      state.connected = false;
      state.ws = null;
      if (state.reconnectTimer) { return; }
      state.reconnectTimer = setTimeout(function () {
        state.reconnectTimer = null;
        connect(state);
      }, 900);
    };
    state.ws.onerror = function () { };
    state.ws.onmessage = function (event) {
      if (!(event.data instanceof ArrayBuffer)) { return; }
      onFrame(state, new Uint8Array(event.data));
    };
  }

  function onFrame(state, bytes) {
    if (bytes.length < HEADER_BYTES || bytes[0] !== 2) { return; }
    var lane = bytes[1];
    state.framesReceived++;
    if (lane === LANE_CONTROL) {
      if (bytes[2] === KIND_HELLO_ACK) { state.bound = true; }
      else if (bytes[2] === KIND_REFUSED) { state.refused++; }
      return;
    }
    var payload = bytes.subarray(HEADER_BYTES);
    if (lane === LANE_PRESENCE) {
      applyPresence(state, payload);
    } else if (lane === LANE_DURABLE) {
      applyBatch(state, payload);
    }
  }

  function applyPresence(state, payload) {
    if (payload.length < 24) { return; }
    var view = new DataView(payload.buffer, payload.byteOffset, payload.length);
    var peer = view.getUint32(0);
    if (peer === state.peer) { return; }
    var x = view.getFloat32(4);
    var y = view.getFloat32(8);
    var block = view.getUint32(12);
    var offset = view.getUint32(16);
    var height = view.getFloat32(20);
    state.remotes[peer] = { peer: peer, x: x, y: y, block: block, offset: offset, height: height, at: Date.now() };
    state.remoteSeen++;
    schedulePaint(state);
  }

  function applyBatch(state, payload) {
    if (payload.length < 4) { return; }
    var view = new DataView(payload.buffer, payload.byteOffset, payload.length);
    var count = view.getUint32(0);
    var offset = 4;
    var steps = [];
    for (var i = 0; i < count && offset + 4 <= payload.length; i++) {
      var length = view.getUint32(offset);
      offset += 4;
      if (offset + length > payload.length) { break; }
      steps.push(bytesToHex(payload.subarray(offset, offset + length)));
      offset += length;
    }
    if (!steps.length) { return; }
    var reply = request(state, { op: 'apply', steps: steps });
    if (!reply || !reply.ok) { return; }
    state.remoteSteps += reply.applied || 0;
    state.remoteApplied++;
    state.modelMutations++;
    adopt(state, reply, 0);
  }

  function adopt(state, reply, elapsed) {
    state.reply = reply;
    state.lastCallMs = elapsed;
    updateLabels(state);
    schedulePaint(state);
  }

  function ensureState(state) {
    if (state.reply) { return true; }
    var reply = request(state, { op: 'state' });
    if (reply && reply.ok) {
      adopt(state, reply, 0);
      connect(state);
      return true;
    }
    return false;
  }

  function retryInit(state) {
    if (ensureState(state)) { return; }
    if (state.initTimer) { return; }
    state.initTimer = setTimeout(function () {
      state.initTimer = null;
      retryInit(state);
    }, 120);
  }

  function edit(state, payload) {
    if (!ensureState(state)) { state.failures++; return null; }
    if (state.composing) {
      state.blockedMidComposition++;
      return null;
    }
    var started = nowMs();
    var reply = request(state, payload);
    var elapsed = nowMs() - started;
    if (!reply || !reply.ok) { state.failures++; return null; }
    state.modelMutations++;
    adopt(state, reply, elapsed);
    if (reply.steps && reply.steps.length) {
      for (var i = 0; i < reply.steps.length; i++) {
        if (state.outbox.length >= 4096) { state.outbox.shift(); }
        state.outbox.push(reply.steps[i]);
      }
      state.stepsMinted += reply.steps.length;
      scheduleBatch(state);
    }
    schedulePresence(state);
    return reply;
  }

  function scheduleBatch(state) {
    if (state.batchTimer) { return; }
    state.batchTimer = setTimeout(function () {
      state.batchTimer = null;
      flushBatch(state);
    }, BATCH_MS);
  }

  function flushBatch(state) {
    if (!state.outbox.length) { return; }
    if (!state.ws || state.ws.readyState !== 1) { return; }
    var steps = state.outbox;
    var bytes = [];
    var total = 4;
    for (var i = 0; i < steps.length; i++) {
      var step = hexToBytes(steps[i]);
      if (!step) { continue; }
      bytes.push(step);
      total += 4 + step.length;
    }
    if (!bytes.length) { state.outbox = []; return; }
    var payload = new Uint8Array(total);
    var view = new DataView(payload.buffer);
    view.setUint32(0, bytes.length);
    var offset = 4;
    for (var j = 0; j < bytes.length; j++) {
      view.setUint32(offset, bytes[j].length);
      offset += 4;
      payload.set(bytes[j], offset);
      offset += bytes[j].length;
    }
    if (sendFrame(state, LANE_DURABLE, 1, payload)) {
      state.batches++;
      state.stepsSent += bytes.length;
      state.committedOutbox += bytes.length;
      state.outbox = [];
      state.lastBatchAt = Date.now();
    }
  }

  function schedulePresence(state) {
    if (state.presenceTimer) { return; }
    state.presenceTimer = setTimeout(function () {
      state.presenceTimer = null;
      sendPresence(state, false);
    }, PRESENCE_MS);
  }

  function sendPresence(state, force) {
    if (!state.reply || !state.reply.caret) { return; }
    if (!state.ws || state.ws.readyState !== 1) { return; }
    var caret = state.reply.caret;
    if (!force && state.lastPresence && caret.block === state.lastPresence.block && caret.offset === state.lastPresence.offset) {
      return;
    }
    var payload = new Uint8Array(24);
    var view = new DataView(payload.buffer);
    view.setUint32(0, state.peer);
    view.setFloat32(4, caret.x);
    view.setFloat32(8, caret.y);
    view.setUint32(12, caret.block);
    view.setUint32(16, caret.offset);
    view.setFloat32(20, caret.height);
    if (sendFrame(state, LANE_PRESENCE, 1, payload)) {
      state.presenceSent++;
      state.lastPresence = { block: caret.block, offset: caret.offset };
    }
  }

  function focusProxy(state) {
    if (!state.proxy) { return; }
    try { state.proxy.focus({ preventScroll: true }); } catch (error) { try { state.proxy.focus(); } catch (ignored) { } }
  }

  function caretFromPoint(state, event) {
    var rect = state.canvas.getBoundingClientRect();
    var x = event.clientX - rect.left;
    var y = event.clientY - rect.top;
    var reply = request(state, { op: 'hit', x: x, y: y });
    if (!reply || !reply.ok) { return; }
    adopt(state, reply, 0);
    state.clicks++;
    schedulePresence(state);
  }

  function toggleMark(state, mark) {
    return edit(state, { op: 'format', mark: mark });
  }

  function move(state, unit, delta, extend) {
    return edit(state, { op: 'move', unit: unit, delta: delta, extend: !!extend });
  }

  function paste(state, html, text) {
    return edit(state, { op: 'paste', html: html || '', text: text || '' });
  }

  function compositionStart(state) {
    state.composing = true;
    state.compositionData = '';
    state.compositionStartedAt = nowMs();
    state.mutationsAtStart = state.modelMutations;
    state.digestAtStart = state.reply ? state.reply.doc.digest : '';
    state.domAtStart = state.domMutations;
    state.compositions++;
  }

  function compositionUpdate(state, data) {
    state.compositionData = data || '';
    state.compositionUpdates++;
    if (state.labels.composing) { state.labels.composing.textContent = state.compositionData; }
  }

  function compositionEnd(state, data) {
    state.composing = false;
    var committed = data || state.compositionData || '';
    state.compositionData = '';
    if (state.proxy) { state.proxy.value = ''; }
    state.compositionsEnded++;
    if (!committed.length) {
      state.compositionCancels++;
      if (state.labels.composing) { state.labels.composing.textContent = ''; }
      return;
    }
    var reply = request(state, { op: 'insert', text: committed });
    if (reply && reply.ok) {
      state.committedCharacters += committed.length;
      state.modelMutations++;
      adopt(state, reply, 0);
      if (reply.steps && reply.steps.length) {
        for (var i = 0; i < reply.steps.length; i++) { state.outbox.push(reply.steps[i]); }
        state.stepsMinted += reply.steps.length;
        scheduleBatch(state);
      }
      schedulePresence(state);
    }
    if (state.labels.composing) { state.labels.composing.textContent = ''; }
  }

  function handleBeforeInput(state, event) {
    if (!event) { return; }
    if (state.composing || event.isComposing) { return; }
    var type = event.inputType || '';
    if (type === 'insertCompositionText' || type === 'deleteCompositionText') { return; }
    var handled = false;
    if (type === 'insertText') {
      if (event.data) { edit(state, { op: 'insert', text: event.data }); handled = true; }
    } else if (type === 'insertParagraph' || type === 'insertLineBreak') {
      edit(state, { op: 'newline' }); handled = true;
    } else if (type === 'deleteContentBackward') {
      edit(state, { op: 'backspace' }); handled = true;
    } else if (type === 'deleteContentForward') {
      edit(state, { op: 'delete' }); handled = true;
    } else if (type === 'insertFromPaste' || type === 'insertFromPasteAsQuotation') {
      var data = event.dataTransfer;
      paste(state, data ? data.getData('text/html') : '', data ? data.getData('text/plain') : '');
      handled = true;
    } else if (type === 'formatBold') {
      toggleMark(state, 'bold'); handled = true;
    } else if (type === 'formatItalic') {
      toggleMark(state, 'italic'); handled = true;
    } else if (type === 'formatUnderline') {
      toggleMark(state, 'underline'); handled = true;
    }
    if (handled) {
      event.preventDefault();
      state.beforeInputHandled++;
      if (state.proxy) { state.proxy.value = ''; }
    }
  }

  function handleKeyDown(state, event) {
    if (state.composing || event.isComposing || event.keyCode === 229) { return; }
    var meta = event.metaKey || event.ctrlKey;
    var key = event.key;
    var shift = event.shiftKey;
    if (meta && !event.altKey) {
      var lower = (key || '').toLowerCase();
      if (lower === 'z') {
        event.preventDefault();
        edit(state, { op: shift ? 'redo' : 'undo' });
        return;
      }
      if (lower === 'y') {
        event.preventDefault();
        edit(state, { op: 'redo' });
        return;
      }
      if (lower === 'b') { event.preventDefault(); toggleMark(state, 'bold'); return; }
      if (lower === 'i') { event.preventDefault(); toggleMark(state, 'italic'); return; }
      if (lower === 'u') { event.preventDefault(); toggleMark(state, 'underline'); return; }
      if (lower === 'a') { event.preventDefault(); edit(state, { op: 'move', unit: 'docStart', delta: 0, extend: false }); edit(state, { op: 'move', unit: 'docEnd', delta: 0, extend: true }); return; }
    }
    switch (key) {
      case 'ArrowLeft':
        event.preventDefault();
        move(state, event.altKey ? 'word' : 'char', -1, shift);
        return;
      case 'ArrowRight':
        event.preventDefault();
        move(state, event.altKey ? 'word' : 'char', 1, shift);
        return;
      case 'ArrowUp':
        event.preventDefault();
        move(state, 'line', -1, shift);
        return;
      case 'ArrowDown':
        event.preventDefault();
        move(state, 'line', 1, shift);
        return;
      case 'Home':
        event.preventDefault();
        move(state, meta ? 'docStart' : 'lineStart', -1, shift);
        return;
      case 'End':
        event.preventDefault();
        move(state, meta ? 'docEnd' : 'lineEnd', 1, shift);
        return;
      case 'Backspace':
        event.preventDefault();
        edit(state, { op: 'backspace' });
        return;
      case 'Delete':
        event.preventDefault();
        edit(state, { op: 'delete' });
        return;
      case 'Enter':
        event.preventDefault();
        edit(state, { op: 'newline' });
        return;
      default:
        return;
    }
  }

  function handleKeyUp(state, event) {
    if (!event) { return; }
    if (state.composing || event.isComposing) { return; }
    if (event.key === 'Process' || event.keyCode === 229) { return; }
    if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight' && event.key !== 'ArrowUp' &&
        event.key !== 'ArrowDown' && event.key !== 'Home' && event.key !== 'End' &&
        event.key !== 'PageUp' && event.key !== 'PageDown') { return; }
    var reply = request(state, { op: 'state' });
    if (reply && reply.ok) { adopt(state, reply, 0); }
  }

  function handlePaste(state, event) {
    if (!event || !event.clipboardData) { return; }
    event.preventDefault();
    paste(state, event.clipboardData.getData('text/html'), event.clipboardData.getData('text/plain'));
    state.pasteEvents++;
  }

  function mount(surface) {
    var name = surface.getAttribute('data-webui-editor');
    if (!name) { return null; }
    var root = (surface.closest && surface.closest('[data-webui-island]')) || surface.parentElement || surface;
    var state = {
      name: name,
      region: root,
      surface: surface,
      canvas: surface.querySelector('canvas[data-doc-canvas]'),
      overlay: surface.querySelector('canvas[data-doc-overlay]'),
      proxy: surface.querySelector('textarea[data-doc-proxy]'),
      room: root.getAttribute('data-doc-room') || 'docs',
      peer: parseInt(root.getAttribute('data-doc-peer') || '1', 10) || 1,
      labels: {
        caret: root.querySelector('[data-doc-caret]'),
        words: root.querySelector('[data-doc-words]'),
        digest: root.querySelector('[data-doc-digest]'),
        meta: root.querySelector('[data-doc-meta]'),
        remote: root.querySelector('[data-doc-remote]'),
        composing: root.querySelector('[data-doc-composing]')
      },
      reply: null,
      composing: false,
      compositionData: '',
      compositionUpdates: 0,
      compositions: 0,
      compositionsEnded: 0,
      compositionCancels: 0,
      committedCharacters: 0,
      blockedMidComposition: 0,
      mutationsAtStart: 0,
      domAtStart: 0,
      digestAtStart: '',
      modelMutations: 0,
      domMutations: 0,
      beforeInputHandled: 0,
      pasteEvents: 0,
      clicks: 0,
      failures: 0,
      stepsMinted: 0,
      stepsSent: 0,
      committedOutbox: 0,
      batches: 0,
      outbox: [],
      batchTimer: null,
      presenceTimer: null,
      presenceSent: 0,
      lastPresence: null,
      remotes: {},
      remoteSeen: 0,
      remoteSteps: 0,
      remoteApplied: 0,
      ws: null,
      connected: false,
      bound: false,
      refused: 0,
      reconnectTimer: null,
      seq: 1,
      framesSent: 0,
      framesReceived: 0,
      roomHash: roomHash(root.getAttribute('data-doc-room') || 'docs'),
      caretRect: null,
      lastCallMs: 0,
      observer: null,
      initTimer: null,
      typing: []
    };
    if (!state.canvas || !state.overlay || !state.proxy) { return null; }

    ensureState(state);

    var proxy = state.proxy;
    proxy.addEventListener('compositionstart', function (event) { compositionStart(state); });
    proxy.addEventListener('compositionupdate', function (event) { compositionUpdate(state, event.data); });
    proxy.addEventListener('compositionend', function (event) { compositionEnd(state, event.data); });
    proxy.addEventListener('beforeinput', function (event) { handleBeforeInput(state, event); }, true);
    proxy.addEventListener('keydown', function (event) { handleKeyDown(state, event); }, true);
    proxy.addEventListener('keyup', function (event) { handleKeyUp(state, event); }, true);
    proxy.addEventListener('paste', function (event) { handlePaste(state, event); }, true);
    proxy.addEventListener('input', function () {
      if (state.composing || state.beforeInputHandled > 0) { return; }
      var value = proxy.value;
      if (!value) { return; }
      proxy.value = '';
      edit(state, { op: 'insert', text: value });
    });

    var pointerTarget = state.canvas;
    pointerTarget.addEventListener('pointerdown', function (event) {
      event.preventDefault();
      focusProxy(state);
      caretFromPoint(state, event);
    }, true);
    pointerTarget.addEventListener('pointerup', function () { focusProxy(state); }, true);

    state.canvas.addEventListener('resize', function () { schedulePaint(state); });

    if (window.MutationObserver) {
      state.observer = new MutationObserver(function (records) {
        state.domMutations += records.length;
      });
      state.observer.observe(state.surface, {
        subtree: true, childList: true, characterData: true, attributes: true
      });
    }
    if (window.ResizeObserver) {
      state.resizeObserver = new ResizeObserver(function () { schedulePaint(state); });
      state.resizeObserver.observe(surface);
    }

    retryInit(state);
    connect(state);
    schedulePaint(state);
    updateLabels(state);
    mounts.push(state);
    return state;
  }

  function mountAll() {
    var surfaces = document.querySelectorAll('[data-webui-editor]');
    for (var i = 0; i < surfaces.length; i++) {
      var surface = surfaces[i];
      if (surface.__webuiEditorState) { continue; }
      var state = mount(surface);
      if (state) { surface.__webuiEditorState = state; }
    }
  }

  function region(name) {
    for (var i = 0; i < mounts.length; i++) {
      if (mounts[i].name === name) { return mounts[i]; }
    }
    return null;
  }

  function stats(name) {
    var state = region(name);
    if (!state) { return null; }
    var reply = state.reply;
    var typing = state.typing.slice().sort(function (a, b) { return a - b; });
    var pct = function (fraction) {
      return typing.length ? typing[Math.floor(fraction * (typing.length - 1))] : 0;
    };
    return {
      version: VERSION,
      peer: state.peer,
      room: state.room,
      bound: state.bound,
      connected: state.connected,
      composing: state.composing,
      compositions: state.compositions,
      compositionsEnded: state.compositionsEnded,
      compositionCancels: state.compositionCancels,
      compositionUpdates: state.compositionUpdates,
      committedCharacters: state.committedCharacters,
      blockedMidComposition: state.blockedMidComposition,
      mutationsAtStart: state.mutationsAtStart,
      modelMutations: state.modelMutations,
      domMutations: state.domMutations,
      domAtStart: state.domAtStart,
      beforeInputHandled: state.beforeInputHandled,
      pasteEvents: state.pasteEvents,
      clicks: state.clicks,
      failures: state.failures,
      stepsMinted: state.stepsMinted,
      stepsSent: state.stepsSent,
      batches: state.batches,
      pendingSteps: state.outbox.length,
      presenceSent: state.presenceSent,
      remoteSeen: state.remoteSeen,
      remoteSteps: state.remoteSteps,
      remoteApplied: state.remoteApplied,
      remotes: Object.keys(state.remotes).length,
      remoteList: Object.keys(state.remotes).map(function (key) {
        var remote = state.remotes[key];
        return { peer: remote.peer, x: remote.x, y: remote.y, height: remote.height, block: remote.block, offset: remote.offset };
      }),
      framesSent: state.framesSent,
      framesReceived: state.framesReceived,
      refused: state.refused,
      caret: reply ? reply.caret : null,
      caretRect: state.caretRect,
      selection: reply ? reply.selection : null,
      digest: reply ? reply.doc.digest : '',
      history: reply ? reply.history : null,
      doc: reply ? reply.doc : null,
      layout: reply ? reply.stats : null,
      lastCallMs: state.lastCallMs,
      typing: {
        count: typing.length,
        p50: pct(0.5),
        p95: pct(0.95),
        p99: pct(0.99),
        max: typing.length ? typing[typing.length - 1] : 0
      }
    };
  }

  window.WebUIABIEditor = {
    version: VERSION,
    mountAll: mountAll,
    region: region,
    stats: stats,
    call: function (name, payload) {
      var state = region(name);
      if (!state) { return null; }
      return edit(state, payload || {});
    },
    query: function (name, payload) {
      var state = region(name);
      if (!state) { return null; }
      return request(state, payload || { op: 'state' });
    },
    type: function (name, text) {
      var state = region(name);
      if (!state || !state.proxy) { return null; }
      var started = nowMs();
      var event = new InputEvent('beforeinput', {
        inputType: 'insertText', data: text, bubbles: true, cancelable: true
      });
      state.proxy.dispatchEvent(event);
      state.typing.push(nowMs() - started);
      if (state.typing.length > 512) { state.typing.shift(); }
      return state.reply;
    },
    key: function (name, key, options) {
      var state = region(name);
      if (!state || !state.proxy) { return null; }
      var event = new KeyboardEvent('keydown', {
        key: key,
        keyCode: (options && options.keyCode) || 0,
        shiftKey: !!(options && options.shiftKey),
        metaKey: !!(options && options.metaKey),
        altKey: !!(options && options.altKey),
        bubbles: true,
        cancelable: true
      });
      var started = nowMs();
      state.proxy.dispatchEvent(event);
      state.typing.push(nowMs() - started);
      if (state.typing.length > 512) { state.typing.shift(); }
      return state.reply;
    },
    composition: function (name, phases) {
      var state = region(name);
      if (!state || !state.proxy) { return null; }
      for (var i = 0; i < phases.length; i++) {
        var phase = phases[i];
        var event = new CompositionEvent(phase.type, {
          data: phase.data || '', bubbles: true, cancelable: true
        });
        state.proxy.dispatchEvent(event);
      }
      return stats(name);
    },
    select: function (name, block, offset, focusBlock, focusOffset) {
      var state = region(name);
      if (!state) { return null; }
      ensureState(state);
      request(state, { op: 'setCaret', block: block, offset: offset });
      var reply = request(state, { op: 'setCaret', block: focusBlock === undefined ? block : focusBlock, offset: focusOffset === undefined ? offset : focusOffset });
      if (reply && reply.ok) { adopt(state, reply, 0); schedulePresence(state); }
      return reply;
    },
    flush: function (name) {
      var state = region(name);
      if (!state) { return null; }
      if (state.batchTimer) { clearTimeout(state.batchTimer); state.batchTimer = null; }
      flushBatch(state);
      return stats(name);
    },
    paint: function (name) {
      var state = region(name);
      if (!state) { return null; }
      paintOverlay(state);
      return state.caretRect;
    }
  };
})();
