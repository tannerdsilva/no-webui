#!/usr/bin/env node
// designer/runtime-bounds-probe.mjs — the bounded-memory / worker / byte-log
// regression probe (WA-HR2-fix H1, M2, M3, M4, M5, L1, L2, L4, L5).
//
// pure node, no browser: the shipped sources are read straight from the
// working tree and the extracted doors are driven against mocks:
//
//   A. H1 client frame caps — 20-ws-transport inbound cap, webui-abi-link
//      inbound cap (leader + follower), islands.js handleBinaryFrame cap and
//      islandLinkSink / deliverBinaryToKernels ceiling checks BEFORE webui_alloc.
//      F1: the 1 MiB cap is channel-9 only; local channel 10/11/12 replies are
//      bounded by ISLAND_MEMORY_CEILING (a 1.5 MiB local reply still delivers).
//   B. L1 pointer guards — islandRange / islandEnsureCapacity refuse negative
//      pointers and modules with no memory export.
//   C. L2/M2 JS decoder parity — attr/style name grammar, toggleClass force,
//      byte-length id cap, strict utf-8, 1 MiB total cap.
//   D. M5 artifacts — every shipped .wasm declares a 1024-page memory maximum
//      (when the artifacts exist under .build/out).
//   E. M3/L4/L5 worker — rejected put posts an error reply, put is atomic
//      (temp + move), a failed write preserves the prior blob, index rebuild
//      from root.values(), trim stops at the budget. F3: rebuild stamps `at`
//      from file.lastModified (trim evicts oldest-touched, not directory
//      order) and deletes orphan *.bin.tmp files; a rejected access handle
//      removes its temp file.
//   F. M4/L4 link shim — onBlobReply requires written === size for put and
//      treats trim as ok without a size; the IDB byte log requeues a failed
//      transaction, prunes past its row cap and deletes drained rows.
//   G. F2 islandRegionRoots — only data-webui-island-state="mounted" regions
//      enter the dom_apply scope.
//
// Usage: node designer/runtime-bounds-probe.mjs   (exit 1 on failure)

import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const read = (p) => readFileSync(join(ROOT, p), 'utf8');

const transportSrc = read('designer/assets/engine/core/20-ws-transport.js');
const patcherSrc = read('designer/assets/engine/core/40-fragment-patcher.js');
const bootSrc = read('designer/assets/engine/core/00-boot-config.js');
const islandsSrc = read('designer/assets/engine/features/islands.js');
const linkSrc = read('designer/assets/webui-abi-link.js');
const workerSrc = read('designer/assets/webui-worker.js');

let pass = 0;
let fail = 0;
function check(name, ok, detail) {
  if (ok) {
    pass++;
    console.log(`    PASS ${name}`);
  } else {
    fail++;
    console.log(`    FAIL ${name}${detail ? ' — ' + detail : ''}`);
  }
}
const tick = (ms = 12) => new Promise((resolve) => setTimeout(resolve, ms));

function extractFunction(src, name) {
  const marker = 'function ' + name + '(';
  const start = src.indexOf(marker);
  if (start < 0) throw new Error('function not found: ' + name);
  const open = src.indexOf('{', start);
  let depth = 0;
  let i = open;
  for (; i < src.length; i++) {
    const c = src[i];
    if (c === '{') depth++;
    else if (c === '}') {
      depth--;
      if (depth === 0) { i++; break; }
    }
  }
  return src.slice(start, i);
}

// ---------- A1. 20-ws-transport inbound binary cap ----------
{
  const wsLog = { errors: [], warns: [], infos: [] };
  const log = {
    error: (m) => wsLog.errors.push(m),
    warn: (m) => wsLog.warns.push(m),
    info: (m) => wsLog.infos.push(m),
    debug: () => {},
  };
  let delivered = 0;
  const fakeWs = [];
  function FakeWebSocket(url) {
    this.url = url;
    this.readyState = 1;
    fakeWs.push(this);
  }
  FakeWebSocket.OPEN = 1;
  FakeWebSocket.CONNECTING = 0;
  FakeWebSocket.prototype.send = function () {};
  FakeWebSocket.prototype.close = function () {};
  const factory = new Function(
    'WebSocket', 'location', 'dispatchEvent', 'setInterval', 'clearInterval', 'setTimeout', 'clearTimeout', 'handleBinaryFrame',
    transportSrc + '\nreturn createWSClient;'
  )(FakeWebSocket, { host: 'localhost', protocol: 'http:' }, () => {}, () => 1, () => {}, setTimeout, clearTimeout, () => { delivered++; });
  const client = factory(log, () => {});
  client.reset({ wsUrl: 'ws://localhost/ws', wsReconnect: false, maxQueueSize: 10, wsMaxReconnectDelay: 100, wsPingInterval: 100000, wsPongTimeout: 100000 });
  client.connect();
  const socket = fakeWs[0];
  socket.onmessage({ data: new ArrayBuffer(2 * 1024 * 1024) });
  check('transport: a 2 MiB inbound binary frame is refused before handleBinaryFrame', delivered === 0 && wsLog.errors.some((m) => m.includes('inbound frame exceeds')), JSON.stringify({ delivered, wsLog }));
  socket.onmessage({ data: new ArrayBuffer(64) });
  check('transport: a small inbound binary frame still reaches handleBinaryFrame', delivered === 1, 'delivered=' + delivered);
}

