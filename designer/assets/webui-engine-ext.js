
window.WebUIEngineExt = (function () {
  'use strict';

  function install(register) {
    if (typeof register !== 'function') { return null; }
    var BEHAVIORS = {};
    var dragItem = null;
    var dndItem = null;
    var dndGroup = '';
    var dndTarget = null;
    var dndLine = null;
    var dndScrollTimer = null;
    var dndScrollEl = null;
    var dndScrollDir = 0;
    var spyQueued = false;
    var timers = [];
    var extensionHost = null;

    function num(v) {
      var t = String(v).replace(/[,\s]/g, '');
      if (!t || isNaN(Number(t))) { return null; }
      return Number(t);
    }

    function toast(text) {
      var el = document.querySelector('[data-webui-toast]');
      if (!el) {
        el = document.createElement('div');
        el.setAttribute('data-webui-toast', '');
        el.setAttribute('role', 'status');
        document.body.appendChild(el);
      }
      el.textContent = text;
      if (el.__webuiTimer) { clearTimeout(el.__webuiTimer); }
      el.__webuiTimer = setTimeout(function () {
        if (el.parentNode) { el.parentNode.removeChild(el); }
      }, 2000);
    }

    function copyText(text) {
      var area = document.createElement('textarea');
      area.value = text;
      area.setAttribute('readonly', '');
      area.style.position = 'fixed';
      area.style.opacity = '0';
      document.body.appendChild(area);
      var copied = false;
      try { area.select(); copied = document.execCommand('copy') !== false; } catch (e) { copied = false; }
      document.body.removeChild(area);
      return copied;
    }

    function relText(ms) {
      var now = Date.now();
      var diff = now - ms;
      if (diff < 0) { diff = 0; }
      var s = Math.floor(diff / 1000);
      if (s < 60) { return '1m'; }
      if (s < 3600) { return Math.floor(s / 60) + 'm'; }
      if (s < 86400) { return Math.floor(s / 3600) + 'h'; }
      var then = new Date(ms);
      var today = new Date(now);
      var days = Math.round((new Date(today.getFullYear(), today.getMonth(), today.getDate()).getTime() -
        new Date(then.getFullYear(), then.getMonth(), then.getDate()).getTime()) / 86400000);
      if (days < 7) { return Math.max(days, 1) + 'd'; }
      var months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      var out = months[then.getMonth()] + ' ' + then.getDate();
      if (then.getFullYear() !== today.getFullYear()) { out += ', ' + String(then.getFullYear()).slice(2); }
      return out;
    }

    function paintRel(el) {
      el.textContent = relText(Number(el.getAttribute('data-reltime')));
    }

    function paintElapsed(el) {
      var s = Math.max(0, Math.floor((Date.now() - Number(el.getAttribute('data-started'))) / 1000));
      var rest = s % 60;
      el.textContent = Math.floor(s / 60) + ':' + (rest < 10 ? '0' : '') + rest;
    }

    function cellText(row, idx) {
      var td = row.cells[idx];
      return td ? td.textContent.replace(/^\s+|\s+$/g, '') : '';
    }

    function sortBy(table, th) {
      var body = table.tBodies[0];
      var head = th.parentNode;
      if (!body || !head) { return; }
      var idx = 0;
      for (var i = 0; i < head.children.length; i++) { if (head.children[i] === th) { idx = i; } }
      var asc = th.getAttribute('aria-sort') !== 'ascending';
      var rows = [];
      for (var r = 0; r < body.rows.length; r++) { rows.push(body.rows[r]); }
      rows.sort(function (a, b) {
        var x = cellText(a, idx);
        var y = cellText(b, idx);
        var nx = num(x);
        var ny = num(y);
        var c = (nx !== null && ny !== null) ? nx - ny : x.localeCompare(y);
        return asc ? c : -c;
      });
      for (var j = 0; j < rows.length; j++) { body.appendChild(rows[j]); }
      for (var k = 0; k < head.children.length; k++) { head.children[k].removeAttribute('aria-sort'); }
      th.setAttribute('aria-sort', asc ? 'ascending' : 'descending');
    }

    function filterRows(table, query) {
      var body = table.tBodies[0];
      if (!body) { return; }
      var q = String(query).toLowerCase();
      for (var i = 0; i < body.rows.length; i++) {
        var row = body.rows[i];
        row.hidden = !!q && row.textContent.toLowerCase().indexOf(q) === -1;
      }
    }

    function spy() {
      var hosts = document.querySelectorAll('[data-scrollspy]');
      for (var i = 0; i < hosts.length; i++) {
        var sections = hosts[i].querySelectorAll('section[id]');
        var best = null;
        for (var j = 0; j < sections.length; j++) {
          if (sections[j].getBoundingClientRect().top <= 120) { best = sections[j]; }
          else { break; }
        }
        if (!best && sections.length) { best = sections[0]; }
        var links = document.querySelectorAll('a[href^="#"]');
        for (var k = 0; k < links.length; k++) {
          if (best && links[k].getAttribute('href') === '#' + best.id) {
            links[k].setAttribute('aria-current', 'true');
          } else if (links[k].hasAttribute('aria-current')) {
            links[k].removeAttribute('aria-current');
          }
        }
      }
    }

    function unreachable(el) {
      if (typeof el.checkVisibility === 'function') {
        return !el.checkVisibility({ visibilityProperty: true, contentVisibilityAuto: true });
      }
      if (el.hidden) { return true; }
      if (el.getClientRects && el.getClientRects().length === 0) { return true; }
      var view = el.ownerDocument && el.ownerDocument.defaultView;
      var style = view && view.getComputedStyle ? view.getComputedStyle(el) : null;
      return !!style && (style.display === 'none' || style.visibility === 'hidden');
    }

    function rovingCandidates(el) {
      var list = el.querySelectorAll('button, [href], input, select, textarea, [tabindex]');
      var out = [];
      for (var i = 0; i < list.length; i++) { if (!list[i].disabled) { out.push(list[i]); } }
      return out;
    }

    function rovingKids(el) {
      var all = rovingCandidates(el);
      var out = [];
      for (var j = 0; j < all.length; j++) { if (!unreachable(all[j])) { out.push(all[j]); } }
      return out.length ? out : all;
    }

    function markRoving(kids, active) {
      for (var i = 0; i < kids.length; i++) { kids[i].setAttribute('tabindex', kids[i] === active ? '0' : '-1'); }
    }

    var uploadTray = null;

    function liveEngine() {
      var api = window.WebUIEngine;
      if (!api || typeof api._getInstance !== 'function') { return null; }
      return api._getInstance();
    }

    function uploadToken() {
      var live = liveEngine();
      return live && live.config ? live.config.renderToken : null;
    }

    function sendTyped(el, name, data) {
      var id = el.getAttribute('data-component-id');
      var live = liveEngine();
      if (!id || !live || !live.wsClient || typeof live.wsClient.send !== 'function') { return; }
      var frame = { type: 'event', component: id, event: name, data: data };
      var token = uploadToken();
      if (token) { frame.token = token; }
      live.wsClient.send(frame);
    }

    function trayRoot() {
      if (uploadTray && uploadTray.parentNode) { return uploadTray; }
      uploadTray = document.querySelector('[data-webui-upload-tray]');
      if (uploadTray) { return uploadTray; }
      uploadTray = document.createElement('div');
      uploadTray.className = 'upload-tray';
      uploadTray.setAttribute('data-webui-upload-tray', '');
      uploadTray.setAttribute('role', 'status');
      uploadTray.setAttribute('aria-live', 'polite');
      document.body.appendChild(uploadTray);
      return uploadTray;
    }

    function trayRow(name) {
      var row = document.createElement('div');
      row.className = 'upload-tray__row';
      row.setAttribute('data-webui-upload-state', 'uploading');
      var label = document.createElement('span');
      label.className = 'upload-tray__name';
      label.textContent = name;
      var status = document.createElement('span');
      status.className = 'upload-tray__status';
      status.textContent = 'uploading\u2026';
      var cancel = document.createElement('button');
      cancel.type = 'button';
      cancel.className = 'upload-tray__cancel';
      cancel.textContent = 'Cancel';
      var track = document.createElement('div');
      track.className = 'upload-tray__track';
      var bar = document.createElement('div');
      bar.className = 'upload-tray__bar';
      track.appendChild(bar);
      row.appendChild(label);
      row.appendChild(status);
      row.appendChild(cancel);
      row.appendChild(track);
      trayRoot().appendChild(row);
      return { row: row, status: status, bar: bar, cancel: cancel };
    }

    function traySettle(entry, state, text, percent) {
      entry.row.setAttribute('data-webui-upload-state', state);
      entry.status.textContent = text;
      if (percent !== undefined) { entry.bar.style.width = percent + '%'; }
      if (state !== 'uploading' && entry.cancel.parentNode) {
        entry.cancel.parentNode.removeChild(entry.cancel);
      }
    }

    var uploadCounter = 0;

    function uploadName(el, name) {
      var template = el.getAttribute('data-upload-name-template');
      if (!template) { return name; }
      var dot = name.lastIndexOf('.');
      var stem = dot > 0 ? name.slice(0, dot) : name;
      var ext = dot > 0 ? name.slice(dot + 1) : '';
      var seq = null;
      var out = template.replace(/\{([a-z]+)\}/g, function (whole, token) {
        if (token === 'name') { return stem; }
        if (token === 'ext') { return ext; }
        if (token === 'ts') { return String(Date.now()); }
        if (token === 'seq') {
          if (seq === null) { uploadCounter += 1; seq = uploadCounter; }
          return String(seq);
        }
        return whole;
      });
      return out || name;
    }

    function uploadFile(el, file) {
      if (el.getAttribute('data-upload-chunk')) { uploadChunked(el, file); return; }
      var route = el.getAttribute('data-upload-to') || '/upload';
      var into = el.getAttribute('data-upload-into') || '';
      var name = uploadName(el, file.name || 'file');
      var path = into ? into + '/' + name : name;
      var entry = trayRow(name);
      var xhr = new XMLHttpRequest();
      entry.cancel.addEventListener('click', function () {
        try { xhr.abort(); } catch (e) { }
      });
      xhr.open('POST', route, true);
      try { xhr.setRequestHeader('X-Upload-Name', name); } catch (e) { }
      xhr.setRequestHeader('X-Upload-Path', path);
      var token = uploadToken();
      if (token) { xhr.setRequestHeader('X-Render-Token', token); }
      xhr.upload.onprogress = function (event) {
        if (!event.lengthComputable || !event.total) { return; }
        entry.bar.style.width = Math.round((event.loaded / event.total) * 100) + '%';
      };
      xhr.onload = function () {
        var answer = null;
        try { answer = JSON.parse(xhr.responseText); } catch (e) { answer = null; }
        if (xhr.status >= 200 && xhr.status < 300 && answer && answer.ok === true) {
          var landed = String(answer.path || path);
          traySettle(entry, 'done', landed + ' \u00b7 ' + String(answer.bytes) + ' bytes', 100);
          sendTyped(el, 'upload-complete', {
            name: String(answer.name || name),
            path: landed,
            bytes: String(answer.bytes)
          });
          return;
        }
        var message = answer && answer.error ? String(answer.error) : String(xhr.responseText || '').replace(/^\s+|\s+$/g, '');
        if (!message) { message = 'HTTP ' + xhr.status; }
        traySettle(entry, 'error', message);
      };
      xhr.onerror = function () { traySettle(entry, 'error', 'network error'); };
      xhr.onabort = function () { traySettle(entry, 'cancelled', 'cancelled', 0); };
      xhr.send(file);
    }

    function uploadEntry(el, entry) {
      if (entry.isFile) {
        entry.file(function (file) { uploadFile(el, file); });
        return;
      }
      if (!entry.isDirectory || !entry.createReader) { return; }
      var reader = entry.createReader();
      var readBatch = function () {
        reader.readEntries(function (batch) {
          if (!batch || !batch.length) { return; }
          for (var i = 0; i < batch.length; i++) { uploadEntry(el, batch[i]); }
          readBatch();
        });
      };
      readBatch();
    }

    BEHAVIORS['data-upload-into'] = function (el) {
      var input = el.querySelector('input[type=file]');
      function pick() {
        if (input) { try { input.click(); } catch (e) { } }
      }
      function controlHit(target) {
        if (!target || !target.closest) { return null; }
        return target.closest('button, a, input, textarea, select, [role=button], [contenteditable], [data-no-upload-pick]');
      }
      el.addEventListener('click', function (event) {
        var hit = controlHit(event.target);
        if (hit && hit !== el) { return; }
        pick();
      });
      el.addEventListener('keydown', function (event) {
        if (event.key !== 'Enter' && event.key !== ' ') { return; }
        var hit = controlHit(event.target);
        if (hit && hit !== el) { return; }
        event.preventDefault();
        pick();
      });
      if (input) {
        input.addEventListener('change', function () {
          var files = input.files || [];
          for (var i = 0; i < files.length; i++) { uploadFile(el, files[i]); }
          input.value = '';
        });
      }
      el.addEventListener('paste', function (event) {
        var data = event.clipboardData;
        if (!data) { return; }
        var files = [];
        if (data.files && data.files.length) {
          for (var i = 0; i < data.files.length; i++) { files.push(data.files[i]); }
        } else if (data.items) {
          for (var j = 0; j < data.items.length; j++) {
            if (data.items[j].kind === 'file' && data.items[j].getAsFile) { files.push(data.items[j].getAsFile()); }
          }
        }
        var hasText = false;
        var kinds = data.types || [];
        for (var t = 0; t < kinds.length; t++) {
          if (kinds[t] === 'text/plain') { hasText = true; }
        }
        var started = 0;
        for (var k = 0; k < files.length; k++) {
          if (files[k] && String(files[k].type).indexOf('image/') === 0) { uploadFile(el, files[k]); started++; }
        }
        if (started && !hasText) { event.preventDefault(); }
      });
      var dragDepth = 0;
      function dragNested(node) { return !!node && node !== el && el.contains(node); }
      function clearDrag() { dragDepth = 0; el.removeAttribute('data-upload-active'); }
      function endDrag() {
        if (!el.isConnected) { document.removeEventListener('dragend', endDrag, true); }
        clearDrag();
      }
      el.addEventListener('dragenter', function (event) {
        if (dragNested(event.relatedTarget)) { return; }
        dragDepth++;
        el.setAttribute('data-upload-active', '');
      });
      el.addEventListener('dragleave', function (event) {
        if (dragNested(event.relatedTarget)) { return; }
        dragDepth = dragDepth > 1 ? dragDepth - 1 : 0;
        if (dragDepth === 0) { el.removeAttribute('data-upload-active'); }
      });
      document.addEventListener('dragend', endDrag, true);
      el.addEventListener('dragover', function (event) { event.preventDefault(); });
      el.addEventListener('drop', function (event) {
        clearDrag();
        if (!event.dataTransfer) { return; }
        event.preventDefault();
        var items = event.dataTransfer.items;
        var entries = [];
        if (items) {
          for (var i = 0; i < items.length; i++) {
            var entry = items[i].webkitGetAsEntry ? items[i].webkitGetAsEntry() : null;
            if (entry) { entries.push(entry); }
          }
        }
        if (entries.length) {
          for (var j = 0; j < entries.length; j++) { uploadEntry(el, entries[j]); }
          return;
        }
        var files = event.dataTransfer.files || [];
        for (var k = 0; k < files.length; k++) { uploadFile(el, files[k]); }
      });
    };

    var DEFAULT_CHUNK = 65536;

    function chunkSize(el) {
      var declared = parseInt(el.getAttribute('data-upload-chunk'), 10);
      if (!declared || declared < 1024) { return DEFAULT_CHUNK; }
      return declared > 1048576 ? 1048576 : declared;
    }

    function hashFile(file, onProgress) {
      var K = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
      ];
      var H = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
      var W = new Array(64);
      var block = new Uint8Array(64);
      var fill = 0;
      var total = 0;

      function compress(buf, at) {
        var i, t1, t2, a, b, c, d, e, f, g, h, x, y;
        for (i = 0; i < 16; i++) {
          W[i] = ((buf[at + i * 4] << 24) | (buf[at + i * 4 + 1] << 16) | (buf[at + i * 4 + 2] << 8) | buf[at + i * 4 + 3]) | 0;
        }
        for (i = 16; i < 64; i++) {
          x = W[i - 15]; y = W[i - 2];
          var s0 = ((x >>> 7) | (x << 25)) ^ ((x >>> 18) | (x << 14)) ^ (x >>> 3);
          var s1 = ((y >>> 17) | (y << 15)) ^ ((y >>> 19) | (y << 13)) ^ (y >>> 10);
          W[i] = (W[i - 16] + s0 + W[i - 7] + s1) | 0;
        }
        a = H[0]; b = H[1]; c = H[2]; d = H[3]; e = H[4]; f = H[5]; g = H[6]; h = H[7];
        for (i = 0; i < 64; i++) {
          var S1 = ((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7));
          var ch = (e & f) ^ (~e & g);
          t1 = (h + S1 + ch + K[i] + W[i]) | 0;
          var S0 = ((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10));
          var maj = (a & b) ^ (a & c) ^ (b & c);
          t2 = (S0 + maj) | 0;
          h = g; g = f; f = e; e = (d + t1) | 0;
          d = c; c = b; b = a; a = (t1 + t2) | 0;
        }
        H[0] = (H[0] + a) | 0; H[1] = (H[1] + b) | 0; H[2] = (H[2] + c) | 0; H[3] = (H[3] + d) | 0;
        H[4] = (H[4] + e) | 0; H[5] = (H[5] + f) | 0; H[6] = (H[6] + g) | 0; H[7] = (H[7] + h) | 0;
      }

      function update(bytes) {
        total += bytes.length;
        var i = 0;
        if (fill > 0) {
          while (fill < 64 && i < bytes.length) { block[fill++] = bytes[i++]; }
          if (fill === 64) { compress(block, 0); fill = 0; }
        }
        while (bytes.length - i >= 64) { compress(bytes, i); i += 64; }
        while (i < bytes.length) { block[fill++] = bytes[i++]; }
      }

      function hex() {
        var bits = total * 8;
        var pad = [0x80];
        var rest = total % 64;
        var zeros = (56 - (rest + 1) % 64 + 64) % 64;
        for (var z = 0; z < zeros; z++) { pad.push(0); }
        var high = Math.floor(bits / 4294967296);
        var low = bits >>> 0;
        pad.push((high >>> 24) & 255, (high >>> 16) & 255, (high >>> 8) & 255, high & 255);
        pad.push((low >>> 24) & 255, (low >>> 16) & 255, (low >>> 8) & 255, low & 255);
        update(new Uint8Array(pad));
        var out = '';
        for (var w = 0; w < 8; w++) {
          out += ('00000000' + ((H[w] >>> 0).toString(16))).slice(-8);
        }
        return out;
      }

      var cursor = 0;
      function step() {
        if (cursor >= file.size) { return Promise.resolve(hex()); }
        var end = Math.min(cursor + 1048576, file.size);
        return file.slice(cursor, end).arrayBuffer().then(function (buf) {
          update(new Uint8Array(buf));
          cursor = end;
          if (onProgress) { onProgress(cursor, file.size); }
          return step();
        });
      }
      if (!file.size) { return Promise.resolve(hex()); }
      return step();
    }

    function chunkFailure(res, text) {
      try {
        var parsed = JSON.parse(text);
        if (parsed && parsed.error) { return String(parsed.error); }
      } catch (e) { }
      return res ? 'HTTP ' + res.status : 'network error';
    }

    function sendChunk(base, id, offset, slice) {
      return fetch(base + '/' + id, {
        method: 'PATCH',
        headers: { 'X-Upload-Offset': String(offset), 'Content-Type': 'application/octet-stream' },
        body: slice,
        credentials: 'same-origin'
      }).then(function (res) {
        return res.text().then(function (text) {
          if (!res.ok) { throw new Error(chunkFailure(res, text)); }
          var answer = JSON.parse(text);
          var received = Number(answer.received);
          if (!isFinite(received) || received < 0) { throw new Error('malformed upload answer'); }
          return received;
        });
      });
    }

    function openSession(base, name, file) {
      return fetch(base + '/init', {
        method: 'POST',
        headers: {
          'X-Upload-Name': name,
          'X-Upload-Total-Bytes': String(file.size)
        },
        credentials: 'same-origin'
      }).then(function (res) {
        return res.text().then(function (text) {
          if (!res.ok) { throw new Error(chunkFailure(res, text)); }
          return JSON.parse(text);
        });
      });
    }

    function uploadChunked(el, file) {
      var base = (el.getAttribute('data-upload-to') || '/__upload').replace(/\/+$/, '');
      var size = chunkSize(el);
      var into = el.getAttribute('data-upload-into') || '';
      var name = uploadName(el, file.name || 'file');
      var path = into ? into + '/' + name : name;
      var entry = trayRow(name);
      var pause = document.createElement('button');
      pause.type = 'button';
      pause.className = 'upload-tray__pause';
      pause.textContent = 'Pause';
      entry.row.insertBefore(pause, entry.cancel);
      var state = { paused: false, cancelled: false, wake: null, session: null, received: 0 };

      function settle(kind, text, percent) {
        traySettle(entry, kind, text, percent);
        if (pause.parentNode) { pause.parentNode.removeChild(pause); }
      }

      function waitIfPaused() {
        if (!state.paused || state.cancelled) { return Promise.resolve(); }
        return new Promise(function (resolve) { state.wake = resolve; });
      }

      pause.addEventListener('click', function () {
        state.paused = !state.paused;
        pause.textContent = state.paused ? 'Resume' : 'Pause';
        entry.row.setAttribute('data-webui-upload-paused', state.paused ? '' : 'false');
        if (!state.paused && state.wake) { var wake = state.wake; state.wake = null; wake(); }
      });

      entry.cancel.addEventListener('click', function () {
        state.cancelled = true;
        if (state.wake) { var wake = state.wake; state.wake = null; wake(); }
        if (state.session) {
          fetch(base + '/' + state.session, { method: 'DELETE', credentials: 'same-origin' }).catch(function () { });
        }
        settle('cancelled', 'cancelled', 0);
      });

      function progress(percent) {
        entry.bar.style.width = Math.max(0, Math.min(100, Math.round(percent))) + '%';
      }

      function run() {
        return openSession(base, name, file).then(function (answer) {
          state.session = String(answer.upload);
          state.received = Number(answer.received) || 0;
          var chunk = Number(answer.chunk) || size;
          var total = Number(answer.total) || file.size;
          entry.row.setAttribute('data-webui-upload-id', state.session);

          function next() {
            if (state.cancelled) { return Promise.resolve(null); }
            if (state.received >= total) { return Promise.resolve(true); }
            return waitIfPaused().then(function () {
              if (state.cancelled) { return null; }
              var end = Math.min(state.received + chunk, total);
              var slice = file.slice(state.received, end);
              var offset = state.received;
              var attempts = 0;
              function attempt() {
                return sendChunk(base, state.session, offset, slice).then(function (received) {
                  state.received = received;
                  progress((received / total) * 100);
                  entry.status.textContent = Math.round((received / total) * 100) + '%';
                  return next();
                }).catch(function (error) {
                  attempts += 1;
                  if (state.cancelled) { return null; }
                  if (attempts < 3) {
                    return new Promise(function (resolve) { setTimeout(resolve, 150 * attempts); })
                      .then(attempt);
                  }
                  return openSession(base, name, file).then(function (answer) {
                    var known = Number(answer.received) || 0;
                    if (known > offset) { state.received = known; progress((known / total) * 100); return next(); }
                    throw error;
                  });
                });
              }
              return attempt();
            });
          }

          return next().then(function (done) {
            if (!done || state.cancelled) { return; }
            return hashFile(file, function (read) { progress((read / file.size) * 100); }).then(function (digest) {
              entry.status.textContent = 'verifying\u2026';
              return fetch(base + '/' + state.session + '/complete', {
                method: 'POST',
                headers: { 'X-Upload-SHA256': digest },
                credentials: 'same-origin'
              }).then(function (res) {
                return res.text().then(function (text) {
                  var answer = null;
                  try { answer = JSON.parse(text); } catch (e) { answer = null; }
                  if (res.ok && answer && answer.ok === true) {
                    settle('done', String(answer.name || name) + ' \u00b7 ' + String(answer.bytes) + ' bytes', 100);
                    entry.row.setAttribute('data-webui-upload-sha256', String(answer.sha256));
                    sendTyped(el, 'upload-complete', {
                      name: String(answer.name || name),
                      path: String(answer.path || path),
                      bytes: String(answer.bytes),
                      sha256: String(answer.sha256)
                    });
                    return;
                  }
                  settle('error', chunkFailure(res, text));
                });
              });
            });
          });
        }).catch(function (error) {
          settle('error', String(error && error.message ? error.message : error));
        });
      }

      run();
    }

    function downloadFallback(url, name) {
      var link = document.createElement('a');
      link.href = url;
      link.download = name;
      link.rel = 'noopener';
      document.body.appendChild(link);
      try { link.click(); } finally { document.body.removeChild(link); }
    }

    BEHAVIORS['data-webui-save'] = function (el) {
      function fileName() {
        var suggested = el.getAttribute('data-save-name');
        if (suggested) { return suggested; }
        var source = el.getAttribute('data-save-from') || el.getAttribute('href') || '';
        var cut = source.split('?')[0].split('/');
        return cut[cut.length - 1] || 'download';
      }
      el.addEventListener('click', function (event) {
        var url = el.getAttribute('data-save-from') || el.getAttribute('href') || '';
        if (!url) { return; }
        event.preventDefault();
        var name = fileName();
        var finish = function (state) { el.setAttribute('data-save-state', state); };
        if (!window.showSaveFilePicker) {
          downloadFallback(url, name);
          finish('fallback');
          return;
        }
        var picker;
        try {
          picker = window.showSaveFilePicker({ suggestedName: name });
        } catch (error) {
          downloadFallback(url, name);
          finish('fallback');
          return;
        }
        picker.then(function (handle) {
          return handle.createWritable().then(function (writable) {
            return fetch(url, { credentials: 'same-origin' }).then(function (res) {
              if (!res.ok) {
                return writable.abort().then(function () { throw new Error('HTTP ' + res.status); });
              }
              if (res.body && res.body.pipeTo) { return res.body.pipeTo(writable); }
              return res.arrayBuffer().then(function (buf) {
                return writable.write(buf).then(function () { return writable.close(); });
              });
            });
          });
        }).then(function () {
          finish('saved');
        }).catch(function (error) {
          if (error && error.name === 'AbortError') { finish('cancelled'); return; }
          downloadFallback(url, name);
          finish('fallback');
        });
      });
    };

    BEHAVIORS['data-webui-open'] = function (el) {
      function fallback(zone) {
        var input = zone ? zone.querySelector('input[type=file]') : null;
        el.setAttribute('data-open-state', input ? 'fallback' : 'unavailable');
        if (input) { try { input.click(); } catch (e) { } }
      }
      el.addEventListener('click', function (event) {
        event.preventDefault();
        var selector = el.getAttribute('data-open-into');
        var zone = selector ? document.querySelector(selector) : el.closest('[data-upload-into]');
        if (!window.showOpenFilePicker) { fallback(zone); return; }
        var picker;
        try {
          picker = window.showOpenFilePicker({ multiple: false });
        } catch (error) {
          fallback(zone);
          return;
        }
        picker.then(function (handles) {
          if (!handles || !handles.length) { return null; }
          return handles[0].getFile().then(function (file) {
            el.setAttribute('data-open-state', 'opened');
            if (zone) { uploadFile(zone, file); }
          });
        }).catch(function (error) {
          if (error && error.name === 'AbortError') { el.setAttribute('data-open-state', 'cancelled'); return; }
          fallback(zone);
        });
      });
    };

    BEHAVIORS['data-reorder'] = function (el) {
      function mark() {
        for (var i = 0; i < el.children.length; i++) {
          if (el.children[i].id) { el.children[i].draggable = true; }
        }
      }
      mark();
      el.addEventListener('dragstart', function (e) {
        var item = e.target.closest ? e.target.closest('[id]') : null;
        if (item && item.parentNode === el) { dragItem = item; }
      });
      el.addEventListener('dragend', function () { dragItem = null; });
      el.addEventListener('dragover', function (e) { if (dragItem) { e.preventDefault(); } });
      el.addEventListener('drop', function (e) {
        if (!dragItem) { return; }
        e.preventDefault();
        var over = e.target.closest ? e.target.closest('[id]') : null;
        if (!over || over.parentNode !== el) { over = null; }
        if (over === dragItem) { over = null; }
        if (over) {
          var box = over.getBoundingClientRect();
          el.insertBefore(dragItem, e.clientY > box.top + box.height / 2 ? over.nextSibling : over);
        } else {
          el.appendChild(dragItem);
        }
        dragItem = null;
        mark();
        var ids = [];
        for (var i = 0; i < el.children.length; i++) { if (el.children[i].id) { ids.push(el.children[i].id); } }
        var input = document.getElementById(el.getAttribute('data-reorder') || '');
        if (input) {
          input.value = ids.join(',');
          input.dispatchEvent(new Event('change', { bubbles: true }));
        }
      });
    };

    function dndLineRemove() {
      if (dndLine && dndLine.parentNode) { dndLine.parentNode.removeChild(dndLine); }
      dndLine = null;
    }

    function dndScrollStop() {
      if (dndScrollTimer) { clearInterval(dndScrollTimer); dndScrollTimer = null; }
      dndScrollEl = null;
      dndScrollDir = 0;
    }

    function dndClear() {
      if (dndItem) { dndItem.removeAttribute('data-dragging'); }
      if (dndTarget) { dndTarget.removeAttribute('data-drop-active'); }
      dndLineRemove();
      dndScrollStop();
      dndItem = null;
      dndGroup = '';
      dndTarget = null;
    }

    function dndScrollable(el) {
      var node = el;
      while (node && node !== document.body && node !== document.documentElement) {
        if (node.nodeType === 1) {
          var style = window.getComputedStyle(node);
          var oy = style.overflowY;
          if ((oy === 'auto' || oy === 'scroll' || oy === 'overlay') &&
              node.scrollHeight > node.clientHeight + 1) { return node; }
        }
        node = node.parentNode;
      }
      var sc = document.scrollingElement || document.documentElement;
      if (sc && sc.scrollHeight > sc.clientHeight + 1) { return sc; }
      return null;
    }

    function dndEdgeScroll(target, y) {
      var box = target.getBoundingClientRect();
      var edge = 28;
      var dir = 0;
      if (y < box.top + edge) { dir = -1; }
      else if (y > box.bottom - edge) { dir = 1; }
      if (!dir) { dndScrollStop(); return; }
      var scroller = dndScrollable(target);
      if (!scroller) { dndScrollStop(); return; }
      dndScrollEl = scroller;
      dndScrollDir = dir;
      if (dndScrollTimer) { return; }
      dndScrollTimer = setInterval(function () {
        if (!dndScrollEl || !dndScrollDir) { dndScrollStop(); return; }
        dndScrollEl.scrollTop += dndScrollDir * 12;
      }, 16);
    }

    function dndPlaceLine(target, y) {
      var kids = target.children;
      var ref = null;
      var last = null;
      for (var i = 0; i < kids.length; i++) {
        var kid = kids[i];
        if (!kid.id || kid === dndItem) { continue; }
        if (kid.getClientRects().length === 0) { continue; }
        var box = kid.getBoundingClientRect();
        if (!ref && y < box.top + box.height / 2) { ref = kid; }
        last = kid;
      }
      var lineY;
      if (ref) { lineY = ref.getBoundingClientRect().top; }
      else if (last) { lineY = last.getBoundingClientRect().bottom; }
      else { lineY = target.getBoundingClientRect().top; }
      var host = target.getBoundingClientRect();
      if (!dndLine) {
        dndLine = document.createElement('div');
        dndLine.className = 'webui-drop-line';
        dndLine.style.position = 'fixed';
        dndLine.style.height = '2px';
        dndLine.style.zIndex = '2147483647';
        dndLine.style.pointerEvents = 'none';
        dndLine.style.background = 'var(--accent, #4f8cff)';
        dndLine.style.borderRadius = '1px';
        document.body.appendChild(dndLine);
      }
      dndLine.style.left = host.left + 'px';
      dndLine.style.width = host.width + 'px';
      dndLine.style.top = lineY + 'px';
      return ref;
    }

    function dndWriteOrder(target) {
      var inputID = target.getAttribute('data-drop-input') || '';
      if (!inputID) { return; }
      var input = document.getElementById(inputID);
      if (!input) { return; }
      var group = target.getAttribute('data-drop-target') || '';
      var map = {};
      var containers = document.querySelectorAll('[data-drop-target]');
      for (var i = 0; i < containers.length; i++) {
        var box = containers[i];
        if (box.getAttribute('data-drop-target') !== group || !box.id) { continue; }
        var ids = [];
        for (var j = 0; j < box.children.length; j++) {
          if (box.children[j].id) { ids.push(box.children[j].id); }
        }
        map[box.id] = ids;
      }
      input.value = JSON.stringify(map);
      input.dispatchEvent(new Event('change', { bubbles: true }));
    }

    function dndOnDragStart(e) {
      var target = e.target;
      if (!target || !target.closest) { return; }
      var source = target.closest('[data-drag-source]');
      if (!source) { return; }
      var node = target;
      while (node && node.parentNode !== source) { node = node.parentNode; }
      if (!node || node === source || !node.id) { return; }
      dndItem = node;
      dndGroup = source.getAttribute('data-drag-source') || '';
      node.setAttribute('data-dragging', '');
      if (e.dataTransfer) {
        try {
          e.dataTransfer.setData('application/x-webui-drag', JSON.stringify({ group: dndGroup, id: node.id }));
          e.dataTransfer.setData('text/plain', node.id);
          e.dataTransfer.effectAllowed = 'move';
        } catch (err) { }
      }
    }

    function dndOnDragOver(e) {
      if (!dndItem) { return; }
      var target = e.target && e.target.closest ? e.target.closest('[data-drop-target]') : null;
      if (!target || target.getAttribute('data-drop-target') !== dndGroup) {
        dndLineRemove();
        dndScrollStop();
        if (dndTarget) { dndTarget.removeAttribute('data-drop-active'); dndTarget = null; }
        return;
      }
      e.preventDefault();
      if (e.dataTransfer) { e.dataTransfer.dropEffect = 'move'; }
      if (dndTarget !== target) {
        if (dndTarget) { dndTarget.removeAttribute('data-drop-active'); }
        dndTarget = target;
        target.setAttribute('data-drop-active', '');
      }
      dndPlaceLine(target, e.clientY);
      dndEdgeScroll(target, e.clientY);
    }

    function dndOnDragLeave(e) {
      if (!dndItem || !dndTarget) { return; }
      var target = e.target && e.target.closest ? e.target.closest('[data-drop-target]') : null;
      if (!target || target !== dndTarget) { return; }
      if (e.relatedTarget && target.contains(e.relatedTarget)) { return; }
      dndLineRemove();
      dndScrollStop();
      target.removeAttribute('data-drop-active');
      dndTarget = null;
    }

    function dndOnDrop(e) {
      if (!dndItem) { return; }
      var target = e.target && e.target.closest ? e.target.closest('[data-drop-target]') : null;
      if (!target || target.getAttribute('data-drop-target') !== dndGroup) { dndClear(); return; }
      e.preventDefault();
      var ref = dndPlaceLine(target, e.clientY);
      var moved = dndItem;
      if (ref) { target.insertBefore(moved, ref); }
      else { target.appendChild(moved); }
      dndClear();
      dndWriteOrder(target);
    }

    function dndOnDragEnd() { dndClear(); }

    document.addEventListener('dragstart', dndOnDragStart, true);
    document.addEventListener('dragover', dndOnDragOver, false);
    document.addEventListener('dragleave', dndOnDragLeave, false);
    document.addEventListener('drop', dndOnDrop, false);
    document.addEventListener('dragend', dndOnDragEnd, true);

    BEHAVIORS['data-drag-source'] = function (el) {
      for (var i = 0; i < el.children.length; i++) {
        if (el.children[i].id) { el.children[i].draggable = true; }
      }
    };

    BEHAVIORS['data-drop-target'] = function () { };

    BEHAVIORS['data-copy'] = function (el) {
      el.addEventListener('click', function (event) {
        var text = el.getAttribute('data-copy') || el.textContent || '';
        var rich = el.getAttribute('data-copy-rich') || '';
        var richType = 'text/html';
        var richBody = rich;
        var bar = rich.indexOf('|');
        if (bar !== -1) {
          var prefix = rich.slice(0, bar);
          if (/^text\/[a-z0-9][a-z0-9.+-]*$/i.test(prefix)) {
            richType = prefix;
            richBody = rich.slice(bar + 1);
          }
        }
        var done = function () { toast('Copied'); };
        var failed = function () { toast('Copy failed'); };
        var summary = el.closest ? el.closest('summary') : null;
        if (summary && summary !== el) { event.preventDefault(); }
        var canRich = richBody && typeof ClipboardItem !== 'undefined' &&
          navigator.clipboard && navigator.clipboard.write;
        if (canRich && typeof ClipboardItem.supports === 'function') {
          try { canRich = ClipboardItem.supports(richType); } catch (e) { canRich = false; }
        }
        if (canRich) {
          try {
            var payload = {};
            payload['text/plain'] = new Blob([text], { type: 'text/plain' });
            payload[richType] = new Blob([richBody], { type: richType });
            navigator.clipboard.write([new ClipboardItem(payload)]).then(done, function () {
              if (navigator.clipboard && navigator.clipboard.writeText) {
                navigator.clipboard.writeText(text).then(done, failed);
              } else if (copyText(text)) {
                done();
              } else {
                failed();
              }
            });
            return;
          } catch (e) { }
        }
        if (navigator.clipboard && navigator.clipboard.writeText) {
          try {
            navigator.clipboard.writeText(text).then(done, failed);
          } catch (e) {
            failed();
          }
          return;
        }
        if (copyText(text)) { done(); } else { failed(); }
      });
    };

    BEHAVIORS['data-virtual-list'] = function (el) {
      var count = parseInt(el.getAttribute('data-virtual-count') || '0', 10);
      var itemH = parseInt(el.getAttribute('data-virtual-item-height') || '0', 10);
      var over = parseInt(el.getAttribute('data-virtual-overscan') || '0', 10);
      var page = parseInt(el.getAttribute('data-virtual-page-height') || '15000000', 10);
      var format = el.getAttribute('data-virtual-format') || '';
      var win = el.querySelector('[data-virtual-window]');
      var sizer = el.querySelector('[data-virtual-sizer]');
      if (!win || !(count > 0) || !(itemH > 0)) { return; }
      var slots = [];
      var queued = false;
      function collect() {
        var found = [];
        for (var i = 0; i < win.children.length; i++) {
          var child = win.children[i];
          if (child.hasAttribute && child.hasAttribute('data-virtual-row')) { found.push(child); }
        }
        return found;
      }
      function relabel(row, index) {
        row.setAttribute('data-virtual-index', String(index));
        row.setAttribute('aria-posinset', String(index + 1));
        row.setAttribute('aria-setsize', String(count));
        if (!format) { return; }
        var text = format.replace(/\{i\}/g, String(index + 1)).replace(/\{n\}/g, String(count));
        var marks = row.querySelectorAll('[data-virtual-label]');
        for (var k = 0; k < marks.length; k++) {
          if (marks[k].textContent !== text) { marks[k].textContent = text; }
        }
      }
      function paint() {
        var total = count * itemH;
        var height = Math.min(total, page);
        var view = el.clientHeight || 0;
        var travel = Math.max(0, height - view);
        var top = Math.max(0, Math.min(el.scrollTop || 0, travel));
        var logical = height > 0 ? Math.floor(top * total / height) : 0;
        var visible = height > 0 ? Math.ceil(view * total / height) : 0;
        var first = Math.max(0, Math.floor(logical / itemH) - over);
        var last = Math.min(count, Math.ceil((logical + visible) / itemH) + over);
        if (last < first) { last = first; }
        if (sizer) { sizer.style.height = height + 'px'; }
        win.style.transform = 'translateY(' + (top - (logical - first * itemH)) + 'px)';
        if (!slots.length || !slots[0].parentNode) { slots = collect(); }
        var need = last - first;
        for (var slot = 0; slot < need; slot++) {
          var row = slots[slot];
          if (!row) {
            row = document.createElement('div');
            row.setAttribute('data-virtual-row', '');
            row.setAttribute('role', 'listitem');
            row.style.position = 'absolute';
            row.style.left = '0';
            row.style.right = '0';
            row.style.top = '0';
            row.style.height = itemH + 'px';
            win.appendChild(row);
            slots.push(row);
          }
          relabel(row, first + slot);
          row.style.transform = 'translateY(' + (slot * itemH) + 'px)';
          row.style.display = '';
        }
        for (var spare = need; spare < slots.length; spare++) { slots[spare].style.display = 'none'; }
      }
      function schedule() {
        if (queued) { return; }
        queued = true;
        var run = function () { queued = false; paint(); };
        if (window.requestAnimationFrame) { requestAnimationFrame(run); } else { setTimeout(run, 16); }
      }
      el.addEventListener('scroll', schedule, { passive: true });
      if (window.ResizeObserver) { new ResizeObserver(schedule).observe(el); }
      paint();
    };

    BEHAVIORS['data-table-enhance'] = function (el) {
      var mode = el.getAttribute('data-table-enhance') || '';
      var table = el.tagName === 'TABLE' ? el : el.querySelector('table');
      if (!table) { return; }
      if (mode.indexOf('sort') !== -1) {
        el.addEventListener('click', function (e) {
          var th = e.target.closest ? e.target.closest('th') : null;
          if (th && table.tHead && table.tHead.contains(th)) {
            sortBy(table, th);
          }
        });
      }
      if (mode.indexOf('filter') !== -1) {
        var field = el.querySelector('input[data-table-filter]');
        if (field) {
          field.addEventListener('input', function () { filterRows(table, field.value); });
        }
      }
    };

    BEHAVIORS['data-filter-list'] = function (el) {
      var source = el.getAttribute('data-filter-list') || '';
      var prefix = '';
      var bar = source.indexOf('|');
      if (bar !== -1) { prefix = source.slice(0, bar); source = source.slice(bar + 1); }
      var field = null;
      if (source) {
        try { field = document.querySelector(source); } catch (e) { field = null; }
        if (!field) { field = document.getElementById(source); }
      } else {
        field = el.querySelector('input');
      }
      if (!field) { return; }
      var panel = el.querySelector('.combo__panel');
      var target = el.getAttribute('data-filter-insert') || '';
      var template = el.getAttribute('data-filter-template');
      var clearQuery = el.hasAttribute('data-filter-clear');
      function items() {
        return el.querySelectorAll('[role=option], [role=menuitem], .command-palette__item');
      }
      function tokenAt() {
        var value = String(field.value || '');
        var at = typeof field.selectionStart === 'number' ? field.selectionStart : value.length;
        var run = /\S*$/.exec(value.slice(0, at));
        return run ? run[0] : '';
      }
      function gated() {
        if (!prefix) { return true; }
        return tokenAt().slice(0, prefix.length) === prefix;
      }
      function paint() {
        if (!panel) { return; }
        if (!gated()) { panel.removeAttribute('data-open'); return; }
        if (!panel.hasAttribute('data-open')) { panel.setAttribute('data-open', ''); }
      }
      function apply() {
        var q = '';
        if (!prefix) { q = String(field.value || '').toLowerCase(); }
        else if (gated()) { q = tokenAt().slice(prefix.length).toLowerCase(); }
        var list = items();
        for (var i = 0; i < list.length; i++) {
          list[i].hidden = !!q && String(list[i].textContent).toLowerCase().indexOf(q) === -1;
        }
        if (prefix) { paint(); if (panel && panel.hasAttribute('data-open')) { lightFirst(); } else { light(null); } }
      }
      function insert(item) {
        if (!target || template === null) { return; }
        var dest = document.getElementById(target);
        if (!dest) { return; }
        var value = String(dest.value || '');
        var ranged = typeof dest.selectionStart === 'number' && typeof dest.selectionEnd === 'number';
        var start = ranged ? dest.selectionStart : value.length;
        var head = value.slice(0, start);
        var tail = value.slice(ranged ? dest.selectionEnd : value.length);
        if (clearQuery || prefix) { head = head.replace(/\S*$/, ''); }
        var text = String(item.textContent || '').trim();
        var added = template.split('{value}').join(text);
        dest.value = head + added + tail;
        if (ranged && dest.setSelectionRange) {
          try { dest.setSelectionRange(head.length + added.length, head.length + added.length); } catch (e) { }
        }
        dest.dispatchEvent(new Event('input', { bubbles: true }));
      }
      function select(item) {
        if (!item) { return; }
        if (panel) { panel.removeAttribute('data-open'); }
        if (prefix) { light(null); }
        insert(item);
      }
      function itemAt(node) {
        if (!node || !node.closest) { return null; }
        var hit = node.closest('[role=option], [role=menuitem], .command-palette__item');
        return hit && el.contains(hit) ? hit : null;
      }
      function visibleItems() {
        var list = items();
        var out = [];
        for (var i = 0; i < list.length; i++) { if (!list[i].hidden) { out.push(list[i]); } }
        return out;
      }
      function litItem() {
        var list = items();
        for (var i = 0; i < list.length; i++) { if (list[i].hasAttribute('data-highlight')) { return list[i]; } }
        return null;
      }
      function light(item) {
        var list = items();
        for (var i = 0; i < list.length; i++) {
          if (list[i] === item) { list[i].setAttribute('data-highlight', ''); }
          else if (list[i].hasAttribute('data-highlight')) { list[i].removeAttribute('data-highlight'); }
        }
        if (item && item.id) { field.setAttribute('aria-activedescendant', item.id); }
        else { field.removeAttribute('aria-activedescendant'); }
      }
      function lightFirst() {
        var shown = visibleItems();
        var current = litItem();
        for (var i = 0; i < shown.length; i++) { if (shown[i] === current) { return; } }
        light(shown.length ? shown[0] : null);
      }
      function stepLight(step) {
        var shown = visibleItems();
        if (!shown.length) { return; }
        var at = -1;
        var current = litItem();
        for (var i = 0; i < shown.length; i++) { if (shown[i] === current) { at = i; } }
        var next = at === -1 ? (step > 0 ? 0 : shown.length - 1) : (at + step + shown.length) % shown.length;
        light(shown[next]);
      }
      field.addEventListener('input', apply);
      el.addEventListener('click', function (e) { select(itemAt(e.target)); });
      el.addEventListener('keydown', function (e) {
        if (e.key !== 'Enter') { return; }
        var hit = itemAt(document.activeElement);
        if (!hit) { return; }
        e.preventDefault();
        select(hit);
      });
      if (prefix) {
        document.addEventListener('keydown', function (e) {
          if (!panel || !panel.hasAttribute('data-open')) { return; }
          if (e.target !== field) { return; }
          if (e.isComposing || e.keyCode === 229) { return; }
          if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
            e.preventDefault();
            stepLight(e.key === 'ArrowDown' ? 1 : -1);
            return;
          }
          if (e.key !== 'Enter' || e.shiftKey || e.metaKey || e.ctrlKey || e.altKey) { return; }
          var hit = litItem() || visibleItems()[0];
          if (!hit) { return; }
          e.preventDefault();
          e.stopPropagation();
          select(hit);
        }, true);
      }
      if (!panel) { return; }
      function open() {
        if (!panel.hasAttribute('data-open')) { panel.setAttribute('data-open', ''); }
      }
      function sync() {
        if (!prefix) { open(); return; }
        if (document.activeElement === field) { apply(); }
      }
      field.addEventListener('focus', sync);
      if (prefix) { document.addEventListener('selectionchange', sync); }
      else { field.addEventListener('input', open); }
      window.addEventListener('click', function (e) {
        if (panel.contains(e.target)) { return; }
        if (el.contains(e.target)) { sync(); }
      });
      document.addEventListener('keydown', function (e) {
        if (e.key === 'Escape' && panel.hasAttribute('data-open')) { panel.removeAttribute('data-open'); }
      });
      document.addEventListener('click', function (e) {
        if (!panel.hasAttribute('data-open')) { return; }
        if (el.contains(e.target)) { return; }
        panel.removeAttribute('data-open');
      });
      return;
    };

    function intrinsicallyFocusable(el) {
      return !!(el && el.matches && el.matches('a[href], button, input, select, textarea, [tabindex]'));
    }

    BEHAVIORS['data-focus-into'] = function (el) {
      var id = el.getAttribute('data-focus-into') || '';
      var target = id ? document.getElementById(id) : el;
      if (!target || typeof target.focus !== 'function') { return; }
      var live = document.activeElement;
      if (live && live !== document.body && live !== document.documentElement && el.contains(live)) { return; }
      if (!intrinsicallyFocusable(target)) { target.setAttribute('tabindex', '-1'); }
      try { target.focus({ preventScroll: true }); } catch (e) { }
    };

    BEHAVIORS['data-focus-on-appear'] = function (el) {
      if (el.hasAttribute('data-focus-into')) { return; }
      var live = document.activeElement;
      if (live && live !== document.body && live !== document.documentElement) { return; }
      try { el.focus({ preventScroll: true }); } catch (e) { }
      if (typeof el.setSelectionRange !== 'function') { return; }
      var at = String(el.value || '').length;
      try { el.setSelectionRange(at, at); } catch (e) { }
    };

    BEHAVIORS['data-drawer-toggle'] = function (el) {
      var id = el.getAttribute('data-drawer-toggle') || '';
      var root = id ? document.getElementById(id) : null;
      if (!root) { return; }
      if (!root.__webuiDrawerWatch && typeof MutationObserver === 'function') {
        root.__webuiDrawerWasOpen = root.hasAttribute('data-open');
        root.__webuiDrawerWatch = new MutationObserver(function () {
          var open = root.hasAttribute('data-open');
          if (open === root.__webuiDrawerWasOpen) { return; }
          root.__webuiDrawerWasOpen = open;
          if (open) { return; }
          var back = root.__webuiDrawerToggle;
          if (!back || !back.isConnected) { return; }
          var active = document.activeElement;
          if (active && active !== document.body && !root.contains(active)) { return; }
          try { back.focus(); } catch (e1) { }
        });
        root.__webuiDrawerWatch.observe(root, { attributes: true, attributeFilter: ['data-open'] });
      }
      function panel() { return root.querySelector('.drawer__panel'); }
      function focusPanel() {
        var box = panel();
        if (!box) { return; }
        var list = box.querySelectorAll('a[href], button, input, select, textarea, [tabindex]');
        for (var i = 0; i < list.length; i++) {
          if (list[i].disabled || list[i].getClientRects().length === 0) { continue; }
          try { list[i].focus(); } catch (e2) { }
          if (document.activeElement === list[i]) { return; }
        }
        try { box.focus(); } catch (e3) { }
      }
      el.addEventListener('click', function (e) {
        e.preventDefault();
        if (typeof window.matchMedia !== 'function' || !window.matchMedia('(max-width: 860px)').matches) { return; }
        if (root.hasAttribute('data-open')) { root.removeAttribute('data-open'); return; }
        root.__webuiDrawerToggle = el;
        root.setAttribute('data-open', '');
        focusPanel();
      });
    };

    BEHAVIORS['data-skip-to'] = function (el) {
      el.addEventListener('click', function (e) {
        var target = document.getElementById(el.getAttribute('data-skip-to') || '');
        if (!target) { return; }
        e.preventDefault();
        if (!intrinsicallyFocusable(target)) { target.setAttribute('tabindex', '-1'); }
        try { target.focus(); } catch (err) { }
        try { target.scrollIntoView({ block: 'start' }); } catch (err2) { target.scrollIntoView(); }
      });
    };

    BEHAVIORS['data-reltime'] = function (el) { paintRel(el); };

    BEHAVIORS['data-started'] = function (el) {
      el.setAttribute('data-elapsed', '');
      paintElapsed(el);
    };

    BEHAVIORS['data-inline-edit'] = function (el) {
      el.addEventListener('click', function (e) {
        var btn = e.target.closest ? e.target.closest('button, a') : null;
        if (btn) {
          if (btn.getAttribute('type') === 'button' && el.hasAttribute('data-editing')) {
            el.removeAttribute('data-editing');
          }
          return;
        }
        if (el.hasAttribute('data-editing')) { return; }
        el.setAttribute('data-editing', '');
        var field = el.querySelector('input, textarea');
        if (field && field.focus) { try { field.focus(); } catch (err) { } }
      });
      el.addEventListener('keydown', function (e) {
        if (e.key === 'Escape' && el.hasAttribute('data-editing')) { el.removeAttribute('data-editing'); }
      });
      var form = el.closest ? el.closest('form') : null;
      if (form) { form.addEventListener('submit', function () { el.removeAttribute('data-editing'); }); }
    };

    BEHAVIORS['data-roving'] = function (el) {
      var kids = rovingKids(el);
      if (!kids.length) { return; }
      var active = kids[0];
      for (var i = 0; i < kids.length; i++) { if (kids[i].getAttribute('tabindex') === '0') { active = kids[i]; } }
      markRoving(rovingCandidates(el), active);
      el.addEventListener('keydown', function (e) {
        var at = -1;
        for (var j = 0; j < kids.length; j++) { if (kids[j] === document.activeElement) { at = j; } }
        if (at === -1) { return; }
        var step = 0;
        if (e.key === 'ArrowDown' || e.key === 'ArrowRight') { step = 1; }
        else if (e.key === 'ArrowUp' || e.key === 'ArrowLeft') { step = -1; }
        else { return; }
        e.preventDefault();
        var next = kids[(at + step + kids.length) % kids.length];
        markRoving(kids, next);
        try { next.focus(); } catch (err) { }
      });
    };

    BEHAVIORS['data-scrollspy'] = function () { spy(); };

    BEHAVIORS['data-autogrow'] = function (el) {
      if (el.tagName !== 'TEXTAREA') { return; }
      el.addEventListener('input', function () {
        el.style.height = 'auto';
        el.style.height = el.scrollHeight + 'px';
      });
      el.style.height = 'auto';
      el.style.height = el.scrollHeight + 'px';
    };

    BEHAVIORS['data-submit-on-enter'] = function (el) {
      el.addEventListener('keydown', function (e) {
        if (e.isComposing || e.keyCode === 229) { return; }
        if (e.key !== 'Enter') { return; }
        if (el.getAttribute('data-prevent-enter') === 'false') { return; }
        var mode = el.getAttribute('data-submit-on-enter') || '';
        var submit = false;
        if (mode === 'plain') { submit = !e.shiftKey; }
        else if (mode === 'meta') { submit = e.metaKey || e.ctrlKey; }
        else { submit = !e.shiftKey && el.tagName !== 'TEXTAREA'; }
        if (!submit) { return; }
        var form = el.form || (el.closest ? el.closest('form') : null);
        if (!form) { return; }
        e.preventDefault();
        if (typeof form.requestSubmit === 'function') { form.requestSubmit(); }
        else { form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true })); }
      });
    };

    BEHAVIORS['data-clear-on-submit'] = function () { };

    var selectionQuoteRegions = [];
    var selectionQuotePill = null;
    var selectionQuotePending = 0;

    function selectionQuoteRoot(node) {
      for (var i = 0; i < selectionQuoteRegions.length; i++) {
        var region = selectionQuoteRegions[i];
        if (region.root && node && region.root.contains(node)) { return region; }
      }
      return null;
    }

    function selectionQuoteEligible(node) {
      if (!node) { return false; }
      var el = node.nodeType === 1 ? node : node.parentElement;
      if (!el || !el.closest) { return false; }
      return el.closest('input, textarea, [contenteditable="true"]') === null;
    }

    function selectionQuoteHide() {
      if (selectionQuotePill) { selectionQuotePill.classList.remove('visible'); }
    }

    function selectionQuotePillEl() {
      if (selectionQuotePill && document.body.contains(selectionQuotePill)) { return selectionQuotePill; }
      selectionQuotePill = document.createElement('button');
      selectionQuotePill.type = 'button';
      selectionQuotePill.className = 'selected-text-reply-btn';
      selectionQuotePill.style.position = 'fixed';
      selectionQuotePill.style.zIndex = '2000';
      selectionQuotePill.addEventListener('mousedown', function (e) { e.preventDefault(); });
      selectionQuotePill.addEventListener('click', function () {
        var region = selectionQuotePill.__webuiRegion;
        var text = selectionQuotePill.__webuiText || '';
        selectionQuoteHide();
        var sel = window.getSelection && window.getSelection();
        if (sel && sel.removeAllRanges) { sel.removeAllRanges(); }
        if (region && text) {
          selectionQuotePill.setAttribute('data-component-id', region.component);
          sendTyped(selectionQuotePill, 'click', { payload: text });
        }
      });
      document.body.appendChild(selectionQuotePill);
      return selectionQuotePill;
    }

    function selectionQuoteUpdate() {
      var sel = window.getSelection && window.getSelection();
      if (!sel || sel.isCollapsed || !sel.rangeCount) { selectionQuoteHide(); return; }
      var range = sel.getRangeAt(0);
      var start = selectionQuoteRoot(range.startContainer);
      var end = selectionQuoteRoot(range.endContainer);
      if (!start || start !== end) { selectionQuoteHide(); return; }
      if (!selectionQuoteEligible(range.startContainer) || !selectionQuoteEligible(range.endContainer)) {
        selectionQuoteHide(); return;
      }
      var text = String(sel.toString() || '').replace(/\u00a0/g, ' ').trim();
      if (!text) { selectionQuoteHide(); return; }
      var rect = range.getBoundingClientRect();
      if (!rect || (!rect.width && !rect.height)) { selectionQuoteHide(); return; }
      var pill = selectionQuotePillEl();
      pill.textContent = start.label;
      pill.setAttribute('aria-label', start.label);
      pill.__webuiRegion = start;
      pill.__webuiText = text;
      pill.classList.add('visible');
      var gap = 8;
      var w = pill.offsetWidth || 150;
      var h = pill.offsetHeight || 32;
      var left = Math.min(Math.max(gap, rect.left + (rect.width / 2) - (w / 2)),
        Math.max(gap, window.innerWidth - w - gap));
      var top = Math.max(gap, rect.top - h - gap);
      pill.style.left = left + 'px';
      pill.style.top = top + 'px';
    }

    function selectionQuoteSchedule() {
      if (selectionQuotePending) { return; }
      selectionQuotePending = window.requestAnimationFrame(function () {
        selectionQuotePending = 0;
        selectionQuoteUpdate();
      });
    }

    function onSelectionQuoteScroll() { selectionQuoteHide(); }

    document.addEventListener('selectionchange', selectionQuoteSchedule);
    document.addEventListener('mouseup', selectionQuoteSchedule);
    document.addEventListener('keyup', selectionQuoteSchedule);
    document.addEventListener('scroll', onSelectionQuoteScroll, true);
    window.addEventListener('resize', onSelectionQuoteScroll);

    BEHAVIORS['data-selection-quote'] = function (el) {
      if (el.__webuiSelectionQuote) { return; }
      var raw = el.getAttribute('data-selection-quote') || '';
      var cut = raw.indexOf('|');
      var component = cut === -1 ? raw : raw.slice(0, cut);
      var label = cut === -1 ? 'Reply with Section' : raw.slice(cut + 1);
      if (!component) { return; }
      el.__webuiSelectionQuote = true;
      selectionQuoteRegions.push({ root: el, component: component, label: label });
    };

    BEHAVIORS['data-clamp'] = function (el) {
      var parts = (el.getAttribute('data-clamp') || '').split(',');
      var min = Number(parts[0]);
      var max = Number(parts[1]);
      function clamp() {
        if (el.value === '') { return; }
        var value = Number(el.value);
        if (isNaN(value)) { return; }
        if (!isNaN(min) && value < min) { value = min; }
        if (!isNaN(max) && value > max) { value = max; }
        if (String(value) !== el.value) { el.value = String(value); }
      }
      el.addEventListener('change', clamp);
      el.addEventListener('blur', clamp);
    };

    var aSeq = 0, mSeq = 0, sQueued = 0, aWatch = null, sPend = null, sTimer = null, tText = '', tTimer = null;

    function canAnchor() {
      return !!(window.CSS && typeof CSS.supports === 'function' && CSS.supports('anchor-name: --webui-anchor'));
    }

    function canPopover(el) { return typeof el.showPopover === 'function' && typeof el.hidePopover === 'function'; }

    function declOf(el) {
      var p = (el.getAttribute('data-anchor') || '').split(/\s+/), o = num(p[2]), c = num(p[4]);
      return { side: p[0] || 'bottom', align: p[1] || 'start', offset: o === null ? 4 : o, flip: p[3] !== 'none', pad: c === null ? 8 : c };
    }

    function byID(id) { return id ? document.getElementById(id) : null; }

    function panelFor(el, attr) {
      var p = byID(el.getAttribute(attr) || '');
      if (p) { return p; }
      for (var n = el.nextElementSibling; n; n = n.nextElementSibling) {
        if (n.hasAttribute && n.hasAttribute('data-anchor')) { return n; }
      }
      return el.parentElement ? el.parentElement.querySelector('[data-anchor]') : null;
    }

    function openOnes() { return document.querySelectorAll('[data-anchor][data-open]'); }

    function anchorBox(el) {
      if (el.__cursor) { var c = el.__cursor; return { left: c.x, top: c.y, right: c.x, bottom: c.y, width: 0, height: 0 }; }
      var id = el.getAttribute('data-anchor-to') || '', a = id ? byID(id) : el.__anchor;
      return a ? a.getBoundingClientRect() : null;
    }

    function resolved(el, r) {
      var d = declOf(el), w = el.offsetWidth || 1, h = el.offsetHeight || 1, vw = window.innerWidth, vh = window.innerHeight;
      var s = d.side, dir = 'ltr';
      try { dir = getComputedStyle(el).direction || 'ltr'; } catch (e) { }
      if (s === 'leading') { s = dir === 'rtl' ? 'right' : 'left'; }
      else if (s === 'trailing') { s = dir === 'rtl' ? 'left' : 'right'; }
      var other = { top: 'bottom', bottom: 'top', left: 'right', right: 'left' };
      function fits(x) {
        return x === 'bottom' ? r.bottom + d.offset + h <= vh - d.pad
          : x === 'top' ? r.top - d.offset - h >= d.pad
          : x === 'right' ? r.right + d.offset + w <= vw - d.pad
          : r.left - d.offset - w >= d.pad;
      }
      var side = s;
      if (!fits(side) && d.flip && fits(other[side])) { side = other[side]; }
      var left = 0, top = 0;
      if (side === 'bottom') { top = r.bottom + d.offset; }
      else if (side === 'top') { top = r.top - d.offset - h; }
      else if (side === 'right') { left = r.right + d.offset; }
      else { left = r.left - d.offset - w; }
      if (side === 'bottom' || side === 'top') {
        left = d.align === 'start' ? r.left : d.align === 'end' ? r.right - w : r.left + (r.width - w) / 2;
      } else {
        top = d.align === 'start' ? r.top : d.align === 'end' ? r.bottom - h : r.top + (r.height - h) / 2;
      }
      left = Math.min(Math.max(left, d.pad), Math.max(d.pad, vw - d.pad - w));
      top = Math.min(Math.max(top, d.pad), Math.max(d.pad, vh - d.pad - h));
      return { left: left, top: top };
    }

    function areaOf(side, align) {
      if (side === 'bottom' || side === 'top') {
        return side + (align === 'start' ? ' span-right' : align === 'end' ? ' span-left' : '');
      }
      return side + (align === 'start' ? ' span-bottom' : align === 'end' ? ' span-top' : '');
    }

    function place(el) {
      var r = anchorBox(el);
      if (!r) { return; }
      var d = declOf(el);
      el.style.position = 'fixed';
      el.style.inset = 'auto';
      el.style.margin = '0';
      el.style.translate = '';
      if (!el.__cursor && el.__anchor && canAnchor()) {
        var a = el.__anchor, name = a.__aname;
        if (!name) { aSeq += 1; name = '--webui-a' + aSeq; a.__aname = name; a.style.setProperty('anchor-name', name); }
        var s = d.side, dir = 'ltr';
        try { dir = getComputedStyle(a).direction || 'ltr'; } catch (e) { }
        if (s === 'leading') { s = dir === 'rtl' ? 'right' : 'left'; }
        else if (s === 'trailing') { s = dir === 'rtl' ? 'left' : 'right'; }
        el.style.setProperty('position-anchor', name);
        el.style.setProperty('position-area', areaOf(s, d.align));
        el.style.setProperty('position-try-fallbacks', 'flip-block, flip-inline, flip-block flip-inline');
        if (s === 'bottom') { el.style.marginBlockStart = d.offset + 'px'; }
        else if (s === 'top') { el.style.marginBlockEnd = d.offset + 'px'; }
        else if (s === 'right') { el.style.marginInlineStart = d.offset + 'px'; }
        else { el.style.marginInlineEnd = d.offset + 'px'; }
        el.setAttribute('data-webui-anchor-mode', 'css');
        var b = el.getBoundingClientRect(), dx = 0, dy = 0;
        if (b.left < d.pad) { dx = d.pad - b.left; }
        if (b.right > window.innerWidth - d.pad) { dx = window.innerWidth - d.pad - b.right; }
        if (b.top < d.pad) { dy = d.pad - b.top; }
        if (b.bottom > window.innerHeight - d.pad) { dy = window.innerHeight - d.pad - b.bottom; }
        if (dx || dy) { el.style.translate = dx + 'px ' + dy + 'px'; }
        return;
      }
      var q = resolved(el, r);
      el.style.left = q.left + 'px';
      el.style.top = q.top + 'px';
      el.setAttribute('data-webui-anchor-mode', el.__cursor ? 'cursor' : 'js');
    }

    function promote(el) {
      if (canPopover(el)) {
        try {
          if (el.getAttribute('popover') !== 'manual') { el.setAttribute('popover', 'manual'); }
          if (!el.matches(':popover-open')) { el.showPopover(); }
          el.setAttribute('data-webui-layer', 'popover');
          return;
        } catch (e) { }
      }
      el.style.position = 'fixed';
      el.style.zIndex = '2147483000';
      el.setAttribute('data-webui-layer', 'positioned');
    }

    function demote(el) {
      try { if (el.matches(':popover-open')) { el.hidePopover(); } } catch (e) { }
      el.removeAttribute('data-webui-layer');
    }

    function cleanup(el, keepFocus) {
      demote(el);
      var marked = el.querySelectorAll('[data-active]');
      for (var i = 0; i < marked.length; i++) { marked[i].removeAttribute('data-active'); }
      el.removeAttribute('aria-activedescendant');
      el.style.display = 'none';
      el.style.translate = '';
      el.style.position = '';
      el.style.inset = '';
      el.style.left = '';
      el.style.top = '';
      el.style.margin = '';
      el.style.zIndex = '';
      el.removeAttribute('data-webui-anchor-mode');
      var opener = el.__opener;
      if (opener && opener.setAttribute) { opener.setAttribute('aria-expanded', 'false'); }
      var cls = el.getAttribute('data-overlay-open-class') || '';
      if (cls && el.parentElement) {
        var names = cls.split(/\s+/);
        for (var j = 0; j < names.length; j++) { if (names[j]) { el.parentElement.classList.remove(names[j]); } }
      }
      if (!keepFocus) {
        var active = document.activeElement;
        if (opener && typeof opener.focus === 'function' && (!active || active === document.body || el.contains(active))) {
          try { opener.focus(); } catch (e) { }
        }
      }
      el.__anchor = null;
      el.__cursor = null;
    }

    function closeLayer(el, keepFocus) {
      if (!el || !el.hasAttribute('data-open')) { return; }
      var subs = el.querySelectorAll('[data-submenu-for][data-open]');
      for (var i = 0; i < subs.length; i++) { closeLayer(subs[i], true); }
      el.removeAttribute('data-open');
      cleanup(el, keepFocus);
    }

    function menuItems(el) {
      var all = el.querySelectorAll('[role=menuitem]'), out = [];
      for (var i = 0; i < all.length; i++) {
        if (all[i].disabled || unreachable(all[i])) { continue; }
        if (!all[i].id) { mSeq += 1; all[i].id = 'webui-menuitem-' + mSeq; }
        out.push(all[i]);
      }
      return out;
    }

    function setActive(el, item) {
      var prior = el.getAttribute('aria-activedescendant');
      if (prior) { var p = document.getElementById(prior); if (p) { p.removeAttribute('data-active'); } }
      if (item) { el.setAttribute('aria-activedescendant', item.id); item.setAttribute('data-active', ''); }
      else { el.removeAttribute('aria-activedescendant'); }
    }

    function prepareMenu(el, focus) {
      if (!el.hasAttribute('tabindex')) { el.setAttribute('tabindex', '-1'); }
      var items = menuItems(el);
      if (!items.length) { return; }
      setActive(el, items[0]);
      if (focus !== false && document.activeElement !== el) {
        try { el.focus({ preventScroll: true }); } catch (e) { try { el.focus(); } catch (e2) { } }
      }
    }

    function openLayer(el, anchor, opts) {
      if (!el) { return; }
      var open = openOnes();
      for (var i = 0; i < open.length; i++) {
        if (open[i] !== el && !open[i].contains(el) && !el.contains(open[i])) { closeLayer(open[i]); }
      }
      el.__anchor = anchor || el.__anchor || null;
      el.__cursor = opts && opts.cursor ? { x: opts.x, y: opts.y } : null;
      el.__opener = opts && opts.opener ? opts.opener : anchor;
      if (!el.hasAttribute('data-open')) { el.setAttribute('data-open', ''); }
      el.style.display = 'block';
      promote(el);
      place(el);
      var opener = el.__opener;
      if (opener && opener.setAttribute) { opener.setAttribute('aria-expanded', 'true'); }
      var cls = el.getAttribute('data-overlay-open-class') || '';
      if (cls && el.parentElement) {
        var names = cls.split(/\s+/);
        for (var j = 0; j < names.length; j++) { if (names[j]) { el.parentElement.classList.add(names[j]); } }
      }
      if (el.getAttribute('role') === 'menu' && el.querySelector('[role=menuitem]')) {
        prepareMenu(el, !opts || opts.focus !== false);
      }
    }

    function submenuOf(item) {
      for (var n = item.nextElementSibling; n; n = n.nextElementSibling) {
        if (n.hasAttribute && n.hasAttribute('data-submenu-for')) { return n; }
        if (n.getAttribute && n.getAttribute('role') === 'menuitem') { return null; }
      }
      return null;
    }

    function openSubmenu(item, focus) {
      var el = submenuOf(item);
      if (!el || el.hasAttribute('data-open')) { return; }
      var parent = item.closest('[role=menu]');
      openLayer(el, item, { opener: item, focus: focus });
      el.__parentMenu = parent;
      item.setAttribute('aria-expanded', 'true');
    }

    function cancelSub() {
      if (sTimer) { clearTimeout(sTimer); sTimer = null; }
      sPend = null;
    }

    function inTri(x, y, ax, ay, bx, by, cx, cy) {
      var d1 = (x - bx) * (ay - by) - (ax - bx) * (y - by);
      var d2 = (x - cx) * (by - cy) - (bx - cx) * (y - cy);
      var d3 = (x - ax) * (cy - ay) - (cx - ax) * (y - ay);
      return !((d1 < 0 || d2 < 0 || d3 < 0) && (d1 > 0 || d2 > 0 || d3 > 0));
    }

    function subClose(item) {
      var el = submenuOf(item);
      if (!el || !el.hasAttribute('data-open')) { return; }
      cancelSub();
      var ir = item.getBoundingClientRect(), pr = el.getBoundingClientRect();
      var entry = { kind: 'item', item: item, el: el, right: ir.right, top: ir.top, bottom: ir.bottom, px: pr.left, ptop: pr.top, pbottom: pr.bottom };
      sPend = entry;
      sTimer = setTimeout(function () {
        if (sPend !== entry) { return; }
        sPend = null; sTimer = null;
        closeLayer(el, true);
        item.setAttribute('aria-expanded', 'false');
      }, 260);
    }

    function panelClose(el) {
      if (!el || !el.hasAttribute('data-open')) { return; }
      cancelSub();
      var entry = { kind: 'panel', item: el.__opener, el: el };
      sPend = entry;
      sTimer = setTimeout(function () {
        if (sPend !== entry) { return; }
        sPend = null; sTimer = null;
        closeLayer(el, true);
        if (entry.item && entry.item.setAttribute) { entry.item.setAttribute('aria-expanded', 'false'); }
      }, 220);
    }

    function onSubMove(e) {
      var entry = sPend;
      if (!entry) { return; }
      if (entry.el.contains(e.target)) { cancelSub(); return; }
      if (entry.item && entry.item.contains(e.target)) { cancelSub(); return; }
      if (entry.kind !== 'item') { return; }
      var x = e.clientX, y = e.clientY;
      if (inTri(x, y, entry.right, entry.top, entry.right, entry.bottom, entry.px, entry.ptop) ||
          inTri(x, y, entry.right, entry.bottom, entry.px, entry.ptop, entry.px, entry.pbottom)) { return; }
      cancelSub();
      closeLayer(entry.el, true);
      entry.item.setAttribute('aria-expanded', 'false');
    }

    function menuKey(e) {
      var t = e.target;
      if (t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA' || t.isContentEditable)) { return; }
      var active = document.activeElement;
      var el = active && active.closest ? active.closest('[data-anchor][role=menu][data-open]') : null;
      if (!el) { return; }
      var items = menuItems(el);
      if (!items.length) { return; }
      var current = null, aid = el.getAttribute('aria-activedescendant');
      if (aid) { current = document.getElementById(aid); }
      var index = items.indexOf(current);
      if (e.key === 'ArrowDown') { index = index < 0 ? 0 : (index + 1) % items.length; }
      else if (e.key === 'ArrowUp') { index = index <= 0 ? items.length - 1 : index - 1; }
      else if (e.key === 'Home') { index = 0; }
      else if (e.key === 'End') { index = items.length - 1; }
      else if (e.key === 'ArrowRight' && current && current.getAttribute('aria-haspopup') === 'menu') {
        e.preventDefault(); e.stopImmediatePropagation();
        openSubmenu(current, true);
        return;
      } else if (e.key === 'ArrowLeft' && el.__parentMenu) {
        e.preventDefault(); e.stopImmediatePropagation();
        var parent = el.__parentMenu, opener = el.__opener;
        closeLayer(el, true);
        if (opener) { try { opener.focus(); } catch (err) { } setActive(parent, opener); }
        return;
      } else if (e.key === 'Enter' || e.key === ' ') {
        if (current && typeof current.click === 'function') {
          e.preventDefault(); e.stopImmediatePropagation();
          current.click();
          return;
        }
      } else if (e.key && e.key.length === 1 && !e.metaKey && !e.ctrlKey && !e.altKey) {
        tText += e.key.toLowerCase();
        if (tTimer) { clearTimeout(tTimer); }
        tTimer = setTimeout(function () { tText = ''; tTimer = null; }, 600);
        var found = null;
        for (var i = 0; i < items.length; i++) {
          var label = (items[i].textContent || '').replace(/^\s+|\s+$/g, '').toLowerCase();
          if (label.indexOf(tText) === 0) { found = items[i]; break; }
        }
        if (found) { setActive(el, found); }
        e.preventDefault(); e.stopImmediatePropagation();
        return;
      } else { return; }
      e.preventDefault(); e.stopImmediatePropagation();
      setActive(el, items[index]);
    }

    function overlayKey(e) {
      if (e.key === 'Escape') {
        var open = openOnes();
        if (!open.length) { return; }
        e.preventDefault(); e.stopImmediatePropagation();
        closeLayer(open[open.length - 1]);
        return;
      }
      menuKey(e);
    }

    function onOverlayClick(e) {
      var t = e.target;
      if (!t || !t.closest || t.closest('[data-overlay-trigger]')) { return; }
      var open = openOnes();
      if (!open.length) { return; }
      for (var i = 0; i < open.length; i++) { if (open[i].contains(t)) { return; } }
      for (var j = 0; j < open.length; j++) { closeLayer(open[j]); }
    }

    function onSubOver(e) {
      var t = e.target;
      if (!t || !t.closest) { return; }
      var item = t.closest('[role=menuitem][aria-haspopup=menu]');
      if (item && submenuOf(item)) { cancelSub(); openSubmenu(item, false); }
      if (t.closest('[data-submenu-for]')) { cancelSub(); }
    }

    function onSubOut(e) {
      var t = e.target;
      if (!t || !t.closest) { return; }
      var item = t.closest('[role=menuitem][aria-haspopup=menu]');
      if (item && submenuOf(item) && !item.contains(e.relatedTarget)) { subClose(item); }
      var panel = t.closest('[data-submenu-for]');
      if (panel && !panel.contains(e.relatedTarget)) {
        var opener = panel.__opener;
        if (opener && opener.contains && opener.contains(e.relatedTarget)) { cancelSub(); }
        else { panelClose(panel); }
      }
    }

    function onLayerScroll() {
      if (sQueued || !document.querySelector('[data-anchor][data-open]')) { return; }
      var run = function () {
        sQueued = 0;
        var open = openOnes();
        for (var i = 0; i < open.length; i++) { place(open[i]); }
      };
      sQueued = window.requestAnimationFrame ? window.requestAnimationFrame(run) : setTimeout(run, 16);
    }

    function watchLayers() {
      if (aWatch || typeof MutationObserver !== 'function') { return; }
      aWatch = new MutationObserver(function (records) {
        for (var i = 0; i < records.length; i++) {
          var el = records[i].target;
          if (!el || !el.hasAttribute || !el.hasAttribute('data-anchor')) { continue; }
          if (el.hasAttribute('data-open')) {
            if (!el.getAttribute('data-webui-layer')) {
              el.style.display = 'block';
              promote(el);
              place(el);
              if (el.getAttribute('role') === 'menu' && el.querySelector('[role=menuitem]')) { prepareMenu(el); }
            }
          } else if (el.getAttribute('data-webui-layer')) {
            cleanup(el);
          }
        }
      });
      aWatch.observe(document, { attributes: true, subtree: true, attributeFilter: ['data-open'] });
    }

    BEHAVIORS['data-anchor'] = function (el) {
      watchLayers();
      if (el.hasAttribute('data-open')) { el.style.display = 'block'; promote(el); place(el); }
      else { el.style.display = 'none'; }
    };

    BEHAVIORS['data-overlay-trigger'] = function (el) {
      var panel = panelFor(el, 'data-overlay-trigger');
      if (!panel) { return; }
      if (panel.id && !el.hasAttribute('aria-controls')) { el.setAttribute('aria-controls', panel.id); }
      if (!el.hasAttribute('aria-haspopup')) { el.setAttribute('aria-haspopup', 'menu'); }
      el.setAttribute('aria-expanded', panel.hasAttribute('data-open') ? 'true' : 'false');
      el.addEventListener('click', function (e) {
        e.preventDefault();
        e.stopImmediatePropagation();
        if (panel.hasAttribute('data-open')) { closeLayer(panel); }
        else { openLayer(panel, el, { opener: el }); }
      });
    };

    BEHAVIORS['data-overlay-hover'] = function (el) {
      var panel = panelFor(el, 'data-overlay-hover');
      if (!panel) { return; }
      var showTimer = null, hideTimer = null;
      function show() {
        if (hideTimer) { clearTimeout(hideTimer); hideTimer = null; }
        if (panel.hasAttribute('data-open')) { return; }
        showTimer = setTimeout(function () { showTimer = null; openLayer(panel, el, { opener: el }); }, 120);
      }
      function hide() {
        if (showTimer) { clearTimeout(showTimer); showTimer = null; }
        hideTimer = setTimeout(function () {
          hideTimer = null;
          if (panel.matches(':hover')) { return; }
          closeLayer(panel);
        }, 160);
      }
      el.addEventListener('mouseenter', show);
      el.addEventListener('mouseleave', hide);
      el.addEventListener('focus', show);
      el.addEventListener('blur', hide);
      panel.addEventListener('mouseenter', function () { if (hideTimer) { clearTimeout(hideTimer); hideTimer = null; } });
      panel.addEventListener('mouseleave', hide);
    };

    BEHAVIORS['data-overlay-context'] = function (el) {
      var panel = byID(el.getAttribute('data-overlay-context') || '');
      if (!panel) { return; }
      el.addEventListener('contextmenu', function (e) {
        e.preventDefault();
        e.stopImmediatePropagation();
        openLayer(panel, null, { cursor: true, x: e.clientX, y: e.clientY, opener: el });
      });
    };

    BEHAVIORS['data-split-pane'] = function (el) {
      var grip = el.querySelector('[data-split-grip]');
      if (!grip) { return; }
      var vertical = el.getAttribute('data-split-orientation') === 'vertical';
      var min = num(el.getAttribute('data-split-min'));
      var max = num(el.getAttribute('data-split-max'));
      var fallback = num(el.getAttribute('data-split-default'));
      if (min === null) { min = 0; }
      if (max === null) { max = 100; }
      if (fallback === null) { fallback = 50; }
      if (min > max) { var swap = min; min = max; max = swap; }
      var key = el.getAttribute('data-split-storage') || '';
      var ratio = fallback;
      if (key) {
        try {
          var saved = window.localStorage.getItem('webui-split:' + key);
          var stored = saved === null ? null : Number(saved);
          if (stored !== null && isFinite(stored)) { ratio = stored; }
        } catch (e) { }
      }
      var dragging = false, restore = null;

      function clamp(value) { return Math.min(Math.max(value, min), max); }

      function paint(value) {
        var bounded = el.hasAttribute('data-split-collapsed') ? Math.min(Math.max(value, 0), 100) : clamp(value);
        var pct = Math.round(bounded * 10) / 10;
        el.style.setProperty('--split-ratio', String(pct));
        el.setAttribute('data-split-ratio', String(pct));
        grip.setAttribute('aria-valuenow', String(Math.round(pct)));
        return pct;
      }

      function persist(value) {
        if (!key || el.hasAttribute('data-split-collapsed')) { return; }
        try { window.localStorage.setItem('webui-split:' + key, String(value)); } catch (e) { }
      }

      function set(value, remember) {
        var pct = paint(value);
        if (remember) { persist(pct); }
        return pct;
      }

      function extent() {
        var rect = el.getBoundingClientRect();
        var size = vertical ? rect.height : rect.width;
        return size > 0 ? size : 1;
      }

      function syncExpanded() {
        var collapsed = el.getAttribute('data-split-collapsed') || '';
        var buttons = el.querySelectorAll('[data-split-collapse]');
        for (var i = 0; i < buttons.length; i++) {
          buttons[i].setAttribute('aria-expanded', collapsed === buttons[i].getAttribute('data-split-collapse') ? 'false' : 'true');
        }
      }

      function collapse(side) {
        if ((el.getAttribute('data-split-collapsed') || '') === side) {
          el.removeAttribute('data-split-collapsed');
          set(restore === null ? fallback : restore, true);
          restore = null;
        } else {
          restore = Number(el.getAttribute('data-split-ratio'));
          el.setAttribute('data-split-collapsed', side);
          set(side === 'leading' ? 0 : 100, false);
        }
        syncExpanded();
      }

      grip.addEventListener('pointerdown', function (e) {
        if (e.button !== undefined && e.button !== 0) { return; }
        e.preventDefault();
        dragging = true;
        try { grip.setPointerCapture(e.pointerId); } catch (err) { }
        el.setAttribute('data-split-dragging', '');
      });

      grip.addEventListener('pointermove', function (e) {
        if (!dragging) { return; }
        var rect = el.getBoundingClientRect();
        var size = vertical ? rect.height : rect.width;
        if (size <= 0) { return; }
        var pct = vertical ? ((e.clientY - rect.top) / size) * 100 : ((e.clientX - rect.left) / size) * 100;
        set(pct, false);
      });

      function release() {
        if (!dragging) { return; }
        dragging = false;
        el.removeAttribute('data-split-dragging');
        persist(Number(el.getAttribute('data-split-ratio')));
      }

      grip.addEventListener('pointerup', release);
      grip.addEventListener('pointercancel', release);

      grip.addEventListener('keydown', function (e) {
        var step = (16 / extent()) * 100;
        var current = Number(el.getAttribute('data-split-ratio'));
        var next = null;
        if (e.key === 'Home') { next = min; }
        else if (e.key === 'End') { next = max; }
        else if (!vertical && e.key === 'ArrowLeft') { next = current - step; }
        else if (!vertical && e.key === 'ArrowRight') { next = current + step; }
        else if (vertical && e.key === 'ArrowUp') { next = current - step; }
        else if (vertical && e.key === 'ArrowDown') { next = current + step; }
        else { return; }
        e.preventDefault();
        e.stopPropagation();
        el.removeAttribute('data-split-collapsed');
        set(next, true);
        syncExpanded();
      });

      grip.addEventListener('dblclick', function (e) {
        e.preventDefault();
        el.removeAttribute('data-split-collapsed');
        set(fallback, true);
        syncExpanded();
      });

      var buttons = el.querySelectorAll('[data-split-collapse]');
      for (var b = 0; b < buttons.length; b++) {
        buttons[b].addEventListener('click', function (e) {
          e.preventDefault();
          e.stopPropagation();
          collapse(this.getAttribute('data-split-collapse') || 'leading');
        });
      }

      set(ratio, false);
    };

    document.addEventListener('click', onOverlayClick, true);
    document.addEventListener('keydown', overlayKey, true);
    document.addEventListener('mouseover', onSubOver, true);
    document.addEventListener('mouseout', onSubOut, true);
    document.addEventListener('pointermove', onSubMove, true);
    window.addEventListener('scroll', onLayerScroll, true);
    window.addEventListener('resize', onLayerScroll);
    var OPENER_TTL = 2000;
    var openerPending = null;
    var popoverWatch = null;

    function clickControl(target) {
      if (!target || !target.closest) { return null; }
      return target.closest('button, a, [role=button], [data-component-id]');
    }

    function openPopoverLayers() {
      return document.querySelectorAll('[data-open][data-dismiss]:not(button):not(a):not(input):not(select):not(textarea):not([role=button])');
    }

    function sameOpener(rec, hit, target) {
      if (!rec) { return false; }
      var component = hit.getAttribute('data-component-id') || '';
      if (rec.node === hit) { return true; }
      if (rec.id && rec.id === hit.id) { return true; }
      if (rec.component && rec.component === component) { return true; }
      if (component && rec.component && component !== rec.component) { return false; }
      return !!(rec.node && rec.node.contains && rec.node.contains(target));
    }

    function scanOpened(node) {
      if (!node || node.nodeType !== 1) { return; }
      var list = node.hasAttribute('data-open') ? [node] : [];
      var inner = node.querySelectorAll('[data-open]');
      for (var i = 0; i < inner.length; i++) { list.push(inner[i]); }
      for (var j = 0; j < list.length; j++) {
        var el = list[j].hasAttribute('data-dismiss') ? list[j] : (list[j].closest ? list[j].closest('[data-dismiss]') : null);
        if (!el || !el.hasAttribute('data-open') || el.__webuiOpener) { continue; }
        if (!openerPending) { return; }
        if (Date.now() - openerPending.at > OPENER_TTL) { openerPending = null; return; }
        el.__webuiOpener = openerPending;
        openerPending = null;
      }
    }

    function onPopoverMutation(records) {
      for (var i = 0; i < records.length; i++) {
        var rec = records[i];
        if (rec.type === 'attributes') {
          if (rec.target.hasAttribute('data-open')) { scanOpened(rec.target); }
          else { rec.target.__webuiOpener = null; }
          continue;
        }
        for (var j = 0; j < rec.addedNodes.length; j++) { scanOpened(rec.addedNodes[j]); }
      }
    }

    function onPopoverClick(e) {
      var hit = clickControl(e.target);
      if (!hit) { return; }
      var list = openPopoverLayers();
      for (var i = 0; i < list.length; i++) {
        if (!sameOpener(list[i].__webuiOpener, hit, e.target)) { continue; }
        list[i].removeAttribute('data-open');
        openerPending = null;
        e.preventDefault();
        e.stopImmediatePropagation();
        return;
      }
      openerPending = {
        node: hit,
        id: hit.id || '',
        component: hit.getAttribute ? (hit.getAttribute('data-component-id') || '') : '',
        at: Date.now()
      };
    }

    if (typeof MutationObserver === 'function') {
      popoverWatch = new MutationObserver(onPopoverMutation);
      popoverWatch.observe(document, { attributes: true, childList: true, subtree: true, attributeFilter: ['data-open'] });
    }
    document.addEventListener('click', onPopoverClick, true);

    function onDocSubmit(e) {
      var form = e.target;
      if (!form || !form.querySelectorAll) { return; }
      var list = form.querySelectorAll('[data-clear-on-submit]');
      for (var i = 0; i < list.length; i++) {
        list[i].value = '';
        list[i].checked = false;
        var draft = list[i].getAttribute('data-draft-id');
        if (draft) { try { sessionStorage.removeItem('webui-draft:' + draft); } catch (err) { } }
      }
    }

    function onDocScroll() {
      if (spyQueued) { return; }
      spyQueued = true;
      setTimeout(function () { spyQueued = false; spy(); }, 100);
    }

    document.addEventListener('submit', onDocSubmit);
    document.addEventListener('scroll', onDocScroll, true);
    timers.push(setInterval(function () {
      var list = document.querySelectorAll('[data-reltime]');
      for (var i = 0; i < list.length; i++) { paintRel(list[i]); }
    }, 60000));
    timers.push(setInterval(function () {
      var list = document.querySelectorAll('[data-started]');
      for (var i = 0; i < list.length; i++) { paintElapsed(list[i]); }
    }, 1000));

    if (window.WebUIEngine && window.WebUIEngine.on && window.WebUIEngine.on.afterPatch) {
      window.WebUIEngine.on.afterPatch(function () { spy(); if (extensionHost) { extensionHost.scan(); } });
    }
    spy();

    extensionHost = createExtensionHost(toast);

    for (var name in BEHAVIORS) {
      if (BEHAVIORS.hasOwnProperty(name)) { register(name, BEHAVIORS[name]); }
    }

    return function () {
      for (var i = 0; i < timers.length; i++) { clearInterval(timers[i]); }
      timers = [];
      document.removeEventListener('submit', onDocSubmit);
      document.removeEventListener('scroll', onDocScroll, true);
      document.removeEventListener('click', onPopoverClick, true);
      document.removeEventListener('click', onOverlayClick, true);
      document.removeEventListener('keydown', overlayKey, true);
      document.removeEventListener('mouseover', onSubOver, true);
      document.removeEventListener('mouseout', onSubOut, true);
      document.removeEventListener('pointermove', onSubMove, true);
      window.removeEventListener('scroll', onLayerScroll, true);
      window.removeEventListener('resize', onLayerScroll);
      if (aWatch) { aWatch.disconnect(); aWatch = null; }
      cancelSub();
      if (tTimer) { clearTimeout(tTimer); tTimer = null; }
      tText = '';
      document.removeEventListener('selectionchange', selectionQuoteSchedule);
      document.removeEventListener('mouseup', selectionQuoteSchedule);
      document.removeEventListener('keyup', selectionQuoteSchedule);
      document.removeEventListener('scroll', onSelectionQuoteScroll, true);
      document.removeEventListener('dragstart', dndOnDragStart, true);
      document.removeEventListener('dragover', dndOnDragOver, false);
      document.removeEventListener('dragleave', dndOnDragLeave, false);
      document.removeEventListener('drop', dndOnDrop, false);
      document.removeEventListener('dragend', dndOnDragEnd, true);
      dndClear();
      window.removeEventListener('resize', onSelectionQuoteScroll);
      if (selectionQuotePill && selectionQuotePill.parentNode) {
        selectionQuotePill.parentNode.removeChild(selectionQuotePill);
      }
      selectionQuotePill = null;
      selectionQuoteRegions = [];
      if (popoverWatch) { popoverWatch.disconnect(); popoverWatch = null; }
      openerPending = null;
      dragItem = null;
      spyQueued = false;
      if (extensionHost) { extensionHost.stop(); extensionHost = null; }
    };
  }

  function createExtensionHost(toast) {
    var PROTOCOL = 'webui-ext';
    var VERSION = 1;
    var MAX_INFLIGHT = 8;
    var MAX_TEXT = 65536;
    var MAX_PAYLOAD = 262144;
    var MAX_FIELD = 120;
    var CAPABILITIES = { readDocument: 1, writeSelection: 1, notify: 1 };
    var ID = /^[a-z0-9][a-z0-9._-]{0,63}$/;
    var BASE64 = /^[A-Za-z0-9+/]*={0,2}$/;
    var slots = [];
    var refused = 0;
    var handshakes = 0;
    var requests = 0;
    var served = 0;
    var denied = 0;
    var cancelled = 0;
    var badFrames = 0;
    var throttled = 0;
    var denials = {};

    function has(object, key) { return Object.prototype.hasOwnProperty.call(object, key); }

    function text(value, max) {
      var out = String(value === null || value === undefined ? '' : value).replace(/\s+/g, ' ').replace(/^ | $/g, '');
      return out.length > max ? out.slice(0, max) : out;
    }

    function tokens(value) {
      var raw = String(value || '').toLowerCase().split(/\s+/);
      var out = [];
      for (var i = 0; i < raw.length; i++) { if (raw[i]) { out.push(raw[i]); } }
      return out;
    }

    function words(value) {
      var raw = String(value || '').split(/\s+/);
      var out = [];
      for (var i = 0; i < raw.length; i++) { if (raw[i]) { out.push(raw[i]); } }
      return out;
    }

    function contains(list, value) {
      for (var i = 0; i < list.length; i++) { if (list[i] === value) { return true; } }
      return false;
    }

    function frameOrigin(frame) {
      var raw = frame.getAttribute('src') || '';
      if (!raw) { return null; }
      try {
        var url = new URL(raw, document.baseURI);
        if (url.protocol !== 'http:' && url.protocol !== 'https:') { return null; }
        return url.origin;
      } catch (e) { return null; }
    }

    function refuse(el, reason) {
      refused++;
      el.setAttribute('data-ext-state', 'refused');
      el.setAttribute('data-ext-refused', reason);
    }

    function wire(el) {
      if (el.__webuiExtension) { return; }
      el.__webuiExtension = true;
      var frame = el.querySelector('iframe');
      if (!frame) { refuse(el, 'no-frame'); return; }
      var id = String(el.getAttribute('data-ext-id') || '');
      if (!ID.test(id)) { refuse(el, 'bad-id'); return; }
      var origin = frameOrigin(frame);
      if (!origin) { refuse(el, 'bad-src'); return; }
      var sandbox = tokens(frame.getAttribute('sandbox'));
      if (!contains(sandbox, 'allow-scripts')) { refuse(el, 'no-scripts'); return; }
      if (contains(sandbox, 'allow-same-origin')) { refuse(el, 'same-origin'); return; }
      if (contains(sandbox, 'allow-top-navigation') || contains(sandbox, 'allow-top-navigation-by-user-activation') ||
          contains(sandbox, 'allow-popups') || contains(sandbox, 'allow-modals')) {
        refuse(el, 'over-granted');
        return;
      }
      var grants = {};
      var grantList = words(el.getAttribute('data-ext-capabilities'));
      for (var i = 0; i < grantList.length; i++) {
        if (has(CAPABILITIES, grantList[i])) { grants[grantList[i]] = 1; }
      }
      var slot = {
        el: el, frame: frame, id: id, origin: origin, grants: grants,
        port: null, state: 'idle', inflight: {}, denied: 0
      };
      el.setAttribute('data-ext-state', 'idle');
      el.setAttribute('data-ext-denied', '0');
      slots.push(slot);
      frame.addEventListener('load', function () { load(slot); });
      if (frame.contentWindow) { load(slot); }
    }

    function load(slot) {
      ping(slot);
    }

    function ping(slot) {
      var target = slot.frame.contentWindow;
      if (!target) { return; }
      try {
        target.postMessage({ webui: PROTOCOL, v: VERSION, kind: 'host-ping', id: slot.id }, '*');
      } catch (e) { }
    }

    function onMessage(event) {
      var slot = null;
      for (var i = 0; i < slots.length; i++) {
        if (slots[i].frame.contentWindow === event.source) { slot = slots[i]; break; }
      }
      if (!slot) { return; }
      var data = event.data;
      if (!data || data.webui !== PROTOCOL || data.v !== VERSION) { return; }
      if (event.origin !== 'null') { refused++; return; }
      if (data.kind !== 'hello') { return; }
      if (data.id !== slot.id) { refused++; return; }
      var want = typeof data.doc === 'string' ? data.doc.slice(0, 64) : '';
      if (!want) { refused++; return; }
      if (slot.port && slot.target === want) { return; }
      grant(slot, want);
    }

    function grant(slot, want) {
      var target = slot.frame.contentWindow;
      if (!target) { return; }
      if (slot.port) {
        try { slot.port.close(); } catch (e) { }
        slot.port = null;
      }
      slot.inflight = {};
      var channel = new MessageChannel();
      slot.port = channel.port1;
      slot.target = want;
      channel.port1.onmessage = function (event) { onPortMessage(slot, event.data); };
      handshakes++;
      slot.state = 'connected';
      slot.el.setAttribute('data-ext-state', 'connected');
      var capabilities = [];
      for (var name in slot.grants) {
        if (has(slot.grants, name)) { capabilities.push(name); }
      }
      capabilities.sort();
      try {
        target.postMessage({
          webui: PROTOCOL, v: VERSION, kind: 'grant', id: slot.id, capabilities: capabilities
        }, '*', [channel.port2]);
      } catch (e) {
        slot.port = null;
        slot.state = 'idle';
        slot.el.setAttribute('data-ext-state', 'idle');
      }
    }

    function onPortMessage(slot, data) {
      if (!data || data.webui !== PROTOCOL || data.v !== VERSION) { badFrames++; return; }
      if (data.kind === 'cancel') { cancel(slot, data.id); return; }
      if (data.kind !== 'request') { badFrames++; return; }
      var id = data.id;
      if (typeof id !== 'number' || id < 1 || id > 2147483647 || Math.floor(id) !== id) { badFrames++; return; }
      requests++;
      var method = data.method;
      if (typeof method !== 'string' || method.length > 64 || !has(CAPABILITIES, method) || !has(slot.grants, method)) {
        deny(slot, id, method);
        return;
      }
      if (has(slot.inflight, id)) { badFrames++; replyError(slot, id, { code: 'duplicate-id' }); return; }
      var count = 0;
      for (var key in slot.inflight) { if (has(slot.inflight, key)) { count++; } }
      if (count >= MAX_INFLIGHT) { throttled++; replyError(slot, id, { code: 'busy' }); return; }
      var record = { cancelled: false, timer: 0 };
      slot.inflight[id] = record;
      record.timer = setTimeout(function () { run(slot, id, method, data.params, data.payload); }, 0);
    }

    function deny(slot, id, method) {
      denied++;
      slot.denied++;
      slot.el.setAttribute('data-ext-denied', String(slot.denied));
      var name = typeof method === 'string' ? method.slice(0, 64) : 'invalid';
      var known = Object.prototype.hasOwnProperty.call(denials, name);
      var distinct = 0;
      for (var key in denials) { if (has(denials, key)) { distinct++; } }
      if (known) { denials[name] = denials[name] + 1; }
      else if (distinct < 32) { denials[name] = 1; }
      else { denials.other = (denials.other || 0) + 1; }
      replyError(slot, id, { code: 'undeclared-method', method: name });
    }

    function run(slot, id, method, params, payload) {
      var record = slot.inflight[id];
      if (!record) { return; }
      delete slot.inflight[id];
      if (record.cancelled) { return; }
      var outcome = invoke(slot, method, params, payload);
      if (outcome.ok) { served++; replyOk(slot, id, outcome.value); }
      else { replyError(slot, id, outcome.error); }
    }

    function cancel(slot, id) {
      if (typeof id !== 'number' || !has(slot.inflight, id)) { return; }
      var record = slot.inflight[id];
      record.cancelled = true;
      clearTimeout(record.timer);
      delete slot.inflight[id];
      cancelled++;
      replyError(slot, id, { code: 'cancelled' });
    }

    function invoke(slot, method, params, payload) {
      if (method === 'readDocument') { return { ok: true, value: readDocument() }; }
      if (method === 'writeSelection') { return writeSelection(slot, params, payload); }
      if (method === 'notify') { return notify(slot, params); }
      return { ok: false, error: { code: 'undeclared-method', method: String(method).slice(0, 64) } };
    }

    function param(params, name) {
      if (!params || typeof params !== 'object' || !has(params, name)) { return null; }
      var value = params[name];
      return typeof value === 'string' ? value : null;
    }

    function readDocument() {
      var headings = [];
      var found = document.querySelectorAll('h1,h2,h3,h4,h5,h6');
      for (var i = 0; i < found.length && headings.length < 32; i++) {
        headings.push({
          level: Number(String(found[i].tagName).charAt(1)),
          text: text(found[i].textContent, MAX_FIELD)
        });
      }
      var selection = null;
      try {
        var current = window.getSelection();
        if (current && current.rangeCount > 0 && !current.isCollapsed) { selection = text(String(current), 4096); }
      } catch (e) { selection = null; }
      return {
        title: text(document.title, 200),
        path: String(location.pathname).slice(0, 512),
        headings: headings,
        selection: selection,
        ready: String(document.readyState)
      };
    }

    function region(slot, target, attribute) {
      var id = target || slot.id;
      var found = document.querySelectorAll('[' + attribute + ']');
      for (var i = 0; i < found.length; i++) {
        if (found[i].getAttribute(attribute) === id) { return found[i]; }
      }
      return null;
    }

    function regionId(element) { return element && element.getAttribute ? element.getAttribute('data-webui-extension-output') || '' : ''; }

    function replaceSelection(body) {
      try {
        var current = window.getSelection();
        if (!current || current.rangeCount === 0 || current.isCollapsed) { return false; }
        var range = current.getRangeAt(0);
        var node = range.startContainer;
        var element = node && node.nodeType === 1 ? node : (node ? node.parentElement : null);
        if (!element || !element.closest || !element.closest('[contenteditable]')) { return false; }
        range.deleteContents();
        range.insertNode(document.createTextNode(body));
        return true;
      } catch (e) { return false; }
    }

    function decode(payload) {
      if (typeof payload !== 'string' || payload.length === 0 ||
          payload.length > Math.ceil(MAX_PAYLOAD * 4 / 3) + 4 || !BASE64.test(payload)) {
        return null;
      }
      try {
        var raw = atob(payload);
        if (raw.length > MAX_PAYLOAD) { return null; }
        var bytes = new Uint8Array(raw.length);
        for (var i = 0; i < raw.length; i++) { bytes[i] = raw.charCodeAt(i); }
        return bytes;
      } catch (e) { return null; }
    }

    function decodeText(bytes) {
      try {
        if (typeof TextDecoder !== 'function') { return null; }
        return new TextDecoder('utf-8').decode(bytes);
      } catch (e) { return null; }
    }

    function writeSelection(slot, params, payload) {
      var body = param(params, 'text');
      var markup = param(params, 'html');
      var target = param(params, 'target');
      var present = 0;
      if (body !== null) { present++; }
      if (markup !== null) { present++; }
      if (payload !== undefined && payload !== null) { present++; }
      if (present !== 1) { return { ok: false, error: { code: 'bad-params' } }; }
      if (target !== null && !ID.test(target)) { return { ok: false, error: { code: 'bad-target' } }; }
      if (body !== null && body.length > MAX_TEXT) { return { ok: false, error: { code: 'too-large' } }; }
      if (markup !== null && markup.length > MAX_TEXT) { return { ok: false, error: { code: 'too-large' } }; }
      var bytes = null;
      if (payload !== undefined && payload !== null) {
        bytes = decode(payload);
        if (bytes === null) { return { ok: false, error: { code: 'bad-payload' } }; }
      }
      var sink = region(slot, target, 'data-webui-extension-output');
      if (!sink) {
        if (body !== null && replaceSelection(body)) {
          return { ok: true, value: { written: body.length, target: 'selection' } };
        }
        return { ok: false, error: { code: 'no-target' } };
      }
      if (body !== null) {
        sink.textContent = body;
        return { ok: true, value: { written: body.length, target: regionId(sink) } };
      }
      if (bytes !== null) {
        var decoded = decodeText(bytes);
        if (decoded === null) { return { ok: false, error: { code: 'bad-payload' } }; }
        sink.textContent = decoded;
        return { ok: true, value: { written: decoded.length, target: regionId(sink), binary: bytes.length } };
      }
      var engine = window.WebUIEngine;
      var sanitize = engine && engine.sanitize;
      if (typeof sanitize !== 'function') {
        return { ok: false, error: { code: 'no-sanitizer' } };
      }
      var fragment;
      try { fragment = sanitize(markup, sink); }
      catch (e) { return { ok: false, error: { code: 'bad-markup' } }; }
      sink.appendChild(fragment);
      return { ok: true, value: { appended: true, sanitized: true, target: regionId(sink) } };
    }

    function notify(slot, params) {
      var body = param(params, 'text');
      if (body === null) { return { ok: false, error: { code: 'bad-params' } }; }
      if (body.length > 4096) { body = body.slice(0, 4096); }
      var status = region(slot, null, 'data-webui-extension-status');
      if (status) { status.textContent = body; }
      else if (typeof toast === 'function') { toast(body); }
      else { return { ok: false, error: { code: 'no-target' } }; }
      return { ok: true, value: { notified: true, target: status ? 'region' : 'toast' } };
    }

    function replyOk(slot, id, value) {
      post(slot, { webui: PROTOCOL, v: VERSION, kind: 'response', id: id, ok: true, result: value });
    }

    function replyError(slot, id, error) {
      post(slot, { webui: PROTOCOL, v: VERSION, kind: 'response', id: id, ok: false, error: error });
    }

    function post(slot, message) {
      if (!slot.port) { return; }
      try { slot.port.postMessage(message); } catch (e) { }
    }

    function snapshot() {
      var copy = {};
      for (var key in denials) { if (has(denials, key)) { copy[key] = denials[key]; } }
      return {
        version: VERSION,
        slots: slots.length,
        handshakes: handshakes,
        refused: refused,
        requests: requests,
        served: served,
        denied: denied,
        cancelled: cancelled,
        badFrames: badFrames,
        throttled: throttled,
        denials: copy
      };
    }

    function describe() {
      var out = [];
      for (var i = 0; i < slots.length; i++) {
        var grants = [];
        for (var name in slots[i].grants) { if (has(slots[i].grants, name)) { grants.push(name); } }
        out.push({
          id: slots[i].id, origin: slots[i].origin, state: slots[i].state,
          denied: slots[i].denied, capabilities: grants.sort()
        });
      }
      return out;
    }

    function scan() {
      var found = document.querySelectorAll('[data-webui-extension]');
      for (var i = 0; i < found.length; i++) { wire(found[i]); }
    }

    function stop() {
      window.removeEventListener('message', onMessage);
      for (var i = 0; i < slots.length; i++) {
        if (slots[i].port) { try { slots[i].port.close(); } catch (e) { } }
        slots[i].port = null;
      }
      slots = [];
      if (window.WebUIExtensions === api) {
        try { delete window.WebUIExtensions; } catch (e) { window.WebUIExtensions = undefined; }
      }
    }

    var api = { version: VERSION, scan: scan, stats: snapshot, slots: describe, stop: stop };
    window.WebUIExtensions = api;
    window.addEventListener('message', onMessage);
    scan();
    return api;
  }

  return { install: install };
})();
