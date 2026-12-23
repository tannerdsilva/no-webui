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
      ws.binaryType = 'arraybuffer';

      ws.onopen = function () {
        if (destroyed) return;
        log.info('Connected');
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
          if (msg && msg.type === 'pong' && pongTimer) {
            clearTimeout(pongTimer);
            pongTimer = null;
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

