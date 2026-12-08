(function () {
	'use strict';
	var exportsRef = null;
	var encoder = new TextEncoder();
	function stub() { return 0; }
	function importsFor(module) {
		var imports = {};
		WebAssembly.Module.imports(module).forEach(function (imp) {
			(imports[imp.module] || (imports[imp.module] = {}))[imp.name] = stub;
		});
		return imports;
	}
	function door(bytes, call) {
		var pointer = exportsRef.webui_alloc(bytes.length);
		if (!pointer) { throw new Error('alloc failed'); }
		new Uint8Array(exportsRef.memory.buffer, pointer, bytes.length).set(bytes);
		try { return call(pointer, bytes.length) || 0; }
		finally { try { exportsRef.webui_free(pointer); } catch (error) { } }
	}
	function callDoor(text) {
		var out = door(encoder.encode(text), exportsRef.webui_sheet_call);
		if (!out) { throw new Error('sheet door unavailable'); }
		var memory = exportsRef.memory.buffer;
		var length = new DataView(memory).getUint32(out, true);
		var header = new TextDecoder().decode(new Uint8Array(memory, out + 4, length));
		var tail = null;
		try {
			var parsed = JSON.parse(header);
			var count = parsed && typeof parsed.tailValues === 'number' ? parsed.tailValues : 0;
			if (count > 0) { tail = new Uint8Array(memory, out + 4 + length, count * 8).slice().buffer; }
		} catch (error) { }
		return { output: header, tail: tail };
	}
	function execDoor(bytes) {
		var out = typeof exportsRef.webui_worker_exec === 'function' ? door(bytes, exportsRef.webui_worker_exec) : 0;
		if (!out) { throw new Error('webui_worker_exec unavailable'); }
		var memory = exportsRef.memory.buffer;
		var size = new DataView(memory).getUint32(out, true);
		return new Uint8Array(memory, out + 4, size).slice().buffer;
	}
	var BUDGET = 134217728;
	var rootDir = null;
	var entries = new Map();
	var used = 0;
	function dir() {
		if (rootDir) { return Promise.resolve(rootDir); }
		return navigator.storage.getDirectory().then(function (handle) { rootDir = handle; return handle; });
	}
	function lock(name, body) {
		return navigator.locks && typeof navigator.locks.request === 'function'
			? navigator.locks.request('webui-opfs:' + name, { mode: 'exclusive' }, body) : body();
	}
	function path(id) { return String(id).replace(/[^a-zA-Z0-9._-]/g, '_') + '.bin'; }
	function handle(id, options) {
		return dir().then(function (root) { return root.getFileHandle(path(id), options); });
	}
	function rows() {
		var list = [];
		entries.forEach(function (entry, id) { list.push({ id: id, size: entry.size, at: entry.at }); });
		return list;
	}
	function touch(id, size) {
		var prior = entries.get(id);
		if (prior) { used -= prior.size; }
		entries.set(id, { size: size, at: Date.now() });
		used += size;
	}
	function put(id, buffer, size) {
		return lock(id, function () {
			return handle(id, { create: true }).then(function (file) { return file.createSyncAccessHandle(); })
				.then(function (access) {
					var view = new Uint8Array(buffer);
					var written = -1;
					try {
						access.truncate(0);
						written = access.write(view, { at: 0 });
						access.flush();
						if (written !== view.length) { written = -1; }
					} finally { access.close(); }
					touch(id, size);
					return trim().then(function () {
						return { t: 'put', id: id, size: size, written: written, total: used };
					});
				});
		});
	}
	function get(id) {
		return lock(id, function () {
			return handle(id).then(function (file) { return file.getFile(); }).then(function (file) {
				return file.arrayBuffer().then(function (buffer) {
					touch(id, buffer.byteLength);
					return { t: 'get', id: id, bytes: buffer, size: buffer.byteLength, total: used };
				});
			}).catch(function (error) {
				return { t: 'get', id: id, error: String(error && error.name ? error.name : error) };
			});
		});
	}
	function trim() {
		if (used <= BUDGET) { return Promise.resolve({ t: 'trim', evicted: 0, total: used }); }
		var limit = BUDGET;
		var queue = rows();
		var evicted = 0;
		queue.sort(function (a, b) { return a.at - b.at; });
		return dir().then(function (root) {
			function next() {
				var item = queue.shift();
				if (!item) { return Promise.resolve(); }
				return root.removeEntry(path(item.id)).then(function () {
					entries.delete(item.id);
					used -= item.size;
					evicted++;
				}).catch(function () { }).then(next);
			}
			return next().then(function () { return { t: 'trim', evicted: evicted, total: used }; });
		});
	}
	function stats() {
		var list = rows();
		return { t: 'stats', entries: list.length, total: used, budget: BUDGET, ids: list };
	}
	function reply(data, value) {
		value.request = data.request;
		self.postMessage(value, value.bytes ? [value.bytes] : []);
	}
	function answer(data, work) {
		work.then(function (value) { reply(data, value); });
	}
	self.onmessage = function (event) {
		var data = event.data || {};
		var kind = data.kind;
		if (kind === 'init') {
			fetch(data.url, { cache: 'no-store' }).then(function (response) {
				return response.ok ? response.arrayBuffer() : Promise.reject(new Error('wasm ' + response.status));
			}).then(function (bytes) {
				var module = new WebAssembly.Module(bytes);
				return WebAssembly.instantiate(module, importsFor(module));
			}).then(function (instance) {
				exportsRef = instance.exports;
				if (typeof exportsRef._start === 'function') { exportsRef._start(); }
				self.postMessage({ kind: 'ready' });
			}).catch(function (error) {
				self.postMessage({ kind: 'failed', message: String(error && error.message ? error.message : error) });
			});
			return;
		}
		if (kind === 'call' || kind === 'exec') {
			var started = performance.now();
			try {
				if (kind === 'call') {
					var sheet = callDoor(String(data.request || ''));
					var message = { kind: 'result', id: data.id, output: sheet.output, tail: sheet.tail, ms: performance.now() - started };
					self.postMessage(message, sheet.tail ? [sheet.tail] : []);
				} else {
					var bytes = typeof data.request === 'string' ? encoder.encode(data.request)
						: data.bytes ? new Uint8Array(data.bytes) : null;
					if (!bytes) { throw new Error('exec needs a request or bytes'); }
					var result = execDoor(bytes);
					self.postMessage({ kind: 'result', id: data.id, bytes: result, ms: performance.now() - started }, [result]);
				}
			} catch (error) {
				self.postMessage({ kind: 'error', id: data.id, message: String(error && error.message ? error.message : error) });
			}
			return;
		}
		var t = data.t;
		if (!t) { return; }
		if (t === 'put') { answer(data, put(data.id, data.bytes, data.size || data.bytes.byteLength)); }
		else if (t === 'get') { answer(data, get(data.id)); }
		else if (t === 'trim') {
			if (typeof data.budget === 'number' && data.budget > 0) { BUDGET = data.budget; }
			answer(data, trim());
		} else if (t === 'stats') { reply(data, stats()); }
		else if (t === 'clear') {
			entries.forEach(function (entry, id) {
				dir().then(function (root) { return root.removeEntry(path(id)); }).catch(function () { });
			});
			entries.clear();
			used = 0;
			reply(data, { t: 'clear', total: 0 });
		} else { answer(data, Promise.resolve({ t: 'error', message: 'unknown request' })); }
	};
})();
