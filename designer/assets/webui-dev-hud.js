(function () {
  'use strict';

  if (window.WebUIEngineDevHUD) { return; }

  var POLL_MS = 500;
  var mounted = false;
  var timer = null;
  var panel = null;
  var namesCache = {};

  function now() {
    if (typeof performance !== 'undefined' && performance.now) { return performance.now(); }
    return Date.now();
  }

  function mib(bytes) {
    return (Number(bytes) || 0) / 1048576;
  }

  function fixed(value, places) {
    var number = Number(value);
    if (!isFinite(number)) { return '0'; }
    return number.toFixed(places === undefined ? 2 : places);
  }

  function leb(bytes, offset) {
    var result = 0;
    var shift = 0;
    var byte = 0;
    do {
      if (offset >= bytes.length) { return null; }
      byte = bytes[offset++];
      result |= (byte & 0x7f) << shift;
      shift += 7;
    } while (byte & 0x80);
    return [result >>> 0, offset];
  }

  function namesFromModule(module) {
    var out = {};
    if (!module || typeof WebAssembly.Module.customSections !== 'function') { return out; }
    var sections;
    try { sections = WebAssembly.Module.customSections(module, 'name'); } catch (error) { return out; }
    if (!sections || !sections.length) { return out; }
    var bytes = new Uint8Array(sections[0]);
    var offset = 0;
    while (offset < bytes.length) {
      var id = bytes[offset++];
      var size = leb(bytes, offset);
      if (!size) { break; }
      var payloadStart = size[1];
      var end = payloadStart + size[0];
      if (end > bytes.length) { break; }
      if (id === 1) {
        var count = leb(bytes, payloadStart);
        if (!count) { break; }
        var cursor = count[1];
        for (var i = 0; i < count[0] && cursor < end; i++) {
          var index = leb(bytes, cursor);
          if (!index) { break; }
          cursor = index[1];
          var length = leb(bytes, cursor);
          if (!length) { break; }
          cursor = length[1];
          if (cursor + length[0] > end) { break; }
          var name = '';
          for (var j = 0; j < length[0]; j++) { name += String.fromCharCode(bytes[cursor + j]); }
          cursor += length[0];
          out[index[0]] = name;
        }
      }
      offset = end;
    }
    return out;
  }

  function namesFor(name) {
    if (namesCache[name] !== undefined) { return namesCache[name]; }
    var module = null;
    var engine = window.WebUIEngine;
    if (engine && engine.graphics && typeof engine.graphics.module === 'function') {
      var mod = engine.graphics.module(name);
      module = mod ? mod.module : null;
    }
    namesCache[name] = namesFromModule(module);
    return namesCache[name];
  }

  function symbolize(stack, names) {
    var lines = String(stack || '').split('\n');
    var frames = [];
    var total = 0;
    var symbolized = 0;
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].replace(/^\s+/, '');
      if (!line) { continue; }
      var match = /wasm-function\[(\d+)\]/.exec(line);
      if (match) {
        total++;
        var resolved = names ? names[Number(match[1])] : null;
        if (resolved) {
          line = line.split('wasm-function[' + match[1] + ']').join(resolved);
          symbolized++;
        }
        frames.push(line);
      } else if (line.indexOf(' at ') === 0 || line.indexOf('at ') === 0) {
        frames.push(line);
      }
    }
    return { frames: frames.slice(0, 8), total: total, symbolized: symbolized };
  }

  function canvases() {
    var found = [];
    var list = document.querySelectorAll('canvas[data-webui-gfx]');
    for (var i = 0; i < list.length; i++) {
      var canvas = list[i];
      var region = canvas.closest ? canvas.closest('[data-webui-island]') : null;
      var name = canvas.getAttribute('data-gfx-island') || (region ? region.getAttribute('data-webui-island') : null);
      if (name && found.indexOf(name) === -1) { found.push(name); }
    }
    return found;
  }

  function snapshot() {
    var engine = window.WebUIEngine;
    var gfx = window.WebUIEngineGfx;
    var kernels = engine && typeof engine.kernelStats === 'function' ? engine.kernelStats() : { start: 0, ceiling: 0 };
    var frames = [];
    var wasm = [];
    var islands = [];
    var names = canvases();
    for (var i = 0; i < names.length; i++) {
      var stats = gfx && typeof gfx.stats === 'function' ? gfx.stats(names[i]) : null;
      if (stats) {
        frames.push({
          name: names[i],
          p50: stats.p50,
          p95: stats.p95,
          p99: stats.p99,
          frames: stats.frames,
          primitives: stats.primitives,
          texts: stats.texts,
          traps: stats.traps
        });
      }
      var mod = engine && engine.graphics && typeof engine.graphics.module === 'function' ? engine.graphics.module(names[i]) : null;
      var memory = mod && mod.exports && mod.exports.memory ? mod.exports.memory.buffer.byteLength : 0;
      wasm.push({ name: names[i], bytes: memory });
    }
    var regions = document.querySelectorAll('[data-webui-island]');
    for (var r = 0; r < regions.length; r++) {
      islands.push({
        name: regions[r].getAttribute('data-webui-island') || '',
        state: regions[r].getAttribute('data-webui-island-state') || 'idle'
      });
    }
    var worker = engine && engine.worker && typeof engine.worker.stats === 'function' ? engine.worker.stats() : null;
    var shim = gfx && typeof gfx.stats === 'function' ? gfx.stats() : null;
    var trapInfo = null;
    if (shim && shim.lastTrap) {
      var resolved = symbolize(shim.lastTrap.stack, namesFor(shim.lastTrap.module || (names[0] || '')));
      trapInfo = {
        message: shim.lastTrap.message,
        module: shim.lastTrap.module,
        total: resolved.total,
        symbolized: resolved.symbolized,
        frames: resolved.frames
      };
    }
    var a11y = [];
    if (gfx && typeof gfx.a11yStats === 'function') {
      for (var a = 0; a < names.length; a++) {
        var mirror = gfx.a11yStats(names[a]);
        if (mirror) { a11y.push({ name: names[a], role: mirror.role, rows: mirror.rows, columns: mirror.columns, cells: mirror.cells, blocks: mirror.blocks }); }
      }
    }
    return {
      at: Date.now(),
      startBytes: kernels.start || 0,
      ceilingBytes: kernels.ceiling || 0,
      frames: frames,
      wasm: wasm,
      islands: islands,
      worker: worker,
      traps: shim ? shim.traps : 0,
      recoveries: shim ? shim.recoveries : 0,
      lastTrap: trapInfo,
      a11y: a11y
    };
  }

  function line(panelElement, key, text) {
    var row = document.getElementById('webui-dev-hud-' + key);
    if (!row) {
      row = document.createElement('div');
      row.id = 'webui-dev-hud-' + key;
      row.setAttribute('data-hud-row', key);
      panelElement.appendChild(row);
    }
    if (row.textContent !== text) { row.textContent = text; }
    return row;
  }

  function render(data) {
    if (!panel) { return; }
    var frameText = 'frame';
    if (data.frames.length) {
      var parts = [];
      for (var i = 0; i < data.frames.length; i++) {
        var frame = data.frames[i];
        parts.push(frame.name + ' p50 ' + fixed(frame.p50) + ' ms · p95 ' + fixed(frame.p95) + ' ms · ' + frame.primitives + ' prims · ' + frame.texts + ' texts');
      }
      frameText = parts.join(' | ');
    } else {
      frameText = 'frame no canvas attached';
    }
    line(panel, 'frames', frameText);
    var wasmText = [];
    for (var w = 0; w < data.wasm.length; w++) {
      wasmText.push(data.wasm[w].name + ' ' + fixed(mib(data.wasm[w].bytes), 2) + ' MiB');
    }
    line(panel, 'wasm', 'wasm ' + (wasmText.length ? wasmText.join(' · ') : 'none') +
      ' · heap start ' + fixed(mib(data.startBytes), 2) + ' · ceiling ' + fixed(mib(data.ceilingBytes), 2) + ' MiB');
    var islandText = [];
    for (var s = 0; s < data.islands.length; s++) {
      islandText.push(data.islands[s].name + ':' + data.islands[s].state);
    }
    line(panel, 'islands', 'islands ' + (islandText.length ? islandText.join(' · ') : 'none'));
    if (data.worker) {
      line(panel, 'worker', 'worker ' + (data.worker.alive ? 'alive' : 'idle') +
        ' · pending ' + data.worker.pending + ' · requests ' + data.worker.requests +
        ' · last ' + fixed(data.worker.lastMs) + ' ms' +
        (data.worker.lastError ? ' · error ' + data.worker.lastError : ''));
    }
    var trapText = 'traps ' + data.traps + ' · recoveries ' + data.recoveries;
    if (data.lastTrap) {
      trapText += ' · ' + (data.lastTrap.symbolized > 0 ? 'symbolized ' + data.lastTrap.symbolized + '/' + data.lastTrap.total : (data.lastTrap.total > 0 ? 'stripped artifact' : 'no wasm frames'));
      trapText += ' · ' + data.lastTrap.message;
    }
    line(panel, 'traps', trapText);
    var frameList = document.getElementById('webui-dev-hud-stack');
    if (!frameList) {
      frameList = document.createElement('div');
      frameList.id = 'webui-dev-hud-stack';
      frameList.setAttribute('data-hud-row', 'stack');
      panel.appendChild(frameList);
    }
    frameList.textContent = data.lastTrap && data.lastTrap.frames.length ? data.lastTrap.frames.join('\n') : '';
    var a11yText = [];
    for (var k = 0; k < data.a11y.length; k++) {
      var mirror = data.a11y[k];
      a11yText.push(mirror.name + ' ' + mirror.role + ' ' + (mirror.role === 'grid' ? mirror.rows + '×' + mirror.columns + ' cells ' + mirror.cells : 'blocks ' + mirror.blocks));
    }
    line(panel, 'a11y', 'a11y ' + (a11yText.length ? a11yText.join(' · ') : 'none'));
    panel.setAttribute('data-webui-dev-hud-ready', 'true');
  }

  function refresh() {
    try { render(snapshot()); } catch (error) { }
  }

  function mount() {
    if (mounted) { return panel; }
    mounted = true;
    panel = document.createElement('div');
    panel.id = 'webui-dev-hud';
    panel.setAttribute('data-webui-dev-hud', '1');
    panel.setAttribute('role', 'status');
    panel.setAttribute('aria-live', 'off');
    panel.setAttribute('aria-label', 'WebUI development HUD');
    panel.style.cssText = 'position:fixed;right:10px;bottom:10px;z-index:2147483000;max-width:min(560px,calc(100vw - 20px));padding:8px 10px;border-radius:6px;background:rgba(16,22,34,0.92);color:#e5e7eb;font:11px/1.45 ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;white-space:pre-wrap;word-break:break-word;pointer-events:none;box-shadow:0 4px 16px rgba(0,0,0,0.28)';
    var title = document.createElement('div');
    title.id = 'webui-dev-hud-title';
    title.textContent = 'WEBUI DEV HUD';
    title.style.cssText = 'font-weight:700;letter-spacing:0.08em;color:#93c5fd;margin-bottom:2px';
    panel.appendChild(title);
    (document.body || document.documentElement).appendChild(panel);
    refresh();
    timer = setInterval(refresh, POLL_MS);
    return panel;
  }

  function unmount() {
    if (timer !== null) { clearInterval(timer); timer = null; }
    if (panel && panel.parentNode) { panel.parentNode.removeChild(panel); }
    panel = null;
    mounted = false;
  }

  document.addEventListener('dev-reload', function () { location.reload(); });

  window.WebUIEngineDevHUD = {
    version: 1,
    mount: mount,
    unmount: unmount,
    refresh: refresh,
    snapshot: snapshot,
    symbolize: symbolize,
    names: namesFor,
    pollMs: POLL_MS
  };
})();
