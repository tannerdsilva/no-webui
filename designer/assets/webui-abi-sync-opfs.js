'use strict';

var BUDGET = 134217728;
var rootDirectory = null;
var entries = new Map();
var totalBytes = 0;

function directory() {
  if (rootDirectory) { return Promise.resolve(rootDirectory); }
  return navigator.storage.getDirectory().then(function (handle) {
    rootDirectory = handle;
    return handle;
  });
}

function withLock(name, body) {
  if (navigator.locks && typeof navigator.locks.request === 'function') {
    return navigator.locks.request('webui-opfs:' + name, { mode: 'exclusive' }, body);
  }
  return body();
}

function fileName(id) {
  return String(id).replace(/[^a-zA-Z0-9._-]/g, '_') + '.bin';
}

function touch(id, size) {
  var previous = entries.get(id);
  if (previous) { totalBytes -= previous.size; }
  entries.set(id, { size: size, at: Date.now() });
  totalBytes += size;
}

function put(id, buffer, size) {
  return withLock(id, function () {
    return directory().then(function (root) {
      return root.getFileHandle(fileName(id), { create: true });
    }).then(function (handle) {
      return handle.createSyncAccessHandle();
    }).then(function (access) {
      try {
        access.truncate(0);
        var view = new Uint8Array(buffer);
        var written = access.write(view, { at: 0 });
        access.flush();
        return written === view.length ? view.length : -1;
      } finally {
        access.close();
      }
    }).then(function (written) {
      touch(id, size);
      return trim().then(function () {
        return { t: 'put', id: id, size: size, written: written, total: totalBytes };
      });
    });
  });
}

function get(id) {
  return withLock(id, function () {
    return directory().then(function (root) {
      return root.getFileHandle(fileName(id));
    }).then(function (handle) {
      return handle.getFile();
    }).then(function (file) {
      return file.arrayBuffer();
    }).then(function (buffer) {
      touch(id, buffer.byteLength);
      return { t: 'get', id: id, bytes: buffer, size: buffer.byteLength, total: totalBytes };
    }).catch(function (error) {
      return { t: 'get', id: id, error: String(error && error.name ? error.name : error) };
    });
  });
}

function trim() {
  var budget = BUDGET;
  if (totalBytes <= budget) {
    return Promise.resolve({ t: 'trim', evicted: 0, total: totalBytes });
  }
  var candidates = [];
  entries.forEach(function (entry, id) {
    candidates.push({ id: id, at: entry.at, size: entry.size });
  });
  candidates.sort(function (a, b) { return a.at - b.at; });
  var evicted = 0;
  return directory().then(function (root) {
    var chain = Promise.resolve();
    candidates.forEach(function (candidate) {
      if (totalBytes <= budget) { return; }
      chain = chain.then(function () {
        return root.removeEntry(fileName(candidate.id)).then(function () {
          entries.delete(candidate.id);
          totalBytes -= candidate.size;
          evicted++;
        }).catch(function () { });
      });
    });
    return chain.then(function () {
      return { t: 'trim', evicted: evicted, total: totalBytes };
    });
  });
}

function stats() {
  var rows = [];
  entries.forEach(function (entry, id) {
    rows.push({ id: id, size: entry.size, at: entry.at });
  });
  return { t: 'stats', entries: rows.length, total: totalBytes, budget: BUDGET, ids: rows };
}

self.onmessage = function (event) {
  var message = event.data;
  if (!message || !message.t) { return; }
  var reply = function (value) {
    value.request = message.request;
    if (value.bytes) {
      self.postMessage(value, [value.bytes]);
    } else {
      self.postMessage(value);
    }
  };
  if (message.t === 'put') {
    put(message.id, message.bytes, message.size || message.bytes.byteLength).then(reply);
  } else if (message.t === 'get') {
    get(message.id).then(reply);
  } else if (message.t === 'trim') {
    if (typeof message.budget === 'number' && message.budget > 0) { BUDGET = message.budget; }
    trim().then(reply);
  } else if (message.t === 'stats') {
    reply(stats());
  } else if (message.t === 'clear') {
    entries.forEach(function (entry, id) {
      directory().then(function (root) { return root.removeEntry(fileName(id)); }).catch(function () { });
    });
    entries.clear();
    totalBytes = 0;
    reply({ t: 'clear', total: 0 });
  } else {
    reply({ t: 'error', message: 'unknown request' });
  }
};
