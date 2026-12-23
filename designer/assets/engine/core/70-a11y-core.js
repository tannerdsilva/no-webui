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
      var t = event.target;
      var tag = t && t.tagName ? String(t.tagName).toUpperCase() : '';
      var editable = tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' ||
        !!(t && (t.isContentEditable || (t.closest && t.closest('[contenteditable]'))));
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
        if (editable && binding.ignoresEditable !== true) { continue; }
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