// ---------- A2. webui-abi-link inbound cap + blob replies + byte log ----------
function makeFakeIDB() {
  const data = new Map();
  let seq = 0;
  const db = {
    data,
    failWrites: 0,
    transaction(name, mode) {
      const tx = { mode, oncomplete: null, onerror: null, onabort: null };
      const queued = [];
      const aborted = { value: false };
      const store = {
        add(value) {
          queued.push(() => {
            const copy = value && value.bytes ? { ...value, bytes: new Uint8Array(value.bytes) } : { ...value };
            data.set(++seq, copy);
          });
        },
        delete(key) { queued.push(() => { data.delete(key); }); },
        clear() { queued.push(() => { data.clear(); }); },
        count() {
          const req = { result: 0, onsuccess: null, onerror: null };
          queued.push(() => { req.result = data.size; if (req.onsuccess) req.onsuccess(); });
          return req;
        },
        openCursor() {
          const req = { result: null, onsuccess: null, onerror: null };
          queued.push(() => {
            if (aborted.value) return;
            const keys = Array.from(data.keys()).sort((a, b) => a - b);
            let i = 0;
            const step = () => {
              if (aborted.value) return;
              if (i >= keys.length) { req.result = null; if (req.onsuccess) req.onsuccess(); return; }
              const key = keys[i];
              const cur = {
                value: data.get(key),
                primaryKey: key,
                continue() { i++; step(); },
                delete() { data.delete(key); },
              };
              req.result = cur;
              if (req.onsuccess) req.onsuccess();
            };
            step();
          });
          return req;
        },
      };
      tx.objectStore = () => store;
      let started = false;
      const start = () => {
        if (started) return;
        started = true;
        if (mode === 'readwrite' && db.failWrites > 0) {
          db.failWrites--;
          aborted.value = true;
          if (tx.onerror) tx.onerror();
          if (tx.onabort) tx.onabort();
          return;
        }
        for (const fn of queued) {
          if (aborted.value) return;
          fn();
        }
        setTimeout(() => {
          if (aborted.value) return;
          if (tx.oncomplete) tx.oncomplete();
        }, 3);
      };
      queueMicrotask(start);
      return tx;
    },
  };
  return db;
}

function makeLinkSandbox(mockIDB) {
  const idb = mockIDB || makeFakeIDB();
  const indexedDB = {
    open() {
      const req = { result: null, onupgradeneeded: null, onsuccess: null, onerror: null, onblocked: null };
      setTimeout(() => {
        req.result = idb;
        if (req.onsuccess) req.onsuccess();
      }, 1);
      return req;
    },
  };
  class FakeBroadcastChannel {
    constructor(name) { this.name = name; this.onmessage = null; }
    postMessage() {}
    close() {}
  }
  const workers = [];
  class FakeWorker {
    constructor(url) { this.url = url; this.onmessage = null; this.onerror = null; workers.push(this); }
    postMessage(message) { this.lastMessage = message; }
    terminate() {}
  }
  const sockets = [];
  class FakeWebSocket {
    constructor(url) { this.url = url; this.readyState = 1; sockets.push(this); }
    send(data) { this.sent = this.sent || []; this.sent.push(data); }
    close() { this.readyState = 3; }
  }
  const navigator = {
    locks: {
      request(name, opts, body) {
        const result = Promise.resolve().then(body);
        return result;
      },
    },
  };
  const window = {
    location: { protocol: 'http:', host: 'localhost', href: 'http://localhost/' },
    BroadcastChannel: FakeBroadcastChannel,
    Worker: FakeWorker,
    WebSocket: FakeWebSocket,
    navigator,
    indexedDB,
    setTimeout,
    clearTimeout,
  };
  const api = new Function(
    'window', 'navigator', 'indexedDB', 'BroadcastChannel', 'Worker', 'WebSocket', 'location', 'setTimeout', 'clearTimeout',
    linkSrc + '\nreturn window.WebUIABILink;'
  )(window, navigator, indexedDB, FakeBroadcastChannel, FakeWorker, FakeWebSocket, window.location, setTimeout, clearTimeout);
  return { api, idb, workers, sockets, navigator };
}

