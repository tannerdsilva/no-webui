// attrs: data-webui-island data-webui-island-resize data-webui-island-state data-webui-island-memory data-webui-args data-island-action data-island-input data-webui-pump-drained
  var eng = host.liveEngine();
  var PERF_TIER = (window.WebUIEngine && window.WebUIEngine.perfTier) || 'full';
  var _islandConfig = eng ? eng.config : null;
  var _islandMorph = eng ? eng.fragmentPatcher : null;
  var _wsSendBinary = eng && eng.wsClient ? eng.wsClient.sendBinary : null;
  var _islandLogger = eng ? eng.log : null;
  function readU32LE(bytes, at) {
    return (bytes[at] | (bytes[at + 1] << 8) | (bytes[at + 2] << 16) | (bytes[at + 3] << 24)) >>> 0;
  }
  var ISLAND_MEMORY_START = PERF_TIER === 'constrained' ? 1048576 : 2097152;
  var ISLAND_MEMORY_CEILING = 67108864;
  var ISLAND_MEMORY_STEP = 262144;
  var ISLAND_INBOUND_BINARY_CAP = 1048576;
  var islandModules = {};
  var islandLoading = {};
  var islandByURL = {};
  var _islandObserver = null;
  var islandRegionSeq = 0;
  var islandTimerSlots = {};
  var islandHostStats = { domApply: 0, domRefused: 0, pumpDrained: 0, traps: 0, recoveries: 0, memoryGrows: 0 };

  function islandMemoryBytes(mod) {
    var memory = mod && mod.exports ? mod.exports.memory : null;
    return memory && memory.buffer ? memory.buffer.byteLength : 0;
  }

  function islandRange(memory, pointer, length) {
    if (!memory || !memory.buffer) { return false; }
    if (typeof pointer !== 'number' || typeof length !== 'number') { return false; }
    if (!(pointer > 0) || !(length > 0)) { return false; }
    if (!isFinite(pointer) || !isFinite(length)) { return false; }
    return pointer + length <= memory.buffer.byteLength;
  }

  function islandEnsureCapacity(mod, endOffset) {
    var memory = mod && mod.exports ? mod.exports.memory : null;
    if (!memory || !memory.buffer) { return false; }
    if (endOffset <= memory.buffer.byteLength) { return true; }
    if (endOffset > ISLAND_MEMORY_CEILING) { return false; }
    var needed = Math.ceil((endOffset - memory.buffer.byteLength) / 65536);
    var pages = Math.max(needed, ISLAND_MEMORY_STEP / 65536);
    try { memory.grow(pages); } catch (e) { return false; }
    islandHostStats.memoryGrows++;
    return memory.buffer.byteLength >= endOffset;
  }

  function ensureIslandMemory(exports) {
    if (!exports || !exports.memory) { return; }
    var memory = exports.memory;
    if (memory.buffer.byteLength >= ISLAND_MEMORY_START) { return; }
    var pages = Math.ceil((ISLAND_MEMORY_START - memory.buffer.byteLength) / 65536);
    try { memory.grow(pages); } catch (e) { }
    islandHostStats.memoryGrows++;
  }

  function islandOverCeiling(mod) {
    return islandMemoryBytes(mod) > ISLAND_MEMORY_CEILING;
  }

  function islandBudgetExceeded(mod) {
    mod.dead = true;
    islandStateModule(mod, 'unmapped');
    _islandLog('island ' + mod.name + ' exceeded the 64 MiB host memory ceiling', 'warn');
  }

  function islandRegionRoots(mod) {
    var roots = [];
    if (!mod) { return roots; }
    if (mod.regions && mod.regions.length) {
      for (var i = 0; i < mod.regions.length; i++) {
        var region = mod.regions[i];
        if (region && region.isConnected && region.getAttribute('data-webui-island-state') === 'mounted') { roots.push(region); }
      }
      return roots;
    }
    var names = (mod.names && mod.names.length) ? mod.names : (mod.name ? [mod.name] : []);
    var regions = document.querySelectorAll('[data-webui-island]');
    for (var j = 0; j < regions.length; j++) {
      var el = regions[j];
      var name = el.getAttribute('data-webui-island');
      if (name && names.indexOf(name) !== -1 && el.getAttribute('data-webui-island-state') === 'mounted') { roots.push(el); }
    }
    return roots;
  }

  function islandDomApply(mod, pointer, length) {
    var memory = mod && mod.exports ? mod.exports.memory : null;
    if (!memory || length <= 0 || length > 1048576 || !islandRange(memory, pointer, length)) {
      islandHostStats.domRefused++;
      return -1;
    }
    if (!_islandMorph) { islandHostStats.domRefused++; return -1; }
    var view;
    try {
      view = new Uint8Array(memory.buffer, pointer, length);
    } catch (error) {
      islandHostStats.domRefused++;
      return -1;
    }
    var result;
    try {
      result = _islandMorph.binary(view, islandRegionRoots(mod));
    } catch (error) {
      islandHostStats.domRefused++;
      return -1;
    }
    if (!result || result.malformed) { islandHostStats.domRefused++; return -1; }
    islandHostStats.domApply += result.applied;
    islandHostStats.domRefused += result.refused;
    return result.applied;
  }

  function islandCanvasFlush(mod, pointer, length) {
    if (!window.WebUIEngineGfx || typeof WebUIEngineGfx.flush !== 'function') { return 0; }
    try { return WebUIEngineGfx.flush(mod, pointer, length); } catch (error) { return 0; }
  }

  function islandA11yFlush(mod, pointer, length) {
    var name = mod && mod.name ? mod.name : '';
    var memory = mod && mod.exports ? mod.exports.memory : null;
    if (!name || !islandRange(memory, pointer, length)) { return 0; }
    var text;
    try { text = new TextDecoder().decode(new Uint8Array(memory.buffer, pointer, length)); } catch (error) { return 0; }
    var gfx = window.WebUIEngineGfx;
    if (!gfx || typeof gfx.a11yFlush !== 'function') { return 0; }
    try { return gfx.a11yFlush(name, text); } catch (error) { return 0; }
  }

  var workerHost = {
    worker: null,
    alive: false,
    ready: false,
    spawned: 0,
    terminated: 0,
    requests: 0,
    failures: 0,
    lastMs: 0,
    lastError: null,
    lastTerminatedReason: null,
    idleTimeoutMs: 30000,
    idleTimer: null,
    pending: {},
    queue: [],
    name: ''
  };

  function workerIdle(arm) {
    if (workerHost.idleTimer) { clearTimeout(workerHost.idleTimer); workerHost.idleTimer = null; }
    if (arm && workerHost.worker) {
      workerHost.idleTimer = setTimeout(function () {
        workerHost.idleTimer = null;
        workerTerminate('idle');
      }, workerHost.idleTimeoutMs);
    }
  }

  function workerTerminate(reason) {
    workerIdle(false);
    if (workerHost.worker) {
      try { workerHost.worker.terminate(); } catch (error) { }
      workerHost.terminated++;
    }
    workerHost.worker = null;
    workerHost.alive = false;
    workerHost.ready = false;
    workerHost.queue = [];
    workerHost.pending = {};
    workerHost.lastTerminatedReason = reason || 'manual';
  }

  function workerEnsure(name) {
    if (workerHost.worker) {
      if (name) { workerHost.name = name; }
      return true;
    }
    var url = (_islandConfig && _islandConfig.islandURLs && _islandConfig.islandURLs[name])
      || ('/__assets/webui-' + name + '.wasm');
    try { url = new URL(url, location.href).href; } catch (error) { }
    try {
      var worker = new Worker('/ui/webui-worker.js');
      workerHost.worker = worker;
      workerHost.alive = true;
      workerHost.ready = false;
      workerHost.name = name || '';
      workerHost.spawned++;
      worker.onmessage = function (event) { workerMessage(event.data || {}); };
      worker.onerror = function (event) {
        workerHost.failures++;
        workerHost.lastError = String(event && event.message ? event.message : 'worker error');
      };
      worker.postMessage({ kind: 'init', url: url });
      return true;
    } catch (error) {
      workerHost.failures++;
      workerHost.lastError = String(error && error.message ? error.message : error);
      workerHost.worker = null;
      workerHost.alive = false;
      return false;
    }
  }

  function workerSend(id) {
    var entry = workerHost.pending[id];
    if (!workerHost.worker || !workerHost.ready || !entry) { return; }
    try {
      var bytes = entry.bytes;
      entry.bytes = null;
      workerHost.worker.postMessage({ kind: 'exec', id: id, bytes: bytes }, [bytes]);
    } catch (error) {
      workerHost.failures++;
      workerHost.lastError = String(error && error.message ? error.message : error);
    }
  }

  function islandWorkerReply(name, request, ok, bytes) {
    var mod = islandModules[name];
    if (!mod) { return false; }
    var payload = bytes || new Uint8Array(0);
    var frame = new Uint8Array(9 + payload.length);
    var view = new DataView(frame.buffer);
    view.setUint32(0, request >>> 0, false);
    frame[4] = ok ? 1 : 0;
    view.setUint32(5, payload.length >>> 0, false);
    frame.set(payload, 9);
    return islandLinkSink(mod)(12, frame) === 1;
  }

  function workerMessage(data) {
    if (data.kind === 'ready') {
      workerHost.ready = true;
      var queued = workerHost.queue;
      workerHost.queue = [];
      for (var i = 0; i < queued.length; i++) { workerSend(queued[i]); }
      if (!queued.length) { workerIdle(true); }
      return;
    }
    if (data.kind === 'failed') {
      workerHost.failures++;
      workerHost.lastError = data.message || 'worker failed';
      workerTerminate('failed');
      return;
    }
    if (data.kind === 'result' || data.kind === 'error') {
      var entry = workerHost.pending[data.id];
      delete workerHost.pending[data.id];
      if (entry) {
        if (data.kind === 'result') {
          workerHost.lastMs = Number(data.ms) || 0;
          islandWorkerReply(entry.name, data.id, true, new Uint8Array(data.bytes || 0));
        } else {
          workerHost.failures++;
          workerHost.lastError = data.message || 'worker call failed';
          islandWorkerReply(entry.name, data.id, false, new Uint8Array(0));
        }
      }
      workerIdle(true);
    }
  }

  function islandWorkerPost(mod, request, pointer, length) {
    if (!mod || length <= 0) { return 0; }
    var memory = mod.exports ? mod.exports.memory : null;
    if (!islandRange(memory, pointer, length)) { return 0; }
    if (!workerEnsure(mod.name)) { return 0; }
    var bytes;
    try {
      bytes = new Uint8Array(memory.buffer, pointer, length).slice().buffer;
    } catch (error) {
      return 0;
    }
    workerHost.pending[request] = { name: mod.name, bytes: bytes };
    workerHost.requests++;
    workerIdle(false);
    if (workerHost.ready) { workerSend(request); } else { workerHost.queue.push(request); }
    return 1;
  }

  function islandWorkerCancel(request) {
    delete workerHost.pending[request];
    var index = workerHost.queue.indexOf(request);
    if (index !== -1) { workerHost.queue.splice(index, 1); }
    return 1;
  }

  function abiDoor(host, method) {
    return function () {
      var api = window[host];
      if (!api || typeof api[method] !== 'function') { return 0; }
      try { return api[method].apply(api, arguments) || 0; } catch (error) { return 0; }
    };
  }

  var islandHandles = {};

  function islandHandleRelease(kind, id) {
    var key = kind + ':' + id;
    var entry = islandHandles[key];
    if (entry === undefined) { return; }
    delete islandHandles[key];
    try {
      if (typeof entry === 'function') { entry(); }
      else if (entry && typeof entry.close === 'function') { entry.close(); }
    } catch (error) { }
  }

  function islandNow() {
    return (typeof performance !== 'undefined' && performance.now) ? performance.now() : Date.now();
  }

  function islandLinkBytes(mod, pointer, length) {
    if (!mod || !mod.memory || length <= 0) { return new Uint8Array(0); }
    if (!islandRange(mod.memory, pointer, length)) { return new Uint8Array(0); }
    try { return new Uint8Array(mod.memory.buffer, pointer, length).slice(); } catch (error) { return new Uint8Array(0); }
  }

  function islandLinkString(mod, pointer, length) {
    var bytes = islandLinkBytes(mod, pointer, length);
    if (!bytes.length) { return ''; }
    try { return new TextDecoder().decode(bytes); } catch (error) { return ''; }
  }

  function islandLinkCall(name, args) {
    var link = window.WebUIABILink;
    if (link && typeof link[name] === 'function') {
      try { return link[name].apply(link, args) || 0; } catch (error) { return 0; }
    }
    (window.__webuiLink || (window.__webuiLink = [])).push(name, args);
    return 0;
  }


  function islandLinkSink(mod) {
    return function (channel, bytes) {
      if (!mod || mod.dead || mod.poisoned) { return 0; }
      var payload = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes || 0);
      var cap = channel === 9 ? ISLAND_INBOUND_BINARY_CAP : ISLAND_MEMORY_CEILING;
      if (payload.length > cap) { return 0; }
      if (islandOverCeiling(mod)) { islandBudgetExceeded(mod); return 0; }
      var allocation = islandInvoke(mod, 'webui_alloc', [payload.length || 1]);
      if (allocation.trapped) { recoverThen(mod, function () { }); return 0; }
      var pointer = allocation.value;
      var memory = mod.memory || (mod.exports ? mod.exports.memory : null);
      if (!pointer || !islandEnsureCapacity(mod, pointer + payload.length) || !islandRange(memory, pointer, payload.length)) {
        if (pointer > 0) { islandInvoke(mod, 'webui_free', [pointer, payload.length]); }
        return 0;
      }
      if (islandOverCeiling(mod)) { islandBudgetExceeded(mod); return 0; }
      try {
        new Uint8Array(memory.buffer, pointer, payload.length).set(payload);
      } catch (error) {
        islandInvoke(mod, 'webui_free', [pointer, payload.length]);
        return 0;
      }
      var delivered = islandInvoke(mod, 'webui_event', [channel, pointer, payload.length]);
      islandInvoke(mod, 'webui_free', [pointer, payload.length]);
      if (islandOverCeiling(mod)) { islandBudgetExceeded(mod); return 0; }
      if (delivered.trapped) { recoverThen(mod, function () { }); return 0; }
      return delivered.failed || delivered.missing ? 0 : 1;
    };
  }

  function islandHostImports(mod) {
    return {
      webui_core: {
        now_ms: function () { return islandNow(); },
        request_frame: function () {
          if (!mod || mod.frameRequested || mod.dead) { return; }
          mod.frameRequested = true;
          islandFrameCallback(function () {
            mod.frameRequested = false;
            if (mod.dead || mod.poisoned) { return; }
            islandInvoke(mod, 'webui_frame', [islandNow()]);
          });
        },
        timer_set: function (slot, milliseconds) {
          var key = (mod && mod.name ? mod.name : '') + ':' + slot;
          if (islandTimerSlots[key]) { clearTimeout(islandTimerSlots[key]); }
          islandTimerSlots[key] = setTimeout(function () {
            delete islandTimerSlots[key];
            if (mod && mod.exports && typeof mod.exports.webui_pump === 'function' && !mod.dead && !mod.poisoned) {
              islandInvoke(mod, 'webui_pump', []);
            }
          }, Math.max(0, milliseconds));
        },
        timer_cancel: function (slot) {
          var key = (mod && mod.name ? mod.name : '') + ':' + slot;
          if (islandTimerSlots[key]) { clearTimeout(islandTimerSlots[key]); delete islandTimerSlots[key]; }
        },
        handle_release: function (kind, id) { islandHandleRelease(kind, id); },
        dom_apply: function (pointer, length) { return islandDomApply(mod, pointer, length); },
        dom_measure: function () { return 0; },
        dom_focus: function () { return 0; }
      },
      webui_gfx: {
        surface_flush: function (pointer, length) { return islandCanvasFlush(mod, pointer, length); },
        a11y_flush: function (pointer, length) { return islandA11yFlush(mod, pointer, length); },
        image_decode: abiDoor('WebUIABISurface', 'imageDecode'),
        font_measure: abiDoor('WebUIABISurface', 'fontMeasure'),
        surface_export: abiDoor('WebUIABISurface', 'surfaceExport')
      },
      webui_input: {
        ime_set_rect: abiDoor('WebUIABISurface', 'imeSetRect'),
        ime_focus: abiDoor('WebUIABISurface', 'imeFocus'),
        clipboard_write: abiDoor('WebUIABISurface', 'clipboardWrite'),
        clipboard_read: abiDoor('WebUIABISurface', 'clipboardRead'),
        keymap_register: abiDoor('WebUIABISurface', 'keymapRegister'),
        file_open: abiDoor('WebUIABISurface', 'fileOpen'),
        file_save: abiDoor('WebUIABISurface', 'fileSave')
      },
      webui_link: {
        link_join: function (roomPointer, roomLength, peer) {
          return islandLinkCall('join', [islandLinkString(mod, roomPointer, roomLength), peer, islandLinkSink(mod)]);
        },
        link_send: function (lane, kind, flags, pointer, length) {
          return islandLinkCall('send', [lane, kind, flags, islandLinkBytes(mod, pointer, length)]);
        },
        log_append: function (request, origin, pointer, length) {
          return islandLinkCall('logAppend', [request, origin, islandLinkBytes(mod, pointer, length), islandLinkSink(mod)]);
        },
        log_replay: function (request) {
          return islandLinkCall('logReplay', [request, islandLinkSink(mod)]);
        },
        blob_put: function (request, idPointer, idLength, pointer, length) {
          return islandLinkCall('blobPut', [request, islandLinkString(mod, idPointer, idLength), islandLinkBytes(mod, pointer, length), islandLinkSink(mod)]);
        },
        blob_get: function (request, idPointer, idLength) {
          return islandLinkCall('blobGet', [request, islandLinkString(mod, idPointer, idLength), islandLinkSink(mod)]);
        }
      },
      webui_worker: {
        worker_call: function (request, pointer, length) { return islandWorkerPost(mod, request, pointer, length); },
        worker_cancel: function (request) { return islandWorkerCancel(request); }
      }
    };
  }

  function buildImports(module, mod) {
    var imports = {};
    var declared = WebAssembly.Module.imports(module);
    var host = islandHostImports(mod);
    for (var i = 0; i < declared.length; i++) {
      var imp = declared[i];
      var bucket = imports[imp.module] || (imports[imp.module] = {});
      var impl = host[imp.module] ? host[imp.module][imp.name] : null;
      bucket[imp.name] = typeof impl === 'function' ? impl : function () { return 0; };
    }
    return imports;
  }

  function instantiateIsland(module, mod) {
    return WebAssembly.instantiate(module, buildImports(module, mod)).then(function (result) {
      var instance = result && result.instance ? result.instance : result;
      mod.exports = instance.exports;
      mod.memory = instance.exports.memory || null;
      return instance.exports;
    });
  }

  function islandState(el, state) {
    el.setAttribute('data-webui-island-state', state);
  }

  function islandStateAll(name, state) {
    var regions = document.querySelectorAll('[data-webui-island="' + name + '"]');
    for (var i = 0; i < regions.length; i++) { islandState(regions[i], state); }
  }

  function islandStateModule(mod, state) {
    var names = (mod && mod.names && mod.names.length) ? mod.names : (mod && mod.name ? [mod.name] : []);
    for (var i = 0; i < names.length; i++) { islandStateAll(names[i], state); }
  }

  function islandRegionID(el) {
    if (!el.__webuiIslandRegion) {
      var key = el.id || ('r' + (++islandRegionSeq));
      el.__webuiIslandRegion = key;
      if (!el.id) {
        try { el.setAttribute('id', key); } catch (e) { }
      }
    }
    return el.__webuiIslandRegion;
  }

  function islandRuntimeTrap(error) {
    if (!error) { return false; }
    if (typeof WebAssembly.RuntimeError === 'function' && error instanceof WebAssembly.RuntimeError) { return true; }
    return error.name === 'RuntimeError';
  }

  function islandInvoke(mod, name, args) {
    var fn = mod && mod.exports ? mod.exports[name] : null;
    if (typeof fn !== 'function') { return { missing: true, value: 0 }; }
    try {
      return { value: fn.apply(null, args || []) };
    } catch (error) {
      if (islandRuntimeTrap(error)) {
        islandHostStats.traps++;
        mod.trapsSinceSuccess = (mod.trapsSinceSuccess || 0) + 1;
        return { trapped: true, error: error };
      }
      return { failed: true, error: error };
    }
  }

  function recoverIsland(mod) {
    if (mod.dead) { return Promise.resolve(null); }
    if (mod.recovering) { return mod.recovering; }
    if ((mod.trapsSinceSuccess || 0) > 5) {
      mod.dead = true;
      islandStateModule(mod, 'unmapped');
      _islandLog('island ' + mod.name + ' trapped repeatedly; quarantined, the region stays server-rendered', 'warn');
      return Promise.resolve(null);
    }
    mod.poisoned = true;
    mod.recoveries++;
    islandHostStats.recoveries++;
    mod.recovering = WebAssembly.instantiate(mod.module, buildImports(mod.module, mod)).then(function (result) {
      var instance = result && result.instance ? result.instance : result;
      mod.exports = instance.exports;
      mod.memory = instance.exports.memory || null;
      if (typeof mod.exports._start === 'function') { mod.exports._start(); }
      ensureIslandMemory(mod.exports);
      mod.poisoned = false;
      mod.recovering = null;
      mod.trapsSinceSuccess = 0;
      if (mod.kernel) {
        mod.booted = false;
        var boot = islandInvoke(mod, 'webui_boot', []);
        if (boot.trapped || !(boot.value > 0)) { mod.dead = true; }
      }
      return mod;
    }).catch(function (error) {
      mod.recovering = null;
      mod.dead = true;
      islandStateModule(mod, 'unmapped');
      _islandLog('island ' + mod.name + ' could not be re-instantiated after a trap (' + (error && error.message ? error.message : error) + '); the region stays server-rendered', 'warn');
      return null;
    });
    return mod.recovering;
  }

  function recoverThen(mod, continuation) {
    var pending = recoverIsland(mod);
    if (!pending) { return; }
    pending.then(function (recovered) {
      if (!recovered || mod.dead) { return; }
      if (typeof continuation === 'function') { continuation(); }
    });
  }

  function islandApplyHTML(el, html) {
    if (!el) { return false; }
    if (!_islandMorph) { islandState(el, 'unmapped'); return false; }
    var fragmentId = el.id || islandRegionID(el);
    var saved = _islandMorph.saveState(el);
    _islandMorph.morphInto(el, html);
    if (saved) { _islandMorph.restoreState(el, saved, fragmentId); }
    islandState(el, 'mounted');
    return true;
  }

  function islandPatch(el, mod, outPointer, outLength) {
    if (outLength <= 0) { islandState(el, 'unmapped'); return false; }
    var memory = mod && mod.exports ? mod.exports.memory : null;
    if (!islandRange(memory, outPointer, outLength)) { islandState(el, 'unmapped'); return false; }
    var html;
    try { html = new TextDecoder().decode(new Uint8Array(memory.buffer, outPointer, outLength)); } catch (error) { islandState(el, 'unmapped'); return false; }
    return islandApplyHTML(el, html);
  }

  function islandRender(el, name, mod, attempts) {
    if (!mod || !mod.exports || typeof mod.exports.webui_render_region !== 'function') { islandState(el, 'unmapped'); return false; }
    if (mod.dead || mod.poisoned) { return false; }
    var args = {};
    try { args = JSON.parse(el.getAttribute('data-webui-args') || '{}'); } catch (e) { }
    if (el.getAttribute('data-webui-island-resize') === 'true') {
      var measured = Math.round(el.getBoundingClientRect().width);
      args.width = measured;
      el.__webuiIslandWidth = measured;
    }
    var payload = new TextEncoder().encode(JSON.stringify({ name: name, args: args, region: islandRegionID(el) }));
    if (payload.length > 65536) { islandState(el, 'unmapped'); return false; }
    var pointerResult = islandInvoke(mod, 'webui_input_ptr', []);
    if (pointerResult.trapped) {
      recoverThen(mod, function () { if (attempts > 0) { islandRender(el, name, mod, attempts - 1); } });
      return false;
    }
    var pointer = pointerResult.value;
    if (!islandEnsureCapacity(mod, pointer + payload.length) || !islandRange(mod.exports.memory, pointer, payload.length)) { islandState(el, 'unmapped'); return false; }
    try {
      new Uint8Array(mod.exports.memory.buffer, pointer, payload.length).set(payload);
    } catch (error) {
      islandState(el, 'unmapped');
      return false;
    }
    var renderResult = islandInvoke(mod, 'webui_render_region', [pointer, payload.length]);
    if (renderResult.trapped) {
      recoverThen(mod, function () { if (attempts > 0) { islandRender(el, name, mod, attempts - 1); } });
      return false;
    }
    var lengthResult = islandInvoke(mod, 'webui_frame_len', []);
    if (lengthResult.trapped) {
      recoverThen(mod, function () { if (attempts > 0) { islandRender(el, name, mod, attempts - 1); } });
      return false;
    }
    var patched = islandPatch(el, mod, renderResult.value, lengthResult.value);
    if (patched) { mod.trapsSinceSuccess = 0; }
    if (islandOverCeiling(mod)) { islandBudgetExceeded(mod); return false; }
    el.setAttribute('data-webui-island-memory', String(islandMemoryBytes(mod)));
    return patched;
  }

  function islandKernelModule(exports) {
    return !!exports && typeof exports.webui_boot === 'function' && typeof exports.webui_frame === 'function'
      && typeof exports.webui_render_region !== 'function';
  }

  function islandFrameCallback(callback) {
    if (typeof requestAnimationFrame === 'function') { return requestAnimationFrame(callback); }
    return setTimeout(callback, 16);
  }

  function kernelBoot(mod) {
    if (mod.booted) { return true; }
    var boot = islandInvoke(mod, 'webui_boot', []);
    if (boot.trapped) { recoverThen(mod, function () { }); return false; }
    if (!(boot.value > 0)) { mod.dead = true; islandStateModule(mod, 'unmapped'); return false; }
    mod.booted = true;
    return true;
  }

  function kernelLiveRegions(mod) {
    for (var i = 0; i < mod.regions.length; i++) {
      var el = mod.regions[i];
      if (el && el.isConnected && el.getAttribute('data-webui-island-state') === 'mounted') { return true; }
    }
    return false;
  }

  function kernelFramePointer(mod, length) {
    var memory = mod && mod.exports ? mod.exports.memory : null;
    if (!memory || !memory.buffer) { return null; }
    if (typeof mod.exports.webui_frame_ptr === 'function') {
      var pointerResult = islandInvoke(mod, 'webui_frame_ptr', []);
      if (pointerResult.trapped) { recoverThen(mod, function () { }); return null; }
      if (pointerResult.value > 0 && pointerResult.value + length <= memory.buffer.byteLength) { return pointerResult.value; }
    }
    if (typeof mod.exports.webui_alloc_table === 'function') {
      var tableResult = islandInvoke(mod, 'webui_alloc_table', []);
      if (tableResult.trapped) { recoverThen(mod, function () { }); return null; }
      var table = tableResult.value;
      if (!table || !(table > 0) || table + 4 > memory.buffer.byteLength) { return null; }
      var count = readU32LE(new Uint8Array(memory.buffer, table, 4), 0);
      var limit = Math.min(count, 64);
      for (var i = 0; i < limit; i++) {
        var at = table + 4 + i * 8;
        if (at + 8 > memory.buffer.byteLength) { break; }
        var bytes = new Uint8Array(memory.buffer, at, 8);
        var offset = readU32LE(bytes, 0);
        var capacity = readU32LE(bytes, 4);
        if (offset > 0 && capacity >= length && offset + length <= memory.buffer.byteLength) { return offset; }
      }
    }
    return null;
  }

  function kernelApplyFrame(mod, html) {
    for (var i = 0; i < mod.regions.length; i++) {
      var el = mod.regions[i];
      if (!el || !el.isConnected) { continue; }
      if (el.getAttribute('data-webui-island-state') !== 'mounted') { continue; }
      islandApplyHTML(el, html);
      el.setAttribute('data-webui-island-memory', String(islandMemoryBytes(mod)));
    }
  }

  function kernelTick(mod) {
    if (mod.dead || mod.poisoned || mod.recovering) { return false; }
    if (!kernelBoot(mod)) { return false; }
    var frameResult = islandInvoke(mod, 'webui_frame', [islandNow()]);
    if (frameResult.trapped) { recoverThen(mod, function () { }); return false; }
    if (frameResult.failed) {
      _islandLog('kernel ' + mod.name + ' frame failed: ' + frameResult.error, 'warn');
      return false;
    }
    var applied = false;
    var produced = frameResult.value;
    if (produced > 0) {
      var pointer = kernelFramePointer(mod, produced);
      if (pointer !== null) {
        var memory = mod.exports.memory;
        try {
          if (islandRange(memory, pointer, produced)) {
            var html = new TextDecoder().decode(new Uint8Array(memory.buffer, pointer, produced));
            kernelApplyFrame(mod, html);
            applied = true;
          }
        } catch (error) {
          _islandLog('kernel ' + mod.name + ' frame could not be read: ' + error, 'warn');
        }
        if (!applied) {
          _islandLog('kernel ' + mod.name + ' produced ' + produced + ' frame bytes with no readable buffer; region stays as rendered', 'warn');
        }
      } else {
        _islandLog('kernel ' + mod.name + ' produced ' + produced + ' frame bytes with no readable buffer; region stays as rendered', 'warn');
      }
    }
    var pumpResult = islandInvoke(mod, 'webui_pump', []);
    if (pumpResult.trapped) { recoverThen(mod, function () { }); return applied; }
    if (pumpResult.value > 0) {
      mod.pumpDrained = (mod.pumpDrained || 0) + pumpResult.value;
      islandHostStats.pumpDrained += pumpResult.value;
      for (var i = 0; i < mod.regions.length; i++) {
        if (mod.regions[i] && mod.regions[i].setAttribute) {
          mod.regions[i].setAttribute('data-webui-pump-drained', String(mod.pumpDrained));
        }
      }
    }
    if (islandOverCeiling(mod)) { islandBudgetExceeded(mod); return applied; }
    mod.idleTicks = (applied || produced > 0) ? 0 : (mod.idleTicks || 0) + 1;
    return applied;
  }

  function kernelStart(mod) {
    if (mod.rafActive || mod.dead) { return; }
    mod.rafActive = true;
    var step = function () {
      mod.rafId = null;
      if (mod.dead) { mod.rafActive = false; return; }
      if (!kernelLiveRegions(mod)) { mod.rafActive = false; return; }
      if (mod.poisoned || mod.recovering) { mod.rafId = islandFrameCallback(step); return; }
      var applied = kernelTick(mod);
      if (mod.dead) { mod.rafActive = false; return; }
      if (!applied && (mod.idleTicks || 0) >= 2) { mod.rafActive = false; return; }
      mod.rafId = islandFrameCallback(step);
    };
    mod.rafId = islandFrameCallback(step);
  }

  function kernelAttach(el, mod) {
    if (!kernelBoot(mod)) { islandState(el, 'unmapped'); return false; }
    if (mod.regions.indexOf(el) === -1) { mod.regions.push(el); }
    islandState(el, 'mounted');
    var applied = kernelTick(mod);
    if (!mod.rafActive) { kernelStart(mod); }
    el.setAttribute('data-webui-island-memory', String(islandMemoryBytes(mod)));
    return applied;
  }

  function kernelDispatch(region, mod, action) {
    if (!kernelBoot(mod)) { return false; }
    var payload = new TextEncoder().encode(String(action));
    if (!payload.length || payload.length > 4096) { return false; }
    var allocation = islandInvoke(mod, 'webui_alloc', [payload.length]);
    if (allocation.trapped) { recoverThen(mod, function () { }); return false; }
    var pointer = allocation.value;
    if (!islandEnsureCapacity(mod, pointer + payload.length) || !islandRange(mod.exports.memory, pointer, payload.length)) { return false; }
    try {
      new Uint8Array(mod.exports.memory.buffer, pointer, payload.length).set(payload);
    } catch (error) {
      return false;
    }
    var delivered = islandInvoke(mod, 'webui_event', [8, pointer, payload.length]);
    islandInvoke(mod, 'webui_free', [pointer, payload.length]);
    if (delivered.trapped) { recoverThen(mod, function () { }); return false; }
    if (!mod.rafActive) { kernelStart(mod); }
    return !delivered.failed && !delivered.missing;
  }

  function readWUI2Header(bytes) {
    if (!bytes || bytes.byteLength < 16) { return null; }
    var view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    if (view.getUint8(0) !== 2) { return null; }
    var seq;
    if (typeof view.getBigUint64 === 'function') {
      seq = Number(view.getBigUint64(8));
    } else {
      seq = view.getUint32(8) * 4294967296 + view.getUint32(12);
    }
    return {
      version: 2,
      lane: view.getUint8(1),
      msgKind: view.getUint8(2),
      flags: view.getUint8(3),
      roomID: view.getUint32(4),
      seq: seq,
      peerID: bytes.byteLength >= 20 ? view.getUint32(16) : 0,
      payload: bytes.subarray(16)
    };
  }

  function dispatchBinaryEvent(name, header) {
    try {
      document.dispatchEvent(new CustomEvent(name, {
        detail: {
          lane: header.lane,
          msgKind: header.msgKind,
          flags: header.flags,
          roomID: header.roomID,
          seq: header.seq,
          peerID: header.peerID,
          payload: header.payload
        }
      }));
    } catch (e) { }
  }

  function deliverBinaryToKernels(bytes) {
    var delivered = 0;
    var seen = [];
    if (!bytes || bytes.byteLength === 0 || bytes.byteLength > ISLAND_INBOUND_BINARY_CAP) { return 0; }
    for (var name in islandModules) {
      if (!Object.prototype.hasOwnProperty.call(islandModules, name)) { continue; }
      var mod = islandModules[name];
      if (!mod || !mod.kernel || !mod.exports || mod.dead || mod.poisoned) { continue; }
      if (seen.indexOf(mod) !== -1) { continue; }
      seen.push(mod);
      if (!kernelLiveRegions(mod)) { continue; }
      if (islandOverCeiling(mod)) { islandBudgetExceeded(mod); continue; }
      var allocation = islandInvoke(mod, 'webui_alloc', [bytes.byteLength]);
      if (allocation.trapped || !(allocation.value > 0)) { continue; }
      var pointer = allocation.value;
      if (!islandEnsureCapacity(mod, pointer + bytes.byteLength) || !islandRange(mod.exports.memory, pointer, bytes.byteLength)) {
        islandInvoke(mod, 'webui_free', [pointer, bytes.byteLength]);
        continue;
      }
      if (islandOverCeiling(mod)) {
        islandInvoke(mod, 'webui_free', [pointer, bytes.byteLength]);
        islandBudgetExceeded(mod);
        continue;
      }
      try {
        new Uint8Array(mod.exports.memory.buffer, pointer, bytes.byteLength).set(bytes);
      } catch (error) {
        islandInvoke(mod, 'webui_free', [pointer, bytes.byteLength]);
        continue;
      }
      var result = islandInvoke(mod, 'webui_event', [9, pointer, bytes.byteLength]);
      islandInvoke(mod, 'webui_free', [pointer, bytes.byteLength]);
      if (islandOverCeiling(mod)) { islandBudgetExceeded(mod); }
      if (result.trapped || result.failed || result.missing) { continue; }
      delivered++;
      if (!mod.rafActive) { kernelStart(mod); }
    }
    return delivered;
  }

  function handleBinaryFrame(bytes, passedLog) {
    var logger = passedLog || _islandLogger;
    if (!bytes || bytes.byteLength === 0 || bytes.byteLength > ISLAND_INBOUND_BINARY_CAP) {
      if (logger && typeof logger.warn === 'function') { logger.warn('webui:binary-refused — a frame exceeds the ' + ISLAND_INBOUND_BINARY_CAP + '-byte host budget'); }
      return;
    }
    var header = readWUI2Header(bytes);
    if (!header) {
      if (logger && typeof logger.warn === 'function') { logger.warn('webui:binary-refused — a frame is shorter than 16 bytes or not WUI2'); }
      return;
    }
    var delivered = deliverBinaryToKernels(bytes);
    if (header.lane === 1) {
      dispatchBinaryEvent('webui:presence', header);
    } else if (header.lane === 3) {
      dispatchBinaryEvent('webui:control', header);
    } else {
      dispatchBinaryEvent('webui:binary', header);
    }
    if (delivered === 0 && header.lane !== 1 && header.lane !== 3) {
      if (logger && typeof logger.debug === 'function') { logger.debug('webui:binary-unclaimed — a ' + header.lane + '-lane frame arrived with no live kernel'); }
    }
  }

  function islandMount(el, name) {
    var mod = islandModules[name];
    if (!mod || !mod.exports) { islandState(el, 'unmapped'); return false; }
    if (mod.dead) { islandState(el, 'unmapped'); return false; }
    var mounted = mod.kernel ? kernelAttach(el, mod) : islandRender(el, name, mod, 1);
    if (mounted && window.WebUIEngineGfx && typeof WebUIEngineGfx.attachAll === 'function') {
      WebUIEngineGfx.attachAll();
    }
    return mounted;
  }

  function islandDeliverFeatureAction(mod, payload) {
    if (!mod || mod.dead || mod.poisoned || !mod.exports) { return 0; }
    if (typeof mod.exports.webui_event !== 'function') { return 0; }
    var pointerResult = islandInvoke(mod, 'webui_input_ptr', []);
    if (pointerResult.trapped) { recoverThen(mod, function () { }); return 0; }
    var pointer = pointerResult.value;
    if (!islandEnsureCapacity(mod, pointer + payload.length) || !islandRange(mod.exports.memory, pointer, payload.length)) { return 0; }
    try {
      new Uint8Array(mod.exports.memory.buffer, pointer, payload.length).set(payload);
    } catch (error) {
      return 0;
    }
    var delivered = islandInvoke(mod, 'webui_event', [16, pointer, payload.length]);
    if (delivered.trapped) { recoverThen(mod, function () { }); return 0; }
    return delivered.failed || delivered.missing ? 0 : 1;
  }

  function islandBootFeatureFrame(mod) {
    if (!mod || mod.kernel || mod.dead || !mod.featureChannels) { return; }
    var hasChannels = false;
    for (var key in mod.featureChannels) {
      if (Object.prototype.hasOwnProperty.call(mod.featureChannels, key)) { hasChannels = true; break; }
    }
    if (!hasChannels || !mod.exports || typeof mod.exports.webui_frame !== 'function') { return; }
    islandFrameCallback(function () {
      if (mod.dead || mod.poisoned) { return; }
      islandInvoke(mod, 'webui_frame', [islandNow()]);
    });
  }

  function dispatchIslandAction(el, action, value) {
    var region = el.closest('[data-webui-island]');
    if (!region || region.getAttribute('data-webui-island-state') !== 'mounted') { return false; }
    var name = region.getAttribute('data-webui-island');
    var mod = islandModules[name];
    if (!mod || mod.dead || !mod.exports) { return false; }
    if (mod.kernel) { return kernelDispatch(region, mod, action); }
    if (typeof mod.exports.webui_dispatch_event !== 'function') { return false; }
    var request = { region: islandRegionID(region), action: action };
    if (value !== null) { request.value = value; }
    var payload = new TextEncoder().encode(JSON.stringify(request));
    if (payload.length > 65536) { return false; }
    var pointerResult = islandInvoke(mod, 'webui_input_ptr', []);
    if (pointerResult.trapped) {
      recoverThen(mod, function () { islandRender(region, name, mod, 1); });
      return false;
    }
    var pointer = pointerResult.value;
    if (!islandEnsureCapacity(mod, pointer + payload.length) || !islandRange(mod.exports.memory, pointer, payload.length)) { return false; }
    try {
      new Uint8Array(mod.exports.memory.buffer, pointer, payload.length).set(payload);
    } catch (error) {
      return false;
    }
    var dispatchResult = islandInvoke(mod, 'webui_dispatch_event', [pointer, payload.length]);
    if (dispatchResult.trapped) {
      recoverThen(mod, function () { islandRender(region, name, mod, 1); });
      return false;
    }
    var lengthResult = islandInvoke(mod, 'webui_frame_len', []);
    if (lengthResult.trapped) {
      recoverThen(mod, function () { islandRender(region, name, mod, 1); });
      return false;
    }
    var outPointer = dispatchResult.value;
    var outLength = lengthResult.value;
    var patched = false;
    if (outPointer && outLength > 0) {
      patched = islandPatch(region, mod, outPointer, outLength);
      if (patched) { mod.trapsSinceSuccess = 0; }
      if (islandOverCeiling(mod)) { islandBudgetExceeded(mod); return false; }
      region.setAttribute('data-webui-island-memory', String(islandMemoryBytes(mod)));
    }
    if (mod.featureChannels && mod.featureChannels[16] && typeof mod.exports.webui_event === 'function') {
      islandDeliverFeatureAction(mod, payload);
    }
    return patched;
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

  function islandReadBundleInfo(mod) {
    if (!mod || mod.kernel || !mod.exports || typeof mod.exports.webui_bundle_info !== 'function') { return; }
    var info = islandInvoke(mod, 'webui_bundle_info', []);
    if (info.trapped || info.failed || info.missing) { throw new Error('webui_bundle_info failed'); }
    var frame = islandInvoke(mod, 'webui_frame_len', []);
    if (frame.trapped || frame.failed || frame.missing) { throw new Error('webui_frame_len failed'); }
    var pointer = info.value;
    var length = frame.value;
    var memory = mod.exports.memory;
    if (!memory || !(pointer > 0) || !(length > 0) || pointer + length > memory.buffer.byteLength) {
      throw new Error('webui_bundle_info frame is unreadable');
    }
    var text;
    try { text = new TextDecoder().decode(new Uint8Array(memory.buffer, pointer, length)); }
    catch (error) { throw new Error('webui_bundle_info frame is not utf-8'); }
    var parsed;
    try { parsed = JSON.parse(text); } catch (error) { throw new Error('webui_bundle_info is not json'); }
    if (!parsed || parsed.schema !== 1 || !Array.isArray(parsed.islands)) {
      throw new Error('webui_bundle_info schema is not 1');
    }
    var members = {};
    var capabilities = [];
    var featureChannels = {};
    for (var i = 0; i < parsed.islands.length; i++) {
      var entry = parsed.islands[i];
      if (!entry || typeof entry.name !== 'string' || !entry.name) {
        throw new Error('webui_bundle_info member has no name');
      }
      if (Object.prototype.hasOwnProperty.call(members, entry.name)) { continue; }
      var channels = [];
      if (Array.isArray(entry.channels)) {
        for (var c = 0; c < entry.channels.length; c++) {
          var raw = Number(entry.channels[c]);
          if (Number.isInteger(raw)) { channels.push(raw); }
        }
      }
      members[entry.name] = {
        resizes: !!entry.resizes,
        grants: Array.isArray(entry.grants) ? entry.grants.filter(function (grant) { return typeof grant === 'string'; }) : [],
        channels: channels
      };
      for (var ch = 0; ch < channels.length; ch++) { featureChannels[channels[ch]] = true; }
      capabilities.push(entry.name);
    }
    mod.members = members;
    mod.capabilities = capabilities;
    mod.names = capabilities.slice();
    mod.featureChannels = featureChannels;
  }

  function loadIsland(name) {
    if (islandModules[name]) { return Promise.resolve(islandModules[name]); }
    if (islandLoading[name]) { return islandLoading[name]; }
    var url = (_islandConfig && _islandConfig.islandURLs && _islandConfig.islandURLs[name]) || ('/__assets/webui-' + name + '.wasm');
    var loaded = islandByURL[url];
    if (!loaded) {
      loaded = fetch(url)
        .then(function (response) {
          if (!response.ok) {
            if (response.body && typeof response.body.cancel === 'function') { try { response.body.cancel(); } catch (e) { } }
            throw new Error('island fetch ' + response.status);
          }
          return response;
        })
        .then(function (response) {
          if (typeof WebAssembly.compileStreaming === 'function' && response && response.body) {
            return WebAssembly.compileStreaming(Promise.resolve(response));
          }
          return response.arrayBuffer().then(function (bytes) { return new WebAssembly.Module(bytes); });
        })
        .then(function (module) {
          var mod = {
            name: name,
            names: [name],
            module: module,
            exports: null,
            memory: null,
            kernel: false,
            booted: false,
            regions: [],
            rafActive: false,
            rafId: null,
            dead: false,
            poisoned: false,
            recovering: null,
            trapsSinceSuccess: 0,
            recoveries: 0,
            pumpDrained: 0,
            members: null,
            featureChannels: null,
            capabilities: [name]
          };
          return instantiateIsland(module, mod).then(function () {
            ensureIslandMemory(mod.exports);
            mod.kernel = islandKernelModule(mod.exports);
            if (typeof mod.exports._start === 'function') {
              try { mod.exports._start(); }
              catch (error) {
                if (!islandRuntimeTrap(error)) { throw error; }
                islandHostStats.traps++;
                mod.trapsSinceSuccess++;
                return recoverIsland(mod).then(function (recovered) { return recovered; });
              }
            }
            return mod;
          }).then(function (built) {
            if (built && !built.dead) {
              islandReadBundleInfo(built);
              islandBootFeatureFrame(built);
            }
            return built;
          });
        });
      islandByURL[url] = loaded;
    }
    islandLoading[name] = loaded
      .then(function (mod) {
        if (!mod || mod.dead) { return null; }
        if (mod.members && !Object.prototype.hasOwnProperty.call(mod.members, name)) {
          _islandLog('island ' + name + ' is not a member of the bundle at ' + url + '; the region stays server-rendered', 'warn');
          return null;
        }
        if (mod.names.indexOf(name) === -1) { mod.names.push(name); }
        islandModules[name] = mod;
        return mod;
      })
      .catch(function (error) {
        delete islandLoading[name];
        if (islandByURL[url] === loaded) { delete islandByURL[url]; }
        if (error && error.message) {
          _islandLog('island ' + name + ' unavailable (' + error.message + '); page stays server-rendered', 'warn');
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
          if (mod) { islandMount(el, name); }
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
      islandMount(region, name);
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
      islandMount(el, name);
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
        islandMount(el, name);
      } else {
        loadIsland(name).then((function (target, islandName) {
          return function (mod) {
            if (mod) { islandMount(target, islandName); }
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

  window.WebUIEngineIslands = {
    boot: function () { wireIslandInputs(); wireIslandActions(); mountAllIslands(); observeIslandRegions(); },
    refresh: refreshIslandRegions,
    binary: handleBinaryFrame,
    unobserve: function (el) { if (_islandObserver && el) { try { _islandObserver.unobserve(el); } catch (e) { } } }
  };

  host.registerApi('graphics', {
    module: function (name) { return islandModules[name] || null; },
    recover: function (name) {
      var mod = islandModules[name];
      if (!mod) { return null; }
      return recoverIsland(mod);
    },
    stats: function () { return { traps: islandHostStats.traps, recoveries: islandHostStats.recoveries }; }
  });

  host.registerApi('kernelStats', function () {
    var copy = {};
    for (var key in islandHostStats) {
      if (Object.prototype.hasOwnProperty.call(islandHostStats, key)) { copy[key] = islandHostStats[key]; }
    }
    copy.start = ISLAND_MEMORY_START;
    copy.ceiling = ISLAND_MEMORY_CEILING;
    return copy;
  });

  host.registerApi('worker', {
    stats: function () {
      var pending = 0;
      for (var key in workerHost.pending) {
        if (Object.prototype.hasOwnProperty.call(workerHost.pending, key)) { pending++; }
      }
      return {
        alive: workerHost.alive,
        ready: workerHost.ready,
        spawned: workerHost.spawned,
        terminated: workerHost.terminated,
        requests: workerHost.requests,
        failures: workerHost.failures,
        pending: pending,
        lastMs: workerHost.lastMs,
        idleTimeoutMs: workerHost.idleTimeoutMs,
        lastError: workerHost.lastError,
        lastTerminatedReason: workerHost.lastTerminatedReason
      };
    },
    terminate: function () { workerTerminate('manual'); },
    setIdleTimeout: function (milliseconds) {
      workerHost.idleTimeoutMs = Math.max(1000, Number(milliseconds) || 30000);
      if (workerHost.alive) { workerIdle(true); }
    }
  });

  return function () {
    workerTerminate('destroy');
    if (_islandObserver) { try { _islandObserver.disconnect(); } catch (e) { } }
  };
