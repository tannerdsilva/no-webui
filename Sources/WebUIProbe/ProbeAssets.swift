// the probe-only media behaviors evicted from the engine shards.
//
// `data-webui-save` and `data-webui-open` are not engine features: only the media
// pipeline probe (`Media.swift`) renders them, so the upload shard no longer
// registers them and the probe ships this fragment beside its page instead. the
// open behavior hands a picked file to the upload shard through
// `window.WebUIEngine.upload.file(zone, file)` and falls back to the zone's own
// file input when that api is absent.
//
// W3-I28 wires this literal into `Media.swift`; nothing reads it yet.

/// probe-only media behaviors evicted from the engine shards.
enum ProbeAssets {
	/// the `probe-media` module fragment: a module envelope around the two
	/// behaviors the media probe's page declares (`data-webui-save`,
	/// `data-webui-open`). the js carries no comments, matching the shipped
	/// client bytes it is served beside.
	static let mediaModules: String = #"""
	window.WebUIEngineExtModules = window.WebUIEngineExtModules || {};
	window.WebUIEngineExtModules["probe-media"] = function (host) {
	  var BEHAVIORS = {};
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
	          if (zone) {
	            var upload = window.WebUIEngine && window.WebUIEngine.upload;
	            if (upload && typeof upload.file === 'function') { upload.file(zone, file); } else { fallback(zone); }
	          }
	        });
	      }).catch(function (error) {
	        if (error && error.name === 'AbortError') { el.setAttribute('data-open-state', 'cancelled'); return; }
	        fallback(zone);
	      });
	    });
	  };
	  for (var k in BEHAVIORS) { if (Object.prototype.hasOwnProperty.call(BEHAVIORS, k)) { host.behavior(k, BEHAVIORS[k]); } }
	  return function () {};
	};
	"""#
}