{
  const link = makeLinkSandbox();
  const received = [];
  link.api.join('room-a', 5, (channel, bytes) => received.push({ channel, bytes }));
  await tick(5);
  const socket = link.sockets[0];
  check('link: leader opened one /ws socket', !!socket, 'sockets=' + link.sockets.length);
  if (socket) {
    const header = new Uint8Array(16);
    header[0] = 2;
    const big = new Uint8Array(16 + 2 * 1024 * 1024);
    big.set(header, 0);
    socket.onmessage({ data: big.buffer });
    check('link: a 2 MiB inbound WUI2 frame is refused before the sink', received.length === 0, 'sink calls=' + received.length);
    const small = new Uint8Array(20);
    small.set(header, 0);
    small[16] = 1; small[17] = 2; small[18] = 3; small[19] = 4;
    socket.onmessage({ data: small.buffer });
    check('link: a small inbound WUI2 frame still reaches the sink', received.length === 1 && received[0].channel === 9, JSON.stringify(received.map((r) => r.channel)));

    // L4: onBlobReply — put needs written === size, trim is ok without a size
    const blobReplies = [];
    link.api.blobPut(7, 'blob-a', new Uint8Array([1, 2]), (channel, bytes) => blobReplies.push(Array.from(bytes)));
    const worker = link.workers[0];
    check('link: blobPut posts a put to the worker', !!worker && worker.lastMessage && worker.lastMessage.t === 'put');
    worker.onmessage({ data: { t: 'put', request: 7, size: 2, written: -1 } });
    check('link: a put reply with written -1 is reported ok=0', blobReplies.length === 1 && blobReplies[0][4] === 0, JSON.stringify(blobReplies));
    link.api.blobPut(8, 'blob-a', new Uint8Array([1, 2]), (channel, bytes) => blobReplies.push(Array.from(bytes)));
    worker.onmessage({ data: { t: 'put', request: 8, size: 2, written: 2 } });
    check('link: a put reply with written === size is reported ok=1', blobReplies.length === 2 && blobReplies[1][4] === 1, JSON.stringify(blobReplies));
    link.api.blobTrim(1000, (channel, bytes) => blobReplies.push(Array.from(bytes)));
    const trimRequest = worker.lastMessage.request;
    worker.onmessage({ data: { t: 'trim', request: trimRequest, evicted: 0, total: 0, over: false } });
    check('link: a trim reply without a size is reported ok=1', blobReplies.length === 3 && blobReplies[2][4] === 1, JSON.stringify(blobReplies));
  }
}

// ---------- F. M4 byte log: requeue on failed transaction + prune + drain delete ----------
{
  const idb = makeFakeIDB();
  const link = makeLinkSandbox(idb);
  idb.failWrites = 1;
  link.api.logAppend(1, 3, new Uint8Array([9, 9]));
  check('link: logAppend queues a record', link.api.stats().logPending === 1, JSON.stringify(link.api.stats()));
  await tick(700);
  check('link: a failed transaction requeues the batch instead of dropping it', link.api.stats().logPending === 1 && idb.data.size === 0, JSON.stringify({ stats: link.api.stats(), rows: idb.data.size }));
  await tick(1100);
  check('link: the requeued batch lands on the retry', idb.data.size === 1, 'rows=' + idb.data.size);

  // cap: 512 rows max; append 520 more records and flush
  for (let i = 0; i < 520; i++) {
    link.api.logAppend(i + 10, 3, new Uint8Array([i & 255]));
  }
  await tick(700);
  await tick(60);
  check('link: the byte log is capped at LOG_MAX_ROWS (512) with oldest eviction', idb.data.size <= 512 && idb.data.size > 0, 'rows=' + idb.data.size);
  const beforeDrain = idb.data.size;

  // drain on connect deletes rows it hands to the socket
  const link2 = makeLinkSandbox(idb);
  link2.api.join('room-drain', 9, () => {});
  await tick(5);
  const drainSocket = link2.sockets[0];
  if (drainSocket) drainSocket.onopen();
  await tick(40);
  check('link: drainLog deletes rows after handing them to an open socket', idb.data.size === 0 && beforeDrain > 0, JSON.stringify({ before: beforeDrain, after: idb.data.size }));
}

