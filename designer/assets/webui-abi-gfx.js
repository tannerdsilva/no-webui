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

  var WGL_VERSION = 2;
  var WGL_HEADER_BYTES = 24;
  var WGL_INSTANCE_BYTES = 64;
  var WGL_END = 0x00;
  var WGL_SCISSOR = 0x13;
  var WGL_IMAGE = 0x18;
  var WGL_BATCH = 0x20;
  var GL_TEXTURE_BYTES_CAP = 32 * 1024 * 1024;
  var GL_LIMITS = {
    maxTextureSize: 4096,
    maxTextureUnits: 16,
    maxSamples: 4,
    maxUniformVectors: 256,
    maxInstancesPerBatch: 4096
  };
  var SOFTWARE_RENDERER = /swiftshader|llvmpipe|softpipe|software|basic render|microsoft basic/i;
  var GL_VERTEX_SHADER = [
    '#version 300 es',
    'layout(location=0) in vec3 aXfA;',
    'layout(location=1) in vec3 aXfB;',
    'layout(location=2) in vec4 aRect;',
    'layout(location=3) in vec4 aColor;',
    'layout(location=4) in vec4 aUV;',
    'uniform vec2 uViewport;',
    'out vec4 vColor;',
    'out vec2 vUV;',
    'void main() {',
    '  vec2 corner = vec2(float(gl_VertexID & 1), float((gl_VertexID >> 1) & 1));',
    '  vec2 p = aRect.xy + corner * aRect.zw;',
    '  vec2 t = vec2(aXfA.x * p.x + aXfB.x * p.y + aXfA.z, aXfA.y * p.x + aXfB.y * p.y + aXfB.z);',
    '  gl_Position = vec4(t.x / uViewport.x * 2.0 - 1.0, 1.0 - t.y / uViewport.y * 2.0, 0.0, 1.0);',
    '  vColor = aColor;',
    '  vUV = aUV.xy + corner * (aUV.zw - aUV.xy);',
    '}'
  ].join('\n');
  var GL_FRAGMENT_SHADER = [
    '#version 300 es',
    'precision mediump float;',
    'uniform sampler2D uTex;',
    'uniform vec2 uTexSize;',
    'uniform int uTextured;',
    'in vec4 vColor;',
    'in vec2 vUV;',
    'out vec4 outColor;',
    'void main() {',
    '  if (uTextured == 1) {',
    '    outColor = texture(uTex, vUV / uTexSize) * vColor;',
    '  } else {',
    '    outColor = vColor;',
    '  }',
    '}'
  ].join('\n');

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
  var glContexts = 0;
  var rejections = 0;
  var lastTrap = null;
  var a11yMirrors = 0;
  var a11yUpdates = 0;
  var a11yStyleInstalled = false;

  function now() {
    if (typeof performance !== 'undefined' && performance.now) { return performance.now(); }
    return Date.now();
  }

  function colorKey(r, g, b, a) {
    return ((r << 24) | (g << 16) | (b << 8) | a) >>> 0;
  }

  function makeTarget(mod, canvas) {
    var target = {
      mod: mod,
      canvas: canvas,
      context: null,
      backend: 'canvas2d',
      fallback: null,
      renderer: null,
      software: false,
      dpr: 1,
      width: 0,
      height: 0,
      dirty: false,
      rafId: null,
      copyMs: 0,
      retained: new Uint8Array(0),
      retainedLength: 0,
      frameKind: 0,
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
      attached: false,
      gl: null,
      glLost: false,
      glDraws: 0,
      glInstances: 0,
      glTextures: {},
      glTextureBytes: 0,
      glTextureStamp: 0,
      glSlotImages: {},
      fallbackCanvas: null,
      fallbackContext: null,
      wglDraws: 0,
      wglInstances: 0,
      lastReject: null
    };
    if (canvas.getAttribute('data-webui-gfx') === 'webgl2') {
      var probe = detectRenderer();
      target.renderer = probe.renderer;
      target.software = probe.software;
      if (!probe.supported) { target.fallback = 'webgl2-unavailable'; }
      else if (probe.software) { target.fallback = 'software-renderer'; }
      else if (makeGL(target)) { target.backend = 'webgl2'; }
      else { target.fallback = 'context-unavailable'; }
    }
    if (target.backend === 'canvas2d') {
      target.context = canvas.getContext('2d', { alpha: false });
      if (!target.context) { return null; }
    }
    canvas.addEventListener('webglcontextlost', function (event) {
      if (target.backend !== 'webgl2') { return; }
      event.preventDefault();
      target.glLost = true;
      target.backend = 'canvas2d';
      target.fallback = 'context-lost';
      target.context = fallbackSurface(target);
      if (target.context && target.retainedLength) {
        var view = new DataView(target.retained.buffer, 0, target.retainedLength);
        renderCanvasWGL(target, target.retained, view, target.retainedLength);
      }
    }, false);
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

  function paintBitmap(context, id) {
    var hue = (id * 47) % 360;
    var gradient = context.createLinearGradient(0, 0, BITMAP_SIZE, BITMAP_SIZE);
    gradient.addColorStop(0, 'hsl(' + hue + ',58%,64%)');
    gradient.addColorStop(1, 'hsl(' + ((hue + 44) % 360) + ',58%,46%)');
    context.fillStyle = gradient;
    context.fillRect(0, 0, BITMAP_SIZE, BITMAP_SIZE);
    context.fillStyle = 'rgba(255,255,255,0.32)';
    context.fillRect(7, 7, BITMAP_SIZE - 14, 5);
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
    paintBitmap(context, id);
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

  function detectRenderer() {
    var result = { supported: false, software: true, renderer: 'unavailable' };
    var canvas = document.createElement('canvas');
    canvas.width = 1;
    canvas.height = 1;
    var gl = null;
    try { gl = canvas.getContext('webgl2', { failIfMajorPerformanceCaveat: false }); } catch (error) { gl = null; }
    if (!gl) { return result; }
    result.supported = true;
    var renderer = String(gl.getParameter(gl.RENDERER) || '');
    try {
      var extension = gl.getExtension('WEBGL_debug_renderer_info');
      if (extension) { renderer = String(gl.getParameter(extension.UNMASKED_RENDERER_WEBGL) || renderer); }
    } catch (error) { }
    result.renderer = renderer;
    result.software = SOFTWARE_RENDERER.test(renderer);
    try {
      var lose = gl.getExtension('WEBGL_lose_context');
      if (lose) { lose.loseContext(); }
    } catch (error) { }
    return result;
  }

  function compileShader(gl, type, source) {
    var shader = gl.createShader(type);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    return shader;
  }

  function makeGL(target) {
    var canvas = target.canvas;
    var gl = null;
    try {
      gl = canvas.getContext('webgl2', {
        alpha: false, antialias: true, depth: false, stencil: false,
        premultipliedAlpha: false, preserveDrawingBuffer: false
      });
    } catch (error) { gl = null; }
    if (!gl) { return false; }
    var vertex = compileShader(gl, gl.VERTEX_SHADER, GL_VERTEX_SHADER);
    var fragment = compileShader(gl, gl.FRAGMENT_SHADER, GL_FRAGMENT_SHADER);
    var program = gl.createProgram();
    gl.attachShader(program, vertex);
    gl.attachShader(program, fragment);
    gl.linkProgram(program);
    target.glVertexCompiled = !!gl.getShaderParameter(vertex, gl.COMPILE_STATUS);
    target.glFragmentCompiled = !!gl.getShaderParameter(fragment, gl.COMPILE_STATUS);
    target.glLinked = !!gl.getProgramParameter(program, gl.LINK_STATUS);
    target.glLog = String(gl.getShaderInfoLog(vertex) || '') + String(gl.getShaderInfoLog(fragment) || '') + String(gl.getProgramInfoLog(program) || '');
    if (!target.glVertexCompiled || !target.glFragmentCompiled || !target.glLinked) {
      try { gl.deleteProgram(program); } catch (error) { }
      return false;
    }
    var buffer = gl.createBuffer();
    var vao = gl.createVertexArray();
    gl.bindVertexArray(vao);
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 3, gl.FLOAT, false, WGL_INSTANCE_BYTES, 0);
    gl.vertexAttribDivisor(0, 1);
    gl.enableVertexAttribArray(1);
    gl.vertexAttribPointer(1, 3, gl.FLOAT, false, WGL_INSTANCE_BYTES, 12);
    gl.vertexAttribDivisor(1, 1);
    gl.enableVertexAttribArray(2);
    gl.vertexAttribPointer(2, 4, gl.FLOAT, false, WGL_INSTANCE_BYTES, 24);
    gl.vertexAttribDivisor(2, 1);
    gl.enableVertexAttribArray(3);
    gl.vertexAttribPointer(3, 4, gl.UNSIGNED_BYTE, true, WGL_INSTANCE_BYTES, 40);
    gl.vertexAttribDivisor(3, 1);
    gl.enableVertexAttribArray(4);
    gl.vertexAttribPointer(4, 4, gl.FLOAT, false, WGL_INSTANCE_BYTES, 44);
    gl.vertexAttribDivisor(4, 1);
    gl.bindVertexArray(null);
    var white = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, white);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([255, 255, 255, 255]));
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    target.gl = gl;
    target.glProgram = program;
    target.glBuffer = buffer;
    target.glVao = vao;
    target.glWhite = white;
    target.uViewport = gl.getUniformLocation(program, 'uViewport');
    target.uTexSize = gl.getUniformLocation(program, 'uTexSize');
    target.uTextured = gl.getUniformLocation(program, 'uTextured');
    target.uTex = gl.getUniformLocation(program, 'uTex');
    target.glTextures = {};
    target.glTextureBytes = 0;
    target.glTextureStamp = 0;
    target.glDraws = 0;
    target.glInstances = 0;
    target.glLost = false;
    target.glSlotImages = {};
    glContexts++;
    return true;
  }

  function glTextureFor(target, id) {
    var entry = target.glTextures[id];
    if (entry) {
      entry.stamp = ++target.glTextureStamp;
      return entry.texture;
    }
    if (typeof OffscreenCanvas !== 'function') { return target.glWhite; }
    var offscreen = new OffscreenCanvas(BITMAP_SIZE, BITMAP_SIZE);
    var context = offscreen.getContext('2d');
    if (!context) { return target.glWhite; }
    paintBitmap(context, id);
    var gl = target.gl;
    var texture = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, texture);
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, offscreen);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    target.glTextures[id] = { texture: texture, bytes: BITMAP_BYTES, stamp: ++target.glTextureStamp };
    target.glTextureBytes += BITMAP_BYTES;
    evictGLTextures(target);
    return texture;
  }

  function evictGLTextures(target) {
    while (target.glTextureBytes > GL_TEXTURE_BYTES_CAP) {
      var victim = null;
      for (var key in target.glTextures) {
        if (!Object.prototype.hasOwnProperty.call(target.glTextures, key)) { continue; }
        if (victim === null || target.glTextures[key].stamp < target.glTextures[victim].stamp) { victim = key; }
      }
      if (victim === null) { return; }
      try { target.gl.deleteTexture(target.glTextures[victim].texture); } catch (error) { }
      target.glTextureBytes -= target.glTextures[victim].bytes;
      delete target.glTextures[victim];
    }
  }

  function releaseGL(target) {
    if (!target.gl) { return; }
    for (var key in target.glTextures) {
      if (!Object.prototype.hasOwnProperty.call(target.glTextures, key)) { continue; }
      try { target.gl.deleteTexture(target.glTextures[key].texture); } catch (error) { }
    }
    target.glTextures = {};
    target.glTextureBytes = 0;
    try { target.gl.deleteBuffer(target.glBuffer); } catch (error) { }
    try { target.gl.deleteVertexArray(target.glVao); } catch (error) { }
    try { target.gl.deleteProgram(target.glProgram); } catch (error) { }
    try {
      var lose = target.gl.getExtension('WEBGL_lose_context');
      if (lose) { lose.loseContext(); }
    } catch (error) { }
    target.gl = null;
  }

  function fallbackSurface(target) {
    if (target.fallbackContext) { return target.fallbackContext; }
    var canvas = document.createElement('canvas');
    canvas.width = target.canvas.width;
    canvas.height = target.canvas.height;
    canvas.setAttribute('data-webui-gfx-fallback', 'true');
    canvas.style.position = 'absolute';
    canvas.style.inset = '0';
    canvas.style.width = '100%';
    canvas.style.height = '100%';
    canvas.style.pointerEvents = 'none';
    if (target.canvas.parentNode) { target.canvas.parentNode.insertBefore(canvas, target.canvas.nextSibling); }
    var context = canvas.getContext('2d', { alpha: false });
    target.fallbackCanvas = canvas;
    target.fallbackContext = context;
    return context;
  }

  function surfaceWidth(target) {
    return (target.fallbackCanvas || target.canvas).width;
  }

  function surfaceHeight(target) {
    return (target.fallbackCanvas || target.canvas).height;
  }

  function renderGL(target, bytes, view, length) {
    var gl = target.gl;
    var width = target.canvas.width;
    var height = target.canvas.height;
    gl.viewport(0, 0, width, height);
    gl.disable(gl.SCISSOR_TEST);
    gl.clearColor(247 / 255, 246 / 255, 242 / 255, 1);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
    gl.useProgram(target.glProgram);
    gl.uniform2f(target.uViewport, width, height);
    gl.uniform1i(target.uTex, 0);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindVertexArray(target.glVao);
    target.glSlotImages = {};
    var draws = 0;
    var instances = 0;
    var i = WGL_HEADER_BYTES;
    while (i < length) {
      var op = bytes[i];
      if (op === WGL_END) { break; }
      if (op === WGL_SCISSOR) {
        if (bytes[i + 1]) {
          var sx = view.getFloat32(i + 2, true);
          var sy = view.getFloat32(i + 6, true);
          var sw = view.getFloat32(i + 10, true);
          var sh = view.getFloat32(i + 14, true);
          gl.enable(gl.SCISSOR_TEST);
          gl.scissor(sx, height - sy - sh, sw > 0 ? sw : 0, sh > 0 ? sh : 0);
        } else {
          gl.disable(gl.SCISSOR_TEST);
        }
        i += 18;
      } else if (op === WGL_IMAGE) {
        target.glSlotImages[view.getUint16(i + 1, true)] = view.getUint32(i + 3, true);
        i += 7;
      } else if (op === WGL_BATCH) {
        var slot = view.getUint16(i + 1, true);
        var flags = view.getUint16(i + 3, true);
        var count = view.getUint32(i + 5, true);
        gl.bindBuffer(gl.ARRAY_BUFFER, target.glBuffer);
        gl.bufferData(gl.ARRAY_BUFFER,
          new Uint8Array(bytes.buffer, bytes.byteOffset + i + 9, count * WGL_INSTANCE_BYTES), gl.STREAM_DRAW);
        if ((flags & 1) && target.glSlotImages[slot] !== undefined) {
          gl.bindTexture(gl.TEXTURE_2D, glTextureFor(target, target.glSlotImages[slot]));
          gl.uniform1i(target.uTextured, 1);
          gl.uniform2f(target.uTexSize, BITMAP_SIZE, BITMAP_SIZE);
        } else {
          gl.bindTexture(gl.TEXTURE_2D, target.glWhite);
          gl.uniform1i(target.uTextured, 0);
        }
        gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, count);
        draws++;
        instances += count;
        i += 9 + count * WGL_INSTANCE_BYTES;
      } else {
        break;
      }
    }
    gl.bindVertexArray(null);
    gl.disable(gl.SCISSOR_TEST);
    target.glDraws = draws;
    target.glInstances = instances;
    target.wglDraws = draws;
    target.wglInstances = instances;
  }

  function renderCanvasWGL(target, bytes, view, length) {
    var context = target.fallbackContext || target.context;
    if (!context) { return 0; }
    var width = surfaceWidth(target);
    var height = surfaceHeight(target);
    context.setTransform(1, 0, 0, 1, 0, 0);
    context.globalAlpha = 1;
    context.fillStyle = BACKGROUND;
    context.fillRect(0, 0, width, height);
    var images = {};
    var draws = 0;
    var instances = 0;
    var clipDepth = 0;
    var i = WGL_HEADER_BYTES;
    while (i < length) {
      var op = bytes[i];
      if (op === WGL_END) { break; }
      if (op === WGL_SCISSOR) {
        if (bytes[i + 1]) {
          var sx = view.getFloat32(i + 2, true);
          var sy = view.getFloat32(i + 6, true);
          var sw = view.getFloat32(i + 10, true);
          var sh = view.getFloat32(i + 14, true);
          context.save();
          context.beginPath();
          context.rect(sx, sy, sw > 0 ? sw : 0, sh > 0 ? sh : 0);
          context.clip();
          clipDepth++;
        } else if (clipDepth > 0) {
          context.restore();
          clipDepth--;
        }
        i += 18;
      } else if (op === WGL_IMAGE) {
        images[view.getUint16(i + 1, true)] = view.getUint32(i + 3, true);
        i += 7;
      } else if (op === WGL_BATCH) {
        var slot = view.getUint16(i + 1, true);
        var flags = view.getUint16(i + 3, true);
        var count = view.getUint32(i + 5, true);
        for (var n = 0; n < count; n++) {
          var o = i + 9 + n * WGL_INSTANCE_BYTES;
          var a = view.getFloat32(o, true);
          var b = view.getFloat32(o + 4, true);
          var tx = view.getFloat32(o + 8, true);
          var c = view.getFloat32(o + 12, true);
          var d = view.getFloat32(o + 16, true);
          var ty = view.getFloat32(o + 20, true);
          var x = view.getFloat32(o + 24, true);
          var y = view.getFloat32(o + 28, true);
          var w = view.getFloat32(o + 32, true);
          var h = view.getFloat32(o + 36, true);
          var r = bytes[o + 40];
          var g = bytes[o + 41];
          var bl = bytes[o + 42];
          var al = bytes[o + 43];
          context.save();
          context.setTransform(a, b, c, d, tx, ty);
          if ((flags & 1) && images[slot] !== undefined) {
            var bitmap = bitmapFor(target, images[slot]);
            if (bitmap) {
              context.globalAlpha = al / 255;
              context.drawImage(bitmap,
                view.getFloat32(o + 44, true), view.getFloat32(o + 48, true),
                view.getFloat32(o + 52, true) - view.getFloat32(o + 44, true),
                view.getFloat32(o + 56, true) - view.getFloat32(o + 48, true),
                x, y, w, h);
              context.globalAlpha = 1;
            }
          } else {
            context.fillStyle = colorFor(target, r, g, bl, al);
            context.fillRect(x, y, w, h);
          }
          context.restore();
        }
        draws++;
        instances += count;
        i += 9 + count * WGL_INSTANCE_BYTES;
      } else {
        break;
      }
    }
    while (clipDepth > 0) {
      context.restore();
      clipDepth--;
    }
    target.wglDraws = draws;
    target.wglInstances = instances;
    return instances;
  }

  function validateWGL(bytes, view, length) {
    if (length < WGL_HEADER_BYTES + 1) { return { code: 'frame.short' }; }
    if (bytes[0] !== 0x57 || bytes[1] !== 0x47 || bytes[2] !== 0x4C || bytes[3] !== 0x32) {
      return { code: 'frame.magic' };
    }
    if (bytes[4] !== WGL_VERSION) { return { code: 'frame.version' }; }
    if ((bytes[5] & 3) !== 3) { return { code: 'frame.flags' }; }
    if (view.getUint16(6, true) !== WGL_INSTANCE_BYTES) { return { code: 'frame.stride' }; }
    if (view.getUint16(8, true) !== 4) { return { code: 'frame.quad' }; }
    var maxInstances = view.getUint16(10, true);
    var maxTexture = view.getUint16(12, true);
    var maxSamples = view.getUint16(14, true);
    var maxUnits = view.getUint16(16, true);
    var maxUniforms = view.getUint16(18, true);
    if (maxTexture > GL_LIMITS.maxTextureSize) { return { code: 'profile.texture-size' }; }
    if (maxUnits > GL_LIMITS.maxTextureUnits) { return { code: 'profile.texture-units' }; }
    if (maxUniforms > GL_LIMITS.maxUniformVectors) { return { code: 'profile.uniform-vectors' }; }
    if (maxSamples > GL_LIMITS.maxSamples) { return { code: 'profile.samples' }; }
    if (maxInstances > GL_LIMITS.maxInstancesPerBatch) { return { code: 'profile.instance-batch' }; }
    var i = WGL_HEADER_BYTES;
    while (i < length) {
      var op = bytes[i];
      if (op === WGL_END) { return null; }
      if (op === WGL_SCISSOR) {
        if (i + 18 > length) { return { code: 'frame.short' }; }
        i += 18;
      } else if (op === WGL_IMAGE) {
        if (i + 7 > length) { return { code: 'frame.short' }; }
        var slot = view.getUint16(i + 1, true);
        if (slot < 1 || slot > maxUnits) { return { code: 'profile.texture-units' }; }
        i += 7;
      } else if (op === WGL_BATCH) {
        if (i + 9 > length) { return { code: 'frame.short' }; }
        var count = view.getUint32(i + 5, true);
        if (count > maxInstances) { return { code: 'profile.instance-batch' }; }
        if (view.getUint16(i + 1, true) > maxUnits) { return { code: 'profile.texture-units' }; }
        if (i + 9 + count * WGL_INSTANCE_BYTES > length) { return { code: 'frame.short' }; }
        i += 9 + count * WGL_INSTANCE_BYTES;
      } else {
        return { code: 'frame.opcode' };
      }
    }
    return { code: 'frame.unterminated' };
  }

  function replay(target, bytes, view, length, context, countOnly) {
    var i = 8;
    var primitives = 0;
    var texts = 0;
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
        texts++;
      } else {
        break;
      }
      primitives++;
    }
    target.texts = texts;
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
      var view = new DataView(target.retained.buffer, 0, target.retainedLength);
      var primitives;
      if (target.frameKind === 1) {
        if (target.backend === 'webgl2' && !target.glLost) {
          renderGL(target, target.retained, view, target.retainedLength);
        } else {
          renderCanvasWGL(target, target.retained, view, target.retainedLength);
        }
        primitives = target.wglInstances;
      } else {
        var context = target.context;
        context.setTransform(1, 0, 0, 1, 0, 0);
        context.fillStyle = BACKGROUND;
        context.fillRect(0, 0, target.canvas.width, target.canvas.height);
        primitives = replay(target, target.retained, view, target.retainedLength, context, false);
      }
      var elapsed = target.copyMs + (now() - started);
      target.primitives = primitives;
      if (primitives > target.maxPrimitives) { target.maxPrimitives = primitives; }
      frameRing[frameIndex] = elapsed;
      frameIndex = (frameIndex + 1) % frameRing.length;
      if (frameCount < frameRing.length) { frameCount++; }
      var status = target.statusEl || document.querySelector('[data-gfx-status]');
      if (status) {
        target.statusEl = status;
        var backendName = target.backend === 'webgl2' ? 'webgl2' : 'canvas 2d';
        var kindName = target.frameKind === 1 ? 'wgl2' : 'wdl1';
        status.textContent = backendName + ' · ' + kindName + ' · ' + primitives + ' prims · ' + elapsed.toFixed(2) + ' ms';
      }
    });
  }

  function flush(mod, pointer, length) {
    var target = targets[mod && mod.name ? mod.name : ''];
    if (!target || !pointer || length < 9) { return 0; }
    var memory = mod.exports ? mod.exports.memory : null;
    if (!memory || pointer + length > memory.buffer.byteLength) { return 0; }
    var bytes = new Uint8Array(memory.buffer, pointer, length);
    var kind;
    if (bytes[0] === WDL_MAGIC_0 && bytes[1] === WDL_MAGIC_1 && bytes[2] === WDL_MAGIC_2 && bytes[3] === WDL_MAGIC_3) {
      kind = 0;
    } else if (bytes[0] === 0x57 && bytes[1] === 0x47 && bytes[2] === 0x4C && bytes[3] === 0x32) {
      kind = 1;
    } else {
      return 0;
    }
    var frameView = new DataView(memory.buffer, pointer, length);
    if (kind === 1) {
      var rejection = validateWGL(bytes, frameView, length);
      if (rejection) {
        target.lastReject = rejection.code;
        rejections++;
        return 0;
      }
    }
    var started = now();
    if (target.exportRequest) {
      if (kind === 1) {
        target.lastReject = "export.unsupported";
        rejections++;
        return 0;
      }
      captureExport(target, bytes, length);
      return 1;
    }
    ensureRetained(target, length);
    target.retained.set(bytes);
    target.retainedLength = length;
    target.bytes = length;
    target.frameKind = kind;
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
      exports.webui_event(1, pointer, length);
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
    lastTrap = {
      message: String(error && error.message ? error.message : error),
      stack: String(error && error.stack ? error.stack : ''),
      module: target && target.mod && target.mod.name ? target.mod.name : null,
      at: now()
    };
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
    if (target.fallbackCanvas) {
      target.fallbackCanvas.width = deviceWidth;
      target.fallbackCanvas.height = deviceHeight;
    }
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
    releaseGL(target);
    if (target.fallbackCanvas && target.fallbackCanvas.parentNode) {
      target.fallbackCanvas.parentNode.removeChild(target.fallbackCanvas);
    }
    target.fallbackCanvas = null;
    target.fallbackContext = null;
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


  function ensureA11yStyle() {
    if (a11yStyleInstalled || !document.head) { return; }
    a11yStyleInstalled = true;
    var style = document.createElement('style');
    style.setAttribute('data-webui-a11y-style', 'true');
    style.textContent = '.webui-a11y-mirror{position:absolute;top:0;left:0;width:1px;height:1px;padding:0;margin:-1px;overflow:hidden;clip:rect(0 0 0 0);clip-path:inset(50%);white-space:nowrap;border:0}.webui-a11y-mirror:focus{outline:none}.webui-a11y-mirror__node{display:block}canvas[data-webui-a11y-focus]{outline:2px solid #2f6fdc;outline-offset:-2px}';
    document.head.appendChild(style);
  }

  function a11yRegion(name) {
    var regions = document.querySelectorAll('[data-webui-island]');
    for (var i = 0; i < regions.length; i++) {
      if (regions[i].getAttribute('data-webui-island') === name) { return regions[i]; }
    }
    return null;
  }

  function a11yCellID(mirror, key) {
    return 'wui-a11y-' + mirror.__a11ySeq + '-' + key;
  }

  function a11yBuildNode(mirror, node, parent) {
    var el = document.createElement('div');
    el.className = 'webui-a11y-mirror__node';
    el.setAttribute('role', node.role);
    if (node.key) {
      el.id = a11yCellID(mirror, node.key);
      el.setAttribute('data-a11y-key', node.key);
      if (mirror.__a11yByKey) { mirror.__a11yByKey[node.key] = el; }
    }
    if (node.label) { el.setAttribute('aria-label', node.label); }
    if (node.level !== undefined) { el.setAttribute('aria-level', String(node.level)); }
    if (node.row !== undefined) { el.setAttribute('aria-rowindex', String(node.row)); }
    if (node.colcount !== undefined) { el.setAttribute('aria-colcount', String(node.colcount)); }
    if (node.column !== undefined) { el.setAttribute('aria-colindex', String(node.column)); }
    if (node.active) {
      el.setAttribute('data-a11y-active', 'true');
      mirror.__a11yActive = el;
    }
    if (node.role === 'gridcell' || node.role === 'heading' || node.role === 'paragraph' ||
        node.role === 'listitem' || node.role === 'blockquote' || node.role === 'code') {
      el.setAttribute('tabindex', '-1');
    }
    var children = node.children || [];
    if (children.length) {
      for (var i = 0; i < children.length; i++) { a11yBuildNode(mirror, children[i], el); }
    } else if (node.text !== undefined && node.text !== null) {
      el.textContent = node.text;
    }
    parent.appendChild(el);
    return el;
  }

  function a11yFocusElement(mirror, el) {
    if (!el) { return; }
    try { el.focus(); } catch (error) { }
    mirror.__a11yActive = el;
  }

  function a11yGridMove(mirror, dRow, dColumn) {
    var rows = mirror.__a11yGridRows;
    if (!rows || !rows.length) { return; }
    var current = mirror.__a11yActive;
    var rowIndex = 0;
    var columnIndex = 0;
    if (current && current.parentNode && current.parentNode.parentNode === mirror) {
      rowIndex = Array.prototype.indexOf.call(mirror.children, current.parentNode);
    }
    if (current) {
      columnIndex = Array.prototype.indexOf.call(current.parentNode.children, current);
    }
    rowIndex = Math.max(0, Math.min(rows.length - 1, rowIndex + dRow));
    var cells = rows[rowIndex].children || [];
    if (!cells.length) { return; }
    columnIndex = Math.max(0, Math.min(cells.length - 1, columnIndex + dColumn));
    var target = mirror.children[rowIndex] ? mirror.children[rowIndex].children[columnIndex] : null;
    if (!target) { return; }
    mirror.setAttribute('aria-activedescendant', target.id);
    mirror.__a11yActive = target;
    var row = Number(target.parentNode.getAttribute('aria-rowindex'));
    var column = Number(target.getAttribute('aria-colindex'));
    var engine = window.WebUIEngine;
    if (engine && typeof engine.sheet === 'function') {
      try {
        var door = engine.sheet(mirror.__a11yName);
        if (door && door.ready()) {
          door.call(JSON.stringify({ op: 'select', row: row - 1, column: column - 1 }));
        }
      } catch (error) { }
    }
  }

  function a11yGridKey(event, mirror) {
    var key = event.key;
    var moves = {
      ArrowUp: [-1, 0], ArrowDown: [1, 0], ArrowLeft: [0, -1], ArrowRight: [0, 1],
      PageUp: [-5, 0], PageDown: [5, 0]
    };
    if (key === 'Home') {
      mirror.__a11yActive = null;
      a11yGridMove(mirror, 0, -9999);
    } else if (key === 'End') {
      a11yGridMove(mirror, 0, 9999);
    } else if (moves[key]) {
      a11yGridMove(mirror, moves[key][0], moves[key][1]);
    } else {
      return;
    }
    event.preventDefault();
  }

  function a11yDocBlocks(mirror) {
    var nodes = mirror.querySelectorAll('[data-a11y-key]');
    var blocks = [];
    for (var i = 0; i < nodes.length; i++) {
      if (/^b\d+$/.test(nodes[i].getAttribute('data-a11y-key') || '')) { blocks.push(nodes[i]); }
    }
    return blocks;
  }

  function a11yDocKey(event, mirror) {
    var key = event.key;
    if (key !== 'ArrowUp' && key !== 'ArrowDown' && key !== 'Home' && key !== 'End' && key !== 'Enter') { return; }
    var blocks = a11yDocBlocks(mirror);
    if (!blocks.length) { return; }
    var current = blocks.indexOf(document.activeElement);
    if (key === 'Enter') {
      if (current < 0) { current = 0; }
      var index = Number((blocks[current].getAttribute('data-a11y-key') || 'b0').slice(1));
      if (window.WebUIABIEditor && typeof window.WebUIABIEditor.call === 'function') {
        try { window.WebUIABIEditor.call(mirror.__a11yName, { op: 'setCaret', block: index, offset: 0 }); } catch (error) { }
      }
      event.preventDefault();
      return;
    }
    if (key === 'Home') { current = 0; }
    else if (key === 'End') { current = blocks.length - 1; }
    else if (current < 0) { current = 0; }
    else { current = Math.max(0, Math.min(blocks.length - 1, current + (key === 'ArrowDown' ? 1 : -1))); }
    a11yFocusElement(mirror, blocks[current]);
    event.preventDefault();
  }

  function a11yBindKeys(mirror, role) {
    mirror.addEventListener('keydown', function (event) {
      if (role === 'grid') { a11yGridKey(event, mirror); }
      else if (role === 'document') { a11yDocKey(event, mirror); }
    });
  }

  function a11yWindowKey(payload) {
    if (!payload || payload.role !== 'grid') { return payload ? payload.role : ''; }
    var children = payload.children || [];
    var rowKey = [];
    for (var i = 0; i < children.length; i++) { rowKey.push(children[i].row); }
    var columnKey = [];
    var first = children[0] && children[0].children ? children[0].children : [];
    for (var c = 0; c < first.length; c++) { columnKey.push(first[c].column); }
    return 'grid|' + rowKey.join(',') + '|' + columnKey.join(',');
  }

  function a11yApplyIncremental(mirror, payload) {
    var byKey = mirror.__a11yByKey;
    if (!byKey) { return false; }
    var active = null;
    var queue = payload.children ? payload.children.slice() : [];
    while (queue.length) {
      var node = queue.shift();
      var el = node.key ? byKey[node.key] : null;
      if (el) {
        if (node.text !== undefined && node.text !== null && el.textContent !== node.text) {
          el.textContent = node.text;
        }
        if (node.active) { active = el; }
      } else if (node.role === 'gridcell' || node.role === 'row' || node.role === 'text' ||
                 node.role === 'heading' || node.role === 'paragraph' || node.role === 'listitem' ||
                 node.role === 'blockquote' || node.role === 'code' || node.role === 'list') {
        return false;
      }
      if (node.children) {
        for (var i = 0; i < node.children.length; i++) { queue.push(node.children[i]); }
      }
    }
    if (active) {
      mirror.__a11yActive = active;
      if (active.id) { mirror.setAttribute('aria-activedescendant', active.id); }
    }
    return true;
  }

  function a11yFlush(name, text) {
    if (!name || !text) { return 0; }
    var payload;
    try { payload = JSON.parse(String(text)); } catch (error) { return 0; }
    if (!payload || !payload.role) { return 0; }
    var region = a11yRegion(name);
    var canvas = region ? region.querySelector('canvas[data-webui-gfx]') : null;
    if (!region || !canvas) { return 0; }
    ensureA11yStyle();
    var mirror = region.querySelector('[data-webui-a11y]');
    if (!mirror) {
      mirror = document.createElement('div');
      mirror.className = 'webui-a11y-mirror';
      mirror.setAttribute('data-webui-a11y', payload.role);
      mirror.setAttribute('aria-hidden', 'false');
      mirror.setAttribute('tabindex', '0');
      mirror.__a11yName = name;
      mirror.__a11ySeq = ++a11yMirrors;
      mirror.__a11yRole = payload.role;
      if (canvas.parentNode) { canvas.parentNode.insertBefore(mirror, canvas.nextSibling); }
      a11yBindKeys(mirror, payload.role);
      mirror.addEventListener('focusin', function () { canvas.setAttribute('data-webui-a11y-focus', 'true'); });
      mirror.addEventListener('focusout', function () { canvas.removeAttribute('data-webui-a11y-focus'); });
    }
    var signature = String(text);
    if (mirror.__a11ySignature === signature) { return 1; }
    mirror.__a11ySignature = signature;
    var windowKey = a11yWindowKey(payload);
    if (mirror.__a11yWindow === windowKey && a11yApplyIncremental(mirror, payload)) {
      a11yUpdates++;
      return 1;
    }
    mirror.__a11yWindow = windowKey;
    var focusedKey = null;
    var active = document.activeElement;
    if (mirror.contains(active) && active !== mirror && active.getAttribute) {
      focusedKey = active.getAttribute('data-a11y-key');
    }
    while (mirror.firstChild) { mirror.removeChild(mirror.firstChild); }
    mirror.__a11yActive = null;
    mirror.__a11yGridRows = null;
    mirror.__a11yByKey = {};
    mirror.setAttribute('role', payload.role);
    if (payload.label) { mirror.setAttribute('aria-label', payload.label); }
    if (payload.rowcount !== undefined) { mirror.setAttribute('aria-rowcount', String(payload.rowcount)); }
    if (payload.colcount !== undefined) { mirror.setAttribute('aria-colcount', String(payload.colcount)); }
    var children = payload.children || [];
    for (var i = 0; i < children.length; i++) { a11yBuildNode(mirror, children[i], mirror); }
    if (payload.role === 'grid') { mirror.__a11yGridRows = children; }
    if (!mirror.__a11yActive) {
      var first = mirror.querySelector('[role="gridcell"]') || mirror.querySelector('[data-a11y-key]');
      if (first) { mirror.__a11yActive = first; }
    }
    if (mirror.__a11yActive && mirror.__a11yActive.id) {
      mirror.setAttribute('aria-activedescendant', mirror.__a11yActive.id);
    }
    var rows = payload.role === 'grid' ? children.length : 0;
    var columns = payload.role === 'grid' && children[0] && children[0].children ? children[0].children.length : 0;
    if (payload.role === 'grid') {
      mirror.setAttribute('data-a11y-rows', String(rows));
      mirror.setAttribute('data-a11y-columns', String(columns));
      mirror.setAttribute('data-a11y-cells', String(rows * columns));
    } else {
      mirror.setAttribute('data-a11y-blocks', String(children.length));
    }
    if (focusedKey) {
      var again = mirror.querySelector('[data-a11y-key="' + focusedKey + '"]');
      if (again) { a11yFocusElement(mirror, again); }
    }
    a11yUpdates++;
    return 1;
  }

  function a11yStats(name) {
    var region = a11yRegion(name);
    var mirror = region ? region.querySelector('[data-webui-a11y]') : null;
    if (!mirror) { return null; }
    var cells = mirror.querySelectorAll('[role="gridcell"]').length;
    var rows = mirror.querySelectorAll('[role="row"]').length;
    var keyed = mirror.querySelectorAll('[data-a11y-key]');
    var blocks = 0;
    for (var i = 0; i < keyed.length; i++) {
      if (/^b\d+$/.test(keyed[i].getAttribute('data-a11y-key') || '')) { blocks++; }
    }
    return {
      role: mirror.getAttribute('role'),
      rows: rows,
      columns: mirror.getAttribute('data-a11y-columns') ? Number(mirror.getAttribute('data-a11y-columns')) : 0,
      cells: cells,
      blocks: mirror.getAttribute('role') === 'document' ? blocks : 0,
      updates: a11yUpdates,
      active: mirror.getAttribute('aria-activedescendant') || null,
      text: mirror.textContent || ''
    };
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
      texts: target ? (target.texts || 0) : 0,
      bytes: target ? target.bytes : 0,
      maxBytes: target ? target.maxBytes : 0,
      maxPrimitives: target ? target.maxPrimitives : 0,
      bitmaps: target ? Object.keys(target.bitmaps).length : 0,
      bitmapBytes: target ? target.bitmapBytes : 0,
      bitmapCreated: bitmapCreated,
      bitmapClosed: bitmapClosed,
      traps: traps,
      recoveries: recoveries,
      lastTrap: lastTrap,
      memoryBytes: target && target.mod && target.mod.exports && target.mod.exports.memory
        ? target.mod.exports.memory.buffer.byteLength : 0,
      attached: target ? target.attached : false,
      backend: target ? target.backend : null,
      fallback: target ? target.fallback : null,
      renderer: target ? target.renderer : null,
      software: target ? target.software : false,
      frameKind: target ? (target.frameKind === 1 ? 'wgl2' : 'wdl1') : null,
      drawCalls: target ? (target.frameKind === 1 ? target.wglDraws : 0) : 0,
      instances: target ? (target.frameKind === 1 ? target.wglInstances : 0) : 0,
      textureBytes: target ? target.glTextureBytes : 0,
      rejections: rejections,
      lastReject: target ? target.lastReject : null,
      surface: target && target.fallbackCanvas ? 'fallback' : 'primary'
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

  function renderNow(name) {
    var target = targets[name];
    if (!target || !target.retainedLength) { return false; }
    target.dirty = false;
    var view = new DataView(target.retained.buffer, 0, target.retainedLength);
    if (target.frameKind === 1) {
      if (target.backend === 'webgl2' && !target.glLost) {
        renderGL(target, target.retained, view, target.retainedLength);
      } else {
        renderCanvasWGL(target, target.retained, view, target.retainedLength);
      }
      return true;
    }
    var context = target.context;
    context.setTransform(1, 0, 0, 1, 0, 0);
    context.fillStyle = BACKGROUND;
    context.fillRect(0, 0, target.canvas.width, target.canvas.height);
    replay(target, target.retained, view, target.retainedLength, context, false);
    return true;
  }

  function sample(name, x, y) {
    var target = targets[name];
    if (!target || !target.retainedLength) { return null; }
    renderNow(name);
    if (target.frameKind === 1 && target.backend === 'webgl2' && !target.glLost) {
      var pixel = new Uint8Array(4);
      target.gl.readPixels(x, target.canvas.height - 1 - y, 1, 1,
        target.gl.RGBA, target.gl.UNSIGNED_BYTE, pixel);
      return [pixel[0], pixel[1], pixel[2], pixel[3]];
    }
    var context = target.fallbackContext || target.context;
    if (!context) { return null; }
    var data = context.getImageData(x, y, 1, 1).data;
    return [data[0], data[1], data[2], data[3]];
  }

  function glInfo(name) {
    var target = targets[name];
    if (!target) { return null; }
    var limits = null;
    if (target.gl) {
      var gl = target.gl;
      limits = {
        maxTextureSize: gl.getParameter(gl.MAX_TEXTURE_SIZE),
        maxTextureUnits: gl.getParameter(gl.MAX_TEXTURE_IMAGE_UNITS),
        maxSamples: gl.getParameter(gl.MAX_SAMPLES),
        maxUniformVectors: gl.getParameter(gl.MAX_VERTEX_UNIFORM_VECTORS)
      };
    }
    return {
      backend: target.backend,
      fallback: target.fallback,
      renderer: target.renderer,
      software: target.software,
      linked: !!target.glLinked,
      vertexCompiled: !!target.glVertexCompiled,
      fragmentCompiled: !!target.glFragmentCompiled,
      log: target.glLog || '',
      limits: limits,
      contexts: glContexts,
      vertexShader: GL_VERTEX_SHADER,
      fragmentShader: GL_FRAGMENT_SHADER,
      instanceStride: WGL_INSTANCE_BYTES,
      profile: GL_LIMITS
    };
  }

  window.WebUIEngineGfx = {
    flush: flush,
    attachAll: attachAll,
    detachAll: detachAll,
    stats: stats,
    a11yFlush: a11yFlush,
    a11yStats: a11yStats,
    resetStats: resetStats,
    requestExport: requestExport,
    injectTrap: injectTrap,
    renderNow: renderNow,
    sample: sample,
    glInfo: glInfo,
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
