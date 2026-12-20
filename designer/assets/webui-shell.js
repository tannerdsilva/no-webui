'use strict';
var PRECACHE = "__WEBUI_PRECACHE__";
var CACHE = 'webui-shell-v3-' + (PRECACHE.length && PRECACHE[0].h ? PRECACHE[0].h.slice(0, 12) : 'dev');

function hexOf(buffer) {
  var view = new Uint8Array(buffer);
  var text = '';
  for (var index = 0; index < view.length; index++) {
    text += (view[index] < 16 ? '0' : '') + view[index].toString(16);
  }
  return text;
}

function marked(response) {
  return response.arrayBuffer().then(function (body) {
    var headers = new Headers(response.headers);
    headers.set('X-WebUI-Served-By', 'webui-sw-v3');
    return new Response(body, {
      status: response.status,
      statusText: response.statusText,
      headers: headers
    });
  });
}

function precache() {
  return caches.open(CACHE).then(function (cache) {
    var chain = Promise.resolve();
    PRECACHE.forEach(function (entry) {
      chain = chain.then(function () {
        return fetch(entry.u, { cache: 'no-store' }).then(function (response) {
          if (!response.ok) { throw new Error('webui sw: precache fetch failed ' + entry.u); }
          return response.arrayBuffer().then(function (body) {
            return crypto.subtle.digest('SHA-256', body).then(function (digest) {
              if (hexOf(digest) !== entry.h) {
                throw new Error('webui sw: precache hash mismatch ' + entry.u);
              }
              var headers = new Headers();
              headers.set('Content-Type', response.headers.get('Content-Type') || 'application/octet-stream');
              headers.set('X-WebUI-Served-By', 'webui-sw-v3');
              return cache.put(entry.u, new Response(body, { headers: headers }));
            });
          });
        });
      });
    });
    return chain.then(function () {
      return fetch('/', { cache: 'no-store' });
    }).then(function (page) {
      if (!page.ok) { throw new Error('webui sw: precache page failed'); }
      return page.arrayBuffer().then(function (body) {
        var headers = new Headers();
        headers.set('Content-Type', 'text/html; charset=utf-8');
        headers.set('X-WebUI-Served-By', 'webui-sw-v3');
        return cache.put('/', new Response(body, { headers: headers }));
      });
    });
  });
}

self.addEventListener('install', function (event) {
  event.waitUntil(precache().then(function () { return self.skipWaiting(); }));
});

self.addEventListener('activate', function (event) {
  event.waitUntil(caches.keys().then(function (keys) {
    return Promise.all(keys.map(function (key) {
      if (key !== CACHE && key.indexOf('webui-shell-') === 0) { return caches.delete(key); }
      return Promise.resolve(false);
    }));
  }).then(function () {
    return self.clients.claim();
  }).then(function () {
    return self.clients.matchAll({ includeUncontrolled: true, type: 'window' });
  }).then(function (clients) {
    clients.forEach(function (client) {
      client.postMessage({ type: 'webui-drain' });
    });
  }));
});

function serve(request) {
  return caches.open(CACHE).then(function (cache) {
    if (request.mode === 'navigate') {
      return cache.match(request, { ignoreSearch: true }).then(function (hit) {
        return hit || cache.match('/', { ignoreSearch: true });
      }).then(function (hit) {
        if (hit) { return marked(hit); }
        return fetch(request);
      });
    }
    return cache.match(request, { ignoreSearch: true }).then(function (hit) {
      if (hit) { return marked(hit); }
      return fetch(request).then(function (response) {
        if (response.ok) { cache.put(request, response.clone()); }
        return response;
      });
    });
  }).catch(function () {
    return new Response('offline', { status: 503, headers: { 'Content-Type': 'text/plain' } });
  });
}

self.addEventListener('fetch', function (event) {
  var request = event.request;
  if (request.method !== 'GET') { return; }
  var url;
  try { url = new URL(request.url); } catch (error) { return; }
  if (url.origin !== self.location.origin) { return; }
  if (url.pathname === '/ws') { return; }
  event.respondWith(serve(request));
});

self.addEventListener('message', function (event) {
  if (!event.data || event.data.type !== 'webui-drain') { return; }
  event.waitUntil(self.clients.matchAll({ includeUncontrolled: true, type: 'window' }).then(function (clients) {
    clients.forEach(function (client) {
      client.postMessage({ type: 'webui-drain' });
    });
  }));
});