// ---------- E. worker: M3 error reply, L5 atomic put + index rebuild ----------
function makeOpfs(options = {}) {
  const files = new Map();
  const mtimes = new Map();
  const root = {
    files,
    mtimes,
    failWrite: false,
    failMove: false,
    rejectAccess: false,
    getFileHandle(name, opts) {
      if (!files.has(name) && !(opts && opts.create)) {
        return Promise.reject(Object.assign(new Error('not found'), { name: 'NotFoundError' }));
      }
      if (!files.has(name)) files.set(name, new Uint8Array(0));
      return Promise.resolve(makeFileHandle(root, name));
    },
    removeEntry(name) {
      if (!files.has(name)) return Promise.reject(Object.assign(new Error('not found'), { name: 'NotFoundError' }));
      files.delete(name);
      return Promise.resolve();
    },
    values() {
      const names = Array.from(files.keys());
      let index = 0;
      return {
        next() {
          if (index >= names.length) return Promise.resolve({ done: true });
          const name = names[index++];
          return Promise.resolve({
            done: false,
            value: {
              name,
              getFile() {
                const bytes = files.get(name) || new Uint8Array(0);
                return Promise.resolve({ size: bytes.length, lastModified: mtimes.get(name) || 0, arrayBuffer: () => Promise.resolve(bytes.slice().buffer) });
              },
            },
          });
        },
      };
    },
  };
  return root;
}
function makeFileHandle(root, name) {
  const handle = {
    name,
    getFile() {
      const bytes = root.files.get(name) || new Uint8Array(0);
      return Promise.resolve({ size: bytes.length, lastModified: root.mtimes.get(name) || 0, arrayBuffer: () => Promise.resolve(bytes.slice().buffer) });
    },
    createSyncAccessHandle() {
      if (root.rejectAccess) { return Promise.reject(Object.assign(new Error('denied'), { name: 'NoModificationAllowedError' })); }
      return Promise.resolve({
        write(view) {
          if (root.failWrite) throw Object.assign(new Error('quota'), { name: 'QuotaExceededError' });
          root.files.set(name, new Uint8Array(view));
          return view.length;
        },
        truncate() { root.files.set(name, new Uint8Array(0)); },
        flush() {},
        close() {},
      });
    },
    move(newName) {
      if (root.failMove) return Promise.reject(new Error('move failed'));
      if (!root.files.has(name)) return Promise.reject(new Error('not found'));
      const bytes = root.files.get(name);
      root.files.delete(name);
      root.files.set(newName, bytes);
      return Promise.resolve();
    },
  };
  return handle;
}
function makeWorker(root) {
  const posted = [];
  const self = { postMessage: (value) => posted.push(value) };
  const navigator = root === null
    ? { storage: { getDirectory: () => Promise.reject(Object.assign(new Error('OPFS denied'), { name: 'SecurityError' })) } }
    : {
      storage: { getDirectory: () => Promise.resolve(root) },
      locks: { request: (n, o, body) => Promise.resolve().then(body) },
    };
  new Function(
    'self', 'navigator', 'performance', 'fetch', 'WebAssembly', 'TextEncoder', 'TextDecoder', 'setTimeout', 'clearTimeout',
    workerSrc
  )(self, navigator, { now: () => 1 }, () => Promise.reject(new Error('no fetch')), {}, TextEncoder, TextDecoder, setTimeout, clearTimeout);
  return { self, posted, send(data) { return self.onmessage({ data }); } };
}
{
  // rejected OPFS put posts an error reply (M3)
  const rejected = makeWorker(null);
  rejected.send({ t: 'put', request: 7, id: 'blob-a', bytes: new Uint8Array(8).buffer, size: 8 });
  await tick(20);
  const reply = rejected.posted.find((m) => m.request === 7);
  check('worker: a rejected OPFS put posts a {t:error} reply', !!reply && reply.t === 'error' && String(reply.error).includes('SecurityError'), JSON.stringify(rejected.posted));

  // atomic put: temp file then move; no temp remains; prior blob survives a failed write
  const root = makeOpfs();
  root.files.set('keep.bin', new Uint8Array([1, 2, 3]));
  root.files.set('old.bin', new Uint8Array(100));
  const worker = makeWorker(root);
  worker.send({ t: 'stats', request: 1 });
  await tick(20);
  const stats0 = worker.posted.find((m) => m.request === 1);
  check('worker: stats rebuilds the index from root.values()', !!stats0 && stats0.t === 'stats' && stats0.entries === 2 && stats0.total === 103, JSON.stringify(stats0));

  worker.send({ t: 'put', request: 2, id: 'keep', bytes: new Uint8Array([9, 9, 9, 9]).buffer, size: 4 });
  await tick(30);
  const putReply = worker.posted.find((m) => m.request === 2);
  check('worker: put writes a temp then moves it into place', !!putReply && putReply.t === 'put' && putReply.written === 4 && root.files.has('keep.bin') && !root.files.has('keep.bin.tmp'), JSON.stringify({ putReply, files: Array.from(root.files.keys()) }));
  check('worker: the moved blob holds the new bytes', Array.from(root.files.get('keep.bin') || []).join(',') === '9,9,9,9');

  root.failWrite = true;
  worker.send({ t: 'put', request: 3, id: 'keep', bytes: new Uint8Array([7, 7]).buffer, size: 2 });
  await tick(30);
  const failedPut = worker.posted.find((m) => m.request === 3);
  check('worker: a failed write reports written -1 and preserves the prior blob', !!failedPut && failedPut.written === -1 && Array.from(root.files.get('keep.bin') || []).join(',') === '9,9,9,9', JSON.stringify({ failedPut, bytes: Array.from(root.files.get('keep.bin') || []) }));
  root.failWrite = false;

  // trim stops at the budget and keeps the just-written entry
  worker.send({ t: 'trim', request: 4, budget: 10 });
  await tick(20);
  const trimReply = worker.posted.find((m) => m.request === 4);
  check('worker: trim applies an over-budget eviction and stops at the budget', !!trimReply && trimReply.t === 'trim' && trimReply.evicted >= 1 && trimReply.total <= 10, JSON.stringify(trimReply));

  // F3: rebuild stamps `at` from file.lastModified (not root.values() order), so
  // trim evicts the oldest-touched blob; orphan *.bin.tmp files are reclaimed.
  const ordered = makeOpfs();
  ordered.files.set('newer.bin', new Uint8Array(8));
  ordered.mtimes.set('newer.bin', 5000);
  ordered.files.set('older.bin', new Uint8Array(8));
  ordered.mtimes.set('older.bin', 1000);
  ordered.files.set('orphan.bin.tmp', new Uint8Array(4));
  const reloaded = makeWorker(ordered);
  reloaded.send({ t: 'stats', request: 11 });
  await tick(30);
  const statsF3 = reloaded.posted.find((m) => m.request === 11);
  const atOf = (id) => {
    const row = statsF3 && statsF3.ids ? statsF3.ids.find((r) => r.id === id) : null;
    return row ? row.at : null;
  };
  check('F3: rebuild stamps entries from file.lastModified', !!statsF3 && atOf('newer') === 5000 && atOf('older') === 1000, JSON.stringify(statsF3));
  check('F3: rebuild deletes orphan .bin.tmp files', !ordered.files.has('orphan.bin.tmp'), JSON.stringify(Array.from(ordered.files.keys())));
  reloaded.send({ t: 'trim', request: 12, budget: 10 });
  await tick(30);
  const trimF3 = reloaded.posted.find((m) => m.request === 12);
  check('F3: trim evicts the oldest-touched blob, not directory order', !!trimF3 && trimF3.evicted === 1 && !ordered.files.has('older.bin') && ordered.files.has('newer.bin'), JSON.stringify({ trimF3, files: Array.from(ordered.files.keys()) }));
  reloaded.send({ t: 'put', request: 13, id: 'fresh', bytes: new Uint8Array(8).buffer, size: 8 });
  await tick(40);
  const putF3 = reloaded.posted.find((m) => m.request === 13);
  check('F3: a put after rebuild is stamped newer than every rebuilt entry',
    !!putF3 && putF3.written === 8 && ordered.files.has('fresh.bin') && !ordered.files.has('newer.bin'),
    JSON.stringify({ putF3, files: Array.from(ordered.files.keys()) }));

  // F3: a put whose createSyncAccessHandle rejects posts an error reply, removes
  // the temp file and preserves the prior blob.
  const denyRoot = makeOpfs();
  denyRoot.files.set('keep.bin', new Uint8Array([1, 2, 3]));
  denyRoot.rejectAccess = true;
  const denyWorker = makeWorker(denyRoot);
  denyWorker.send({ t: 'put', request: 21, id: 'keep', bytes: new Uint8Array(5).buffer, size: 5 });
  await tick(30);
  const denyReply = denyWorker.posted.find((m) => m.request === 21);
  check('F3: a rejected access handle posts an error reply and removes the temp file',
    !!denyReply && denyReply.t === 'error' && !denyRoot.files.has('keep.bin.tmp') && Array.from(denyRoot.files.get('keep.bin') || []).join(',') === '1,2,3',
    JSON.stringify({ denyReply, files: Array.from(denyRoot.files.keys()) }));
}

