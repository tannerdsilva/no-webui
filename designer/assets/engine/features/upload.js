// attrs: data-upload-into data-upload-name-template data-upload-to data-upload-chunk data-upload-active data-no-upload-pick data-webui-upload-tray data-webui-upload-state data-webui-upload-id data-webui-upload-paused data-webui-upload-sha256 data-component-id data-webui-save data-save-name data-save-from data-save-state data-webui-open data-open-state data-open-into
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

