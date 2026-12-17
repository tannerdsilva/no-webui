  var BEHAVIORS = {};

  function createBehaviors(log, stateStore) {
    var followMemo = {};
    var draftMemo = {};
    var scrollMemo = {};
    var openMemo = {};
    var focusMemo = null;
    var openerMemo = {};
    var removalMemo = null;
    var mounted = false;

    function warn(name, el, e) {
      log.warn('behavior ' + name + ' failed on ' + (el.id ? '#' + el.id : el.tagName) + ': ' + e);
    }

    function bind(el, name, fn) {
      var marks = el.__webuiBound || (el.__webuiBound = {});
      if (marks[name]) { return; }
      marks[name] = true;
      try { fn(el); } catch (e) { warn(name, el, e); }
    }

    function each(root, name) {
      var out = [];
      if (!root || (root.nodeType !== 1 && root.nodeType !== 9)) { return out; }
      if (root.nodeType === 1 && root.hasAttribute(name)) { out.push(root); }
      var list = root.querySelectorAll('[' + name + ']');
      for (var i = 0; i < list.length; i++) { out.push(list[i]); }
      return out;
    }

    function applyOne(el, name) {
      if (el.closest && el.closest('[data-webui-island]')) { return; }
      bind(el, name, BEHAVIORS[name]);
    }

    function applyAll(root) {
      for (var name in BEHAVIORS) {
        if (!BEHAVIORS.hasOwnProperty(name)) { continue; }
        var els = each(root, name);
        for (var i = 0; i < els.length; i++) { applyOne(els[i], name); }
      }
    }


    function gap(el) {
      return el.scrollHeight - el.scrollTop - el.clientHeight;
    }



    BEHAVIORS['data-follow'] = function (el) {
      if (el.getAttribute('data-follow') === 'off') { return; }
      var id = el.id;
      el.addEventListener('scroll', function () {
        if (gap(el) <= 24) { el.removeAttribute('data-follow-state'); }
        else { el.setAttribute('data-follow-state', 'away'); }
      }, { passive: true });
      if (!id) { return; }
      var memo = followMemo[id];
      if (memo === undefined) {
        followMemo[id] = gap(el) <= 24;
        if (followMemo[id]) { el.scrollTop = el.scrollHeight; }
        return;
      }
      if (memo) { el.scrollTop = el.scrollHeight; }
      else { el.setAttribute('data-follow-state', 'away'); }
    };

    BEHAVIORS['data-reading-keys'] = function (el) {
      el.addEventListener('keydown', function (e) {
        if (!el.contains(document.activeElement)) { return; }
        var handled = true;
        if (e.key === 'ArrowUp') { el.scrollTop = Math.max(0, el.scrollTop - 40); }
        else if (e.key === 'PageUp') { el.scrollTop = Math.max(0, el.scrollTop - el.clientHeight); }
        else if (e.key === 'Home') { el.scrollTop = 0; }
        else if (e.key === 'End') { el.scrollTop = el.scrollHeight; }
        else if (e.key === 'Escape') {
          if (topLayer()) { return; }
          el.scrollTop = el.scrollHeight;
        } else { handled = false; }
        if (handled) { e.preventDefault(); }
      });
    };

    BEHAVIORS['data-scroll-key'] = function (el) {
      var key = el.getAttribute('data-scroll-key');
      if (!key) { return; }
      el.addEventListener('scroll', function () { scrollMemo[key] = el.scrollTop; }, { passive: true });
      if (scrollMemo[key] !== undefined) { el.scrollTop = scrollMemo[key]; }
    };

    BEHAVIORS['data-scroll-to'] = function (el) {
      el.addEventListener('click', function (e) {
        var id = el.getAttribute('data-scroll-to') || '';
        if (!id) {
          e.preventDefault();
          try { window.scrollTo({ top: 0, behavior: 'smooth' }); }
          catch (err) { window.scrollTo(0, 0); }
          return;
        }
        var target = document.getElementById(id);
        if (!target) { return; }
        e.preventDefault();
        try { target.scrollIntoView({ behavior: 'smooth', block: 'start' }); }
        catch (err) { target.scrollIntoView(); }
        target.setAttribute('data-scroll-flash', '');
        if (target.__webuiFlash) { clearTimeout(target.__webuiFlash); }
        target.__webuiFlash = setTimeout(function () {
          target.removeAttribute('data-scroll-flash');
          target.__webuiFlash = null;
        }, 1400);
      });
    };

    BEHAVIORS['data-draft-id'] = function (el) {
      var key = 'webui-draft:' + el.getAttribute('data-draft-id');
      if (!el.value) {
        try {
          var saved = sessionStorage.getItem(key);
          if (saved) { el.value = saved; }
        } catch (e) { }
      }
      el.addEventListener('input', function () {
        try { sessionStorage.setItem(key, el.value); } catch (e) { }
      });
    };

    function noteOpener(target) {
      var el = target && target.closest ? target.closest('[data-focus-return]') : null;
      if (!el || !el.id) { return; }
      openerMemo[el.id] = el.getAttribute('data-focus-return') || el.id;
    }

    function onOpenerClick(e) { noteOpener(e.target); }

    function onOpenerKey(e) {
      var k = e.key;
      if (k !== 'Enter' && k !== ' ' && k !== 'Spacebar') { return; }
      noteOpener(e.target);
    }

    BEHAVIORS['data-focus-return'] = function () { };

    BEHAVIORS['data-dismiss'] = function (el) {
      if (isControl(el)) { return; }
      if (!el.__webuiDismiss) { el.__webuiDismiss = true; dismissEls.push(el); }
      var gate = dismissGate(el);
      if (gate && gate.open) { el.__webuiArmed = true; addLayer(el); }
      else if (!gate && onScreen(el)) { addLayer(el); }
      watchDismiss();
    };


    BEHAVIORS['data-theme-choice'] = function () { if (THEME_PRESS) { THEME_PRESS(); } };

    BEHAVIORS['data-preserve-open'] = function (el) {
      if (el.tagName !== 'DETAILS' || !el.id) { return; }
      if (openMemo[el.id] !== undefined) { el.open = openMemo[el.id]; }
    };



    function syncFollow() {
      var list = document.querySelectorAll('[data-follow]');
      for (var i = 0; i < list.length; i++) {
        var el = list[i];
        var id = el.id;
        if (!id || el.getAttribute('data-follow') === 'off') { continue; }
        if (el.closest && el.closest('[data-webui-island]')) { continue; }
        if (followMemo[id] === true) {
          el.scrollTop = el.scrollHeight;
          el.removeAttribute('data-follow-state');
        } else if (followMemo[id] === false) {
          el.setAttribute('data-follow-state', 'away');
        }
      }
    }

    function syncDrafts() {
      var list = document.querySelectorAll('[data-draft-id]');
      for (var i = 0; i < list.length; i++) {
        var el = list[i];
        if (!el.id || (el.closest && el.closest('[data-webui-island]'))) { continue; }
        var identity = el.getAttribute('data-draft-id');
        var prior = draftMemo[el.id];
        var seed = el.getAttribute('data-draft-value');
        if (prior !== undefined && prior !== identity && seed !== null) {
          el.value = seed;
          try { sessionStorage.setItem('webui-draft:' + identity, seed); } catch (e) { }
        } else if (!el.value) {
          try {
            var saved = sessionStorage.getItem('webui-draft:' + identity);
            if (saved) { el.value = saved; }
          } catch (e) { }
        }
        draftMemo[el.id] = identity;
      }
    }



    function onDocClick(e) {
      if (e.target && e.target.closest && e.target.closest('[data-drawer-toggle]')) { return; }
      var top = topLayer();
      if (top && !top.contains(e.target)) { closeLayer(top); }
    }


    function mount() {
      if (mounted) { return; }
      mounted = true;
      document.addEventListener('click', onDocClick);
      document.addEventListener('click', onOpenerClick, true);
      document.addEventListener('keydown', onOpenerKey, true);
    }

    function destroy() {
      if (mounted) {
        document.removeEventListener('click', onDocClick);
        document.removeEventListener('click', onOpenerClick, true);
        document.removeEventListener('keydown', onOpenerKey, true);
      }
      mounted = false;
      layers = [];
      dismissEls = [];
      if (dismissWatch) { dismissWatch.disconnect(); dismissWatch = null; }
      followMemo = {};
      draftMemo = {};
      scrollMemo = {};
      openMemo = {};
      focusMemo = null;
      openerMemo = {};
      removalMemo = null;
    }

    return {
      mount: mount,
      apply: applyAll,
      capture: capture,
      restore: restore,
      escape: escape,
      destroy: destroy,
    };
  }