// ---------- A3/B/C. islands.js caps + pointer guards + decoder parity ----------
{
  const islandPreamble = `
    var ISLAND_MEMORY_CEILING = 67108864;
    var ISLAND_MEMORY_STEP = 262144;
    var ISLAND_INBOUND_BINARY_CAP = 1048576;
    var islandHostStats = { domApply: 0, domRefused: 0, pumpDrained: 0, traps: 0, recoveries: 0, memoryGrows: 0 };
    var islandModules = {};
    var _islandLogger = { warn: function (m) { warnLogs.push(m); }, debug: function () {} };
    var warnLogs = [];
    var deliverCalls = 0;
    var budgetCalls = 0;
    function islandStateModule(mod, state) { mod.state = state; }
    function _islandLog(msg) { logs.push(msg); }
    var logs = [];
    function islandRuntimeTrap() { return false; }
    function islandBudgetExceeded(mod) { budgetCalls++; mod.dead = true; }
    function recoverThen(mod) { mod.recovered = true; }
    function kernelLiveRegions() { return true; }
    function kernelStart() {}
    function deliverBinaryToKernelsProbe() { deliverCalls++; return 0; }
    function dispatchBinaryEvent() {}
    function readWUI2Header(bytes) { return { lane: 0, msgKind: 0, flags: 0, roomID: 0, seq: 0, peerID: 0, payload: bytes.subarray(16) }; }
  `;
  const names = ['islandMemoryBytes', 'islandRange', 'islandEnsureCapacity', 'islandOverCeiling', 'islandInvoke', 'islandLinkSink', 'deliverBinaryToKernels', 'handleBinaryFrame'];
  const body = names.map((name) => extractFunction(islandsSrc, name)).join('\n');
  // handleBinaryFrame references deliverBinaryToKernels itself; the real one is extracted.
  const factory = new Function(islandPreamble + '\n' + body + '\nreturn { islandModules, warnLogs, islandRange, islandEnsureCapacity, islandOverCeiling, islandInvoke, islandLinkSink, deliverBinaryToKernels, handleBinaryFrame };');
  const doors = factory();

  const memory = {
    buffer: new ArrayBuffer(262144),
    grow(pages) {
      const next = new ArrayBuffer(this.buffer.byteLength + pages * 65536);
      new Uint8Array(next).set(new Uint8Array(this.buffer));
      this.buffer = next;
      return pages;
    },
  };
  let allocCalls = 0;
  let frees = 0;
  const mod = {
    name: 'probe',
    dead: false,
    poisoned: false,
    memory,
    exports: {
      memory,
      webui_alloc: (n) => { allocCalls++; return 1024; },
      webui_free: () => { frees++; return 0; },
      webui_event: () => 1,
    },
  };
  const sink = doors.islandLinkSink(mod);
  const bigResult = sink(9, new Uint8Array(2 * 1024 * 1024));
  check('islands: islandLinkSink refuses a 2 MiB payload with zero webui_alloc calls', bigResult === 0 && allocCalls === 0, JSON.stringify({ bigResult, allocCalls }));

  const okResult = sink(9, new Uint8Array(16));
  check('islands: islandLinkSink delivers a small payload through webui_alloc + event', okResult === 1 && allocCalls === 1, JSON.stringify({ okResult, allocCalls }));

  // F1: the 1 MiB cap is channel-9 only; local 10/11/12 replies are bounded by
  // ISLAND_MEMORY_CEILING, so a 1.5 MiB reply still reaches webui_event.
  const capFrame = new Uint8Array(1572864);
  const capRefused = sink(9, capFrame);
  check('F1: islandLinkSink still refuses a 1.5 MiB channel-9 frame before any alloc', capRefused === 0 && allocCalls === 1, JSON.stringify({ capRefused, allocCalls }));
  const channelResults = [10, 11, 12].map((channel) => sink(channel, capFrame));
  check('F1: islandLinkSink delivers a 1.5 MiB local reply on channels 10/11/12', channelResults.every((r) => r === 1), JSON.stringify({ channelResults, allocCalls }));
  const overCeilingLocal = sink(11, new Uint8Array(67108865));
  check('F1: islandLinkSink still refuses a local payload over the 64 MiB ceiling', overCeilingLocal === 0 && allocCalls === 4, JSON.stringify({ overCeilingLocal, allocCalls }));

  // over-ceiling module: refused before webui_alloc
  const huge = { buffer: new ArrayBuffer(67108864 + 65536), grow() { return 0; } };
  let hugeAlloc = 0;
  const overMod = {
    name: 'over', dead: false, poisoned: false, memory: huge,
    exports: { memory: huge, webui_alloc: () => { hugeAlloc++; return 1024; }, webui_free: () => 0, webui_event: () => 1 },
  };
  const overSink = doors.islandLinkSink(overMod);
  const overResult = overSink(9, new Uint8Array(8));
  check('islands: islandLinkSink calls islandOverCeiling before webui_alloc and refuses', overResult === 0 && hugeAlloc === 0, JSON.stringify({ overResult, hugeAlloc }));
  const overLocal = overSink(11, new Uint8Array(8));
  check('F1: islandLinkSink still checks islandOverCeiling on a local channel reply', overLocal === 0 && hugeAlloc === 0, JSON.stringify({ overLocal, hugeAlloc }));

  // deliverBinaryToKernels refuses an over-cap frame before any alloc
  let kernelAlloc = 0;
  const kernelMod = {
    name: 'k', kernel: true, dead: false, poisoned: false,
    regions: [{ isConnected: true, getAttribute: () => 'mounted' }],
    memory: { buffer: new ArrayBuffer(262144), grow: () => 0 },
    exports: { memory: { buffer: new ArrayBuffer(262144), grow: () => 0 }, webui_alloc: () => { kernelAlloc++; return 1024; }, webui_free: () => 0, webui_event: () => 1 },
  };
  doors.islandModules.k = kernelMod;
  const bigFrame = new Uint8Array(2 * 1024 * 1024);
  bigFrame[0] = 2;
  check('islands: deliverBinaryToKernels refuses an over-cap frame (no alloc)', doors.deliverBinaryToKernels(bigFrame) === 0 && kernelAlloc === 0, 'kernelAlloc=' + kernelAlloc);
  doors.islandModules = {};

  // handleBinaryFrame cap
  doors.handleBinaryFrame(new Uint8Array(2 * 1024 * 1024));
  check('islands: handleBinaryFrame refuses an over-cap frame with a warn', doors.warnLogs.some((m) => m.includes('host budget')));

  // L1 pointer guards
  const mem = { buffer: new ArrayBuffer(65536) };
  check('islands: islandRange refuses negative and zero pointers', !doors.islandRange(mem, -1, 16) && !doors.islandRange(mem, -2147483648, 16) && !doors.islandRange(mem, 0, 16));
  check('islands: islandRange refuses a length past the buffer and accepts a valid range', !doors.islandRange(mem, 65000, 1000) && doors.islandRange(mem, 16, 16));
  check('islands: islandEnsureCapacity is false when the module exports no memory', doors.islandEnsureCapacity({ exports: {} }, 1024) === false && doors.islandEnsureCapacity({ exports: { memory: null } }, 1024) === false);
}

