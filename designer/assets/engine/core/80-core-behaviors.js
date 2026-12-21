  function createBehaviors(log, stateStore, sendEvent) {
    var followMemo = {};
    var scrollMemo = {};
    var openMemo = {};
    var focusMemo = null;
    var openerMemo = {};
    var removalMemo = null;
    var mounted = false;

    installStateBindings(stateStore);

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


    function followReverse(el) {
      try {
        var style = window.getComputedStyle ? window.getComputedStyle(el) : null;
        return !!style && style.flexDirection === 'column-reverse';
      } catch (e) { return false; }
    }

    function gap(el) {
      if (followReverse(el)) { return -el.scrollTop; }
      return el.scrollHeight - el.scrollTop - el.clientHeight;
    }

    function scrollToBottom(el) {
      if (followReverse(el)) { el.scrollTop = 0; }
      else { el.scrollTop = el.scrollHeight; }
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
        if (followMemo[id]) { scrollToBottom(el); }
        return;
      }
      if (memo) { scrollToBottom(el); }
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
      el.addEventListener('scroll', function () { scrollMemo[key] = { top: el.scrollTop, html: el.innerHTML }; }, { passive: true });
      var saved = scrollMemo[key];
      if (saved !== undefined) {
        if (typeof saved === 'number') { el.scrollTop = saved; }
        else if (saved.html === el.innerHTML) { el.scrollTop = saved.top; }
      }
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

    BEHAVIORS['data-dismiss'] = function (el) {
      if (isControl(el)) { return; }
      if (!el.__webuiDismiss) { el.__webuiDismiss = true; dismissEls.push(el); }
      var gate = dismissGate(el);
      if (gate && gate.open) { el.__webuiArmed = true; addLayer(el); }
      else if (!gate && onScreen(el)) { addLayer(el); }
      watchDismiss();
    };

    function dialogDeclaredEvent(el) {
      var node = el;
      while (node && node.nodeType === 1) {
        if (node.hasAttribute('data-component-id')) {
          var component = node.getAttribute('data-component-id');
          if (node.hasAttribute('data-events')) {
            var parts = (node.getAttribute('data-events') || '').split(',');
            for (var i = 0; i < parts.length; i++) {
              var name = parts[i].replace(/^\s+|\s+$/g, '');
              if (name) { return { component: component, event: name }; }
            }
            return null;
          }
          var single = node.getAttribute('data-event');
          return single ? { component: component, event: single } : null;
        }
        node = node.parentNode;
      }
      return null;
    }

    BEHAVIORS['data-dialog'] = function (el) {
      if (el.tagName !== 'DIALOG' || el.__webuiDialog) { return; }
      el.__webuiDialog = true;
      var opener = null;
      if (!el.open) {
        var active = document.activeElement;
        if (active && active !== el && active !== document.body && active !== document.documentElement) { opener = active; }
        try { el.showModal(); } catch (e) { warn('data-dialog', el, e); }
      }
      el.addEventListener('click', function (e) {
        if (e.target !== el) { return; }
        e.stopPropagation();
        el.close();
      });
      el.addEventListener('close', function () {
        var spec = dialogDeclaredEvent(el);
        if (spec && typeof sendEvent === 'function') {
          var closeId = el.getAttribute('data-dialog-close') || '';
          sendEvent(spec.component, spec.event, closeId ? { targetId: closeId } : {});
        }
        if (opener && opener.isConnected && typeof opener.focus === 'function') {
          try { opener.focus(); } catch (e) { }
        }
      });
    };

    BEHAVIORS['data-key-activate'] = function (el) {
      var tag = el.tagName;
      if (tag === 'BUTTON' || tag === 'INPUT' || tag === 'A') { return; }
      el.addEventListener('keydown', function (e) {
        if (e.isComposing || e.keyCode === 229) { return; }
        var key = e.key;
        if (key !== 'Enter' && key !== ' ' && key !== 'Spacebar') { return; }
        if (e.defaultPrevented) { return; }
        e.preventDefault();
        if (typeof el.click === 'function') { el.click(); }
      });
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

    function toastDeclaredEvent(el) {
      var nodes = [el];
      var inner = el.querySelectorAll ? el.querySelectorAll('[data-component-id]') : [];
      for (var i = 0; i < inner.length; i++) { nodes.push(inner[i]); }
      for (var j = 0; j < nodes.length; j++) {
        var node = nodes[j];
        if (!node.hasAttribute('data-component-id')) { continue; }
        if (node.hasAttribute('data-events')) {
          var parts = (node.getAttribute('data-events') || '').split(',');
          for (var k = 0; k < parts.length; k++) {
            var name = parts[k].replace(/^\s+|\s+$/g, '');
            if (name) { return { component: node.getAttribute('data-component-id'), event: name }; }
          }
          continue;
        }
        var single = node.getAttribute('data-event');
        if (single) { return { component: node.getAttribute('data-component-id'), event: single }; }
      }
      return null;
    }

    BEHAVIORS['data-toast-expire'] = function (el) {
      if (el.__webuiExpire) { clearTimeout(el.__webuiExpire); el.__webuiExpire = null; }
      var ms = parseInt(el.getAttribute('data-toast-expire') || '', 10);
      if (!(ms > 0)) { return; }
      el.__webuiExpire = setTimeout(function () {
        el.__webuiExpire = null;
        if (!el.isConnected) { return; }
        var spec = toastDeclaredEvent(el);
        if (spec && typeof sendEvent === 'function') {
          var targetId = el.id || '';
          sendEvent(spec.component, spec.event, targetId ? { targetId: targetId } : {});
        } else {
          closeLayer(el);
        }
        if (el.isConnected && el.parentNode) { el.parentNode.removeChild(el); }
      }, ms);
    };

    BEHAVIORS['data-focus-on-appear'] = function (el) {
      if (el.hasAttribute('data-focus-into')) { return; }
      if (!el.isConnected || typeof el.focus !== 'function') { return; }
      var live = document.activeElement;
      if (live && (live === el || (el.contains && el.contains(live)))) { return; }
      var modal = el.querySelector ? el.querySelector('dialog[open]') : null;
      if (modal && modal.contains(live)) { return; }
      var owner = live && live.closest ? live.closest('dialog[open]') : null;
      if (owner && owner !== el && !(el.contains && el.contains(owner))) { return; }
      if (live && live !== document.body && live !== document.documentElement) {
        var tag = live.tagName;
        var editing = tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' ||
          !!(live.isContentEditable || (live.closest && live.closest('[contenteditable]')));
        if (editing) { return; }
      }
      try { el.focus({ preventScroll: true }); } catch (e) { }
      if (typeof el.setSelectionRange !== 'function') { return; }
      var at = String(el.value || '').length;
      try { el.setSelectionRange(at, at); } catch (e2) { }
    };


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
          scrollToBottom(el);
          el.removeAttribute('data-follow-state');
        } else if (followMemo[id] === false) {
          el.setAttribute('data-follow-state', 'away');
        }
      }
    }

    function capture(fragments) {
      var replaced = false;
      for (var i = 0; i < fragments.length; i++) {
        var op = fragments[i] && fragments[i].op;
        if (op === undefined || op === null || op === 'replace' || op === 'morph' || op === 'remove') { replaced = true; }
      }
      var list = document.querySelectorAll('[data-follow]');
      for (var a = 0; a < list.length; a++) {
        if (list[a].id) { followMemo[list[a].id] = gap(list[a]) <= 24; }
      }
      if (!replaced) { return; }
      list = document.querySelectorAll('[data-scroll-key]');
      for (var b = 0; b < list.length; b++) {
        var key = list[b].getAttribute('data-scroll-key');
        if (key) { scrollMemo[key] = { top: list[b].scrollTop, html: list[b].innerHTML }; }
      }
      list = document.querySelectorAll('details[data-preserve-open]');
      for (var c = 0; c < list.length; c++) {
        if (list[c].id) { openMemo[list[c].id] = !!list[c].open; }
      }
      var active = document.activeElement;
      var decl = active && active.closest ? active.closest('[data-focus-return]') : null;
      focusMemo = decl ? { active: active, target: decl.getAttribute('data-focus-return') || decl.id } : null;
      removalMemo = [];
      var holders = document.querySelectorAll('[data-focus-return]');
      for (var r = 0; r < holders.length; r++) {
        if (holders[r].id) { removalMemo.push(holders[r].id); }
      }
    }

    function restoreRemovedOpener() {
      var recorded = removalMemo;
      removalMemo = null;
      if (!recorded) { return; }
      var active = document.activeElement;
      if (active && active !== document.body && active !== document.documentElement && active.isConnected) { return; }
      for (var i = 0; i < recorded.length; i++) {
        var id = recorded[i];
        if (document.getElementById(id)) { continue; }
        var opener = openerMemo[id];
        if (!opener) { continue; }
        var target = document.getElementById(opener);
        if (!target || typeof target.focus !== 'function') { continue; }
        try { target.focus(); } catch (e) { }
      }
    }

    function restore(nodes) {
      for (var i = 0; i < nodes.length; i++) { applyAll(nodes[i]); }
      syncFollow();
      restoreRemovedOpener();
      var memo = focusMemo;
      focusMemo = null;
      if (!memo || !memo.target) { return; }
      if (memo.active && memo.active.isConnected) { return; }
      var target = document.getElementById(memo.target);
      if (target && target.focus) { try { target.focus(); } catch (e) { } }
    }

    function onDocClick(e) {
      if (e.target && e.target.closest && e.target.closest('[data-drawer-toggle]')) { return; }
      var top = topLayer();
      if (top && !top.contains(e.target)) { closeLayer(top); }
    }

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

    function mount() {
      if (mounted) { return; }
      mounted = true;
      document.addEventListener('click', onDocClick);
      document.addEventListener('click', onOpenerClick, true);
      document.addEventListener('keydown', onOpenerKey, true);
      document.addEventListener('click', onPopoverClick, true);
      if (typeof MutationObserver === 'function') {
        popoverWatch = new MutationObserver(onPopoverMutation);
        popoverWatch.observe(document, { attributes: true, childList: true, subtree: true, attributeFilter: ['data-open'] });
      }
    }

    function destroy() {
      if (mounted) {
        document.removeEventListener('click', onDocClick);
        document.removeEventListener('click', onOpenerClick, true);
        document.removeEventListener('keydown', onOpenerKey, true);
        document.removeEventListener('click', onPopoverClick, true);
      }
      mounted = false;
      if (popoverWatch) { popoverWatch.disconnect(); popoverWatch = null; }
      openerPending = null;
      layers = [];
      dismissEls = [];
      if (dismissWatch) { dismissWatch.disconnect(); dismissWatch = null; }
      followMemo = {};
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


  return {
    init: init,
    destroy: destroy,
    perfTier: PERF_TIER,




    on: {
      afterPatch: function (fn) { return addHook(afterPatchHooks, fn); },
      ready: function (fn) { return addHook(readyHooks, fn); },
    },

    sanitize: function (html, el) {
      if (!instance) { return null; }
      return instance.fragmentPatcher.sanitize(html, el);
    },

    _reset: function () { instance = null; },
    _getInstance: function () { return instance; },
  };
})();

(function () {
  var meta = document.querySelector('meta[name="webui-config"]');
  if (!meta) return;
  var raw = meta.getAttribute('content');
  if (!raw) return;
  var cfg;
  try { cfg = JSON.parse(raw); } catch (e) { return; }
  window.WebUIEngine.init(cfg);
})();
