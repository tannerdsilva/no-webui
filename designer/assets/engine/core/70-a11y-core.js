    function platformIsMac(hint) {
      if (typeof hint === 'string' && hint) {
        var h = hint.toLowerCase();
        return h === 'macos' || h === 'mac' || h === 'darwin' || h === 'macintel';
      }
      try {
        if (navigator.userAgentData && typeof navigator.userAgentData.platform === 'string') {
          return /mac/i.test(navigator.userAgentData.platform);
        }
      } catch (e) { }
      try { return /mac/i.test(navigator.platform || ''); } catch (e) { return false; }
    }

    function keymapMods(names, mac) {
      var set = { shift: false, control: false, option: false, command: false };
      for (var i = 0; i < names.length; i++) {
        var name = names[i];
        if (name === 'primary' || name === 'mod') { set[mac ? 'command' : 'control'] = true; }
        else if (name === 'shift') { set.shift = true; }
        else if (name === 'control' || name === 'ctrl') { set.control = true; }
        else if (name === 'option' || name === 'alt') { set.option = true; }
        else if (name === 'command' || name === 'meta' || name === 'cmd') { set.command = true; }
      }
      return set;
    }

    function keymapMatch(event, config) {
      var table = config && config.keymap;
      if (!table || !table.length) { return null; }
      if (event.isComposing || event.keyCode === 229) { return null; }
      if (event.defaultPrevented) { return null; }
      if (event.target && event.target.closest && event.target.closest('[data-webui-island]')) { return null; }
      var mac = platformIsMac(config.platform);
      var pressed = {
        shift: !!event.shiftKey,
        control: !!event.ctrlKey,
        option: !!event.altKey,
        command: !!event.metaKey,
      };
      for (var i = 0; i < table.length; i++) {
        var binding = table[i];
        if (!binding) { continue; }
        var want = keymapMods(binding.mods || [], mac);
        if (want.shift !== pressed.shift || want.control !== pressed.control ||
            want.option !== pressed.option || want.command !== pressed.command) { continue; }
        if (binding.code) {
          if (event.code !== binding.code) { continue; }
        } else if (binding.key) {
          var typed = String(event.key || '');
          var expected = String(binding.key);
          if (typed.length === 1 && expected.length === 1) {
            if (typed.toLowerCase() !== expected.toLowerCase()) { continue; }
          } else if (typed !== expected) {
            continue;
          }
        } else {
          continue;
        }
        return binding;
      }
      return null;
    }

  function dispatchEvent(name, detail) {
    try {
      document.dispatchEvent(new CustomEvent(name, { detail: detail }));
    } catch (e) {  }
  }

  var instance = null;

  var modalFocus = null;
  var modalDeclared = null;
  function focusablesIn(root) {
    var sel = 'button, [href], input, select, textarea, [tabindex], summary';
    var list = [];
    var all = root.querySelectorAll(sel);
    for (var i = 0; i < all.length; i++) {
      var el = all[i];
      if (!el.disabled && el.getAttribute('tabindex') !== '-1') list.push(el);
    }
    return list;
  }
  function declaredReturnIn(root) {
    var el = root.querySelector('[data-focus-return]');
    if (!el) { return null; }
    return el.getAttribute('data-focus-return') || el.id || null;
  }
  function restoreModalFocus() {
    if (document.querySelector('.modal-overlay')) { return; }
    if (!modalFocus && !modalDeclared) { return; }
    var opener = modalFocus;
    var declared = modalDeclared;
    modalFocus = null;
    modalDeclared = null;
    var target = declared ? document.getElementById(declared) : null;
    if (target && typeof target.focus === 'function') {
      try { target.focus(); return; } catch (e) { }
    }
    if (opener && typeof opener.focus === 'function') {
      try { opener.focus(); } catch (e) { }
    }
  }
  document.addEventListener('focusout', function (e) {
    var from = e.target;
    var to = e.relatedTarget;
    if (!from || !from.closest) return;
    var fromModal = from.closest('.modal-overlay');
    var toModal = to && to.closest ? to.closest('.modal-overlay') : null;
    if (!fromModal && toModal) { modalFocus = from; modalDeclared = declaredReturnIn(toModal); }
  }, true);
  document.addEventListener('keydown', function (e) {
    if (e.key !== 'Tab') return;
    if (!e.target || !e.target.closest) return;
    var modal = e.target.closest('.modal-overlay');
    if (!modal) return;
    var f = focusablesIn(modal);
    if (!f.length) return;
    if (e.shiftKey && e.target === f[0]) { e.preventDefault(); f[f.length - 1].focus(); }
    else if (!e.shiftKey && e.target === f[f.length - 1]) { e.preventDefault(); f[0].focus(); }
  }, true);

    var layers = [];
    var dismissEls = [];
    var dismissWatch = null;
    function fire(el) {
      el.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
    }

    function isControl(el) {
      var tag = el.tagName;
      return tag === 'BUTTON' || tag === 'A' || tag === 'INPUT' || tag === 'SELECT' ||
        tag === 'TEXTAREA' || el.getAttribute('role') === 'button';
    }

    function onScreen(el) {
      return !!el.isConnected && el.getClientRects().length > 0;
    }

    function topLayer() {
      var live = [];
      for (var i = 0; i < layers.length; i++) { if (onScreen(layers[i])) { live.push(layers[i]); } }
      layers = live;
      return live.length ? live[live.length - 1] : null;
    }

    function layerIndex(el) {
      for (var i = 0; i < layers.length; i++) { if (layers[i] === el) { return i; } }
      return -1;
    }

    function addLayer(el) {
      if (layerIndex(el) === -1) { layers.push(el); }
    }

    function dropLayer(el) {
      var at = layerIndex(el);
      if (at !== -1) { layers.splice(at, 1); }
    }

    function openHolder(el) {
      if (el.hasAttribute('data-open')) { return el; }
      return el.closest ? el.closest('[data-open]') : null;
    }

    function drawerHolder(el) {
      var up = el.parentElement;
      while (up && up !== document.documentElement) {
        if (up.id) {
          var toggles = up.querySelectorAll('[data-drawer-toggle]');
          for (var i = 0; i < toggles.length; i++) {
            if (toggles[i].getAttribute('data-drawer-toggle') === up.id) { return up; }
          }
        }
        up = up.parentElement;
      }
      return null;
    }

    function dismissGate(el) {
      var open = openHolder(el);
      if (open) { return { open: true }; }
      if (drawerHolder(el)) { return { open: false }; }
      return null;
    }

    function watchDismiss() {
      if (dismissWatch || typeof MutationObserver !== 'function') { return; }
      dismissWatch = new MutationObserver(syncDismiss);
      dismissWatch.observe(document, { attributes: true, subtree: true, attributeFilter: ['data-open'] });
    }

    function syncDismiss() {
      for (var i = 0; i < dismissEls.length; i++) {
        var el = dismissEls[i];
        if (!el.isConnected) { continue; }
        var gate = dismissGate(el);
        if (!gate) {
          if (el.__webuiArmed) { dropLayer(el); }
          continue;
        }
        if (gate.open) { el.__webuiArmed = true; addLayer(el); }
        else if (el.__webuiArmed) { dropLayer(el); }
      }
    }

    function closeLayer(el) {
      if (el.hasAttribute('data-open')) { el.removeAttribute('data-open'); return; }
      var holder = el.closest ? el.closest('[data-open]') : null;
      if (holder) { holder.removeAttribute('data-open'); return; }
      if (el.tagName === 'DETAILS') { el.open = false; return; }
      fire(el.querySelector('button[data-dismiss], a[data-dismiss], [role=button][data-dismiss]') || el);
    }
    function escape(e) {
      var target = e.target;
      var overlay = target && target.closest ? target.closest('.modal-overlay') : null;
      if (overlay) {
        var control = overlay.querySelector('[data-dismiss]');
        if (control) { fire(control); }
        restoreModalFocus();
        return;
      }
      var top = topLayer();
      if (top) { closeLayer(top); }
    }