// G. F2: islandRegionRoots scopes only mounted regions
{
  const body = extractFunction(islandsSrc, 'islandRegionRoots');
  const mk = (name, state) => ({
    isConnected: true,
    getAttribute: (n) => (n === 'data-webui-island' ? name : (n === 'data-webui-island-state' ? state : null)),
  });
  const mounted = mk('probe', 'mounted');
  const unmapped = mk('probe', 'unmapped');
  const foreign = mk('other', 'mounted');
  const doc = { querySelectorAll: () => [mounted, unmapped, foreign] };
  const islandRegionRoots = new Function('document', body + '\nreturn islandRegionRoots;')(doc);
  const listed = islandRegionRoots({ names: ['probe'] });
  check('F2: islandRegionRoots keeps only mounted regions in scope', listed.length === 1 && listed[0] === mounted, 'roots=' + listed.length);
  check('F2: islandRegionRoots drops a region for a name the module does not own', islandRegionRoots({ names: ['missing'] }).length === 0);
  const live = mk('probe', 'mounted');
  const dead = mk('probe', 'unmapped');
  const kernelRoots = islandRegionRoots({ regions: [live, dead] });
  check('F2: islandRegionRoots drops an unmapped kernel region', kernelRoots.length === 1 && kernelRoots[0] === live, 'roots=' + kernelRoots.length);
}

