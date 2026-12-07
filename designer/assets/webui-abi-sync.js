(function () {
  'use strict';
  if (window.WebUIABISync) { return; }

  var VERSION = '2.0.0';
  var OP_BYTES = 38;
  var HEADER_BYTES = 16;
  var OP_FRAME_BYTES = HEADER_BYTES + OP_BYTES;
  var FLUSH_MS = 750;
  var RING_SLOTS = 512;
  var HISTORY_LIMIT = 200;
  var DB_NAME = 'webui-sync-v2';
  var LANE_DURABLE = 0;
  var LANE_PRESENCE = 1;
  var LANE_SYNC = 2;
  var LANE_CONTROL = 3;
  var KIND_HELLO = 4;
  var KIND_HELLO_ACK = 5;
  var KIND_REFUSED = 6;

  var ctx = null;
  var mounts = [];
  var timersCreated = 0;
  var framesSent = 0;
  var framesReceived = 0;
  var bcMessages = 0;
  var flushCount = 0;
  var persistedCount = 0;
  var flushTimer = null;
  var ring = new Uint8Array(OP_BYTES * RING_SLOTS);
  var ringMeta = new Array(RING_SLOTS);
  var ringHead = 0;
  var ringTail = 0;
  var ringCount = 0;
  var seqCounter = 0;
  var scratch = new ArrayBuffer(8);
  var scratchView = new DataView(scratch);
  var opFrame = new Uint8Array(OP_FRAME_BYTES);
  var sendBuffer = new Uint8Array(96);
  var presenceFrame = new Uint8Array(64);
  var presenceView = new DataView(presenceFrame.buffer);

  for (var slot = 0; slot < RING_SLOTS; slot++) {
    ringMeta[slot] = { seq: 0, key: '', ms: 0, local: false, sent: false, persisted: false };
  }

  function roomHash(room) {
    var hash = 2166136261;
    for (var i = 0; i < room.length; i++) {
      hash ^= room.charCodeAt(i);
      hash = Math.imul(hash, 16777619) >>> 0;
    }
    return hash >>> 0;
  }

  function floatBits(value) {
    scratchView.setFloat32(0, value);
    return scratchView.getUint32(0);
  }

  function stampGreater(a, b) {
    if (!b) { return true; }
    if (a.e !== b.e) { return a.e > b.e; }
    if (a.c !== b.c) { return a.c > b.c; }
    return a.p > b.p;
  }

  function stampKey(stamp) {
    return String(stamp.e) + ':' + String(stamp.c) + ':' + String(stamp.p);
  }

  function writeStamp(bytes, offset, stamp) {
    var high = Math.floor(stamp.e / 4294967296);
    var low = stamp.e >>> 0;
    bytes[offset] = (high >>> 24) & 255;
    bytes[offset + 1] = (high >>> 16) & 255;
    bytes[offset + 2] = (high >>> 8) & 255;
    bytes[offset + 3] = high & 255;
    bytes[offset + 4] = (low >>> 24) & 255;
    bytes[offset + 5] = (low >>> 16) & 255;
    bytes[offset + 6] = (low >>> 8) & 255;
    bytes[offset + 7] = low & 255;
    bytes[offset + 8] = (stamp.c >>> 24) & 255;
    bytes[offset + 9] = (stamp.c >>> 16) & 255;
    bytes[offset + 10] = (stamp.c >>> 8) & 255;
    bytes[offset + 11] = stamp.c & 255;
    bytes[offset + 12] = (stamp.p >>> 24) & 255;
    bytes[offset + 13] = (stamp.p >>> 16) & 255;
    bytes[offset + 14] = (stamp.p >>> 8) & 255;
    bytes[offset + 15] = stamp.p & 255;
  }

  function readStamp(bytes, offset) {
    var high = ((bytes[offset] << 24) >>> 0) + (bytes[offset + 1] << 16) + (bytes[offset + 2] << 8) + bytes[offset + 3];
    var low = ((bytes[offset + 4] << 24) >>> 0) + (bytes[offset + 5] << 16) + (bytes[offset + 6] << 8) + bytes[offset + 7];
    var counter = ((bytes[offset + 8] << 24) >>> 0) + (bytes[offset + 9] << 16) + (bytes[offset + 10] << 8) + bytes[offset + 11];
    var peer = ((bytes[offset + 12] << 24) >>> 0) + (bytes[offset + 13] << 16) + (bytes[offset + 14] << 8) + bytes[offset + 15];
    return { e: high * 4294967296 + low, c: counter, p: peer };
  }

  function encodeOp(slot, shape, pose, stamp) {
    var offset = slot * OP_BYTES;
    ring[offset] = 1;
    ring[offset + 1] = 0;
    ring[offset + 2] = (shape >>> 24) & 255;
    ring[offset + 3] = (shape >>> 16) & 255;
    ring[offset + 4] = (shape >>> 8) & 255;
    ring[offset + 5] = shape & 255;
    var x = floatBits(pose.x);
    var y = floatBits(pose.y);
    var rotation = floatBits(pose.rotation);
    var scale = floatBits(pose.scale);
    ring[offset + 6] = (x >>> 24) & 255;
    ring[offset + 7] = (x >>> 16) & 255;
    ring[offset + 8] = (x >>> 8) & 255;
    ring[offset + 9] = x & 255;
    ring[offset + 10] = (y >>> 24) & 255;
    ring[offset + 11] = (y >>> 16) & 255;
    ring[offset + 12] = (y >>> 8) & 255;
    ring[offset + 13] = y & 255;
    ring[offset + 14] = (rotation >>> 24) & 255;
    ring[offset + 15] = (rotation >>> 16) & 255;
    ring[offset + 16] = (rotation >>> 8) & 255;
    ring[offset + 17] = rotation & 255;
    ring[offset + 18] = (scale >>> 24) & 255;
    ring[offset + 19] = (scale >>> 16) & 255;
    ring[offset + 20] = (scale >>> 8) & 255;
    ring[offset + 21] = scale & 255;
    writeStamp(ring, offset + 22, stamp);
  }

  function decodeOp(bytes, offset) {
    if (bytes.length - offset < OP_BYTES) { return null; }
    if (bytes[offset] !== 1) { return null; }
    var shape = ((bytes[offset + 2] << 24) >>> 0) + (bytes[offset + 3] << 16) + (bytes[offset + 4] << 8) + bytes[offset + 5];
    var view = new DataView(bytes.buffer, bytes.byteOffset + offset, OP_BYTES);
    return {
      shape: shape >>> 0,
      pose: {
        x: view.getFloat32(6),
        y: view.getFloat32(10),
        rotation: view.getFloat32(14),
        scale: view.getFloat32(18)
      },
      stamp: readStamp(bytes, offset + 22)
    };
  }

  function mintStamp() {
    var now = Math.floor(Date.now() / 1000);
    if (now > ctx.stampSecond) {
      ctx.stampSecond = now;
      ctx.stampCounter = 0;
    } else {
      ctx.stampCounter = (ctx.stampCounter + 1) >>> 0;
      if (ctx.stampCounter === 0) { ctx.stampSecond = ctx.stampSecond + 1; }
    }
    return { e: ctx.stampSecond, c: ctx.stampCounter, p: ctx.peer };
  }

  function writeRing(shape, local) {
    if (ringCount >= RING_SLOTS) {
      flushNow();
      ringTail = ringHead;
      ringCount = 0;
    }
    var slot = ringHead;
    ringHead = (ringHead + 1) % RING_SLOTS;
    ringCount++;
    var meta = ringMeta[slot];
    meta.seq = ++seqCounter;
    meta.ms = Date.now();
    meta.local = local;
    meta.sent = false;
    meta.persisted = false;
    meta.key = '';
    ringMeta[slot] = meta;
    ctx.seq = meta.seq;
    return slot;
  }

  function documentPose(shape) {
    var entry = ctx.doc[shape];
    if (!entry) { return ctx.initial[shape] || { x: 0, y: 0, rotation: 0, scale: 1 }; }
    return entry;
  }

  function mergePose(shape, pose, stamp) {
    var entry = ctx.doc[shape];
    if (entry && !stampGreater(stamp, entry)) { return false; }
    ctx.doc[shape] = {
      x: pose.x,
      y: pose.y,
      rotation: pose.rotation,
      scale: pose.scale,
      e: stamp.e,
      c: stamp.c,
      p: stamp.p
    };
    return true;
  }

  function markAcked(stamp) {
    var key = stampKey(stamp);
    var slot = ctx.pendingKeys[key];
    if (slot === undefined) { return; }
    if (ringMeta[slot].key !== key) {
      delete ctx.pendingKeys[key];
      return;
    }
    ringMeta[slot].sent = true;
    delete ctx.pendingKeys[key];
  }

  function applyDecoded(record) {
    var key = stampKey(record.stamp);
    if (ctx.seen[key]) { return false; }
    ctx.seen[key] = 1;
    var changed = mergePose(record.shape, record.pose, record.stamp);
    if (changed) {
      ctx.merged++;
      paintCard(record.shape);
    }
    return changed;
  }

  function applyRemote(record) {
    var key = stampKey(record.stamp);
    if (ctx.seen[key]) {
      markAcked(record.stamp);
      return false;
    }
    applyDecoded(record);
    var slot = writeRing(record.shape, false);
    encodeOp(slot, record.shape, record.pose, record.stamp);
    ringMeta[slot].key = key;
    ringMeta[slot].persisted = false;
    ctx.applyOrder.push(ringMeta[slot].seq);
    ctx.remoteOps++;
    scheduleFlush();
    return true;
  }

  function replayRecord(record, seq, local) {
    var key = stampKey(record.stamp);
    if (ctx.seen[key]) { return; }
    ctx.seen[key] = 1;
    mergePose(record.shape, record.pose, record.stamp);
    ctx.applyOrder.push(seq);
    if (seq > seqCounter) { seqCounter = seq; }
    ctx.replayed++;
    if (ringCount >= RING_SLOTS) { return; }
    var slot = ringHead;
    ringHead = (ringHead + 1) % RING_SLOTS;
    ringCount++;
    encodeOp(slot, record.shape, record.pose, record.stamp);
    var meta = ringMeta[slot];
    meta.seq = seq;
    meta.key = key;
    meta.ms = 0;
    meta.local = local;
    meta.sent = false;
    meta.persisted = true;
    if (local) { ctx.pendingKeys[key] = slot; }
  }

  function enqueueLocal(shape, pose) {
    var stamp = mintStamp();
    var slot = writeRing(shape, true);
    encodeOp(slot, shape, pose, stamp);
    var key = stampKey(stamp);
    ringMeta[slot].key = key;
    ctx.pendingKeys[key] = slot;
    ctx.seen[key] = 1;
    mergePose(shape, pose, stamp);
    ctx.localOps++;
    ctx.merged++;
    ctx.applyOrder.push(ringMeta[slot].seq);
    paintCard(shape);
    scheduleFlush();
    relayDurable(slot);
    return slot;
  }

  function relayDurable(slot) {
    if (ctx.offline) { return; }
    var offset = slot * OP_BYTES;
    if (ctx.leader) {
      sendOpFrame(offset);
    } else if (ctx.channel) {
      ctx.channel.postMessage({ t: 'op', bytes: ring.subarray(offset, offset + OP_BYTES) });
      bcMessages++;
    }
  }

  function relayPresence(payload, length) {
    if (ctx.offline) { return; }
    if (ctx.leader) {
      sendFrame(LANE_PRESENCE, 1, 0, payload.subarray(0, length));
    } else if (ctx.channel) {
      ctx.channel.postMessage({ t: 'presence', bytes: payload.subarray(0, length) });
      bcMessages++;
    }
  }

  function writeHeader(bytes, lane, msgKind, flags, seq) {
    bytes[0] = 2;
    bytes[1] = lane;
    bytes[2] = msgKind;
    bytes[3] = flags;
    bytes[4] = (ctx.roomHash >>> 24) & 255;
    bytes[5] = (ctx.roomHash >>> 16) & 255;
    bytes[6] = (ctx.roomHash >>> 8) & 255;
    bytes[7] = ctx.roomHash & 255;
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

  function sendOpFrame(offset) {
    if (!ctx.ws || ctx.ws.readyState !== 1) { return false; }
    writeHeader(opFrame, LANE_DURABLE, 1, 0, ctx.peerSeq++);
    for (var i = 0; i < OP_BYTES; i++) { opFrame[HEADER_BYTES + i] = ring[offset + i]; }
    ctx.ws.send(opFrame);
    framesSent++;
    return true;
  }

  function sendFrame(lane, msgKind, flags, payload) {
    if (!ctx.ws || ctx.ws.readyState !== 1) { return false; }
    if (payload.length + HEADER_BYTES > sendBuffer.length) { return false; }
    writeHeader(sendBuffer, lane, msgKind, flags, ctx.peerSeq++);
    sendBuffer.set(payload, HEADER_BYTES);
    ctx.ws.send(sendBuffer.subarray(0, HEADER_BYTES + payload.length));
    framesSent++;
    return true;
  }

  function sendHello() {
    var payload = new Uint8Array(5);
    payload[0] = (ctx.peer >>> 24) & 255;
    payload[1] = (ctx.peer >>> 16) & 255;
    payload[2] = (ctx.peer >>> 8) & 255;
    payload[3] = ctx.peer & 255;
    payload[4] = 1;
    if (sendFrame(LANE_CONTROL, KIND_HELLO, 0, payload)) {
      ctx.helloAt = Date.now();
    }
  }

  function connect() {
    if (!ctx.leader || ctx.offline || ctx.ws) { return; }
    var scheme = window.location.protocol === 'https:' ? 'wss://' : 'ws://';
    try {
      ctx.ws = new WebSocket(scheme + window.location.host + '/ws');
    } catch (error) {
      ctx.ws = null;
      return;
    }
    ctx.ws.binaryType = 'arraybuffer';
    ctx.ws.onopen = function () {
      ctx.connected = true;
      sendHello();
      drainOutbox();
      updateStatus();
    };
    ctx.ws.onmessage = function (event) {
      if (event.data instanceof ArrayBuffer) {
        onFrame(new Uint8Array(event.data));
      }
    };
    ctx.ws.onclose = function () {
      ctx.ws = null;
      ctx.connected = false;
      if (ctx.offline) {
        releaseLeadership();
      } else {
        scheduleReconnect();
      }
      updateStatus();
    };
    ctx.ws.onerror = function () { };
  }

  function scheduleReconnect() {
    if (ctx.reconnectTimer || !ctx.leader || ctx.offline) { return; }
    ctx.reconnectTimer = setTimeout(function () {
      ctx.reconnectTimer = null;
      connect();
    }, 250);
    timersCreated++;
  }

  function onFrame(bytes) {
    if (bytes.length < HEADER_BYTES || bytes[0] !== 2) { return; }
    var lane = bytes[1];
    framesReceived++;
    if (lane === LANE_CONTROL) {
      if (bytes[2] === KIND_HELLO_ACK) {
        ctx.bound = true;
        updateStatus();
      } else if (bytes[2] === KIND_REFUSED) {
        ctx.refusals++;
      }
      return;
    }
    var payload = bytes.subarray(HEADER_BYTES);
    if (lane === LANE_PRESENCE) {
      applyPresence(payload);
    } else if (lane === LANE_DURABLE || lane === LANE_SYNC) {
      var record = decodeOp(payload, 0);
      if (record) {
        markAcked(record.stamp);
        applyRemote(record);
      }
    }
    if (ctx.channel) {
      ctx.channel.postMessage({ t: 'frame', lane: lane, bytes: bytes });
      bcMessages++;
    }
  }

  function applyPresence(payload) {
    var offset = 0;
    while (offset + 16 <= payload.length) {
      var peer = ((payload[offset] << 24) >>> 0) + (payload[offset + 1] << 16) + (payload[offset + 2] << 8) + payload[offset + 3];
      var view = new DataView(payload.buffer, payload.byteOffset + offset + 4, 8);
      var x = view.getFloat32(0);
      var y = view.getFloat32(4);
      var count = ((payload[offset + 12] << 24) >>> 0) + (payload[offset + 13] << 16) + (payload[offset + 14] << 8) + payload[offset + 15];
      offset += 16;
      offset += count * 4;
      if (offset + 4 > payload.length) { break; }
      var stamp = ((payload[offset] << 24) >>> 0) + (payload[offset + 1] << 16) + (payload[offset + 2] << 8) + payload[offset + 3];
      offset += 4;
      if (peer === ctx.peer) { continue; }
      var delta = ((Date.now() >>> 0) - stamp) >>> 0;
      if (delta < 5000) {
        ctx.latencies.push(delta);
        if (ctx.latencies.length > 128) { ctx.latencies.shift(); }
      }
      paintCursor(peer, x, y);
    }
  }

  function drainOutbox() {
    if (!ctx.ws || ctx.ws.readyState !== 1) { return; }
    var index = ringTail;
    for (var step = 0; step < ringCount; step++) {
      var meta = ringMeta[index];
      if (meta.local && !meta.sent) {
        if (!sendOpFrame(index * OP_BYTES)) { return; }
        meta.sent = true;
      }
      index = (index + 1) % RING_SLOTS;
    }
  }

  function drainViaMirror() {
    if (!ctx.channel) { return; }
    var index = ringTail;
    for (var step = 0; step < ringCount; step++) {
      var meta = ringMeta[index];
      if (meta.local && !meta.sent) {
        var offset = index * OP_BYTES;
        ctx.channel.postMessage({ t: 'op', bytes: ring.subarray(offset, offset + OP_BYTES) });
        bcMessages++;
      }
      index = (index + 1) % RING_SLOTS;
    }
  }

  function becomeLeader() {
    ctx.leader = true;
    ctx.role = 'leader';
    updateStatus();
    if (!ctx.offline) { connect(); }
  }

  function releaseLeadership() {
    if (!ctx.leader) { return; }
    ctx.leader = false;
    ctx.role = 'mirror';
    if (ctx.ws) {
      try { ctx.ws.close(); } catch (error) { }
      ctx.ws = null;
    }
    if (ctx.releaseLock) {
      var release = ctx.releaseLock;
      ctx.releaseLock = null;
      release();
    }
    updateStatus();
  }

  function elect() {
    if (ctx.role === 'connecting') {
      ctx.role = 'mirror';
      updateStatus();
    }
    if (ctx.offline || ctx.lockRequested) { return; }
    ctx.lockRequested = true;
    if (!navigator.locks || typeof navigator.locks.request !== 'function') {
      becomeLeader();
      return;
    }
    navigator.locks.request('webui-sync-leader:' + ctx.room, { mode: 'exclusive' }, function () {
      becomeLeader();
      return new Promise(function (resolve) {
        ctx.releaseLock = resolve;
      });
    }).catch(function () {
      becomeLeader();
    });
  }

  function onChannelMessage(event) {
    var message = event.data;
    if (!message || !message.t) { return; }
    bcMessages++;
    if (message.t === 'op') {
      if (!ctx.leader) { return; }
      var bytes = message.bytes;
      var shape = ((bytes[2] << 24) >>> 0) + (bytes[3] << 16) + (bytes[4] << 8) + bytes[5];
      var slot = writeRing(shape, false);
      var offset = slot * OP_BYTES;
      ring.set(bytes, offset);
      ringMeta[slot].key = stampKey(readStamp(bytes, 22));
      scheduleFlush();
      sendOpFrame(offset);
    } else if (message.t === 'presence') {
      if (!ctx.leader) { return; }
      sendFrame(LANE_PRESENCE, 1, 0, new Uint8Array(message.bytes));
    } else if (message.t === 'frame') {
      if (ctx.leader) { return; }
      var frameBytes = new Uint8Array(message.bytes);
      if (message.lane === LANE_PRESENCE) {
        applyPresence(frameBytes.subarray(HEADER_BYTES));
      } else if (message.lane === LANE_DURABLE || message.lane === LANE_SYNC) {
        var record = decodeOp(frameBytes, HEADER_BYTES);
        if (record) {
          markAcked(record.stamp);
          applyRemote(record);
        }
      }
    } else if (message.t === 'sent') {
      ctx.sentAt[message.p] = message.ms;
    } else if (message.t === 'cursor') {
      paintCursor(message.p, message.x, message.y);
    }
  }

  function paintCard(shape) {
    var element = ctx.elements[shape];
    if (!element) { return; }
    var pose = documentPose(shape);
    element.style.transform = 'translate3d(' + pose.x.toFixed(2) + 'px,' + pose.y.toFixed(2) + 'px,0) rotate(' + pose.rotation.toFixed(4) + 'rad) scale(' + pose.scale.toFixed(3) + ')';
  }

  function paintAll() {
    for (var shape in ctx.elements) {
      if (Object.prototype.hasOwnProperty.call(ctx.elements, shape)) { paintCard(Number(shape)); }
    }
  }

  function paintCursor(peer, x, y) {
    var id = 'peer-' + peer;
    var element = ctx.cursors[id];
    if (!element) {
      element = document.createElement('div');
      element.className = 'canva-collab__cursor';
      element.setAttribute('data-canva-peer', String(peer));
      var label = document.createElement('span');
      label.className = 'canva-collab__cursor-label';
      label.textContent = 'P' + peer;
      element.appendChild(label);
      ctx.cursorLayer.appendChild(element);
      ctx.cursors[id] = element;
    }
    element.style.transform = 'translate3d(' + x.toFixed(1) + 'px,' + y.toFixed(1) + 'px,0)';
    ctx.remoteCursors = Object.keys(ctx.cursors).length;
  }

  function sendPresence(x, y, selection) {
    if (ctx.offline) { return; }
    presenceFrame[0] = (ctx.peer >>> 24) & 255;
    presenceFrame[1] = (ctx.peer >>> 16) & 255;
    presenceFrame[2] = (ctx.peer >>> 8) & 255;
    presenceFrame[3] = ctx.peer & 255;
    presenceView.setFloat32(4, x);
    presenceView.setFloat32(8, y);
    presenceView.setUint32(12, selection.length);
    var offset = 16;
    for (var i = 0; i < selection.length && offset + 8 <= presenceFrame.length; i++) {
      presenceView.setUint32(offset, selection[i] >>> 0);
      offset += 4;
    }
    presenceView.setUint32(offset, Date.now() >>> 0);
    offset += 4;
    relayPresence(presenceFrame, offset);
    ctx.presenceSent++;
  }

  function setCursor(x, y, selection) {
    ctx.cursor.x = x;
    ctx.cursor.y = y;
    ctx.cursor.selection = selection || [];
    var now = Date.now();
    if (ctx.presenceAt && now - ctx.presenceAt < 16) { return; }
    ctx.presenceAt = now;
    sendPresence(x, y, ctx.cursor.selection);
  }

  function initialPoseOf(element) {
    var parts = (element.getAttribute('data-pose') || '').split(',');
    if (parts.length !== 4) { return { x: 0, y: 0, rotation: 0, scale: 1 }; }
    return {
      x: parseFloat(parts[0]) || 0,
      y: parseFloat(parts[1]) || 0,
      rotation: parseFloat(parts[2]) || 0,
      scale: parseFloat(parts[3]) || 1
    };
  }

  function attachDrag(region, element) {
    var shape = Number(element.getAttribute('data-canva-card'));
    var dragging = false;
    element.addEventListener('pointerdown', function (event) {
      dragging = true;
      element.setAttribute('data-active', '');
      try { element.setPointerCapture(event.pointerId); } catch (error) { }
      beginGesture();
      event.preventDefault();
    });
    element.addEventListener('pointermove', function (event) {
      if (!dragging) { return; }
      var rect = region.getBoundingClientRect();
      var pose = documentPose(shape);
      setCursor(event.clientX - rect.left, event.clientY - rect.top, [shape]);
      edit(shape, event.clientX - rect.left - 38, event.clientY - rect.top - 29, pose.rotation, pose.scale);
    });
    var stop = function (event) {
      if (!dragging) { return; }
      dragging = false;
      element.removeAttribute('data-active');
      try { element.releasePointerCapture(event.pointerId); } catch (error) { }
      endGesture();
    };
    element.addEventListener('pointerup', stop);
    element.addEventListener('pointercancel', stop);
  }

  function beginGesture() {
    if (!ctx.openGesture) { ctx.openGesture = []; }
  }

  function endGesture() {
    if (!ctx.openGesture) { return false; }
    var edits = ctx.openGesture;
    ctx.openGesture = null;
    if (edits.length === 0) { return false; }
    ctx.history.push({ edits: edits });
    if (ctx.history.length > HISTORY_LIMIT) { ctx.history.shift(); }
    return true;
  }

  function edit(shape, x, y, rotation, scale) {
    var before = documentPose(shape);
    var previous = { x: before.x, y: before.y, rotation: before.rotation, scale: before.scale };
    var pose = {
      x: x,
      y: y,
      rotation: rotation === undefined ? before.rotation : rotation,
      scale: scale === undefined ? before.scale : scale
    };
    enqueueLocal(shape, pose);
    if (ctx.openGesture) {
      ctx.openGesture.push({ shape: shape, prev: previous });
    } else {
      ctx.history.push({ edits: [{ shape: shape, prev: previous }] });
      if (ctx.history.length > HISTORY_LIMIT) { ctx.history.shift(); }
    }
    updateStatus();
    return pose;
  }

  function undo() {
    var step = ctx.history.pop();
    if (!step) { return 0; }
    for (var index = step.edits.length - 1; index >= 0; index--) {
      enqueueLocal(step.edits[index].shape, step.edits[index].prev);
    }
    ctx.undos++;
    updateStatus();
    return step.edits.length;
  }

  function updateStatus() {
    if (!ctx || !ctx.roleElement) { return; }
    ctx.roleElement.textContent = ctx.offline ? 'offline' : (ctx.leader ? 'leader' : 'mirror');
    if (ctx.docElement) { ctx.docElement.textContent = Object.keys(ctx.doc).length + ' doc'; }
    if (ctx.digestElement && ctx.lastDigest) {
      ctx.digestElement.textContent = ctx.lastDigest.slice(0, 12);
    }
  }

  function canonicalBytes() {
    var ids = Object.keys(ctx.doc).map(Number);
    ids.sort(function (a, b) { return a - b; });
    var bytes = new Uint8Array(ids.length * 36);
    var view = new DataView(bytes.buffer);
    var offset = 0;
    for (var index = 0; index < ids.length; index++) {
      var id = ids[index];
      var entry = ctx.doc[id];
      view.setUint32(offset, id >>> 0);
      view.setUint32(offset + 4, floatBits(entry.x));
      view.setUint32(offset + 8, floatBits(entry.y));
      view.setUint32(offset + 12, floatBits(entry.rotation));
      view.setUint32(offset + 16, floatBits(entry.scale));
      writeStamp(bytes, offset + 20, { e: entry.e, c: entry.c, p: entry.p });
      offset += 36;
    }
    return bytes;
  }

  function digestBytes(bytes) {
    if (!window.crypto || !window.crypto.subtle) { return Promise.resolve(''); }
    return window.crypto.subtle.digest('SHA-256', bytes).then(function (buffer) {
      var view = new Uint8Array(buffer);
      var text = '';
      for (var i = 0; i < view.length; i++) {
        text += (view[i] < 16 ? '0' : '') + view[i].toString(16);
      }
      return text;
    });
  }

  function refreshDigest() {
    return digestBytes(canonicalBytes()).then(function (text) {
      ctx.lastDigest = text;
      updateStatus();
      return text;
    });
  }

  function openDB() {
    if (ctx.dbPromise) { return ctx.dbPromise; }
    ctx.dbPromise = new Promise(function (resolve) {
      if (!window.indexedDB) { resolve(null); return; }
      var request = indexedDB.open(DB_NAME, 1);
      request.onupgradeneeded = function () {
        var db = request.result;
        if (!db.objectStoreNames.contains('ops')) {
          var ops = db.createObjectStore('ops', { keyPath: 'seq' });
          ops.createIndex('byKind', 'kind', { unique: false });
        }
        if (!db.objectStoreNames.contains('meta')) {
          db.createObjectStore('meta', { keyPath: 'k' });
        }
      };
      request.onsuccess = function () { resolve(request.result); };
      request.onerror = function () { resolve(null); };
      request.onblocked = function () { resolve(null); };
    });
    return ctx.dbPromise;
  }

  function scheduleFlush() {
    if (flushTimer) { return; }
    flushTimer = setTimeout(flushDB, FLUSH_MS);
    timersCreated++;
  }

  function flushDB() {
    flushTimer = null;
    if (!ctx.db) { return; }
    if (ringCount === 0) { return; }
    var tx;
    try {
      tx = ctx.db.transaction(['ops', 'meta'], 'readwrite');
    } catch (error) {
      return;
    }
    var store = tx.objectStore('ops');
    var index = ringTail;
    var wrote = false;
    var written = [];
    for (var step = 0; step < ringCount; step++) {
      var meta = ringMeta[index];
      if (!meta.persisted && meta.seq > 0) {
        var offset = index * OP_BYTES;
        store.put({
          seq: meta.seq,
          kind: 1,
          shape: ((ring[offset + 2] << 24) >>> 0) + (ring[offset + 3] << 16) + (ring[offset + 4] << 8) + ring[offset + 5],
          origin: meta.local ? 1 : 2,
          ms: meta.ms,
          bytes: ring.subarray(offset, offset + OP_BYTES)
        });
        written.push({ slot: index, seq: meta.seq });
        wrote = true;
      }
      index = (index + 1) % RING_SLOTS;
    }
    if (wrote) {
      var metaStore = tx.objectStore('meta');
      metaStore.put({ k: 'seq', v: seqCounter });
      flushCount++;
      tx.oncomplete = function () {
        for (var item = 0; item < written.length; item++) {
          var slot = ringMeta[written[item].slot];
          if (slot.seq === written[item].seq) {
            slot.persisted = true;
            persistedCount++;
          }
        }
      };
    }
  }

  function flushNow() {
    if (flushTimer) {
      clearTimeout(flushTimer);
      flushTimer = null;
    }
    flushDB();
  }

  function loadFromIDB() {
    return openDB().then(function (db) {
      ctx.db = db;
      if (!db) { return 0; }
      return new Promise(function (resolve) {
        var tx = db.transaction(['ops'], 'readonly');
        var request = tx.objectStore('ops').getAll();
        request.onsuccess = function () {
          var records = request.result || [];
          records.sort(function (a, b) { return a.seq - b.seq; });
          for (var index = 0; index < records.length; index++) {
            var stored = records[index];
            var bytes = stored.bytes instanceof Uint8Array ? stored.bytes : new Uint8Array(stored.bytes);
            var record = decodeOp(bytes, 0);
            if (record) { replayRecord(record, stored.seq, stored.origin === 1); }
          }
          resolve(records.length);
        };
        request.onerror = function () { resolve(0); };
      });
    });
  }

  function mount(region) {
    if (region.getAttribute('data-sync-mounted')) { return Promise.resolve(null); }
    region.setAttribute('data-sync-mounted', '1');
    var queryPeer = 0;
    try { queryPeer = Number(new URLSearchParams(window.location.search).get('peer')) || 0; } catch (error) { queryPeer = 0; }
    var context = {
      region: region,
      peer: queryPeer || Number(region.getAttribute('data-sync-peer')) || 1,
      room: region.getAttribute('data-sync-room') || 'canva',
      roomHash: roomHash(region.getAttribute('data-sync-room') || 'canva'),
      doc: {},
      initial: {},
      elements: {},
      cursors: {},
      cursorLayer: region.querySelector('[data-canva-cursors]'),
      roleElement: region.querySelector('[data-canva-role]'),
      docElement: region.querySelector('[data-canva-doc]'),
      digestElement: region.querySelector('[data-canva-digest]'),
      history: [],
      openGesture: null,
      seen: {},
      pendingKeys: {},
      applyOrder: [],
      latencies: [],
      sentAt: {},
      cursor: { x: 0, y: 0, selection: [] },
      presenceAt: 0,
      leader: false,
      role: 'connecting',
      bound: false,
      connected: false,
      offline: navigator.onLine === false || forcedOffline(),
      ws: null,
      channel: null,
      releaseLock: null,
      lockRequested: false,
      reconnectTimer: null,
      db: null,
      dbPromise: null,
      storage: null,
      localOps: 0,
      remoteOps: 0,
      merged: 0,
      replayed: 0,
      undos: 0,
      presenceSent: 0,
      remoteCursors: 0,
      offlineEvents: 0,
      onlineEvents: 0,
      refusals: 0,
      peerSeq: 0,
      stampSecond: 0,
      stampCounter: 0,
      lastDigest: '',
      seq: 0
    };
    var cards = region.querySelectorAll('[data-canva-card]');
    for (var index = 0; index < cards.length; index++) {
      var element = cards[index];
      var shape = Number(element.getAttribute('data-canva-card'));
      context.elements[shape] = element;
      context.initial[shape] = initialPoseOf(element);
      attachDrag(region, element);
    }
    ctx = context;
    mounts.push(context);
    if (window.BroadcastChannel) {
      context.channel = new BroadcastChannel('webui-sync:' + context.room);
      context.channel.onmessage = onChannelMessage;
    }
    window.addEventListener('online', onOnline);
    window.addEventListener('offline', onOffline);
    if (navigator.serviceWorker) {
      navigator.serviceWorker.addEventListener('message', onServiceWorkerMessage);
    }
    return loadFromIDB().then(function () {
      paintAll();
      refreshDigest();
      elect();
      updateStatus();
      setTimeout(settleConnectivity, 300);
      timersCreated++;
      return context;
    });
  }

  function forcedOffline() {
    try { return sessionStorage.getItem('webui-force-offline') === '1'; } catch (error) { return false; }
  }

  function goOffline() {
    ctx.offline = true;
    ctx.bound = false;
    if (ctx.leader) {
      if (ctx.ws) {
        try { ctx.ws.close(); } catch (error) { }
        ctx.ws = null;
      }
      if (ctx.releaseLock) {
        var release = ctx.releaseLock;
        ctx.releaseLock = null;
        release();
      }
      ctx.leader = false;
      ctx.role = 'mirror';
    }
    updateStatus();
  }

  function goOnline() {
    ctx.offline = false;
    if (ctx.leader) {
      connect();
      flushNow();
      drainOutbox();
    } else {
      drainViaMirror();
    }
    ctx.lockRequested = false;
    elect();
    updateStatus();
  }

  function setForcedOffline(flag) {
    try {
      if (flag) { sessionStorage.setItem('webui-force-offline', '1'); }
      else { sessionStorage.removeItem('webui-force-offline'); }
    } catch (error) { }
    if (flag) {
      ctx.offlineEvents++;
      goOffline();
    } else {
      ctx.onlineEvents++;
      goOnline();
    }
  }

  function settleConnectivity() {
    if (!ctx || !navigator.onLine || forcedOffline() || !ctx.offline) { return; }
    ctx.onlineEvents++;
    goOnline();
  }

  function onOnline() {
    if (!ctx) { return; }
    if (navigator.onLine === false || forcedOffline()) { return; }
    ctx.onlineEvents++;
    goOnline();
  }

  function onOffline() {
    if (!ctx) { return; }
    if (navigator.onLine && !forcedOffline()) { return; }
    ctx.offlineEvents++;
    goOffline();
  }

  function onServiceWorkerMessage(event) {
    if (!event.data || event.data.type !== 'webui-drain') { return; }
    if (!ctx || ctx.offline) { return; }
    if (ctx.leader) {
      flushNow();
      drainOutbox();
    } else {
      drainViaMirror();
    }
  }

  function mountAll() {
    var regions = document.querySelectorAll('[data-webui-sync]');
    var results = [];
    for (var index = 0; index < regions.length; index++) {
      results.push(mount(regions[index]));
    }
    return Promise.all(results);
  }

  function statsFor(context) {
    if (!context) { return { version: VERSION, role: 'none' }; }
    var latencies = context.latencies.slice(0);
    latencies.sort(function (a, b) { return a - b; });
    var p50 = latencies.length ? latencies[Math.floor(latencies.length * 0.5)] : 0;
    var p95 = latencies.length ? latencies[Math.min(latencies.length - 1, Math.floor(latencies.length * 0.95))] : 0;
    var unsent = 0;
    for (var index = 0; index < RING_SLOTS; index++) {
      if (ringMeta[index].local && !ringMeta[index].sent) { unsent++; }
    }
    return {
      version: VERSION,
      role: context.role,
      leader: context.leader,
      online: !context.offline,
      bound: context.bound,
      connected: context.connected,
      peer: context.peer,
      room: context.room,
      ops: context.localOps + context.remoteOps,
      localOps: context.localOps,
      remoteOps: context.remoteOps,
      merged: context.merged,
      replayed: context.replayed,
      undos: context.undos,
      undoCount: context.history.length,
      persisted: persistedCount,
      flushes: flushCount,
      timers: timersCreated,
      framesSent: framesSent,
      framesReceived: framesReceived,
      bcMessages: bcMessages,
      presenceSent: context.presenceSent,
      remoteCursors: context.remoteCursors,
      latencyP50: p50,
      latencyP95: p95,
      latencyMax: latencies.length ? latencies[latencies.length - 1] : 0,
      latencySamples: latencies.length,
      latencyList: latencies,
      digest: context.lastDigest,
      docCount: Object.keys(context.doc).length,
      refusals: context.refusals,
      offlineEvents: context.offlineEvents,
      onlineEvents: context.onlineEvents,
      logOps: context.applyOrder.length,
      unsent: unsent
    };
  }

  function storageWorker() {
    if (ctx.storage) { return ctx.storage; }
    var worker = new Worker('/ui/webui-abi-sync-opfs.js');
    ctx.storage = { worker: worker, pending: {}, next: 1 };
    worker.onmessage = function (event) {
      var message = event.data;
      var waiter = ctx.storage.pending[message.request];
      if (!waiter) { return; }
      delete ctx.storage.pending[message.request];
      waiter(message);
    };
    return ctx.storage;
  }

  function storageRequest(message) {
    return new Promise(function (resolve) {
      var storage = storageWorker();
      var request = storage.next++;
      storage.pending[request] = resolve;
      message.request = request;
      if (message.bytes) {
        storage.worker.postMessage(message, [message.bytes]);
      } else {
        storage.worker.postMessage(message);
      }
    });
  }

  window.WebUIABISync = {
    version: VERSION,
    mountAll: mountAll,
    stats: function () { return statsFor(ctx); },
    digest: refreshDigest,
    edit: edit,
    beginGesture: beginGesture,
    endGesture: endGesture,
    undo: undo,
    setCursor: setCursor,
    setForcedOffline: setForcedOffline,
    isOffline: function () { return ctx ? ctx.offline : true; },
    flush: function () { flushNow(); return Promise.resolve(flushCount); },
    drain: function () {
      if (ctx && ctx.leader) { drainOutbox(); } else { drainViaMirror(); }
    },
    role: function () { return ctx ? ctx.role : 'none'; },
    cacheAsset: function (id, bytes) {
      return storageRequest({ t: 'put', id: id, bytes: bytes, size: bytes.byteLength });
    },
    storageStats: function () {
      return storageRequest({ t: 'stats' });
    },
    readAsset: function (id) {
      return storageRequest({ t: 'get', id: id });
    },
    trimStorage: function (budget) {
      return storageRequest({ t: 'trim', budget: budget || 134217728 });
    }
  };
})();
