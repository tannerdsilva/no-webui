(function () {
	'use strict';
	if (window.WebUIABISurface) { return; }

	var WDL0 = 0x57, WDL1 = 0x44, WDL2 = 0x4C, WDL3 = 0x31;
	var OP_END = 0x00, OP_SAVE = 0x01, OP_RESTORE = 0x02, OP_TRANSFORM = 0x03, OP_CLIP = 0x04,
		OP_FILL = 0x05, OP_IMAGE = 0x06, OP_TEXT = 0x07;
	var CH_POINTER = 1, CH_WHEEL = 2, CH_KEY = 3, CH_IME = 4, CH_CLIPBOARD = 5, CH_RESIZE = 6,
		CH_ACTION = 8, CH_FILE = 14, CH_IMAGE = 15;
	var WGL_HEADER_BYTES = 24, WGL_INSTANCE_BYTES = 64, WGL_END = 0x00, WGL_SCISSOR = 0x13,
		WGL_IMAGE = 0x18, WGL_BATCH = 0x20, WGL_VERSION = 2;
	var GL_TEXTURE_BYTES_CAP = 32 * 1024 * 1024, IMAGE_BYTES_CAP = 32 * 1024 * 1024;
	var GL_LIMITS = {
		maxTextureSize: 4096, maxTextureUnits: 16, maxSamples: 4,
		maxUniformVectors: 256, maxInstancesPerBatch: 4096
	};
	var SOFTWARE_RENDERER = /swiftshader|llvmpipe|softpipe|software|basic render|microsoft basic/i;
	var GL_VERTEX_SHADER = `#version 300 es
layout(location=0) in vec3 aXfA;
layout(location=1) in vec3 aXfB;
layout(location=2) in vec4 aRect;
layout(location=3) in vec4 aColor;
layout(location=4) in vec4 aUV;
uniform vec2 uViewport;
out vec4 vColor;
out vec2 vUV;
void main() {
  vec2 corner = vec2(float(gl_VertexID & 1), float((gl_VertexID >> 1) & 1));
  vec2 p = aRect.xy + corner * aRect.zw;
  vec2 t = vec2(aXfA.x * p.x + aXfB.x * p.y + aXfA.z, aXfA.y * p.x + aXfB.y * p.y + aXfB.z);
  gl_Position = vec4(t.x / uViewport.x * 2.0 - 1.0, 1.0 - t.y / uViewport.y * 2.0, 0.0, 1.0);
  vColor = aColor;
  vUV = aUV.xy + corner * (aUV.zw - aUV.xy);
}`;
	var GL_FRAGMENT_SHADER = `#version 300 es
precision mediump float;
uniform sampler2D uTex;
uniform vec2 uTexSize;
uniform int uTextured;
in vec4 vColor;
in vec2 vUV;
out vec4 outColor;
void main() {
  if (uTextured == 1) {
    outColor = texture(uTex, vUV / uTexSize) * vColor;
  } else {
    outColor = vColor;
  }
}`;

	var BACKGROUND = '#f7f6f2';
	var FONT = '16px system-ui,-apple-system,"Segoe UI",sans-serif';
	var DEC = new TextDecoder();
	var ENC = new TextEncoder();

	var targets = {}, frameRing = new Float32Array(2048), frameCount = 0, frameIndex = 0;
	var traps = 0, recoveries = 0, rejections = 0, glContexts = 0, lastTrap = null, activeModule = null;
	var images = {}, imageBytes = 0, imageStamp = 0, imageHandle = 1, imageCreated = 0, imageClosed = 0;
	var a11yMirrors = 0, a11yUpdates = 0, a11yStyle = false;
	var chords = [], chordsBound = false;
	var ime = { element: null, rect: null };
	var measureContext = null;

	function now() {
		return typeof performance !== 'undefined' && performance.now ? performance.now() : Date.now();
	}

	function own(o, k) { return Object.prototype.hasOwnProperty.call(o, k); }

	function join(parts) {
		var total = 0, at = 0, i;
		for (i = 0; i < parts.length; i++) { total += parts[i].length; }
		var out = new Uint8Array(total);
		for (i = 0; i < parts.length; i++) { out.set(parts[i], at); at += parts[i].length; }
		return out;
	}

	function u8(v) { return new Uint8Array([v & 255]); }

	function u32(v) { return new Uint8Array([(v >>> 24) & 255, (v >>> 16) & 255, (v >>> 8) & 255, v & 255]); }

	function f32(v) {
		var b = new Uint8Array(4);
		new DataView(b.buffer).setFloat32(0, v, false);
		return b;
	}

	function gf(view, offset) { return view.getFloat32(offset, true); }

	function str(v) {
		var e = ENC.encode(v === undefined || v === null ? '' : String(v));
		return join([u32(e.length), e]);
	}

	function blob(a) { return join([u32(a.length), a]); }

	function memoryOf(mod) {
		var owner = mod || activeModule;
		return owner && owner.exports && owner.exports.memory ? owner.exports.memory : null;
	}

	function readBytes(pointer, length) {
		var memory = memoryOf();
		if (!memory || typeof pointer !== 'number' || pointer < 0 || length <= 0 || pointer + length > memory.buffer.byteLength) { return null; }
		return new Uint8Array(memory.buffer, pointer, length);
	}

	function readText(pointer, length) {
		var bytes = readBytes(pointer, length);
		return bytes ? DEC.decode(bytes) : null;
	}

	function sendEvent(mod, channel, bytes) {
		if (!mod || mod.dead || !mod.exports || typeof mod.exports.webui_event !== 'function') { return 0; }
		var pointer = 0;
		try { pointer = mod.exports.webui_alloc ? mod.exports.webui_alloc(bytes.length) : 0; } catch (error) { return 0; }
		if (!pointer) { return 0; }
		try {
			new Uint8Array(mod.exports.memory.buffer, pointer, bytes.length).set(bytes);
			mod.exports.webui_event(channel, pointer, bytes.length);
		} catch (error) {
			try { if (mod.exports.webui_free) { mod.exports.webui_free(pointer); } } catch (cleanup) { }
			return 0;
		}
		try { if (mod.exports.webui_free) { mod.exports.webui_free(pointer); } } catch (cleanup) { }
		return 1;
	}

	function sendTo(target, channel, bytes) { return target ? sendEvent(target.mod, channel, bytes) : 0; }

	function colorFor(target, r, g, b, a) {
		var key = ((r << 24) | (g << 16) | (b << 8) | a) >>> 0, cached = target.colors[key];
		if (cached !== undefined) { return cached; }
		if (target.colorCount >= 512) { target.colors = {}; target.colorCount = 0; }
		var value = a === 255 ? 'rgb(' + r + ',' + g + ',' + b + ')'
			: 'rgba(' + r + ',' + g + ',' + b + ',' + (a / 255) + ')';
		target.colors[key] = value;
		target.colorCount++;
		return value;
	}

	function imageFor(id) {
		var entry = images[id];
		if (!entry) { return null; }
		entry.stamp = ++imageStamp;
		return entry.bitmap;
	}

	function evictImages() {
		while (imageBytes > IMAGE_BYTES_CAP) {
			var victim = 0, oldest = 0;
			for (var key in images) {
				if (!own(images, key)) { continue; }
				if (victim === 0 || images[key].stamp < oldest) { victim = Number(key); oldest = images[key].stamp; }
			}
			if (!victim) { return; }
			try { images[victim].bitmap.close(); } catch (error) { }
			imageClosed++;
			imageBytes -= images[victim].bytes;
			delete images[victim];
			dropGLTexture(victim);
		}
	}

	function releaseImage(id) {
		var entry = images[id];
		if (!entry) { return 0; }
		try { entry.bitmap.close(); } catch (error) { }
		imageClosed++;
		imageBytes -= entry.bytes;
		delete images[id];
		dropGLTexture(id);
		return 1;
	}

	function replyImage(request, ok, handle, width, height) {
		sendEvent(activeModule, CH_IMAGE, join([u32(request), u8(ok ? 1 : 0), u32(handle), u32(width), u32(height)]));
	}

	function imageDecode(request, pointer, length) {
		var bytes = readBytes(pointer, length);
		if (!bytes || typeof createImageBitmap !== 'function') { return 0; }
		var copy = bytes.slice();
		createImageBitmap(new Blob([copy])).then(function (bitmap) {
			var handle = imageHandle++, size = bitmap.width * bitmap.height * 4;
			images[handle] = { bitmap: bitmap, bytes: size, width: bitmap.width, height: bitmap.height, stamp: ++imageStamp };
			imageBytes += size;
			imageCreated++;
			evictImages();
			replyImage(request, 1, handle, bitmap.width, bitmap.height);
		}, function () { replyImage(request, 0, 0, 0, 0); });
		return 1;
	}

	function makeTarget(mod, canvas) {
		var target = {
			mod: mod, canvas: canvas, name: mod.name, context: null, backend: 'canvas2d', fallback: null,
			renderer: null, software: false, dirty: false, rafId: null, copyMs: 0, retained: new Uint8Array(0),
			retainedView: null, retainedLength: 0, frameKind: 0, primitives: 0, texts: 0, bytes: 0, maxBytes: 0,
			maxPrimitives: 0, statusEl: null, colors: {}, colorCount: 0, font: null, textAlign: null,
			exportRequest: null, pointerId: -1,
			observer: null, listeners: [], attached: false, gl: null, glLost: false, glDraws: 0, glInstances: 0,
			glTextures: {}, glTextureBytes: 0, glTextureStamp: 0, glTexW: 1, glTexH: 1, glSlotImages: {},
			glBytes: null, glSink: null, glBufferBytes: 0,
			fallbackCanvas: null, fallbackContext: null, wglDraws: 0, wglInstances: 0, lastReject: null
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
				renderWGL(target, target.retained, new DataView(target.retained.buffer, 0, target.retainedLength), target.retainedLength);
			}
		}, false);
		return target;
	}

	function detectRenderer() {
		var result = { supported: false, software: true, renderer: 'unavailable' };
		var probe = document.createElement('canvas');
		probe.width = 1;
		probe.height = 1;
		var gl = null;
		try { gl = probe.getContext('webgl2', { failIfMajorPerformanceCaveat: false }); } catch (error) { gl = null; }
		if (!gl) { return result; }
		result.supported = true;
		var renderer = String(gl.getParameter(gl.RENDERER) || '');
		try {
			var extension = gl.getExtension('WEBGL_debug_renderer_info');
			if (extension) { renderer = String(gl.getParameter(extension.UNMASKED_RENDERER_WEBGL) || renderer); }
			var lose = gl.getExtension('WEBGL_lose_context');
			if (lose) { lose.loseContext(); }
		} catch (error) { }
		result.renderer = renderer;
		result.software = SOFTWARE_RENDERER.test(renderer);
		return result;
	}

	function compileShader(gl, type, source) {
		var shader = gl.createShader(type);
		gl.shaderSource(shader, source);
		gl.compileShader(shader);
		return shader;
	}

	function makeGL(target) {
		var gl = null;
		try {
			gl = target.canvas.getContext('webgl2', {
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
		var linked = !!gl.getProgramParameter(program, gl.LINK_STATUS);
		var compiled = gl.getShaderParameter(vertex, gl.COMPILE_STATUS) && gl.getShaderParameter(fragment, gl.COMPILE_STATUS);
		gl.deleteShader(vertex);
		gl.deleteShader(fragment);
		if (!linked || !compiled) {
			target.glLog = String(gl.getShaderInfoLog(vertex) || '') + String(gl.getShaderInfoLog(fragment) || '') + String(gl.getProgramInfoLog(program) || '');
			try { gl.deleteProgram(program); } catch (error) { }
			return false;
		}
		var buffer = gl.createBuffer(), vao = gl.createVertexArray();
		gl.bindVertexArray(vao);
		gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
		var attribs = [[0, 3, 0, false], [1, 3, 12, false], [2, 4, 24, false], [3, 4, 40, true], [4, 4, 44, false]];
		for (var a = 0; a < attribs.length; a++) {
			gl.enableVertexAttribArray(attribs[a][0]);
			gl.vertexAttribPointer(attribs[a][0], attribs[a][1], attribs[a][3] ? gl.UNSIGNED_BYTE : gl.FLOAT, attribs[a][3], WGL_INSTANCE_BYTES, attribs[a][2]);
			gl.vertexAttribDivisor(attribs[a][0], 1);
		}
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
		glContexts++;
		return true;
	}

	function glTextureFor(target, id) {
		var entry = target.glTextures[id];
		if (entry) {
			entry.stamp = ++target.glTextureStamp;
			target.glTexW = entry.width;
			target.glTexH = entry.height;
			return entry.texture;
		}
		var bitmap = imageFor(id);
		if (!bitmap) { target.glTexW = target.glTexH = 1; return target.glWhite; }
		var gl = target.gl, texture = gl.createTexture(), bytes = bitmap.width * bitmap.height * 4;
		gl.bindTexture(gl.TEXTURE_2D, texture);
		gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
		gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, bitmap);
		gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
		gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
		gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
		gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
		target.glTextures[id] = { texture: texture, bytes: bytes, width: bitmap.width, height: bitmap.height, stamp: ++target.glTextureStamp };
		target.glTextureBytes += bytes;
		target.glTexW = bitmap.width;
		target.glTexH = bitmap.height;
		evictGLTextures(target);
		return texture;
	}

	function evictGLTextures(target) {
		while (target.glTextureBytes > GL_TEXTURE_BYTES_CAP) {
			var victim = null;
			for (var key in target.glTextures) {
				if (!own(target.glTextures, key)) { continue; }
				if (victim === null || target.glTextures[key].stamp < target.glTextures[victim].stamp) { victim = key; }
			}
			if (victim === null) { return; }
			try { target.gl.deleteTexture(target.glTextures[victim].texture); } catch (error) { }
			target.glTextureBytes -= target.glTextures[victim].bytes;
			delete target.glTextures[victim];
		}
	}

	function dropGLTexture(id) {
		for (var name in targets) {
			if (!own(targets, name)) { continue; }
			var target = targets[name], entry = target.glTextures[id];
			if (!entry) { continue; }
			if (target.gl) { try { target.gl.deleteTexture(entry.texture); } catch (error) { } }
			target.glTextureBytes -= entry.bytes;
			delete target.glTextures[id];
		}
	}

	function releaseGLTextures(target) {
		for (var key in target.glTextures) {
			if (!own(target.glTextures, key)) { continue; }
			try { target.gl.deleteTexture(target.glTextures[key].texture); } catch (error) { }
		}
		target.glTextures = {};
		target.glTextureBytes = 0;
	}

	function evictAllGLTextures() {
		for (var name in targets) {
			if (!own(targets, name)) { continue; }
			if (targets[name].gl) { releaseGLTextures(targets[name]); }
		}
	}

	function releaseGL(target) {
		if (!target.gl) { return; }
		releaseGLTextures(target);
		try { target.gl.deleteTexture(target.glWhite); } catch (error) { }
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
		canvas.style.cssText = 'position:absolute;inset:0;width:100%;height:100%;pointer-events:none';
		if (target.canvas.parentNode) { target.canvas.parentNode.insertBefore(canvas, target.canvas.nextSibling); }
		target.fallbackCanvas = canvas;
		target.fallbackContext = canvas.getContext('2d', { alpha: false });
		return target.fallbackContext;
	}

	function surfaceWidth(target) { return (target.fallbackCanvas || target.canvas).width; }
	function surfaceHeight(target) { return (target.fallbackCanvas || target.canvas).height; }

	function walkWGL(bytes, view, length, sink) {
		var i = WGL_HEADER_BYTES, draws = 0, instances = 0;
		while (i < length) {
			var op = bytes[i];
			if (op === WGL_END) { break; }
			if (op === WGL_SCISSOR) {
				sink.clip(bytes[i + 1], view.getFloat32(i + 2, true), view.getFloat32(i + 6, true),
					view.getFloat32(i + 10, true), view.getFloat32(i + 14, true));
				i += 18;
			} else if (op === WGL_IMAGE) {
				sink.image(view.getUint16(i + 1, true), view.getUint32(i + 3, true));
				i += 7;
			} else if (op === WGL_BATCH) {
				var count = view.getUint32(i + 5, true);
				sink.batch(view.getUint16(i + 1, true), view.getUint16(i + 3, true), count, i + 9);
				draws++;
				instances += count;
				i += 9 + count * WGL_INSTANCE_BYTES;
			} else {
				break;
			}
		}
		sink.end();
		return [draws, instances];
	}

	function renderGL(target, bytes, view, length) {
		var gl = target.gl, width = target.canvas.width, height = target.canvas.height;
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
		target.glBytes = bytes;
		var result = walkWGL(bytes, view, length, target.glSink || (target.glSink = {
			clip: function (on, sx, sy, sw, sh) {
				if (!on) { target.gl.disable(target.gl.SCISSOR_TEST); return; }
				target.gl.enable(target.gl.SCISSOR_TEST);
				target.gl.scissor(sx, target.canvas.height - sy - sh, sw > 0 ? sw : 0, sh > 0 ? sh : 0);
			},
			image: function (slot, id) { target.glSlotImages[slot] = id; },
			batch: function (slot, flags, count, offset) {
				var gl = target.gl, byteLen = count * WGL_INSTANCE_BYTES;
				var sub = new Uint8Array(target.glBytes.buffer, target.glBytes.byteOffset + offset, byteLen);
				gl.bindBuffer(gl.ARRAY_BUFFER, target.glBuffer);
				if (byteLen <= target.glBufferBytes) { gl.bufferSubData(gl.ARRAY_BUFFER, 0, sub); }
				else { gl.bufferData(gl.ARRAY_BUFFER, sub, gl.STREAM_DRAW); target.glBufferBytes = byteLen; }
				if ((flags & 1) && target.glSlotImages[slot] !== undefined) {
					gl.bindTexture(gl.TEXTURE_2D, glTextureFor(target, target.glSlotImages[slot]));
					gl.uniform1i(target.uTextured, 1);
					gl.uniform2f(target.uTexSize, target.glTexW, target.glTexH);
				} else {
					gl.bindTexture(gl.TEXTURE_2D, target.glWhite);
					gl.uniform1i(target.uTextured, 0);
				}
				gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, count);
			},
			end: function () { target.gl.bindVertexArray(null); target.gl.disable(target.gl.SCISSOR_TEST); }
		}));
		target.glDraws = target.wglDraws = result[0];
		target.glInstances = target.wglInstances = result[1];
	}

	function renderCanvasWGL(target, bytes, view, length) {
		var context = target.fallbackContext || target.context;
		if (!context) { return 0; }
		context.setTransform(1, 0, 0, 1, 0, 0);
		context.globalAlpha = 1;
		context.fillStyle = BACKGROUND;
		context.fillRect(0, 0, surfaceWidth(target), surfaceHeight(target));
		var slots = {}, clip = 0;
		var result = walkWGL(bytes, view, length, {
			clip: function (on, sx, sy, sw, sh) {
				if (clip > 0) { context.restore(); clip = 0; }
				if (on) {
					context.save();
					context.beginPath();
					context.rect(sx, sy, sw > 0 ? sw : 0, sh > 0 ? sh : 0);
					context.clip();
					clip = 1;
				}
			},
			image: function (slot, id) { slots[slot] = id; },
			batch: function (slot, flags, count, offset) {
				for (var n = 0; n < count; n++) {
					var o = offset + n * WGL_INSTANCE_BYTES;
					var a = view.getFloat32(o, true), b = view.getFloat32(o + 4, true);
					var tx = view.getFloat32(o + 8, true), c = view.getFloat32(o + 12, true);
					var d = view.getFloat32(o + 16, true), ty = view.getFloat32(o + 20, true);
					var x = view.getFloat32(o + 24, true), y = view.getFloat32(o + 28, true);
					var w = view.getFloat32(o + 32, true), h = view.getFloat32(o + 36, true);
					var al = bytes[o + 43];
					context.save();
					context.setTransform(a, b, c, d, tx, ty);
					if ((flags & 1) && slots[slot] !== undefined) {
						var bitmap = imageFor(slots[slot]);
						if (bitmap) {
							context.globalAlpha = al / 255;
							context.drawImage(bitmap,
								view.getFloat32(o + 44, true), view.getFloat32(o + 48, true),
								view.getFloat32(o + 52, true) - view.getFloat32(o + 44, true),
								view.getFloat32(o + 56, true) - view.getFloat32(o + 48, true),
								x, y, w, h);
							context.globalAlpha = 1;
						} else {
							context.fillStyle = colorFor(target, 255, 255, 255, al);
							context.fillRect(x, y, w, h);
						}
					} else {
						context.fillStyle = colorFor(target, bytes[o + 40], bytes[o + 41], bytes[o + 42], al);
						context.fillRect(x, y, w, h);
					}
					context.restore();
				}
			},
			end: function () { while (clip > 0) { context.restore(); clip--; } }
		});
		target.wglDraws = result[0];
		target.wglInstances = result[1];
		return result[1];
	}

	function renderWGL(target, bytes, view, length) {
		if (target.backend === 'webgl2' && !target.glLost) { renderGL(target, bytes, view, length); }
		else { renderCanvasWGL(target, bytes, view, length); }
	}

	function validateWGL(bytes, view, length) {
		if (length < WGL_HEADER_BYTES + 1) { return 'frame.short'; }
		if (bytes[0] !== 0x57 || bytes[1] !== 0x47 || bytes[2] !== 0x4C || bytes[3] !== 0x32) { return 'frame.magic'; }
		if (bytes[4] !== WGL_VERSION) { return 'frame.version'; }
		if ((bytes[5] & 3) !== 3) { return 'frame.flags'; }
		if (view.getUint16(6, true) !== WGL_INSTANCE_BYTES) { return 'frame.stride'; }
		if (view.getUint16(8, true) !== 4) { return 'frame.quad'; }
		var maxInstances = view.getUint16(10, true), maxTexture = view.getUint16(12, true);
		var maxSamples = view.getUint16(14, true), maxUnits = view.getUint16(16, true);
		if (maxTexture > GL_LIMITS.maxTextureSize) { return 'profile.texture-size'; }
		if (maxUnits > GL_LIMITS.maxTextureUnits) { return 'profile.texture-units'; }
		if (view.getUint16(18, true) > GL_LIMITS.maxUniformVectors) { return 'profile.uniform-vectors'; }
		if (maxSamples > GL_LIMITS.maxSamples) { return 'profile.samples'; }
		if (maxInstances > GL_LIMITS.maxInstancesPerBatch) { return 'profile.instance-batch'; }
		var i = WGL_HEADER_BYTES;
		while (i < length) {
			var op = bytes[i];
			if (op === WGL_END) { return null; }
			if (op === WGL_SCISSOR) {
				if (i + 18 > length) { return 'frame.short'; }
				i += 18;
			} else if (op === WGL_IMAGE) {
				if (i + 7 > length) { return 'frame.short'; }
				var slot = view.getUint16(i + 1, true);
				if (slot < 1 || slot > maxUnits) { return 'profile.texture-units'; }
				i += 7;
			} else if (op === WGL_BATCH) {
				if (i + 9 > length) { return 'frame.short'; }
				var count = view.getUint32(i + 5, true);
				if (count > maxInstances || view.getUint16(i + 1, true) > maxUnits) { return 'profile.instance-batch'; }
				if (i + 9 + count * WGL_INSTANCE_BYTES > length) { return 'frame.short'; }
				i += 9 + count * WGL_INSTANCE_BYTES;
			} else {
				return 'frame.opcode';
			}
		}
		return 'frame.unterminated';
	}

	function validateWDL(bytes, view, length) {
		if (bytes[4] !== 1) { return 'wdl.version'; }
		var i = 8, op, stride;
		while (i < length) {
			op = bytes[i];
			if (op === OP_END) { return null; }
			stride = op === OP_SAVE || op === OP_RESTORE ? 1
				: op === OP_TRANSFORM ? 25 : op === OP_CLIP ? 17 : op === OP_FILL ? 21 : op === OP_IMAGE ? 37 : 0;
			if (op === OP_TEXT) { stride = 20 + (bytes[i + 18] | (bytes[i + 19] << 8)); }
			else if (!stride) { return 'wdl.opcode'; }
			if (i + stride > length) { return 'wdl.short'; }
			i += stride;
		}
		return 'wdl.unterminated';
	}

	function replay(target, bytes, view, length, context, countOnly) {
		var i = 8, primitives = 0, texts = 0;
		while (i < length) {
			var op = bytes[i];
			if (op === OP_END) { break; }
			if (op === OP_SAVE || op === OP_RESTORE) {
				if (!countOnly) { if (op === OP_SAVE) { context.save(); } else { context.restore(); } }
				i += 1;
			} else if (op === OP_TRANSFORM) {
				if (!countOnly) { context.setTransform(gf(view, i + 1), gf(view, i + 5), gf(view, i + 9), gf(view, i + 13), gf(view, i + 17), gf(view, i + 21)); }
				i += 25;
			} else if (op === OP_CLIP) {
				if (!countOnly) {
					context.beginPath();
					context.rect(gf(view, i + 1), gf(view, i + 5), gf(view, i + 9), gf(view, i + 13));
					context.clip();
				}
				i += 17;
			} else if (op === OP_FILL) {
				if (!countOnly) {
					context.fillStyle = colorFor(target, bytes[i + 17], bytes[i + 18], bytes[i + 19], bytes[i + 20]);
					context.fillRect(gf(view, i + 1), gf(view, i + 5), gf(view, i + 9), gf(view, i + 13));
				}
				i += 21;
			} else if (op === OP_IMAGE) {
				if (!countOnly) {
					var bitmap = imageFor(view.getUint32(i + 1, true));
					if (bitmap) {
						context.drawImage(bitmap, gf(view, i + 5), gf(view, i + 9), gf(view, i + 13), gf(view, i + 17), gf(view, i + 21), gf(view, i + 25), gf(view, i + 29), gf(view, i + 33));
					}
				}
				i += 37;
			} else if (op === OP_TEXT) {
				var textLength = bytes[i + 18] | (bytes[i + 19] << 8);
				if (!countOnly) {
					var font = gf(view, i + 9) + 'px system-ui,-apple-system,"Segoe UI",sans-serif';
					if (target.font !== font) { context.font = font; target.font = font; }
					var align = bytes[i + 13] === 1 ? 'center' : bytes[i + 13] === 2 ? 'right' : 'left';
					if (target.textAlign !== align) { context.textAlign = align; target.textAlign = align; }
					if (texts === 0) { context.textBaseline = 'middle'; }
					context.fillStyle = colorFor(target, bytes[i + 14], bytes[i + 15], bytes[i + 16], bytes[i + 17]);
					context.fillText(DEC.decode(bytes.subarray(i + 20, i + 20 + textLength)), gf(view, i + 1), gf(view, i + 5));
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

	function retain(target, length) {
		if (target.retained.length >= length) { return; }
		var size = 4096;
		while (size < length) { size *= 2; }
		target.retained = new Uint8Array(size);
		target.retainedView = new DataView(target.retained.buffer);
	}

	function drawFrame(target) {
		var view = target.retainedView || new DataView(target.retained.buffer);
		if (target.frameKind === 1) {
			renderWGL(target, target.retained, view, target.retainedLength);
			return target.wglInstances;
		}
		var context = target.context;
		if ((target.retained[5] & 1) === 0) {
			context.setTransform(1, 0, 0, 1, 0, 0);
			context.fillStyle = BACKGROUND;
			context.fillRect(0, 0, target.canvas.width, target.canvas.height);
		}
		return replay(target, target.retained, view, target.retainedLength, context, false);
	}

	function schedule(target) {
		if (target.rafId !== null || !target.dirty) { return; }
		target.rafId = window.requestAnimationFrame(function () {
			target.rafId = null;
			if (!target.dirty) { return; }
			target.dirty = false;
			var started = now();
			var primitives = drawFrame(target);
			var elapsed = target.copyMs + (now() - started);
			target.primitives = primitives;
			if (primitives > target.maxPrimitives) { target.maxPrimitives = primitives; }
			frameRing[frameIndex] = elapsed;
			frameIndex = (frameIndex + 1) % frameRing.length;
			if (frameCount < frameRing.length) { frameCount++; }
			var status = target.statusEl || document.querySelector('[data-gfx-status]');
			if (status) {
				target.statusEl = status;
				status.textContent = (target.backend === 'webgl2' ? 'webgl2' : 'canvas 2d') + ' · '
					+ (target.frameKind === 1 ? 'wgl2' : 'wdl1') + ' · ' + primitives + ' prims · ' + elapsed.toFixed(2) + ' ms';
			}
		});
	}

	function flush(mod, pointer, length) {
		if (mod) { activeModule = mod; }
		var target = targets[mod && mod.name ? mod.name : ''];
		if (!target || typeof pointer !== 'number' || pointer < 0 || length < 9) { return 0; }
		var memory = mod.exports ? mod.exports.memory : null;
		if (!memory || pointer + length > memory.buffer.byteLength) { return 0; }
		var bytes = new Uint8Array(memory.buffer, pointer, length);
		var kind;
		if (bytes[0] === WDL0 && bytes[1] === WDL1 && bytes[2] === WDL2 && bytes[3] === WDL3) { kind = 0; }
		else if (bytes[0] === 0x57 && bytes[1] === 0x47 && bytes[2] === 0x4C && bytes[3] === 0x32) { kind = 1; }
		else { return 0; }
		var view = kind === 1 ? new DataView(memory.buffer, pointer, length) : null;
		var rejection = kind === 1 ? validateWGL(bytes, view, length) : validateWDL(bytes, view, length);
		if (rejection) {
			target.lastReject = rejection;
			rejections++;
			return 0;
		}
		var started = now();
		if (target.exportRequest) {
			if (kind === 1) {
				target.lastReject = 'export.unsupported';
				rejections++;
				return 0;
			}
			captureExport(target, bytes, length);
			return 1;
		}
		retain(target, length);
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

	function trap(target, error) {
		if (!error || (error.name !== 'RuntimeError' && !(typeof WebAssembly.RuntimeError === 'function' && error instanceof WebAssembly.RuntimeError))) {
			return false;
		}
		traps++;
		lastTrap = {
			message: String(error.message || error),
			stack: String(error.stack || ''),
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
			sendTo(target, CH_RESIZE, sizeFrame(target));
		});
		return false;
	}

	function pointerFrame(target, phase, event) {
		var rect = target.canvas.getBoundingClientRect();
		var pressure = event.pointerType === 'pen' ? (event.pressure || 0.5) : 0.5;
		var kind = event.pointerType === 'pen' ? 2 : event.pointerType === 'touch' ? 1 : 0;
		var phaseIndex = phase === 'down' ? 0 : phase === 'move' ? 1 : phase === 'up' ? 2 : 3;
		return join([f32(event.clientX - rect.left), f32(event.clientY - rect.top), f32(pressure),
			u8(kind), u8(phaseIndex), u32(event.pointerId || 0), u8(event.buttons || 0)]);
	}

	function wheelFrame(event) {
		var deltaMode = event.deltaMode === 1 ? 1 : event.deltaMode === 2 ? 2 : 0;
		return join([f32(-event.deltaX), f32(-event.deltaY), u8(deltaMode), u8(modifiersOf(event))]);
	}

	function sizeFrame(target) {
		return join([u32(target.canvas.clientWidth), u32(target.canvas.clientHeight), f32(target.dpr || window.devicePixelRatio || 1)]);
	}

	function actionFrame(target, action, value) {
		var parts = [str(target.name || ''), str(action)];
		if (value === undefined || value === null) { parts.push(u8(0)); } else { parts.push(u8(1), str(value)); }
		return join(parts);
	}

	function sendResize(target) {
		var width = target.canvas.clientWidth, height = target.canvas.clientHeight;
		if (width <= 0 || height <= 0) { return; }
		var rawDpr = window.devicePixelRatio || 1;
		var constrained = document.documentElement && document.documentElement.getAttribute('data-perf-tier') === 'constrained';
		var dpr = constrained && rawDpr > 2 ? 2 : rawDpr;
		var deviceWidth = Math.round(width * dpr), deviceHeight = Math.round(height * dpr);
		if (target.canvas.width !== deviceWidth) { target.canvas.width = deviceWidth; }
		if (target.canvas.height !== deviceHeight) { target.canvas.height = deviceHeight; }
		if (target.fallbackCanvas) {
			target.fallbackCanvas.width = deviceWidth;
			target.fallbackCanvas.height = deviceHeight;
		}
		target.dpr = dpr;
		sendTo(target, CH_RESIZE, sizeFrame(target));
	}

	function attachIsland(mod, canvas) {
		var target = makeTarget(mod, canvas);
		if (!target) { return null; }
		targets[mod.name] = target;
		var listener = function (phase) {
			return function (event) {
				if (phase === 'down') {
					if (event.button !== undefined && event.button !== 0 && event.pointerType === 'mouse') { return; }
					try { canvas.setPointerCapture(event.pointerId); } catch (error) { }
					target.pointerId = event.pointerId;
					canvas.focus();
				} else if (target.pointerId !== event.pointerId) {
					return;
				} else if (phase === 'up') {
					try { canvas.releasePointerCapture(event.pointerId); } catch (error) { }
					target.pointerId = -1;
				} else if (phase === 'cancel') {
					target.pointerId = -1;
				}
				sendTo(target, CH_POINTER, pointerFrame(target, phase, event));
				if (phase !== 'cancel') { event.preventDefault(); }
			};
		};
		var onWheel = function (event) {
			event.preventDefault();
			sendTo(target, CH_WHEEL, wheelFrame(event));
		};
		var listeners = [['pointerdown', listener('down')], ['pointermove', listener('move')],
			['pointerup', listener('up')], ['pointercancel', listener('cancel')], ['wheel', onWheel]];
		for (var i = 0; i < listeners.length; i++) {
			canvas.addEventListener(listeners[i][0], listeners[i][1], listeners[i][0] === 'wheel' ? { passive: false } : false);
		}
		target.listeners = listeners;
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
		releaseGL(target);
		if (target.fallbackCanvas && target.fallbackCanvas.parentNode) {
			target.fallbackCanvas.parentNode.removeChild(target.fallbackCanvas);
		}
		target.fallbackCanvas = null;
		target.fallbackContext = null;
		target.attached = false;
	}

	function bindActions() {
		if (bindActions.installed) { return; }
		bindActions.installed = true;
		document.addEventListener('click', function (event) {
			var element = event.target && event.target.closest ? event.target.closest('[data-gfx-action]') : null;
			if (!element) { return; }
			var region = element.closest ? element.closest('[data-webui-island]') : null;
			if (!region) { return; }
			var name = region.getAttribute('data-webui-island'), target = targets[name];
			if (!target) { return; }
			var action = element.getAttribute('data-gfx-action');
			event.preventDefault();
			if (action === 'export-png' || action === 'export-svg' || action === 'export-webp') {
				requestExport(name, 1600, 1000, action === 'export-webp' ? 1 : action === 'export-svg' ? 2 : 0);
			} else {
				sendTo(target, CH_ACTION, actionFrame(target, action, element.getAttribute('data-gfx-value')));
			}
		}, true);
	}

	function attachAll() {
		var canvases = document.querySelectorAll('canvas[data-webui-gfx]');
		for (var i = 0; i < canvases.length; i++) {
			var canvas = canvases[i];
			if (canvas.__webuiGfxAttached) { continue; }
			var region = canvas.closest ? canvas.closest('[data-webui-island]') : null;
			var name = canvas.getAttribute('data-gfx-island') || (region ? region.getAttribute('data-webui-island') : null);
			if (!name) { continue; }
			var mod = window.WebUIEngine && window.WebUIEngine.graphics ? window.WebUIEngine.graphics.module(name) : null;
			if (mod && attachIsland(mod, canvas)) { canvas.__webuiGfxAttached = true; }
		}
		bindActions();
	}

	function escapeSVG(text) {
		return text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
	}

	function buildSVG(bytes, view, length, width, height) {
		var parts = ['<svg xmlns="http://www.w3.org/2000/svg" width="' + width + '" height="' + height
			+ '" viewBox="0 0 ' + width + ' ' + height + '">'];
		var stack = [], matrix = [1, 0, 0, 1, 0, 0], i = 8;
		var round = function (v) { return Math.round(v * 100) / 100; };
		var hex = function (r, g, b) { return '#' + ((1 << 24) | (r << 16) | (g << 8) | b).toString(16).slice(1); };
		var transform = function () {
			return ' transform="matrix(' + round(matrix[0]) + ' ' + round(matrix[1]) + ' ' + round(matrix[2]) + ' '
				+ round(matrix[3]) + ' ' + round(matrix[4]) + ' ' + round(matrix[5]) + ')"';
		};
		var rect = function (x, y, w, h, fill, opacity) {
			return '<rect x="' + round(view.getFloat32(x, true)) + '" y="' + round(view.getFloat32(y, true))
				+ '" width="' + round(view.getFloat32(w, true)) + '" height="' + round(view.getFloat32(h, true))
				+ '" fill="' + fill + '"' + opacity + transform() + '/>';
		};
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
				matrix = [view.getFloat32(i + 1, true), view.getFloat32(i + 5, true), view.getFloat32(i + 9, true),
					view.getFloat32(i + 13, true), view.getFloat32(i + 17, true), view.getFloat32(i + 21, true)];
				i += 25;
			} else if (op === OP_CLIP) {
				i += 17;
			} else if (op === OP_FILL) {
				var opacity = bytes[i + 20] !== 255 ? ' fill-opacity="' + round(bytes[i + 20] / 255) + '"' : '';
				parts.push(rect(i + 1, i + 5, i + 9, i + 13, hex(bytes[i + 17], bytes[i + 18], bytes[i + 19]), opacity));
				i += 21;
			} else if (op === OP_IMAGE) {
				parts.push(rect(i + 21, i + 25, i + 29, i + 33, '#7f8c8d', ''));
				i += 37;
			} else if (op === OP_TEXT) {
				var textLength = bytes[i + 18] | (bytes[i + 19] << 8);
				parts.push('<text x="' + round(view.getFloat32(i + 1, true)) + '" y="' + round(view.getFloat32(i + 5, true))
					+ '" font-size="' + round(view.getFloat32(i + 9, true)) + '" fill="' + hex(bytes[i + 14], bytes[i + 15], bytes[i + 16])
					+ '"' + (bytes[i + 13] === 1 ? ' text-anchor="middle"' : bytes[i + 13] === 2 ? ' text-anchor="end"' : '')
					+ (bytes[i + 17] !== 255 ? ' fill-opacity="' + round(bytes[i + 17] / 255) + '"' : '')
					+ transform() + '>' + escapeSVG(DEC.decode(bytes.subarray(i + 20, i + 20 + textLength))) + '</text>');
				i += 20 + textLength;
			} else {
				break;
			}
		}
		parts.push('</svg>');
		return parts.join('');
	}

	function exportMime(kind) { return kind === 1 ? 'image/webp' : kind === 2 ? 'image/svg+xml' : 'image/png'; }
	function exportName(kind) { return kind === 1 ? 'surface.webp' : kind === 2 ? 'surface.svg' : 'surface.png'; }

	function replyFile(request, ok, name, bytes) {
		sendEvent(activeModule, CH_FILE, join([u32(request), u8(ok ? 1 : 0), str(name), blob(bytes)]));
	}

	function captureExport(target, bytes, length) {
		var request = target.exportRequest;
		target.exportRequest = null;
		var width = request.width, height = request.height;
		var view = new DataView(bytes.buffer, bytes.byteOffset, length);
		var svg = (request.kind === 2 || request.request === 0) ? buildSVG(bytes, view, length, width, height) : '';
		var finish = function (data, mime) {
			if (request.request > 0) {
				replyFile(request.request, !!data, exportName(request.kind), data || new Uint8Array(0));
				return;
			}
			var record = { png: data, svg: svg, width: width, height: height, mime: mime };
			window.__webuiSurfaceExport = record;
			if (request.resolve) { request.resolve(record); }
		};
		if (request.kind === 2) { finish(ENC.encode(svg), 'image/svg+xml'); return; }
		if (typeof OffscreenCanvas !== 'function') { finish(null, exportMime(request.kind)); return; }
		var canvas = new OffscreenCanvas(width, height);
		var context = canvas.getContext('2d');
		if (!context) { finish(null, exportMime(request.kind)); return; }
		context.fillStyle = BACKGROUND;
		context.fillRect(0, 0, width, height);
		replay(target, bytes, view, length, context, false);
		if (typeof canvas.convertToBlob !== 'function') { finish(null, exportMime(request.kind)); return; }
		canvas.convertToBlob({ type: exportMime(request.kind) }).then(function (file) {
			return file.arrayBuffer();
		}).then(function (buffer) {
			finish(new Uint8Array(buffer), exportMime(request.kind));
		}).catch(function () { finish(null, exportMime(request.kind)); });
	}

	function activeTarget() {
		if (activeModule && activeModule.name && targets[activeModule.name]) { return targets[activeModule.name]; }
		for (var name in targets) {
			if (own(targets, name)) { return targets[name]; }
		}
		return null;
	}

	function armExport(name, request, kind, width, height, resolve) {
		var target = name ? targets[name] : activeTarget();
		if (!target) { return 0; }
		target.exportRequest = {
			request: request || 0, kind: kind || 0,
			width: width > 0 ? width : target.canvas.width,
			height: height > 0 ? height : target.canvas.height,
			resolve: resolve || null
		};
		if (!sendTo(target, CH_ACTION, actionFrame(target, 'export', exportName(kind || 0)))) {
			target.exportRequest = null;
			return 0;
		}
		return 1;
	}

	function requestExport(name, width, height, kind) {
		if (!targets[name]) { return null; }
		return new Promise(function (resolve) { armExport(name, 0, kind || 0, width, height, resolve); });
	}

	function surfaceExport(request, kind, width, height) { return armExport('', request, kind, width, height, null); }

	function ensureA11yStyle() {
		if (a11yStyle || !document.head) { return; }
		a11yStyle = true;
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

	function a11yEmit(mirror, action, key) {
		var target = targets[mirror.__a11yName];
		return target ? sendTo(target, CH_ACTION, actionFrame(target, action, key || null)) : 0;
	}

	function a11yBuildNode(mirror, node, parent) {
		var el = document.createElement('div');
		el.className = 'webui-a11y-mirror__node';
		el.setAttribute('role', node.role);
		if (node.key) {
			el.id = 'wui-a11y-' + mirror.__a11ySeq + '-' + node.key;
			el.setAttribute('data-a11y-key', node.key);
			mirror.__a11yByKey[node.key] = el;
		}
		var attrs = { 'aria-label': node.label, 'aria-level': node.level, 'aria-rowindex': node.row,
			'aria-colcount': node.colcount, 'aria-colindex': node.column };
		for (var name in attrs) {
			if (attrs[name] !== undefined && attrs[name] !== null) { el.setAttribute(name, String(attrs[name])); }
		}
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

	function a11yFocus(mirror, el) {
		if (!el) { return; }
		try { el.focus(); } catch (error) { }
		mirror.__a11yActive = el;
	}

	function a11yDocumentBlocks(mirror) {
		var nodes = mirror.querySelectorAll('[data-a11y-key]');
		var blocks = [];
		for (var i = 0; i < nodes.length; i++) {
			if (/^b\d+$/.test(nodes[i].getAttribute('data-a11y-key') || '')) { blocks.push(nodes[i]); }
		}
		return blocks;
	}

	function a11ySkeleton(payload) {
		var out = payload.role, children = payload.children || [];
		for (var i = 0; i < children.length; i++) { out += '|' + (children[i].key || children[i].role); }
		return out;
	}

	function a11yIncremental(mirror, payload) {
		var byKey = mirror.__a11yByKey, active = null, i;
		var queue = payload.children ? payload.children.slice() : [];
		while (queue.length) {
			var node = queue.shift();
			var el = node.key ? byKey[node.key] : null;
			if (el) {
				if (node.text !== undefined && node.text !== null && el.textContent !== node.text) { el.textContent = node.text; }
				if (node.active) { active = el; }
			} else if (node.role === 'gridcell' || node.role === 'row' || node.role === 'text' ||
								 node.role === 'heading' || node.role === 'paragraph' || node.role === 'listitem' ||
								 node.role === 'blockquote' || node.role === 'code' || node.role === 'list') {
				return false;
			}
			if (node.children) {
				for (i = 0; i < node.children.length; i++) { queue.push(node.children[i]); }
			}
		}
		if (active) {
			mirror.__a11yActive = active;
			if (active.id) { mirror.setAttribute('aria-activedescendant', active.id); }
		}
		return true;
	}

	function bindMirror(mirror, canvas) {
		mirror.addEventListener('click', function (event) {
			var node = event.target && event.target.closest ? event.target.closest('[data-a11y-key]') : null;
			if (!node) { return; }
			a11yFocus(mirror, node);
			a11yEmit(mirror, 'a11y-active', node.getAttribute('data-a11y-key'));
		});
		mirror.addEventListener('keydown', function (event) {
			var role = mirror.__a11yRole, key = event.key;
			if (role === 'document') {
				var blocks = a11yDocumentBlocks(mirror);
				if (!blocks.length) { return; }
				if (key === 'Enter' || key === ' ') {
					var active = mirror.__a11yActive || blocks[0];
					a11yEmit(mirror, 'a11y-activate', active.getAttribute('data-a11y-key'));
					event.preventDefault();
					return;
				}
				if (key !== 'ArrowUp' && key !== 'ArrowDown' && key !== 'Home' && key !== 'End') { return; }
				var at = blocks.indexOf(document.activeElement);
				at = key === 'Home' ? 0 : key === 'End' ? blocks.length - 1
					: at < 0 ? 0 : Math.max(0, Math.min(blocks.length - 1, at + (key === 'ArrowDown' ? 1 : -1)));
				a11yFocus(mirror, blocks[at]);
				a11yEmit(mirror, 'a11y-active', blocks[at].getAttribute('data-a11y-key'));
				event.preventDefault();
				return;
			}
		});
		mirror.addEventListener('focusin', function () { canvas.setAttribute('data-webui-a11y-focus', 'true'); });
		mirror.addEventListener('focusout', function () { canvas.removeAttribute('data-webui-a11y-focus'); });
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
			bindMirror(mirror, canvas);
		}
		var stamp = String(text);
		if (mirror.__a11ySignature === stamp) { return 1; }
		mirror.__a11ySignature = stamp;
		var skeleton = a11ySkeleton(payload);
		if (mirror.__a11ySkeleton === skeleton && a11yIncremental(mirror, payload)) {
			a11yUpdates++;
			return 1;
		}
		mirror.__a11ySkeleton = skeleton;
		var focusedKey = null, current = document.activeElement;
		if (mirror.contains(current) && current !== mirror && current.getAttribute) {
			focusedKey = current.getAttribute('data-a11y-key');
		}
		while (mirror.firstChild) { mirror.removeChild(mirror.firstChild); }
		mirror.__a11yActive = null;
		mirror.__a11yByKey = {};
		mirror.__a11yRole = payload.role;
		mirror.setAttribute('role', payload.role);
		if (payload.label) { mirror.setAttribute('aria-label', payload.label); }
		if (payload.rowcount !== undefined) { mirror.setAttribute('aria-rowcount', String(payload.rowcount)); }
		if (payload.colcount !== undefined) { mirror.setAttribute('aria-colcount', String(payload.colcount)); }
		var children = payload.children || [];
		for (var i = 0; i < children.length; i++) { a11yBuildNode(mirror, children[i], mirror); }
		if (!mirror.__a11yActive) {
			mirror.__a11yActive = mirror.querySelector('[role="gridcell"]') || mirror.querySelector('[data-a11y-key]');
		}
		if (mirror.__a11yActive && mirror.__a11yActive.id) {
			mirror.setAttribute('aria-activedescendant', mirror.__a11yActive.id);
		}
		if (focusedKey) {
			var again = mirror.querySelector('[data-a11y-key="' + focusedKey + '"]');
			if (again) { a11yFocus(mirror, again); }
		}
		a11yUpdates++;
		return 1;
	}

	function a11yStats(name) {
		var region = a11yRegion(name);
		var mirror = region ? region.querySelector('[data-webui-a11y]') : null;
		if (!mirror) { return null; }
		var rows = mirror.querySelectorAll('[role="row"]');
		return {
			role: mirror.getAttribute('role'),
			rows: rows.length,
			columns: rows.length && rows[0].children ? rows[0].children.length : 0,
			cells: mirror.querySelectorAll('[role="gridcell"]').length,
			blocks: mirror.querySelectorAll('[data-a11y-key]').length,
			updates: a11yUpdates,
			active: mirror.getAttribute('aria-activedescendant') || null,
			text: mirror.textContent || ''
		};
	}

	function ensureIME() {
		if (ime.element && ime.element.parentNode) { return ime.element; }
		if (!document.body) { return null; }
		var el = document.createElement('textarea');
		el.setAttribute('data-webui-ime', 'true');
		el.setAttribute('autocomplete', 'off');
		el.setAttribute('autocapitalize', 'off');
		el.setAttribute('autocorrect', 'off');
		el.setAttribute('spellcheck', 'false');
		el.setAttribute('aria-hidden', 'true');
		el.setAttribute('tabindex', '-1');
		el.style.cssText = 'position:fixed;left:0;top:0;width:1px;height:1px;padding:0;margin:0;border:0;outline:none;resize:none;overflow:hidden;opacity:0;color:transparent;background:transparent;pointer-events:none;z-index:2147483647';
		document.body.appendChild(el);
		ime.element = el;
		el.addEventListener('compositionstart', function (event) { imeEmit(0, event.data || ''); });
		el.addEventListener('compositionupdate', function (event) { imeEmit(1, event.data || ''); });
		el.addEventListener('compositionend', function (event) {
			imeEmit(2, event.data || '');
			el.value = '';
		});
		el.addEventListener('input', function () {
			if (!el.value) { return; }
			imeEmit(3, el.value);
			el.value = '';
		});
		el.addEventListener('keydown', function (event) {
			if (event.isComposing || event.keyCode === 229) { return; }
			sendKey(event, 0);
		});
		el.addEventListener('keyup', function (event) {
			if (event.isComposing || event.keyCode === 229) { return; }
			sendKey(event, 1);
		});
		return el;
	}

	function imeEmit(kind, text) {
		var rect = ime.rect || { x: 0, y: 0, width: 1, height: 1 };
		sendEvent(activeModule, CH_IME, join([u8(kind), str(text), f32(rect.x), f32(rect.y), f32(rect.width), f32(rect.height)]));
	}

	function imeSetRect(x, y, width, height) {
		var el = ensureIME();
		if (!el) { return 0; }
		var rect = {
			x: Number(x) || 0, y: Number(y) || 0,
			width: Number(width) > 0 ? Number(width) : 1,
			height: Number(height) > 0 ? Number(height) : 1
		};
		var target = targets[activeModule && activeModule.name];
		var box = target && target.canvas ? target.canvas.getBoundingClientRect() : null;
		ime.rect = rect;
		el.style.left = (rect.x + (box ? box.left : 0)) + 'px';
		el.style.top = (rect.y + (box ? box.top : 0)) + 'px';
		el.style.width = rect.width + 'px';
		el.style.height = rect.height + 'px';
		return 1;
	}

	function imeFocus(on) {
		var el = ensureIME();
		if (!el) { return 0; }
		if (on) { try { el.focus({ preventScroll: true }); } catch (error) { try { el.focus(); } catch (ignored) { } } }
		else { try { el.blur(); } catch (error) { } }
		return 1;
	}

	function modifiersOf(event) {
		return (event.shiftKey ? 1 : 0) | (event.ctrlKey ? 2 : 0) | (event.altKey ? 4 : 0) | (event.metaKey ? 8 : 0);
	}

	function sendKey(event, phase) {
		sendEvent(activeModule, CH_KEY,
			join([str(event.key || ''), str(event.code || ''), u8(phase), u8(modifiersOf(event)), u8(event.repeat ? 1 : 0)]));
	}

	function chordMatches(event, chord) {
		if (chord.key !== event.key && (!chord.code || chord.code !== event.code)) { return false; }
		return chord.meta === event.metaKey && chord.ctrl === event.ctrlKey
			&& chord.alt === event.altKey && chord.shift === event.shiftKey;
	}

	function bindChords() {
		if (chordsBound) { return; }
		chordsBound = true;
		document.addEventListener('keydown', function (event) {
			if (event.isComposing || event.keyCode === 229) { return; }
			if (ime.element && event.target === ime.element) { return; }
			for (var i = 0; i < chords.length; i++) {
				if (chordMatches(event, chords[i])) {
					event.preventDefault();
					sendKey(event, 0);
					return;
				}
			}
		}, true);
	}

	function keymapRegister(pointer, length) {
		var text = readText(pointer, length), spec = null;
		if (!text) { return 0; }
		try { spec = JSON.parse(text); } catch (error) { return 0; }
		if (!spec || !Array.isArray(spec.chords) || !spec.chords.length) { return 0; }
		var parsed = [];
		for (var i = 0; i < spec.chords.length; i++) {
			var chord = spec.chords[i];
			if (!chord || typeof chord.key !== 'string' || !chord.key.length) { return 0; }
			parsed.push({
				key: chord.key, code: typeof chord.code === 'string' ? chord.code : '',
				meta: !!chord.meta, ctrl: !!chord.ctrl, alt: !!chord.alt, shift: !!chord.shift
			});
		}
		chords = parsed;
		bindChords();
		return 1;
	}

	function clipboardWrite(mimePointer, mimeLength, pointer, length) {
		var mime = readText(mimePointer, mimeLength), bytes = readBytes(pointer, length);
		if (!mime || !bytes || !navigator.clipboard || typeof navigator.clipboard.write !== 'function'
			|| typeof ClipboardItem !== 'function') { return 0; }
		var copy = bytes.slice();
		var entry = {};
		entry[mime] = new Blob([copy], { type: mime });
		try { navigator.clipboard.write([new ClipboardItem(entry)]).catch(function () { }); } catch (error) { return 0; }
		return 1;
	}

	function clipboardRead(request, mimePointer, mimeLength) {
		var mime = readText(mimePointer, mimeLength);
		if (!mime || !navigator.clipboard || typeof navigator.clipboard.read !== 'function') { return 0; }
		navigator.clipboard.read().then(function (items) {
			var chosen = null, chosenMime = mime;
			for (var i = 0; i < items.length; i++) {
				if (items[i].types.indexOf(mime) >= 0) { chosen = items[i]; break; }
			}
			if (!chosen && items.length && items[0].types.length) {
				chosen = items[0];
				chosenMime = items[0].types[0];
			}
			if (!chosen) { throw new Error('clipboard empty'); }
			return chosen.getType(chosenMime).then(function (file) {
				return file.arrayBuffer().then(function (buffer) {
					sendEvent(activeModule, CH_CLIPBOARD, join([str(chosenMime), blob(new Uint8Array(buffer))]));
				});
			});
		}).catch(function () { sendEvent(activeModule, CH_CLIPBOARD, str('')); });
		return 1;
	}

	function mountFileInput(request, options) {
		if (!document.body) { return false; }
		var input = document.createElement('input');
		input.type = 'file';
		input.setAttribute('data-webui-file-open', 'true');
		input.style.cssText = 'position:fixed;left:-9999px;top:0;width:1px;height:1px;opacity:0';
		if (options && options.multiple) { input.multiple = true; }
		if (options && Array.isArray(options.accept) && options.accept.length) { input.accept = options.accept.join(','); }
		input.addEventListener('change', function () {
			var files = input.files;
			if (!files || !files.length) {
				replyFile(request, 0, '', new Uint8Array(0));
				return;
			}
			var file = files[0];
			file.arrayBuffer().then(function (buffer) {
				replyFile(request, 1, file.name, new Uint8Array(buffer));
			}, function () { replyFile(request, 0, file.name, new Uint8Array(0)); });
		});
		document.body.appendChild(input);
		try { input.click(); } catch (error) { }
		return true;
	}

	function fileOpen(request, pointer, length) {
		var spec = length > 0 ? readText(pointer, length) : '{}';
		if (spec === null) { return 0; }
		var options = {};
		try { options = spec ? JSON.parse(spec) : {}; } catch (error) { options = {}; }
		if (typeof window.showOpenFilePicker === 'function') {
			window.showOpenFilePicker({ multiple: !!(options && options.multiple), types: [] }).then(function (handles) {
				if (!handles || !handles.length) {
					replyFile(request, 0, '', new Uint8Array(0));
					return null;
				}
				return handles[0].getFile().then(function (file) {
					return file.arrayBuffer().then(function (buffer) {
						replyFile(request, 1, file.name, new Uint8Array(buffer));
					});
				});
			}).catch(function () { mountFileInput(request, options); });
			return 1;
		}
		return mountFileInput(request, options) ? 1 : 0;
	}

	function saveAnchor(name, bytes) {
		if (!document.body) { return false; }
		var url = URL.createObjectURL(new Blob([bytes], { type: 'application/octet-stream' }));
		var anchor = document.createElement('a');
		anchor.setAttribute('data-webui-file-save', 'true');
		anchor.href = url;
		anchor.download = name;
		anchor.style.display = 'none';
		document.body.appendChild(anchor);
		try { anchor.click(); } catch (error) { }
		setTimeout(function () {
			URL.revokeObjectURL(url);
			if (anchor.parentNode) { anchor.parentNode.removeChild(anchor); }
		}, 0);
		return true;
	}

	function fileSave(namePointer, nameLength, pointer, length) {
		var name = readText(namePointer, nameLength), bytes = readBytes(pointer, length);
		if (!name || !bytes) { return 0; }
		var copy = bytes.slice();
		if (typeof window.showSaveFilePicker === 'function') {
			window.showSaveFilePicker({ suggestedName: name }).then(function (handle) {
				return handle.createWritable().then(function (writable) {
					return writable.write(copy).then(function () { return writable.close(); });
				});
			}).catch(function () { saveAnchor(name, copy); });
			return 1;
		}
		return saveAnchor(name, copy) ? 1 : 0;
	}

	function fontMeasure(pointer, length, outPointer) {
		var text = readText(pointer, length), memory = memoryOf();
		if (text === null || !memory || !outPointer || outPointer + 12 > memory.buffer.byteLength) { return 0; }
		if (!measureContext) {
			try {
				if (typeof OffscreenCanvas === 'function') { measureContext = new OffscreenCanvas(8, 8).getContext('2d'); }
			} catch (error) { measureContext = null; }
			if (!measureContext) {
				var canvas = document.createElement('canvas');
				canvas.width = 8;
				canvas.height = 8;
				measureContext = canvas.getContext('2d');
			}
		}
		if (!measureContext) { return 0; }
		measureContext.font = FONT;
		var metrics = measureContext.measureText(text);
		var ascent = isFinite(metrics.actualBoundingBoxAscent) ? metrics.actualBoundingBoxAscent : 12;
		var descent = isFinite(metrics.actualBoundingBoxDescent) ? metrics.actualBoundingBoxDescent : 4;
		var view = new DataView(memory.buffer, outPointer, 12);
		view.setFloat32(0, metrics.width, true);
		view.setFloat32(4, ascent, true);
		view.setFloat32(8, descent, true);
		return 1;
	}

	function percentile(sorted, fraction) {
		return sorted.length ? sorted[Math.floor(fraction * (sorted.length - 1))] : 0;
	}

	function stats(name) {
		var target = targets[name] || activeTarget();
		var values = [], limit = Math.min(frameCount, frameRing.length);
		for (var i = 0; i < limit; i++) { values.push(frameRing[i]); }
		values.sort(function (a, b) { return a - b; });
		return {
			frames: limit,
			p50: percentile(values, 0.50),
			p95: percentile(values, 0.95),
			p99: percentile(values, 0.99),
			max: values.length ? values[values.length - 1] : 0,
			primitives: target ? target.primitives : 0,
			texts: target ? target.texts : 0,
			bytes: target ? target.bytes : 0,
			maxBytes: target ? target.maxBytes : 0,
			maxPrimitives: target ? target.maxPrimitives : 0,
			memoryBytes: target && target.mod && target.mod.exports && target.mod.exports.memory
				? target.mod.exports.memory.buffer.byteLength : 0,
			bitmaps: Object.keys(images).length,
			bitmapBytes: imageBytes,
			bitmapCreated: imageCreated,
			bitmapClosed: imageClosed,
			traps: traps,
			recoveries: recoveries,
			lastTrap: lastTrap,
			attached: target ? target.attached : false,
			backend: target ? target.backend : null,
			fallback: target ? target.fallback : null,
			frameKind: target ? (target.frameKind === 1 ? 'wgl2' : 'wdl1') : null,
			drawCalls: target && target.frameKind === 1 ? target.wglDraws : 0,
			instances: target && target.frameKind === 1 ? target.wglInstances : 0,
			rejections: rejections,
			lastReject: target ? target.lastReject : null
		};
	}

	function bitmapStats() {
		return {
			count: Object.keys(images).length, bytes: imageBytes, cap: IMAGE_BYTES_CAP,
			created: imageCreated, closed: imageClosed
		};
	}

	function resetStats() {
		frameCount = 0;
		frameIndex = 0;
		for (var i = 0; i < frameRing.length; i++) { frameRing[i] = 0; }
	}

	function injectTrap(name) {
		var target = targets[name];
		if (!target || !target.mod || !target.mod.exports) { return false; }
		var exports = target.mod.exports;
		if (typeof exports.webui_event !== 'function') { return false; }
		try {
			exports.webui_event(CH_POINTER, 0x7FFFFFF0, 16);
		} catch (error) {
			trap(target, error);
			return true;
		}
		return false;
	}

	function detachAll() {
		for (var name in targets) {
			if (!own(targets, name)) { continue; }
			detachTarget(targets[name]);
			delete targets[name];
		}
		bindActions.installed = false;
	}

	function renderNow(name) {
		var target = targets[name];
		if (!target || !target.retainedLength) { return false; }
		target.dirty = false;
		drawFrame(target);
		return true;
	}

	function sample(name, x, y) {
		var target = targets[name];
		if (!target || !target.retainedLength) { return null; }
		renderNow(name);
		if (target.frameKind === 1 && target.backend === 'webgl2' && !target.glLost) {
			var pixel = new Uint8Array(4);
			target.gl.readPixels(x, target.canvas.height - 1 - y, 1, 1, target.gl.RGBA, target.gl.UNSIGNED_BYTE, pixel);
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
			backend: target.backend, fallback: target.fallback, renderer: target.renderer,
			software: target.software, linked: !!target.gl, log: target.glLog || '', limits: limits,
			textureBytes: target.glTextureBytes, contexts: glContexts, instanceStride: WGL_INSTANCE_BYTES,
			profile: GL_LIMITS
		};
	}

	function releaseHandle(kind, id) {
		if (kind !== undefined && kind !== null && Number(kind) !== 2) { return 0; }
		return releaseImage(Number(id) || 0);
	}

	document.addEventListener('visibilitychange', function () {
		if (document.hidden) { evictAllGLTextures(); }
	}, false);

	window.WebUIABISurface = {
		imageDecode: imageDecode,
		fontMeasure: fontMeasure,
		surfaceExport: surfaceExport,
		imeSetRect: imeSetRect,
		imeFocus: imeFocus,
		clipboardWrite: clipboardWrite,
		clipboardRead: clipboardRead,
		keymapRegister: keymapRegister,
		fileOpen: fileOpen,
		fileSave: fileSave,
		attachAll: attachAll,
		detachAll: detachAll,
		stats: stats,
		resetStats: resetStats,
		requestExport: requestExport,
		renderNow: renderNow,
		sample: sample,
		glInfo: glInfo,
		bitmapStats: bitmapStats,
		releaseHandle: releaseHandle
	};

	window.WebUIABISurface.flush = flush;
	window.WebUIABISurface.a11yFlush = a11yFlush;
	window.WebUIABISurface.a11yStats = a11yStats;
	window.WebUIABISurface.injectTrap = injectTrap;
	window.WebUIEngineGfx = window.WebUIABISurface;
})();
