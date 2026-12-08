(function () {
  'use strict';
  if (window.WebUIABILink) { return; }

  var VERSION = '1.0.0';
  var HEADER_BYTES = 16;
  var LINK_CHANNEL = 9;
  var BACKOFF_MIN = 250;
  var BACKOFF_MAX = 5000;

  var rooms = {};
  var current = null;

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
      try { ctx.sink(LINK_CHANNEL, payload); } catch (error) { }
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
      var frame = message.bytes instanceof Uint8Array ? message.bytes : new Uint8Array(message.bytes);
      if (frame.length < HEADER_BYTES) { return; }
      if (typeof ctx.sink === 'function') {
        try { ctx.sink(LINK_CHANNEL, frame.slice(HEADER_BYTES)); } catch (error) { }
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
      room: current ? current.room : ''
    };
  }

  window.WebUIABILink = {
    join: join,
    send: send,
    logAppend: function (request, origin, bytes) { return 0; },
    logReplay: function (request) { return 0; },
    blobPut: function (request, id, bytes) { return 0; },
    blobGet: function (request, id) { return 0; },
    leave: leave,
    role: role,
    stats: stats
  };
})();
