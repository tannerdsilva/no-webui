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
	var clock = 0;
	function rebuild(root) {
		if (!root || typeof root.values !== 'function') { return Promise.resolve(); }
		entries = new Map();
		used = 0;
		var iterator = root.values();
		function step() {
			return iterator.next().then(function (result) {
				if (result.done) { return; }
				var handle = result.value;
				var name = handle && handle.name ? String(handle.name) : '';
				if (name && name.slice(-8) === '.bin.tmp') {
					return Promise.resolve().then(function () { return root.removeEntry(name); }).catch(function () { }).then(step);
				}
				if (!name || name.slice(-4) !== '.bin') { return step(); }
				return Promise.resolve(handle.getFile()).then(function (file) {
					var id = name.slice(0, -4);
					var at = typeof file.lastModified === 'number' && file.lastModified > 0 ? file.lastModified : clock + 1;
					if (at > clock) { clock = at; }
					entries.set(id, { size: file.size, at: at });
					used += file.size;
				}).catch(function () { }).then(step);
			});
		}
		return step();
	}
	function dir() {
		if (rootDir) { return Promise.resolve(rootDir); }
		return navigator.storage.getDirectory().then(function (handle) {
			return rebuild(handle).then(function () { rootDir = handle; return handle; });
		});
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
		entries.set(id, { size: size, at: ++clock });
		used += size;
	}
	function writeTemp(root, id, buffer) {
		var temp = path(id) + '.tmp';
		var view = new Uint8Array(buffer);
		return root.getFileHandle(temp, { create: true }).then(function (file) {
			return file.createSyncAccessHandle();
		}).then(function (access) {
			var written = -1;
			try {
				var wrote = access.write(view, { at: 0 });
				if (wrote === view.length) { access.flush(); written = wrote; }
			} catch (error) {
				written = -1;
			} finally { try { access.close(); } catch (error) { } }
			return written;
		});
	}
	function renameTemp(root, file, target) {
		if (typeof file.move !== 'function') { return Promise.resolve(false); }
		var two = file.move.length >= 2;
		function attempt(useTwo) {
			return Promise.resolve().then(function () {
				return useTwo ? file.move(root, target) : file.move(target);
			});
		}
		return attempt(two).then(function () { return true; }, function (error) {
			var name = error && error.name ? String(error.name) : '';
			if (name !== 'TypeError' && name !== 'NotSupportedError') { throw error; }
			return attempt(!two).then(function () { return true; });
		});
	}
	function commitTemp(root, id, buffer, written) {
		var target = path(id);
		var temp = target + '.tmp';
		if (written < 0) {
			return root.removeEntry(temp).catch(function () { }).then(function () { return -1; });
		}
		return root.removeEntry(target).catch(function () { }).then(function () {
			return root.getFileHandle(temp, { create: true }).then(function (file) {
				return renameTemp(root, file, target).then(function (moved) {
					if (moved) { return written; }
					return root.getFileHandle(target, { create: true }).then(function (dest) {
						return dest.createSyncAccessHandle().then(function (access) {
							var view = new Uint8Array(buffer);
							var w = -1;
							try {
								access.truncate(0);
								w = access.write(view, { at: 0 });
								access.flush();
								if (w !== view.length) { w = -1; }
							} catch (error) { w = -1; }
							finally { try { access.close(); } catch (error) { } }
							return root.removeEntry(temp).catch(function () { }).then(function () { return w; });
						});
					});
				});
			});
		}).catch(function () { return -1; });
	}
	function put(id, buffer, size) {
		return lock(id, function () {
			return dir().then(function (root) {
				return writeTemp(root, id, buffer).catch(function (error) {
					return root.removeEntry(path(id) + '.tmp').catch(function () { }).then(function () { throw error; });
				}).then(function (written) {
					return commitTemp(root, id, buffer, written);
				}).then(function (written) {
					if (written < 0) {
						return { t: 'put', id: id, size: size, written: -1, total: used };
					}
					touch(id, size);
					return trim(id).then(function () {
						return { t: 'put', id: id, size: size, written: written, total: used };
					});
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
			});
		}).catch(function (error) {
			return { t: 'get', id: id, error: String(error && error.name ? error.name : error) };
		});
	}
	function trim(keepId) {
		return dir().then(function (root) {
			if (used <= BUDGET) { return { t: 'trim', evicted: 0, total: used, over: false }; }
			var queue = rows();
			var evicted = 0;
			queue.sort(function (a, b) { return a.at - b.at; });
			function next() {
				if (used <= BUDGET || !queue.length) { return Promise.resolve(); }
				var item = queue.shift();
				if (item.id === keepId) { return next(); }
				return root.removeEntry(path(item.id)).then(function () {
					entries.delete(item.id);
					used -= item.size;
					evicted++;
				}).catch(function () { }).then(next);
			}
			return next().then(function () { return { t: 'trim', evicted: evicted, total: used, over: used > BUDGET }; });
		});
	}
	function stats() {
		var list = rows();
		return { t: 'stats', entries: list.length, total: used, budget: BUDGET, over: used > BUDGET, ids: list };
	}
	function reply(data, value) {
		value.request = data.request;
		self.postMessage(value, value.bytes ? [value.bytes] : []);
	}
	function answer(data, work) {
		work.then(function (value) { reply(data, value); }).catch(function (error) {
			reply(data, { t: 'error', error: String(error && error.name ? error.name : error) });
		});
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
		if (kind === 'call') {
			self.postMessage({ kind: 'error', id: data.id, message: 'the legacy JSON compute door was deleted; send kind exec' });
			return;
		}
		if (kind === 'exec') {
			var started = performance.now();
			try {
				var bytes = typeof data.request === 'string' ? encoder.encode(data.request)
					: data.bytes ? new Uint8Array(data.bytes) : null;
				if (!bytes) { throw new Error('exec needs a request or bytes'); }
				var result = execDoor(bytes);
				self.postMessage({ kind: 'result', id: data.id, bytes: result, ms: performance.now() - started }, [result]);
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
		} else if (t === 'stats') { answer(data, dir().then(function () { return stats(); })); }
		else if (t === 'clear') {
			answer(data, dir().then(function (root) {
				var ids = [];
				entries.forEach(function (entry, id) { ids.push(id); });
				return Promise.all(ids.map(function (id) {
					return root.removeEntry(path(id)).catch(function () { });
				})).then(function () {
					entries.clear();
					used = 0;
					return { t: 'clear', total: 0 };
				});
			}));
		} else { answer(data, Promise.resolve({ t: 'error', message: 'unknown request' })); }
	};
})();