// decoder parity: extract decodeBinaryOps + the name grammars from the working tree
{
  const helpers = ['readU16LE', 'readU32LE'].map((name) => {
    const m = bootSrc.match(new RegExp('function ' + name + '\\([^)]*\\)\\s*\\{[\\s\\S]*?\\n\\s*\\}'));
    return m ? m[0] : '';
  }).filter(Boolean).join('\n');
  const decodeSrc = patcherSrc.slice(patcherSrc.indexOf('function decodeBinaryOps(bytes)'), patcherSrc.indexOf('function applyBinaryOps(bytes, scope)'));
  const validators = ['attrNameValid', 'styleNameValid'].map((name) => extractFunction(patcherSrc, name)).join('\n');
  const decodeBinaryOps = new Function(helpers + '\n' + validators + '\n' + decodeSrc + '\nreturn decodeBinaryOps;')();
  const TE = new TextEncoder();
  const u16 = (n) => [n & 255, (n >> 8) & 255];
  const u32 = (n) => [n & 255, (n >> 8) & 255, (n >> 16) & 255, (n >>> 24) & 255];
  const str16 = (s) => { const b = [...TE.encode(s)]; return [...u16(b.length), ...b]; };
  const str32 = (s) => { const b = [...TE.encode(s)]; return [...u32(b.length), ...b]; };
  const id16 = (s) => str16(s);
  const frame = (v, opBytes, count = 1) => new Uint8Array([v, count & 255, (count >> 8) & 255, ...opBytes]);

  check('decoder: setAttr empty name is refused', decodeBinaryOps(frame(1, [5, ...id16('el'), ...str16(''), ...str32('v')])) === null);
  check('decoder: setAttr whitespace name is refused', decodeBinaryOps(frame(1, [5, ...id16('el'), ...str16('a b'), ...str32('v')])) === null);
  check('decoder: removeAttr whitespace name is refused', decodeBinaryOps(frame(1, [6, ...id16('el'), ...str16('a b')])) === null);
  check('decoder: setStyle empty name is refused', decodeBinaryOps(frame(1, [7, ...id16('el'), ...str16(''), ...str32('red')])) === null);
  check('decoder: setStyle bare hyphen name is refused', decodeBinaryOps(frame(1, [7, ...id16('el'), ...str16('--'), ...str32('1')])) === null);
  check('decoder: valid attr/style names still decode', Array.isArray(decodeBinaryOps(frame(1, [5, ...id16('el'), ...str16('data-x'), ...str32('v')]))) && Array.isArray(decodeBinaryOps(frame(1, [7, ...id16('el'), ...str16('-webkit-transform'), ...str32('none')]))));
  check('decoder: toggleClass force 3 refused (L2)', decodeBinaryOps(frame(1, [8, ...id16('el'), ...str16('c'), 3])) === null);
  check('decoder: 400-byte id refused (L2 bytes not chars)', decodeBinaryOps(frame(1, [11, ...id16('é'.repeat(200))])) === null);
  check('decoder: invalid utf-8 refused (L2 fatal)', decodeBinaryOps(frame(1, [3, ...id16('el'), ...u32(2), 0xff, 0xfe])) === null);
  const big = frame(1, [3, ...id16('el'), ...str32('a'.repeat(1048576))]);
  check('decoder: frame over 1 MiB refused (L2 total cap)', big.length > 1048576 && decodeBinaryOps(big) === null, 'len=' + big.length);
  check('decoder: version 2 frame refused', decodeBinaryOps(frame(2, [11, ...id16('el')])) === null);
  check('decoder: op 12 in a v1 frame refused', decodeBinaryOps(frame(1, [12, ...id16('el'), ...u32(0), ...u32(1), 0])) === null);
}

