(function () {
  'use strict';

  var WDL_MAGIC_0 = 0x57;
  var WDL_MAGIC_1 = 0x44;
  var WDL_MAGIC_2 = 0x4C;
  var WDL_MAGIC_3 = 0x31;
  var OP_END = 0x00;
  var OP_SAVE = 0x01;
  var OP_RESTORE = 0x02;
  var OP_TRANSFORM = 0x03;
  var OP_CLIP = 0x04;
  var OP_FILL = 0x05;
  var OP_IMAGE = 0x06;
  var OP_TEXT = 0x07;

  var OP_DOWN = 0x01;
  var OP_MOVE = 0x02;
  var OP_UP = 0x03;
  var OP_CANCEL = 0x04;
  var OP_WHEEL = 0x10;
  var OP_RESIZE = 0x11;
  var OP_ACTION = 0x12;
  var OP_ATTACH = 0x13;
  var OP_EXPORT = 0x14;
  var OP_TRAP = 0x7F;

  var POINTER_BYTES = 28;
  var SAMPLE_BYTES = 12;
  var MAX_COALESCED = 64;

  var BITMAP_SIZE = 64;
  var BITMAP_BYTES = BITMAP_SIZE * BITMAP_SIZE * 4;
  var BITMAP_CAP = 320 * 1024;

  var BACKGROUND = '#f7f6f2';
  var TEXT_DECODER = new TextDecoder();

  var targets = {};
  var signatures = [];
  var frameRing = new Float32Array(2048);
  var frameCount = 0;
  var frameIndex = 0;
  var bitmapCreated = 0;
  var bitmapClosed = 0;
  var traps = 0;
  var recoveries = 0;
  var installed = false;

  function now() {
    if (typeof performance !== 'undefined' && performance.now) { return performance.now(); }
    return Date.now();
  }

  function colorKey(r, g, b, a) {
    return ((r << 24) | (g << 16) | (b << 8) | a) >>> 0;
  }

  function makeTarget(mod, canvas) {
    var context = canvas.getContext('2d', { alpha: false });
    if (!context) { return null; }
    var target = {
      mod: mod,
      canvas: canvas,
      context: context,
      dpr: 1,
      width: 0,
      height: 0,
      dirty: false,
      rafId: null,
      copyMs: 0,
      retained: new Uint8Array(0),
      retainedLength: 0,
      primitives: 0,
      bytes: 0,
      maxBytes: 0,
      maxPrimitives: 0,
      statusEl: null,
      colors: {},
      font: null,
      textAlign: null,
      bitmaps: {},
      bitmapBytes: 0,
      bitmapStamp: 0,
      exportRequest: null,
      pointerId: -1,
      scratch: new Uint8Array(POINTER_BYTES + SAMPLE_BYTES * MAX_COALESCED),
      observer: null,
      listeners: [],
      attached: false
    };
    return target;
  }

  function colorFor(target, r, g, b, a) {
    var key = colorKey(r, g, b, a);
    var cached = target.colors[key];
    if (cached !== undefined) { return cached; }
    var value = a === 255
      ? 'rgb(' + r + ',' + g + ',' + b + ')'
      : 'rgba(' + r + ',' + g + ',' + b + ',' + (a / 255) + ')';
    target.colors[key] = value;
    return value;
  }

  function bitmapFor(target, id) {
    var entry = target.bitmaps[id];
    if (entry) {
      entry.stamp = ++target.bitmapStamp;
      return entry.bitmap;
    }
    if (typeof OffscreenCanvas !== 'function') { return null; }
    var offscreen = new OffscreenCanvas(BITMAP_SIZE, BITMAP_SIZE);
    var context = offscreen.getContext('2d');
    if (!context) { return null; }
    var hue = (id * 47) % 360;
    var gradient = context.createLinearGradient(0, 0, BITMAP_SIZE, BITMAP_SIZE);
    gradient.addColorStop(0, 'hsl(' + hue + ',58%,64%)');
    gradient.addColorStop(1, 'hsl(' + ((hue + 44) % 360) + ',58%,46%)');
    context.fillStyle = gradient;
    context.fillRect(0, 0, BITMAP_SIZE, BITMAP_SIZE);
    context.fillStyle = 'rgba(255,255,255,0.32)';
    context.fillRect(7, 7, BITMAP_SIZE - 14, 5);
    var bitmap = offscreen.transferToImageBitmap();
    if (!bitmap) { return null; }
    target.bitmaps[id] = { bitmap: bitmap, bytes: BITMAP_BYTES, stamp: ++target.bitmapStamp };
    target.bitmapBytes += BITMAP_BYTES;
    bitmapCreated++;
    evictBitmaps(target);
    return bitmap;
  }

  function evictBitmaps(target) {
    while (target.bitmapBytes > BITMAP_CAP) {
      var victim = null;
      for (var key in target.bitmaps) {
        if (!Object.prototype.hasOwnProperty.call(target.bitmaps, key)) { continue; }
        if (victim === null || target.bitmaps[key].stamp < target.bitmaps[victim].stamp) { victim = key; }
      }
      if (victim === null) { return; }
      var entry = target.bitmaps[victim];
      try { entry.bitmap.close(); } catch (error) { }
      bitmapClosed++;
      target.bitmapBytes -= entry.bytes;
      delete target.bitmaps[victim];
    }
  }

  function releaseBitmaps(target) {
    for (var key in target.bitmaps) {
      if (!Object.prototype.hasOwnProperty.call(target.bitmaps, key)) { continue; }
      try { target.bitmaps[key].bitmap.close(); } catch (error) { }
      bitmapClosed++;
    }
    target.bitmaps = {};
    target.bitmapBytes = 0;
  }

  function replay(target, bytes, view, length, context, countOnly) {
    var i = 8;
    var primitives = 0;
    while (i < length) {
      var op = bytes[i];
      if (op === OP_END) { break; }
      if (op === OP_SAVE) {
        if (!countOnly) { context.save(); }
        i += 1;
      } else if (op === OP_RESTORE) {
        if (!countOnly) { context.restore(); }
        i += 1;
      } else if (op === OP_TRANSFORM) {
        if (!countOnly) {
          context.setTransform(
            view.getFloat32(i + 1, true), view.getFloat32(i + 5, true),
            view.getFloat32(i + 9, true), view.getFloat32(i + 13, true),
            view.getFloat32(i + 17, true), view.getFloat32(i + 21, true)
          );
        }
        i += 25;
      } else if (op === OP_CLIP) {
        if (!countOnly) {
          context.beginPath();
          context.rect(view.getFloat32(i + 1, true), view.getFloat32(i + 5, true),
            view.getFloat32(i + 9, true), view.getFloat32(i + 13, true));
          context.clip();
        }
        i += 17;
      } else if (op === OP_FILL) {
        if (!countOnly) {
          context.fillStyle = colorFor(target, bytes[i + 17], bytes[i + 18], bytes[i + 19], bytes[i + 20]);
          context.fillRect(view.getFloat32(i + 1, true), view.getFloat32(i + 5, true),
            view.getFloat32(i + 9, true), view.getFloat32(i + 13, true));
        }
        i += 21;
      } else if (op === OP_IMAGE) {
        if (!countOnly) {
          var bitmap = bitmapFor(target, view.getUint32(i + 1, true));
          if (bitmap) {
            context.drawImage(bitmap,
              view.getFloat32(i + 5, true), view.getFloat32(i + 9, true),
              view.getFloat32(i + 13, true), view.getFloat32(i + 17, true),
              view.getFloat32(i + 21, true), view.getFloat32(i + 25, true),
              view.getFloat32(i + 29, true), view.getFloat32(i + 33, true));
          }
        }
        i += 37;
      } else if (op === OP_TEXT) {
        var textLength = bytes[i + 18] | (bytes[i + 19] << 8);
        if (!countOnly) {
          var size = view.getFloat32(i + 9, true);
          var alignment = bytes[i + 13];
          var font = size + 'px system-ui,-apple-system,"Segoe UI",sans-serif';
          if (target.font !== font) { context.font = font; target.font = font; }
          var align = alignment === 1 ? 'center' : alignment === 2 ? 'right' : 'left';
          if (target.textAlign !== align) { context.textAlign = align; target.textAlign = align; }
          context.textBaseline = 'middle';
          context.fillStyle = colorFor(target, bytes[i + 14], bytes[i + 15], bytes[i + 16], bytes[i + 17]);
          context.fillText(TEXT_DECODER.decode(bytes.subarray(i + 20, i + 20 + textLength)),
            view.getFloat32(i + 1, true), view.getFloat32(i + 5, true));
        }
        i += 20 + textLength;
      } else {
        break;
      }
      primitives++;
    }
    return primitives;
  }

  function ensureRetained(target, length) {
    if (target.retained.length >= length) { return; }
    var size = 4096;
    while (size < length) { size *= 2; }
    target.retained = new Uint8Array(size);
  }

  function schedule(target) {
    if (target.rafId !== null || !target.dirty) { return; }
    target.rafId = window.requestAnimationFrame(function () {
      target.rafId = null;
      if (!target.dirty) { return; }
      target.dirty = false;
      var started = now();
      var context = target.context;
      context.setTransform(1, 0, 0, 1, 0, 0);
      context.fillStyle = BACKGROUND;
      context.fillRect(0, 0, target.canvas.width, target.canvas.height);
      var view = new DataView(target.retained.buffer, 0, target.retainedLength);
      var primitives = replay(target, target.retained, view, target.retainedLength, context, false);
      var elapsed = target.copyMs + (now() - started);
      target.primitives = primitives;
      if (primitives > target.maxPrimitives) { target.maxPrimitives = primitives; }
      frameRing[frameIndex] = elapsed;
      frameIndex = (frameIndex + 1) % frameRing.length;
      if (frameCount < frameRing.length) { frameCount++; }
      var status = target.statusEl || document.querySelector('[data-gfx-status]');
      if (status) {
        target.statusEl = status;
        status.textContent = 'canvas 2d · wdl1 · ' + primitives + ' prims · ' + elapsed.toFixed(2) + ' ms';
      }
    });
  }

  function flush(mod, pointer, length) {
    var target = targets[mod && mod.name ? mod.name : ''];
    if (!target || !pointer || length < 9) { return 0; }
    var memory = mod.exports ? mod.exports.memory : null;
    if (!memory || pointer + length > memory.buffer.byteLength) { return 0; }
    var bytes = new Uint8Array(memory.buffer, pointer, length);
    if (bytes[0] !== WDL_MAGIC_0 || bytes[1] !== WDL_MAGIC_1 || bytes[2] !== WDL_MAGIC_2 || bytes[3] !== WDL_MAGIC_3) {
      return 0;
    }
    var started = now();
    if (target.exportRequest) {
      captureExport(target, bytes, length);
      return 1;
    }
    ensureRetained(target, length);
    target.retained.set(bytes);
    target.retainedLength = length;
    target.bytes = length;
    if (length > target.maxBytes) { target.maxBytes = length; }
    target.copyMs = now() - started;
    target.dirty = true;
    schedule(target);
    return 1;
  }

  function sendFrame(target, bytes, length) {
    var mod = target.mod;
    if (!mod || !mod.exports || mod.dead) { return false; }
    var exports = mod.exports;
    if (typeof exports.webui_event !== 'function') { return false; }
    var pointer = 0;
    try {
      pointer = exports.webui_alloc(length);
    } catch (error) {
      return trap(target, error);
    }
    if (!pointer) { return false; }
    new Uint8Array(exports.memory.buffer, pointer, length).set(bytes.subarray(0, length));
    try {
      exports.webui_event(pointer, length);
    } catch (error) {
      try { exports.webui_free(pointer); } catch (cleanup) { }
      return trap(target, error);
    }
    try { exports.webui_free(pointer); } catch (cleanup) { }
    return true;
  }

  function trap(target, error) {
    if (!error || (error.name !== 'RuntimeError' && !(typeof WebAssembly.RuntimeError === 'function' && error instanceof WebAssembly.RuntimeError))) {
      return false;
    }
    traps++;
    var engine = window.WebUIEngine;
    if (!engine || !engine.graphics || typeof engine.graphics.recover !== 'function') { return false; }
    var pending = engine.graphics.recover(target.mod.name);
    if (!pending || typeof pending.then !== 'function') { return false; }
    pending.then(function (mod) {
      if (!mod || mod.dead) { return; }
      recoveries++;
      sendAttach(target);
    });
    return false;
  }

  function pointerFrame(target, op, event, samples) {
    var buffer = target.scratch;
    var view = new DataView(buffer.buffer, buffer.byteOffset, buffer.byteLength);
    var rect = target.canvas.getBoundingClientRect();
    var count = samples ? Math.min(samples.length, MAX_COALESCED) : 0;
    buffer[0] = op;
    buffer[1] = (event.pointerType === 'pen' ? 1 : 0) | (count > 0 ? 2 : 0) | (event.shiftKey ? 4 : 0) | (event.isPrimary ? 8 : 0);
    view.setUint32(2, event.pointerId || 0, true);
    view.setFloat32(6, event.clientX - rect.left, true);
    view.setFloat32(10, event.clientY - rect.top, true);
    view.setFloat32(14, event.pointerType === 'pen' ? (event.pressure || 0.5) : 0.5, true);
    view.setFloat32(18, event.tiltX || 0, true);
    view.setFloat32(22, event.tiltY || 0, true);
    view.setUint16(26, count, true);
    for (var i = 0; i < count; i++) {
      var sample = samples[i];
      var offset = POINTER_BYTES + i * SAMPLE_BYTES;
      view.setFloat32(offset, sample.clientX - rect.left, true);
      view.setFloat32(offset + 4, sample.clientY - rect.top, true);
      view.setFloat32(offset + 8, sample.pointerType === 'pen' ? (sample.pressure || 0.5) : 0.5, true);
    }
    return POINTER_BYTES + count * SAMPLE_BYTES;
  }

  function wheelFrame(target, event) {
    var buffer = target.scratch;
    var view = new DataView(buffer.buffer, buffer.byteOffset, buffer.byteLength);
    var rect = target.canvas.getBoundingClientRect();
    var zoom = event.ctrlKey;
    var scale = 1;
    var dx = 0;
    var dy = 0;
    if (zoom) {
      scale = Math.exp(-event.deltaY * 0.01);
      if (scale < 0.2) { scale = 0.2; }
      if (scale > 5) { scale = 5; }
    } else {
      dx = -event.deltaX;
      dy = -event.deltaY;
    }
    buffer[0] = OP_WHEEL;
    buffer[1] = event.shiftKey ? 4 : 0;
    view.setUint32(2, 0, true);
    view.setFloat32(6, event.clientX - rect.left, true);
    view.setFloat32(10, event.clientY - rect.top, true);
    view.setFloat32(14, scale, true);
    view.setFloat32(18, dx, true);
    view.setFloat32(22, dy, true);
    view.setUint16(26, 0, true);
    return POINTER_BYTES;
  }

  function sizeFrame(target, op) {
    var buffer = target.scratch;
    var view = new DataView(buffer.buffer, buffer.byteOffset, buffer.byteLength);
    buffer[0] = op;
    buffer[1] = 0;
    view.setUint32(2, 0, true);
    view.setFloat32(6, target.canvas.clientWidth, true);
    view.setFloat32(10, target.canvas.clientHeight, true);
    view.setFloat32(14, window.devicePixelRatio || 1, true);
    view.setFloat32(18, 0, true);
    view.setFloat32(22, 0, true);
    view.setUint16(26, 0, true);
    return POINTER_BYTES;
  }

  function actionFrame(target, name) {
    var bytes = [];
    for (var i = 0; i < name.length; i++) { bytes.push(name.charCodeAt(i) & 0xFF); }
    var length = 6 + bytes.length;
    var buffer = target.scratch;
    var view = new DataView(buffer.buffer, buffer.byteOffset, buffer.byteLength);
    buffer[0] = OP_ACTION;
    buffer[1] = 0;
    view.setUint32(2, 0, true);
    for (var j = 0; j < bytes.length; j++) { buffer[6 + j] = bytes[j]; }
    return length;
  }

  function exportFrame(target, width, height) {
    var buffer = target.scratch;
    var view = new DataView(buffer.buffer, buffer.byteOffset, buffer.byteLength);
    buffer[0] = OP_EXPORT;
    buffer[1] = 0;
    view.setUint32(2, 0, true);
    view.setFloat32(6, width, true);
    view.setFloat32(10, height, true);
    view.setFloat32(14, 1, true);
    view.setFloat32(18, 0, true);
    view.setFloat32(22, 0, true);
    view.setUint16(26, 0, true);
    return POINTER_BYTES;
  }

  function trapFrame(target) {
    var buffer = target.scratch;
    var view = new DataView(buffer.buffer, buffer.byteOffset, buffer.byteLength);
    buffer[0] = OP_TRAP;
    buffer[1] = 0;
    view.setUint32(2, 0xFFFFFFF0, true);
    view.setFloat32(6, 0, true);
    view.setFloat32(10, 0, true);
    view.setFloat32(14, 0, true);
    view.setFloat32(18, 0, true);
    view.setFloat32(22, 0, true);
    view.setUint16(26, 0, true);
    return POINTER_BYTES;
  }

  function sendAttach(target) {
    var length = sizeFrame(target, OP_ATTACH);
    sendFrame(target, target.scratch, length);
  }

  function sendResize(target) {
    var width = target.canvas.clientWidth;
    var height = target.canvas.clientHeight;
    if (width <= 0 || height <= 0) { return; }
    var dpr = window.devicePixelRatio || 1;
    var deviceWidth = Math.round(width * dpr);
    var deviceHeight = Math.round(height * dpr);
    if (target.canvas.width !== deviceWidth) { target.canvas.width = deviceWidth; }
    if (target.canvas.height !== deviceHeight) { target.canvas.height = deviceHeight; }
    target.dpr = dpr;
    var length = sizeFrame(target, OP_RESIZE);
    sendFrame(target, target.scratch, length);
  }

  function attachIsland(mod, canvas) {
    var target = makeTarget(mod, canvas);
    if (!target) { return null; }
    targets[mod.name] = target;
    var onDown = function (event) {
      if (event.button !== undefined && event.button !== 0 && event.pointerType === 'mouse') { return; }
      try { canvas.setPointerCapture(event.pointerId); } catch (error) { }
      target.pointerId = event.pointerId;
      canvas.focus();
      var length = pointerFrame(target, OP_DOWN, event, null);
      sendFrame(target, target.scratch, length);
      event.preventDefault();
    };
    var onMove = function (event) {
      if (target.pointerId !== event.pointerId) { return; }
      var samples = typeof event.getCoalescedEvents === 'function' ? event.getCoalescedEvents() : null;
      var length = pointerFrame(target, OP_MOVE, event, samples);
      sendFrame(target, target.scratch, length);
      event.preventDefault();
    };
    var onUp = function (event) {
      if (target.pointerId !== event.pointerId) { return; }
      try { canvas.releasePointerCapture(event.pointerId); } catch (error) { }
      target.pointerId = -1;
      var length = pointerFrame(target, OP_UP, event, null);
      sendFrame(target, target.scratch, length);
      event.preventDefault();
    };
    var onCancel = function (event) {
      if (target.pointerId !== event.pointerId) { return; }
      target.pointerId = -1;
      var length = pointerFrame(target, OP_CANCEL, event, null);
      sendFrame(target, target.scratch, length);
    };
    var onWheel = function (event) {
      event.preventDefault();
      var length = wheelFrame(target, event);
      sendFrame(target, target.scratch, length);
    };
    var onKey = function (event) {
      if (event.metaKey || event.ctrlKey || event.altKey) { return; }
      var name = null;
      if (event.key === 'Delete' || event.key === 'Backspace') { name = 'delete'; }
      else if (event.key === 'Escape') { name = 'fit'; }
      else if (event.key === 'p' || event.key === 'P') { name = 'tool-pen'; }
      else if (event.key === 'v' || event.key === 'V') { name = 'tool-select'; }
      if (!name) { return; }
      event.preventDefault();
      var length = actionFrame(target, name);
      sendFrame(target, target.scratch, length);
    };
    canvas.addEventListener('pointerdown', onDown);
    canvas.addEventListener('pointermove', onMove);
    canvas.addEventListener('pointerup', onUp);
    canvas.addEventListener('pointercancel', onCancel);
    canvas.addEventListener('wheel', onWheel, { passive: false });
    canvas.addEventListener('keydown', onKey);
    target.listeners = [
      ['pointerdown', onDown], ['pointermove', onMove], ['pointerup', onUp],
      ['pointercancel', onCancel], ['wheel', onWheel], ['keydown', onKey]
    ];
    if (typeof ResizeObserver === 'function') {
      target.observer = new ResizeObserver(function () { sendResize(target); });
      target.observer.observe(canvas);
    }
    target.attached = true;
    sendResize(target);
    return target;
  }

  function detachTarget(target) {
    for (var i = 0; i < target.listeners.length; i++) {
      target.canvas.removeEventListener(target.listeners[i][0], target.listeners[i][1]);
    }
    if (target.observer) { try { target.observer.disconnect(); } catch (error) { } }
    if (target.rafId !== null) { window.cancelAnimationFrame(target.rafId); target.rafId = null; }
    releaseBitmaps(target);
    target.attached = false;
  }

  function buildSVG(bytes, view, length, width, height) {
    var parts = ['<svg xmlns="http://www.w3.org/2000/svg" width="' + width + '" height="' + height + '" viewBox="0 0 ' + width + ' ' + height + '">'];
    var stack = [];
    var matrix = [1, 0, 0, 1, 0, 0];
    var i = 8;
    var round = function (value) { return Math.round(value * 100) / 100; };
    while (i < length) {
      var op = bytes[i];
      if (op === OP_END) { break; }
      if (op === OP_SAVE) {
        stack.push(matrix.slice());
        i += 1;
      } else if (op === OP_RESTORE) {
        if (stack.length) { matrix = stack.pop(); }
        i += 1;
      } else if (op === OP_TRANSFORM) {
        matrix = [view.getFloat32(i + 1, true), view.getFloat32(i + 5, true),
          view.getFloat32(i + 9, true), view.getFloat32(i + 13, true),
          view.getFloat32(i + 17, true), view.getFloat32(i + 21, true)];
        i += 25;
      } else if (op === OP_CLIP) {
        i += 17;
      } else if (op === OP_FILL) {
        var r = bytes[i + 17], g = bytes[i + 18], b = bytes[i + 19], a = bytes[i + 20];
        var fill = '#' + ((1 << 24) | (r << 16) | (g << 8) | b).toString(16).slice(1);
        parts.push('<rect x="' + round(view.getFloat32(i + 1, true)) + '" y="' + round(view.getFloat32(i + 5, true))
          + '" width="' + round(view.getFloat32(i + 9, true)) + '" height="' + round(view.getFloat32(i + 13, true))
          + '" fill="' + fill + '"' + (a !== 255 ? ' fill-opacity="' + round(a / 255) + '"' : '')
          + ' transform="matrix(' + round(matrix[0]) + ' ' + round(matrix[1]) + ' ' + round(matrix[2]) + ' '
          + round(matrix[3]) + ' ' + round(matrix[4]) + ' ' + round(matrix[5]) + ')"/>');
        i += 21;
      } else if (op === OP_IMAGE) {
        parts.push('<rect x="' + round(view.getFloat32(i + 21, true)) + '" y="' + round(view.getFloat32(i + 25, true))
          + '" width="' + round(view.getFloat32(i + 29, true)) + '" height="' + round(view.getFloat32(i + 33, true))
          + '" fill="#7f8c8d" transform="matrix(' + round(matrix[0]) + ' ' + round(matrix[1]) + ' ' + round(matrix[2]) + ' '
          + round(matrix[3]) + ' ' + round(matrix[4]) + ' ' + round(matrix[5]) + ')"/>');
        i += 37;
      } else {
        break;
      }
    }
    parts.push('</svg>');
    return parts.join('');
  }

  function captureExport(target, bytes, length) {
    var request = target.exportRequest;
    target.exportRequest = null;
    var width = request.width;
    var height = request.height;
    var view = new DataView(bytes.buffer, bytes.byteOffset, length);
    var svg = buildSVG(bytes, view, length, width, height);
    var canvas = new OffscreenCanvas(width, height);
    var context = canvas.getContext('2d');
    context.fillStyle = BACKGROUND;
    context.fillRect(0, 0, width, height);
    var primitives = replay(target, bytes, view, length, context, false);
    var finish = function (png) {
      window.__webuiGfxExport = { png: png, svg: svg, width: width, height: height, primitives: primitives };
      if (request.resolve) { request.resolve(window.__webuiGfxExport); }
    };
    if (typeof canvas.convertToBlob === 'function') {
      canvas.convertToBlob({ type: 'image/png' }).then(function (blob) {
        return blob.arrayBuffer();
      }).then(function (buffer) {
        finish(new Uint8Array(buffer));
      }).catch(function () {
        finish(null);
      });
    } else {
      finish(null);
    }
  }

  function requestExport(name, width, height) {
    var target = targets[name];
    if (!target) { return null; }
    var promise = new Promise(function (resolve) { target.exportRequest = { width: width, height: height, resolve: resolve }; });
    var length = exportFrame(target, width, height);
    if (!sendFrame(target, target.scratch, length)) {
      target.exportRequest = null;
      return null;
    }
    return promise;
  }

  function bindSignature(canvas) {
    var context = canvas.getContext('2d');
    if (!context) { return null; }
    var strokes = [];
    var active = null;
    var pointerId = -1;
    var dpr = 1;
    var state = { canvas: canvas, context: context, strokes: strokes, listeners: [], observer: null };
    var resize = function () {
      var width = canvas.clientWidth;
      var height = canvas.clientHeight;
      if (width <= 0 || height <= 0) { return; }
      dpr = window.devicePixelRatio || 1;
      canvas.width = Math.round(width * dpr);
      canvas.height = Math.round(height * dpr);
      redraw();
    };
    var redraw = function () {
      context.setTransform(dpr, 0, 0, dpr, 0, 0);
      context.clearRect(0, 0, canvas.width / dpr, canvas.height / dpr);
      context.lineCap = 'round';
      context.lineJoin = 'round';
      context.strokeStyle = '#1e1e22';
      for (var s = 0; s < strokes.length; s++) {
        drawStroke(strokes[s]);
      }
      if (active) { drawStroke(active); }
    };
    var drawStroke = function (stroke) {
      var points = stroke.points;
      if (points.length < 2) { return; }
      for (var i = 1; i < points.length; i++) {
        var previous = points[i - 1];
        var point = points[i];
        var pressure = point.pressure;
        var width = 1 + pressure * 3.2;
        context.beginPath();
        context.lineWidth = width;
        context.moveTo((previous.x + point.x) / 2, (previous.y + point.y) / 2);
        context.lineTo((point.x + (points[i + 1] ? points[i + 1].x : point.x)) / 2,
          (point.y + (points[i + 1] ? points[i + 1].y : point.y)) / 2);
        context.stroke();
      }
    };
    var addPoint = function (event) {
      var rect = canvas.getBoundingClientRect();
      active.points.push({
        x: event.clientX - rect.left,
        y: event.clientY - rect.top,
        pressure: event.pointerType === 'pen' ? (event.pressure || 0.5) : 0.5
      });
      redraw();
    };
    var onDown = function (event) {
      try { canvas.setPointerCapture(event.pointerId); } catch (error) { }
      pointerId = event.pointerId;
      active = { points: [] };
      addPoint(event);
      event.preventDefault();
    };
    var onMove = function (event) {
      if (pointerId !== event.pointerId || !active) { return; }
      var samples = typeof event.getCoalescedEvents === 'function' ? event.getCoalescedEvents() : null;
      if (samples && samples.length) {
        for (var i = 0; i < samples.length; i++) { addPoint(samples[i]); }
      } else {
        addPoint(event);
      }
      event.preventDefault();
    };
    var onUp = function (event) {
      if (pointerId !== event.pointerId || !active) { return; }
      try { canvas.releasePointerCapture(event.pointerId); } catch (error) { }
      addPoint(event);
      strokes.push(active);
      active = null;
      pointerId = -1;
      redraw();
      event.preventDefault();
    };
    canvas.addEventListener('pointerdown', onDown);
    canvas.addEventListener('pointermove', onMove);
    canvas.addEventListener('pointerup', onUp);
    state.listeners = [['pointerdown', onDown], ['pointermove', onMove], ['pointerup', onUp]];
    if (typeof ResizeObserver === 'function') {
      state.observer = new ResizeObserver(resize);
      state.observer.observe(canvas);
    }
    resize();
    return state;
  }

  function signatureClear(state) {
    state.strokes.length = 0;
    state.context.setTransform(1, 0, 0, 1, 0, 0);
    state.context.clearRect(0, 0, state.canvas.width, state.canvas.height);
  }

  function signatureExport(state) {
    var width = state.canvas.width;
    var height = state.canvas.height;
    if (typeof OffscreenCanvas !== 'function') { return null; }
    var offscreen = new OffscreenCanvas(width, height);
    var context = offscreen.getContext('2d');
    context.drawImage(state.canvas, 0, 0);
    if (typeof offscreen.convertToBlob !== 'function') { return null; }
    return offscreen.convertToBlob({ type: 'image/png' }).then(function (blob) {
      return blob.arrayBuffer();
    }).then(function (buffer) {
      var png = new Uint8Array(buffer);
      window.__webuiSignature = { png: png, width: width, height: height };
      return window.__webuiSignature;
    });
  }

  function attachAll() {
    var canvases = document.querySelectorAll('canvas[data-webui-gfx]');
    for (var i = 0; i < canvases.length; i++) {
      var canvas = canvases[i];
      var kind = canvas.getAttribute('data-webui-gfx');
      if (kind === 'signature') {
        if (canvas.__webuiSignatureState) { continue; }
        canvas.__webuiSignatureState = bindSignature(canvas);
        if (canvas.__webuiSignatureState) { signatures.push(canvas.__webuiSignatureState); }
        continue;
      }
      if (canvas.__webuiGfxAttached) { continue; }
      var region = canvas.closest ? canvas.closest('[data-webui-island]') : null;
      var name = canvas.getAttribute('data-gfx-island') || (region ? region.getAttribute('data-webui-island') : null);
      if (!name) { continue; }
      var mod = window.WebUIEngine && window.WebUIEngine.graphics ? window.WebUIEngine.graphics.module(name) : null;
      if (!mod) { continue; }
      if (attachIsland(mod, canvas)) { canvas.__webuiGfxAttached = true; }
    }
    bindActions();
  }

  function bindActions() {
    if (installed) { return; }
    installed = true;
    document.addEventListener('click', function (event) {
      var element = event.target && event.target.closest ? event.target.closest('[data-gfx-action]') : null;
      if (!element) { return; }
      var action = element.getAttribute('data-gfx-action');
      var pad = element.closest ? element.closest('.sigpad') : null;
      if (pad) {
        var state = pad.querySelector('canvas[data-webui-gfx]');
        state = state ? state.__webuiSignatureState : null;
        if (!state) { return; }
        if (action === 'signature-clear') { signatureClear(state); event.preventDefault(); }
        else if (action === 'signature-export') { signatureExport(state); event.preventDefault(); }
        return;
      }
      var region = element.closest ? element.closest('[data-webui-island]') : null;
      if (!region) { return; }
      var name = region.getAttribute('data-webui-island');
      var target = targets[name];
      if (!target) { return; }
      event.preventDefault();
      if (action === 'export-png') {
        requestExport(name, 1600, 1000);
      } else if (action === 'export-svg') {
        requestExport(name, 1600, 1000);
      } else if (action === 'export-trap') {
        var length = trapFrame(target);
        sendFrame(target, target.scratch, length);
      } else {
        var actionLength = actionFrame(target, action);
        sendFrame(target, target.scratch, actionLength);
      }
    }, true);
  }

  function percentile(sorted, fraction) {
    if (!sorted.length) { return 0; }
    var index = Math.floor(fraction * (sorted.length - 1));
    return sorted[index];
  }

  function stats(name) {
    var target = targets[name];
    var values = [];
    var limit = Math.min(frameCount, frameRing.length);
    for (var i = 0; i < limit; i++) { values.push(frameRing[i]); }
    values.sort(function (a, b) { return a - b; });
    var result = {
      frames: limit,
      p50: percentile(values, 0.50),
      p95: percentile(values, 0.95),
      p99: percentile(values, 0.99),
      max: values.length ? values[values.length - 1] : 0,
      primitives: target ? target.primitives : 0,
      bytes: target ? target.bytes : 0,
      maxBytes: target ? target.maxBytes : 0,
      maxPrimitives: target ? target.maxPrimitives : 0,
      bitmaps: target ? Object.keys(target.bitmaps).length : 0,
      bitmapBytes: target ? target.bitmapBytes : 0,
      bitmapCreated: bitmapCreated,
      bitmapClosed: bitmapClosed,
      traps: traps,
      recoveries: recoveries,
      memoryBytes: target && target.mod && target.mod.exports && target.mod.exports.memory
        ? target.mod.exports.memory.buffer.byteLength : 0,
      attached: target ? target.attached : false
    };
    return result;
  }

  function resetStats() {
    frameCount = 0;
    frameIndex = 0;
    for (var i = 0; i < frameRing.length; i++) { frameRing[i] = 0; }
  }

  function injectTrap(name) {
    var target = targets[name];
    if (!target) { return false; }
    var length = trapFrame(target);
    return sendFrame(target, target.scratch, length);
  }

  function detachAll() {
    for (var name in targets) {
      if (!Object.prototype.hasOwnProperty.call(targets, name)) { continue; }
      detachTarget(targets[name]);
      delete targets[name];
    }
    for (var i = 0; i < signatures.length; i++) {
      var state = signatures[i];
      for (var j = 0; j < state.listeners.length; j++) {
        state.canvas.removeEventListener(state.listeners[j][0], state.listeners[j][1]);
      }
      if (state.observer) { try { state.observer.disconnect(); } catch (error) { } }
    }
    signatures.length = 0;
    installed = false;
  }

  window.WebUIEngineGfx = {
    flush: flush,
    attachAll: attachAll,
    detachAll: detachAll,
    stats: stats,
    resetStats: resetStats,
    requestExport: requestExport,
    injectTrap: injectTrap,
    bitmapStats: function (name) {
      var target = targets[name];
      return target ? {
        count: Object.keys(target.bitmaps).length,
        bytes: target.bitmapBytes,
        created: bitmapCreated,
        closed: bitmapClosed
      } : null;
    }
  };
})();
