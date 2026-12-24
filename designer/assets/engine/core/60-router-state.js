
  var UNSAFE_PROTOCOLS = /^(javascript|data|vbscript):/i;

  function stripUrlControlChars(url) {
    return String(url).replace(/[\u0000-\u001F\u007F]/g, '').replace(/^ +| +$/g, '');
  }


  function createRouter(log) {
    var lastReportedRoute = location.pathname + location.search;
    var sendNavigateImpl = null;

    function attachTransport(sendNavigateFn) { sendNavigateImpl = sendNavigateFn; }

    function navigate(url, replace) {
      if (!url) { return; }
      var clean = stripUrlControlChars(url);
      if (!isSafeUrl(clean)) { log.warn('Router.navigate: blocked unsafe URL'); return; }
      var target;
      try { target = new URL(clean, location.href); }
      catch (e) { return; }
      if (target.origin !== location.origin) {
        if (replace) { location.replace(target.href); } else { location.assign(target.href); }
        return;
      }
      var route = target.pathname + target.search;
      try {
        if (replace) { history.replaceState(null, '', route); } else { history.pushState(null, '', route); }
      } catch (e) { return; }
      lastReportedRoute = route;
      if (sendNavigateImpl) { sendNavigateImpl(route, !!replace); }
    }

    function syncFromLocation() {
      var route = location.pathname + location.search;
      if (route === lastReportedRoute) { return; }
      lastReportedRoute = route;
      if (sendNavigateImpl) { sendNavigateImpl(route, false); }
    }

    function interceptLink(event) {
      if (!event || event.type !== 'click' || event.defaultPrevented) { return false; }
      if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) { return false; }
      var link = event.target && event.target.closest ? event.target.closest('a[href]') : null;
      if (!link) { return false; }
      if (link.hasAttribute('download')) { return false; }
      var target = link.getAttribute('target');
      if (target && target !== '_self') { return false; }
      var href = link.getAttribute('href');
      if (!href || href.charAt(0) === '#') { return false; }
      var clean = stripUrlControlChars(href);
      if (!isSafeUrl(clean)) { return false; }
      var resolved;
      try { resolved = new URL(clean, location.href); }
      catch (e) { return false; }
      if (resolved.origin !== location.origin) { return false; }
      if (resolved.protocol !== 'http:' && resolved.protocol !== 'https:') { return false; }
      event.preventDefault();
      navigate(resolved.href, false);
      return true;
    }

    function redirect(url, replace) {
      if (!url) return;
      var clean = stripUrlControlChars(url);
      if (!isSafeUrl(clean)) { log.warn('Router.redirect: blocked unsafe URL'); return; }
      if (replace) location.replace(clean);
      else location.href = clean;
    }

    function reload() { location.reload(); }

    return {
      navigate: navigate, syncFromLocation: syncFromLocation, interceptLink: interceptLink,
      attachTransport: attachTransport, redirect: redirect, reload: reload,
    };
  }

  function createStateStore(log) {
    var store = Object.create(null);
    var subscribers = Object.create(null);

    var PROTO_DENY = ['__proto__', 'constructor', 'prototype'];

    function isSafeKey(key) {
      return PROTO_DENY.indexOf(key) === -1;
    }

    function get(path) {
      if (!path) return undefined;
      var parts = path.split('.');
      var current = store;
      for (var i = 0; i < parts.length; i++) {
        if (current === undefined || current === null) return undefined;
        if (!isSafeKey(parts[i])) return undefined;
        current = current[parts[i]];
      }
      return current;
    }

    function set(path, value) {
      if (!path) return;
      var parts = path.split('.');

      for (var i = 0; i < parts.length; i++) {
        if (!isSafeKey(parts[i])) {
          log.warn('State.set: denied key "' + parts[i] + '" in path "' + path + '"');
          return;
        }
      }
      var current = store;
      for (var i = 0; i < parts.length - 1; i++) {
        if (!current[parts[i]] || typeof current[parts[i]] !== 'object') {
          current[parts[i]] = {};
        }
        current = current[parts[i]];
      }
      current[parts[parts.length - 1]] = value;
      notify(path, value);
    }

    function subscribe(path, callback) {
      if (!path || typeof callback !== 'function') return function () {};
      if (!subscribers[path]) subscribers[path] = [];
      subscribers[path].push(callback);
      return function () {
        var subs = subscribers[path];
        if (subs) {
          var idx = subs.indexOf(callback);
          if (idx !== -1) subs.splice(idx, 1);
        }
      };
    }

    function notify(path, value) {
      var subs = subscribers[path];
      if (subs) {

        var copy = subs.slice();
        for (var i = 0; i < copy.length; i++) {
          try { copy[i](value, path); } catch (e) { log.error('State subscriber error: ' + e.message); }
        }
      }
    }

    function clear() { store = Object.create(null); subscribers = Object.create(null); }

    return { get: get, set: set, subscribe: subscribe, clear: clear };
  }

  function createMessageDispatcher(log, fragmentPatcher, stateStore, router, config) {
    return function handleMessage(msg) {
      if (!msg || !msg.type) {
        log.warn('Received message without type');
        return;
      }

      switch (msg.type) {
        case 'update':
          fragmentPatcher.patch(msg.fragments, msg.seq);
          break;

        case 'navigate':
          router.navigate(msg.url, msg.replace === true);
          break;

        case 'redirect':
          router.redirect(msg.url, msg.replace === true);
          break;

        case 'state':
          if (msg.path) stateStore.set(msg.path, msg.value);
          break;

        case 'reload':
          router.reload();
          break;

        case 'error':
          log.error('Server error [' + (msg.code || 'UNKNOWN') + ']: ' + (msg.message || 'No message'));
          break;

        case 'pong': break;

        case 'token':
          if (msg.token) config.renderToken = msg.token;
          break;

        default:
          dispatchEvent(msg.type, msg);
          break;
      }
    };
  }
  function installStateBindings(stateStore) {
    function bindValue(value) {
      if (value === undefined || value === null) { return ''; }
      return String(value);
    }

    function bindTruth(value) {
      return !(value === undefined || value === null || value === false || value === 0 || value === '' || value === '0' || value === 'false');
    }

    function applyBinding(el, kind, name, value) {
      if (kind === 'text') {
        var text = bindValue(value);
        if (el.textContent !== text) { el.textContent = text; }
        return;
      }
      if (kind === 'attr') {
        var attribute = bindValue(value);
        if (attrNameRefused(el, name) || attrValueRefused(name, attribute)) { return; }
        if (!attribute) { el.removeAttribute(name); return; }
        if (el.getAttribute(name) !== attribute) { el.setAttribute(name, attribute); }
        return;
      }
      if (kind === 'class') {
        try { el.classList.toggle(name, bindTruth(value)); } catch (e) { }
        return;
      }
      var css = bindValue(value);
      if (STYLE_URL.test(css)) { css = ''; }
      try {
        if (!css) { el.style.removeProperty(name); }
        else { el.style.setProperty(name, css); }
      } catch (e) { }
    }

    function bindPairs(spec, kind) {
      var pairs = [];
      var parts = String(spec || '').split(',');
      for (var i = 0; i < parts.length; i++) {
        var part = parts[i].replace(/^ +| +$/g, '');
        if (!part) { continue; }
        if (kind === 'text') { pairs.push(['', part]); continue; }
        var colon = part.indexOf(':');
        if (colon <= 0) { continue; }
        var name = part.slice(0, colon).replace(/^ +| +$/g, '');
        var path = part.slice(colon + 1).replace(/^ +| +$/g, '');
        if (!name || !path) { continue; }
        pairs.push([name, path]);
      }
      return pairs;
    }

    function bindingWriter(el, kind, name) {
      return function (value) { applyBinding(el, kind, name, value); };
    }

    function bindState(el, kind) {
      var pairs = bindPairs(el.getAttribute('data-bind-' + kind), kind);
      if (!pairs.length) { return; }
      var marks = el.__webuiBindings || (el.__webuiBindings = Object.create(null));
      for (var i = 0; i < pairs.length; i++) {
        var name = pairs[i][0];
        var path = pairs[i][1];
        var key = kind + '|' + name + '|' + path;
        if (!marks[key]) { marks[key] = stateStore.subscribe(path, bindingWriter(el, kind, name)); }
        applyBinding(el, kind, name, stateStore.get(path));
      }
    }

    BEHAVIORS['data-bind-text'] = function (el) { bindState(el, 'text'); };
    BEHAVIORS['data-bind-attr'] = function (el) { bindState(el, 'attr'); };
    BEHAVIORS['data-bind-class'] = function (el) { bindState(el, 'class'); };
    BEHAVIORS['data-bind-style'] = function (el) { bindState(el, 'style'); };
  }