// ---------- D. M5 artifact memory maximum ----------
{
  const dir = join(ROOT, '.build/out/Products/Release-webassembly-wasm32');
  if (!existsSync(dir)) {
    console.log('    SKIP artifacts (not built)');
  } else {
    const wasms = readdirSync(dir).filter((f) => f.endsWith('.wasm')).sort();
    const results = [];
    for (const file of wasms) {
      const buf = readFileSync(join(dir, file));
      const uleb = (at) => {
        let result = 0; let shift = 0; let pos = at;
        for (;;) { const b = buf[pos++]; result |= (b & 0x7f) << shift; if ((b & 0x80) === 0) break; shift += 7; }
        return { value: result >>> 0, next: pos };
      };
      let at = 8;
      let max = null;
      let min = null;
      while (at < buf.length) {
        const id = buf[at++];
        const size = uleb(at); at = size.next;
        const end = at + size.value;
        if (id === 5) {
          const count = uleb(at).value;
          let p = uleb(at).next;
          for (let i = 0; i < count; i++) {
            const flags = buf[p++];
            const mn = uleb(p); p = mn.next;
            min = mn.value;
            if (flags & 0x01) { const mx = uleb(p); p = mx.next; max = mx.value; } else { max = null; }
          }
        }
        at = end;
      }
      results.push({ file, min, max });
    }
    check('artifacts: all 9 declare memory min 4 pages and max 1024 pages (64 MiB)',
      results.length === 9 && results.every((r) => r.min === 4 && r.max === 1024),
      JSON.stringify(results));
  }
}

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail === 0 ? 0 : 1);
