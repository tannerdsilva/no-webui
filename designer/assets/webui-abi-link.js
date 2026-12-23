(function () {
  'use strict';
  if (window.WebUIABILink) { return; }

  var VERSION = '1.0.0';
  var HEADER_BYTES = 16;
  var LINK_CHANNEL = 9;
  var LOG_CHANNEL = 10;
  var BLOB_CHANNEL = 11;
  var BACKOFF_MIN = 250;
  var BACKOFF_MAX = 5000;
  var LOG_DB = 'webui-link';
  var LOG_STORE = 'log';
  var COALESCE_MS = 500;
  var WORKER_URL = '/ui/webui-worker.js';
  var MAX_INBOUND_BYTES = 1048576;
  var LOG_MAX_ROWS = 512;
  var LOG_MAX_BYTES = 4194304;

  var rooms = {};
  var current = null;
  var logDb = null;
  var logOpening = null;
  var logUnavailable = false;
  var logQueue = [];
  var logTimer = null;
  var logFailures = 0;
  var logRetryMs = COALESCE_MS;
  var blobWorker = null;
  var blobPending = {};
  var blobFailures = 0;
  var blobSeq = 2147483647;

  function roomHash(room) {
    var hash = 2166136261;
    for (var i = 0; i < room.length; i++) {
      hash ^= room.charCodeAt(i);
      hash = Math.imul(hash, 16777619) >>> 0;
    }
    return hash >>> 0;
  }

  function writeHeader(bytes, hash, lane, kind, flags, seq) {
    bytes[0] = 2;
    bytes[1] = lane & 255;
    bytes[2] = kind & 255;
    bytes[3] = flags & 255;
    var view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    view.setUint32(4, hash, false);
    view.setUint32(8, Math.floor(seq / 4294967296), false);
    view.setUint32(12, seq >>> 0, false);
  }

  function toBytes(value) {
    if (!value || typeof value.byteLength !== 'number') { return new Uint8Array(0); }
    var view = value instanceof Uint8Array ? value : new Uint8Array(value);
    var copy = new Uint8Array(view.length);
    copy.set(view);
    return copy;
  }

  function roomCounters() {
    var totals = { framesSent: 0, framesReceived: 0, bcMessages: 0, reconnects: 0 };
    for (var room in rooms) {
      if (!Object.prototype.hasOwnProperty.call(rooms, room)) { continue; }
      totals.framesSent += rooms[room].framesSent;
      totals.framesReceived += rooms[room].framesReceived;
      totals.bcMessages += rooms[room].bcMessages;
      totals.reconnects += rooms[room].reconnects;
    }
    return totals;
  }

  function writeSocket(ctx, lane, kind, flags, payload) {
    if (!ctx.ws || ctx.ws.readyState !== 1) { return 0; }
    var frame = new Uint8Array(HEADER_BYTES + payload.length);
    writeHeader(frame, ctx.hash, lane, kind, flags, ctx.seq);
    ctx.seq++;
    frame.set(payload, HEADER_BYTES);
    try {
      ctx.ws.send(frame);
    } catch (error) {
      return 0;
    }
    ctx.framesSent++;
    return 1;
  }

  function scheduleReconnect(ctx) {
    if (ctx.closed || !ctx.leader || ctx.reconnectTimer) { return; }
    var step = Math.min(BACKOFF_MAX, BACKOFF_MIN * Math.pow(2, ctx.attempts));
    var jittered = Math.round(step * (0.75 + Math.random() * 0.5));
    var delay = Math.max(BACKOFF_MIN, Math.min(BACKOFF_MAX, jittered));
    ctx.attempts++;
    ctx.reconnects++;
    ctx.reconnectTimer = setTimeout(function () {
      ctx.reconnectTimer = null;
      connect(ctx);
    }, delay);
  }

  function connect(ctx) {
    if (ctx.closed || !ctx.leader || ctx.ws) { return; }
    var scheme = window.location.protocol === 'https:' ? 'wss://' : 'ws://';
    var socket;
    try {
      socket = new WebSocket(scheme + window.location.host + '/ws');
    } catch (error) {
      scheduleReconnect(ctx);
      return;
    }
    socket.binaryType = 'arraybuffer';
    ctx.ws = socket;
    socket.onopen = function () {
      ctx.connected = true;
      ctx.attempts = 0;
      var hello = new Uint8Array(4);
      writeBE32(hello, 0, ctx.peer >>> 0);
      writeSocket(ctx, 3, 4, 0, hello);
      drainLog(ctx);
    };
    socket.onmessage = function (event) { onSocketFrame(ctx, event.data); };
    socket.onclose = function () {
      if (ctx.ws === socket) { ctx.ws = null; }
      ctx.connected = false;
      if (!ctx.closed && ctx.leader) { scheduleReconnect(ctx); }
    };
    socket.onerror = function () { };
  }

  function onSocketFrame(ctx, data) {
    if (ctx.closed || !ctx.leader) { return; }
    if (!data || typeof data.byteLength !== 'number') { return; }
    if (data.byteLength < HEADER_BYTES || data.byteLength > MAX_INBOUND_BYTES) { return; }
    var frame = data instanceof Uint8Array ? data : new Uint8Array(data);
    if (frame.length < HEADER_BYTES) { return; }
    ctx.framesReceived++;
    var payload = frame.slice(HEADER_BYTES);
    if (ctx.channel) {
      try {
        var copy = frame.slice();
        ctx.channel.postMessage({ t: 'frame', bytes: copy }, [copy.buffer]);
        ctx.bcMessages++;
      } catch (error) { }
    }
    if (typeof ctx.sink === 'function') {
      try { ctx.sink(LINK_CHANNEL, linkPayload(payload)); } catch (error) { }
    }
  }

  function onChannelMessage(ctx, event) {
    var message = event.data;
    if (!message || !message.t) { return; }
    ctx.bcMessages++;
    if (message.t === 'send') {
      if (!ctx.leader) { return; }
      writeSocket(ctx, message.lane, message.kind, message.flags, toBytes(message.bytes));
      return;
    }
    if (message.t === 'frame') {
      if (ctx.leader) { return; }
      if (!message.bytes || typeof message.bytes.byteLength !== 'number') { return; }
      if (message.bytes.byteLength < HEADER_BYTES || message.bytes.byteLength > MAX_INBOUND_BYTES) { return; }
      var frame = message.bytes instanceof Uint8Array ? message.bytes : new Uint8Array(message.bytes);
      if (frame.length < HEADER_BYTES) { return; }
      if (typeof ctx.sink === 'function') {
        try { ctx.sink(LINK_CHANNEL, linkPayload(frame.subarray(HEADER_BYTES))); } catch (error) { }
      }
    }
  }

  function becomeLeader(ctx) {
    if (ctx.closed) { return; }
    if (ctx.leader) { return; }
    ctx.leader = true;
    ctx.role = 'leader';
    ctx.attempts = 0;
    connect(ctx);
  }

  function elect(ctx) {
    if (ctx.closed || ctx.lockRequested) { return; }
    ctx.lockRequested = true;
    ctx.role = 'follower';
    var request;
    try {
      request = navigator.locks.request('webui-link:' + ctx.room, { mode: 'exclusive' }, function () {
        if (ctx.closed) { return Promise.resolve(); }
        becomeLeader(ctx);
        return new Promise(function (resolve) { ctx.releaseLock = resolve; });
      });
    } catch (error) {
      ctx.lockRequested = false;
      return;
    }
    if (request && typeof request.catch === 'function') {
      request.catch(function () { ctx.lockRequested = false; });
    }
  }

  function closeRoom(ctx) {
    ctx.closed = true;
    if (ctx.reconnectTimer) {
      clearTimeout(ctx.reconnectTimer);
      ctx.reconnectTimer = null;
    }
    if (ctx.ws) {
      var socket = ctx.ws;
      ctx.ws = null;
      socket.onopen = null;
      socket.onmessage = null;
      socket.onclose = null;
      socket.onerror = null;
      try { socket.close(); } catch (error) { }
    }
    if (ctx.channel) {
      var channel = ctx.channel;
      ctx.channel = null;
      channel.onmessage = null;
      try { channel.close(); } catch (error) { }
    }
    if (ctx.releaseLock) {
      var release = ctx.releaseLock;
      ctx.releaseLock = null;
      try { release(); } catch (error) { }
    }
    ctx.sink = null;
    ctx.leader = false;
    ctx.connected = false;
    ctx.role = 'none';
  }

  function join(room, peer, sink) {
    if (typeof window.BroadcastChannel !== 'function') { return 0; }
    if (!navigator.locks || typeof navigator.locks.request !== 'function') { return 0; }
    var key = String(room === undefined || room === null ? '' : room);
    var existing = rooms[key];
    if (existing && !existing.closed) {
      if (typeof sink === 'function') { existing.sink = sink; }
      existing.peer = peer;
      current = existing;
      return 1;
    }
    var ctx = {
      room: key,
      peer: peer,
      sink: typeof sink === 'function' ? sink : null,
      hash: roomHash(key),
      seq: 0,
      leader: false,
      role: 'follower',
      connected: false,
      ws: null,
      channel: null,
      releaseLock: null,
      lockRequested: false,
      reconnectTimer: null,
      attempts: 0,
      closed: false,
      framesSent: 0,
      framesReceived: 0,
      bcMessages: 0,
      reconnects: 0
    };
    rooms[key] = ctx;
    current = ctx;
    try {
      ctx.channel = new BroadcastChannel('webui-link:' + key);
      ctx.channel.onmessage = function (event) { onChannelMessage(ctx, event); };
    } catch (error) {
      ctx.channel = null;
    }
    elect(ctx);
    return 1;
  }

  function send(lane, kind, flags, bytes) {
    if (!current) { return 0; }
    var ctx = current;
    var payload = toBytes(bytes);
    if (ctx.leader) { return writeSocket(ctx, lane, kind, flags, payload); }
    if (!ctx.channel) { return 0; }
    try {
      ctx.channel.postMessage({ t: 'send', lane: lane, kind: kind, flags: flags, bytes: payload }, [payload.buffer]);
      ctx.bcMessages++;
      return 1;
    } catch (error) {
      return 0;
    }
  }

  function leave() {
    for (var room in rooms) {
      if (!Object.prototype.hasOwnProperty.call(rooms, room)) { continue; }
      closeRoom(rooms[room]);
    }
    rooms = {};
    current = null;
  }

  function role() {
    if (!current) { return 'none'; }
    return current.role || 'none';
  }

  function stats() {
    var totals = roomCounters();
    return {
      role: role(),
      framesSent: totals.framesSent,
      framesReceived: totals.framesReceived,
      bcMessages: totals.bcMessages,
      reconnects: totals.reconnects,
      room: current ? current.room : '',
      logFailures: logFailures,
      logPending: logQueue.length,
      blobFailures: blobFailures
    };
  }

  function logAvailable() {
    if (logUnavailable) { return false; }
    if (typeof indexedDB === 'undefined' || !indexedDB) {
      logUnavailable = true;
      return false;
    }
    return true;
  }

  function logHandle() {
    if (logDb) { return Promise.resolve(logDb); }
    if (!logAvailable()) { return Promise.resolve(null); }
    if (logOpening) { return logOpening; }
    logOpening = new Promise(function (resolve) {
      var request;
      try {
        request = indexedDB.open(LOG_DB, 1);
      } catch (error) {
        logUnavailable = true;
        resolve(null);
        return;
      }
      request.onupgradeneeded = function () {
        var db = request.result;
        if (db && !db.objectStoreNames.contains(LOG_STORE)) {
          db.createObjectStore(LOG_STORE, { autoIncrement: true });
        }
      };
      request.onsuccess = function () {
        logDb = request.result;
        resolve(logDb);
      };
      request.onerror = function () {
        logUnavailable = true;
        resolve(null);
      };
      request.onblocked = function () {
        logUnavailable = true;
        resolve(null);
      };
    });
    return logOpening;
  }

  function logPayload(request, origin, bytes) {
    var body = bytes || new Uint8Array(0);
    var payload = new Uint8Array(12 + body.length);
    writeBE32(payload, 0, request);
    writeBE32(payload, 4, origin);
    writeBE32(payload, 8, body.length);
    payload.set(body, 12);
    return payload;
  }

  function linkPayload(bytes) {
    var body = bytes || new Uint8Array(0);
    var out = new Uint8Array(body.length + 4);
    writeBE32(out, 0, body.length);
    out.set(body, 4);
    return out;
  }

  function writeBE32(target, offset, value) {
    target[offset] = (value >>> 24) & 255;
    target[offset + 1] = (value >>> 16) & 255;
    target[offset + 2] = (value >>> 8) & 255;
    target[offset + 3] = value & 255;
  }

  function capQueue() {
    var total = 0;
    for (var i = 0; i < logQueue.length; i++) { total += logQueue[i].bytes.length; }
    while (logQueue.length > LOG_MAX_ROWS || total > LOG_MAX_BYTES) {
      var dropped = logQueue.shift();
      total -= dropped.bytes.length;
      logFailures++;
    }
  }

  function requeueLog(batch) {
    logQueue = batch.concat(logQueue);
    capQueue();
    logRetryMs = Math.min(5000, logRetryMs * 2);
    if (!logTimer) { logTimer = setTimeout(flushLog, logRetryMs); }
  }

  function flushLog() {
    logTimer = null;
    var batch = logQueue;
    logQueue = [];
    if (!batch.length) { return; }
    logHandle().then(function (db) {
      if (!db) { requeueLog(batch); return; }
      var transaction;
      try {
        transaction = db.transaction(LOG_STORE, 'readwrite');
      } catch (error) {
        requeueLog(batch);
        return;
      }
      var store = transaction.objectStore(LOG_STORE);
      var settled = false;
      var committed = false;
      function fail() {
        if (settled) { return; }
        settled = true;
        logFailures++;
        if (!committed) { requeueLog(batch); }
      }
      transaction.oncomplete = function () {
        committed = true;
        settled = true;
        logRetryMs = COALESCE_MS;
        pruneLog();
      };
      transaction.onerror = fail;
      transaction.onabort = fail;
      for (var i = 0; i < batch.length; i++) {
        try { store.add(batch[i]); } catch (error) { fail(); }
      }
    });
  }

  function pruneLog() {
    logHandle().then(function (db) {
      if (!db) { return; }
      var rows = [];
      var scan;
      try { scan = db.transaction(LOG_STORE, 'readonly'); } catch (error) { return; }
      var cursor = scan.objectStore(LOG_STORE).openCursor();
      cursor.onsuccess = function () {
        var row = cursor.result;
        if (!row) { finish(); return; }
        var record = row.value || {};
        rows.push({ key: row.primaryKey, bytes: record.bytes ? record.bytes.length : 0 });
        row.continue();
      };
      cursor.onerror = function () { logFailures++; };
      scan.onerror = function () { logFailures++; };
      scan.onabort = function () { logFailures++; };
      function finish() {
        var count = rows.length;
        var total = 0;
        for (var i = 0; i < rows.length; i++) { total += rows[i].bytes; }
        if (count <= LOG_MAX_ROWS && total <= LOG_MAX_BYTES) { return; }
        var write;
        try { write = db.transaction(LOG_STORE, 'readwrite'); } catch (error) { logFailures++; return; }
        var store = write.objectStore(LOG_STORE);
        for (var j = 0; j < rows.length && (count > LOG_MAX_ROWS || total > LOG_MAX_BYTES); j++) {
          store.delete(rows[j].key);
          count--;
          total -= rows[j].bytes;
        }
        write.oncomplete = function () { logRetryMs = COALESCE_MS; };
        write.onerror = function () { logFailures++; };
        write.onabort = function () { logFailures++; };
      }
    });
  }

  function drainLog(ctx) {
    if (!logAvailable()) { return; }
    logHandle().then(function (db) {
      if (!db) { return; }
      var transaction;
      try {
        transaction = db.transaction(LOG_STORE, 'readwrite');
      } catch (error) { logFailures++; return; }
      var cursor = transaction.objectStore(LOG_STORE).openCursor();
      cursor.onsuccess = function () {
        var row = cursor.result;
        if (!row) { return; }
        var record = row.value || {};
        var body = record.bytes ? new Uint8Array(record.bytes) : new Uint8Array(0);
        if (body.length) {
          if (!writeSocket(ctx, 0, 0, 0, body)) { return; }
        }
        try { row.delete(); } catch (error) { }
        row.continue();
      };
      cursor.onerror = function () { logFailures++; };
      transaction.onerror = function () { logFailures++; };
      transaction.onabort = function () { logFailures++; };
    });
  }

  function logAppend(request, origin, bytes, sink) {
    if (!logAvailable()) { return 0; }
    logQueue.push({ origin: origin >>> 0, bytes: toBytes(bytes), at: Date.now() });
    capQueue();
    if (!logTimer) { logTimer = setTimeout(flushLog, logRetryMs); }
    return 1;
  }

  function logReplay(request, sink) {
    if (typeof sink !== 'function' || !logAvailable()) { return 0; }
    logHandle().then(function (db) {
      if (!db) { return; }
      var transaction;
      try {
        transaction = db.transaction(LOG_STORE, 'readonly');
      } catch (error) { logFailures++; return; }
      var cursorRequest = transaction.objectStore(LOG_STORE).openCursor();
      cursorRequest.onsuccess = function () {
        var cursor = cursorRequest.result;
        if (!cursor) { return; }
        var record = cursor.value || {};
        var body = record.bytes ? new Uint8Array(record.bytes) : new Uint8Array(0);
        try { sink(LOG_CHANNEL, logPayload(request >>> 0, record.origin >>> 0, body)); } catch (error) { }
        cursor.continue();
      };
      cursorRequest.onerror = function () { logFailures++; };
      transaction.onerror = function () { logFailures++; };
      transaction.onabort = function () { logFailures++; };
    });
    return 1;
  }

  function logCount() {
    if (!logAvailable()) { return Promise.resolve(0); }
    return logHandle().then(function (db) {
      if (!db) { return 0; }
      return new Promise(function (resolve) {
        var request;
        try {
          request = db.transaction(LOG_STORE, 'readonly').objectStore(LOG_STORE).count();
        } catch (error) { resolve(0); return; }
        request.onsuccess = function () { resolve(request.result || 0); };
        request.onerror = function () { resolve(0); };
      });
    });
  }

  function logClear() {
    logQueue = [];
    if (logTimer) { clearTimeout(logTimer); logTimer = null; }
    if (!logAvailable()) { return Promise.resolve(0); }
    return logHandle().then(function (db) {
      if (!db) { return 0; }
      return new Promise(function (resolve) {
        var transaction;
        try {
          transaction = db.transaction(LOG_STORE, 'readwrite');
        } catch (error) { resolve(0); return; }
        transaction.objectStore(LOG_STORE).clear();
        transaction.oncomplete = function () { resolve(1); };
        transaction.onerror = function () { resolve(0); };
        transaction.onabort = function () { resolve(0); };
      });
    });
  }

  function blobPayload(request, ok, bytes) {
    var body = bytes || new Uint8Array(0);
    var payload = new Uint8Array(9 + body.length);
    writeBE32(payload, 0, request);
    payload[4] = ok ? 1 : 0;
    writeBE32(payload, 5, body.length);
    payload.set(body, 9);
    return payload;
  }

  function deliverBlob(entry, ok, bytes) {
    if (!entry || typeof entry.sink !== 'function') { return; }
    try { entry.sink(BLOB_CHANNEL, blobPayload(entry.request >>> 0, ok, bytes)); } catch (error) { }
  }

  function onBlobReply(reply) {
    var key = String(reply.request);
    var entry = blobPending[key];
    if (!entry) { return; }
    delete blobPending[key];
    var ok = false;
    if (reply.t === 'trim') { ok = !reply.error; }
    else if (reply.t === 'put') {
      ok = !reply.error && typeof reply.size === 'number' && reply.size >= 0 && reply.written === reply.size;
    } else {
      ok = !reply.error && typeof reply.size === 'number' && reply.size >= 0;
    }
    var body = new Uint8Array(0);
    if (ok && reply.bytes && typeof reply.bytes.byteLength === 'number') {
      try { body = new Uint8Array(reply.bytes); } catch (error) { body = new Uint8Array(0); }
    }
    deliverBlob(entry, ok, body);
  }

  function failBlobs() {
    blobFailures++;
    var pending = blobPending;
    blobPending = {};
    for (var key in pending) {
      if (!Object.prototype.hasOwnProperty.call(pending, key)) { continue; }
      deliverBlob(pending[key], false, new Uint8Array(0));
    }
  }

  function blobHandle() {
    if (blobWorker) { return blobWorker; }
    if (typeof Worker !== 'function') { return null; }
    try {
      blobWorker = new Worker(WORKER_URL);
    } catch (error) {
      blobWorker = null;
      return null;
    }
    blobWorker.onmessage = function (event) { onBlobReply(event.data || {}); };
    blobWorker.onerror = function () { failBlobs(); };
    return blobWorker;
  }

  function blobPost(message, transfer, request, sink) {
    var worker = blobHandle();
    if (!worker) { return 0; }
    var key = String(request);
    blobPending[key] = { request: request, sink: typeof sink === 'function' ? sink : null };
    try {
      worker.postMessage(message, transfer || []);
    } catch (error) {
      delete blobPending[key];
      return 0;
    }
    return 1;
  }

  function blobPut(request, id, bytes, sink) {
    var view = toBytes(bytes);
    var message = { t: 'put', request: request, id: String(id), bytes: view.buffer, size: view.length };
    return blobPost(message, [view.buffer], request, sink);
  }

  function blobGet(request, id, sink) {
    return blobPost({ t: 'get', request: request, id: String(id) }, [], request, sink);
  }

  function blobTrim(budget, sink) {
    blobSeq = (blobSeq + 1) >>> 0;
    return blobPost({ t: 'trim', request: blobSeq, budget: budget }, [], blobSeq, sink);
  }

  window.WebUIABILink = {
    join: join,
    send: send,
    logAppend: logAppend,
    logReplay: logReplay,
    logCount: logCount,
    logClear: logClear,
    blobPut: blobPut,
    blobGet: blobGet,
    blobTrim: blobTrim,
    leave: leave,
    role: role,
    stats: stats
  };

  var q = window.__webuiLink || [];
  window.__webuiLink = null;
  for (var i = 0; i < q.length; i += 2) { window.WebUIABILink[q[i]](...q[i + 1]); }
})();
