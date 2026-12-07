(function () {
  'use strict';

  var exportsRef = null;
  var decoder = new TextDecoder();
  var encoder = new TextEncoder();

  function stub() { return 0; }

  function importsFor(module) {
    var imports = {};
    var declared = WebAssembly.Module.imports(module);
    for (var i = 0; i < declared.length; i++) {
      var imp = declared[i];
      var bucket = imports[imp.module] || (imports[imp.module] = {});
      bucket[imp.name] = stub;
    }
    return imports;
  }

  function callDoor(request) {
    var bytes = encoder.encode(request);
    var pointer = exportsRef.webui_alloc(bytes.length);
    if (!pointer) { throw new Error('alloc failed'); }
    new Uint8Array(exportsRef.memory.buffer, pointer, bytes.length).set(bytes);
    var outputPointer = 0;
    try {
      outputPointer = exportsRef.webui_sheet_call(pointer, bytes.length);
    } finally {
      try { exportsRef.webui_free(pointer); } catch (error) { }
    }
    if (!outputPointer) { throw new Error('sheet door unavailable'); }
    var memory = exportsRef.memory.buffer;
    var view = new DataView(memory);
    var headerLength = view.getUint32(outputPointer, true);
    var header = decoder.decode(new Uint8Array(memory, outputPointer + 4, headerLength));
    var tail = null;
    try {
      var parsed = JSON.parse(header);
      var count = parsed && typeof parsed.tailValues === 'number' ? parsed.tailValues : 0;
      if (count > 0) {
        var byteLength = count * 8;
        var start = outputPointer + 4 + headerLength;
        tail = new Uint8Array(memory, start, byteLength).slice().buffer;
      }
    } catch (error) { }
    return { output: header, tail: tail };
  }

  self.onmessage = function (event) {
    var data = event.data || {};
    if (data.kind === 'init') {
      fetch(data.url, { cache: 'no-store' })
        .then(function (response) {
          if (!response.ok) { throw new Error('wasm ' + response.status); }
          return response.arrayBuffer();
        })
        .then(function (bytes) {
          var module = new WebAssembly.Module(bytes);
          return WebAssembly.instantiate(module, importsFor(module));
        })
        .then(function (instance) {
          exportsRef = instance.exports;
          if (typeof exportsRef._start === 'function') { exportsRef._start(); }
          self.postMessage({ kind: 'ready' });
        })
        .catch(function (error) {
          self.postMessage({ kind: 'failed', message: String(error && error.message ? error.message : error) });
        });
      return;
    }
    if (data.kind === 'call') {
      var started = performance.now();
      try {
        var reply = callDoor(String(data.request || ''));
        var message = { kind: 'result', id: data.id, output: reply.output, tail: reply.tail, ms: performance.now() - started };
        if (reply.tail) { self.postMessage(message, [reply.tail]); } else { self.postMessage(message); }
      } catch (error) {
        self.postMessage({ kind: 'error', id: data.id, message: String(error && error.message ? error.message : error) });
      }
    }
  };
})();
