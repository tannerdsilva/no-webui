  var LOST_OPEN_WARNED = {};
  var RETAINED_OPEN = {};
    function inputStateKey(el, index) {
      var form = el.form || (el.closest ? el.closest('form') : null);
      var scope = form ? (form.id || form.getAttribute('name') || '') : '';
      return scope + '|' + (el.id || el.name || index);
    }

    function skipsRestore(el) {
      return !!(el.hasAttribute && el.hasAttribute('data-no-restore'));
    }

    function caretOffset(el) {
      var selection = null;
      try { selection = window.getSelection ? window.getSelection() : null; } catch (e) { selection = null; }
      if (!selection || selection.rangeCount === 0) { return null; }
      var range = selection.getRangeAt(0);
      if (!el.contains(range.startContainer)) { return null; }
      var pre = range.cloneRange();
      pre.selectNodeContents(el);
      try { pre.setEnd(range.startContainer, range.startOffset); } catch (e) { return null; }
      return pre.toString().length;
    }

    function setCaretOffset(el, offset) {
      if (typeof offset !== 'number') { return; }
      var selection = null;
      try { selection = window.getSelection ? window.getSelection() : null; } catch (e) { return; }
      if (!selection) { return; }
      var range = document.createRange();
      var walker = document.createTreeWalker(el, typeof NodeFilter === 'undefined' ? 4 : NodeFilter.SHOW_TEXT, null);
      var remaining = offset;
      var node = null;
      while ((node = walker.nextNode())) {
        if (remaining <= node.data.length) { range.setStart(node, remaining); break; }
        remaining -= node.data.length;
      }
      if (!node) { range.selectNodeContents(el); }
      range.collapse(true);
      try { selection.removeAllRanges(); selection.addRange(range); } catch (e) { }
    }

    function saveInputState(root) {
      var state = {};
      var inputs = root.querySelectorAll('input, textarea, select');
      var active = null;
      try { active = document.activeElement; } catch (e) { active = null; }
      for (var i = 0; i < inputs.length; i++) {
        var el = inputs[i];
        if (skipsRestore(el)) continue;
        var key = inputStateKey(el, i);
        var record = { value: el.value };
        if (el.type === 'checkbox' || el.type === 'radio') {
          record.checked = el.checked;
        }
        try {
          record.selectionStart = el.selectionStart;
          record.selectionEnd = el.selectionEnd;
        } catch (e) { }
        if (active === el) record.focused = true;
        state[key] = record;
        saveScroll(el, el.id || el.name || String(i), state);
      }
      var scrollers = root.querySelectorAll('div, section, ul, ol, main, aside, nav, [tabindex]');
      var editables = root.querySelectorAll('[contenteditable]');
      for (var c = 0; c < editables.length; c++) {
        var ce = editables[c];
        if (skipsRestore(ce)) continue;
        var crec = { caret: caretOffset(ce) };
        if (active === ce) crec.focused = true;
        state['edit:' + inputStateKey(ce, c)] = crec;
      }
      for (var j = 0; j < scrollers.length; j++) {
        var sc = scrollers[j];
        if (sc.tagName === 'TEXTAREA') continue;
        saveScroll(sc, sc.id || sc.name || '', state);
      }
      saveScroll(root, '__root', state);
      if (active && root.contains(active)) {
        var tag = active.tagName;
        var isForm = tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT';
        if (!isForm && active.id) {
          state['focus:' + active.id] = { focus: true };
        }
      }
      if (root.tagName === 'DETAILS') {
        state['details:r'] = { open: !!root.open };
      }
      var detailsAll = root.querySelectorAll('details');
      for (var d = 0; d < detailsAll.length; d++) {
        state['details:' + detailsKey(detailsAll[d], d)] = { open: !!detailsAll[d].open };
      }
      return state;
    }

    function detailsKey(el, index) {
      if (el.getAttribute) {
        var k = el.getAttribute('data-webui-key');
        if (k) return 'k:' + k;
        if (el.id) return 'id:' + el.id;
      }
      return 'i:' + index;
    }

    function findDroppedDetail(stateKey) {
      var dk = stateKey.slice(8);
      if (dk.indexOf('k:') === 0) {
        var v = dk.slice(2);
        if (!v || v.indexOf('"') >= 0 || v.indexOf('\\') >= 0) return null;
        try { return document.querySelector('[data-webui-key="' + v + '"]'); } catch (e) { return null; }
      }
      if (dk.indexOf('id:') === 0) return document.getElementById(dk.slice(3));
      return null;
    }

    function retainOpen(fragmentId, stateKey, open) {
      var box = RETAINED_OPEN[fragmentId] || (RETAINED_OPEN[fragmentId] = {});
      box[stateKey] = open;
      var keys = Object.keys(box);
      if (keys.length > 400) {
        var oldest = keys[0];
        delete box[oldest];
        log.debug('evicted retained open state for #' + fragmentId + ' (' + oldest + ')');
      }
    }

    function saveScroll(el, key, state) {
      if (!key) return;
      if (!el.scrollTop && !el.scrollLeft) return;
      state['scroll:' + key] = { sTop: el.scrollTop, sLeft: el.scrollLeft };
    }


    function safeSetSelectionRange(el, start, end) {
      try {
        if (typeof el.setSelectionRange === 'function') {
          el.setSelectionRange(start, end);
        }
      } catch (e) { }
    }

    function restoreInputState(fragmentId, state) {
      if (!state) return;
      var root = document.getElementById(fragmentId);
      if (!root) return;
      restoreInputStateIn(root, state, fragmentId);
    }

    function restoreInputStateIn(root, state, fragmentId) {
      if (!state || !root) return;
      var inputs = root.querySelectorAll('input, textarea, select');
      var focusTarget = null;
      var focusState = null;
      for (var i = 0; i < inputs.length; i++) {
        var el = inputs[i];
        if (skipsRestore(el)) continue;
        var key = inputStateKey(el, i);
        var saved = state[key];
        if (saved) {
          if (saved.value !== undefined && el.value !== saved.value) {
            el.value = saved.value;
          }
          if (saved.checked !== undefined && (el.type === 'checkbox' || el.type === 'radio')) {
            el.checked = saved.checked;
          }
          if (saved.selectionStart !== undefined && saved.selectionEnd !== undefined) {
            safeSetSelectionRange(el, saved.selectionStart, saved.selectionEnd);
          }
          if (saved.focused) {
            focusTarget = el;
            focusState = saved;
          }
        }
        var scrollKey = 'scroll:' + (el.id || el.name || String(i));
        if (state[scrollKey]) {
          el.scrollTop = state[scrollKey].sTop;
          el.scrollLeft = state[scrollKey].sLeft;
        }
      }
      var editables = root.querySelectorAll('[contenteditable]');
      for (var c = 0; c < editables.length; c++) {
        var ce = editables[c];
        if (skipsRestore(ce)) continue;
        var crec = state['edit:' + inputStateKey(ce, c)];
        if (!crec) continue;
        if (crec.focused && typeof ce.focus === 'function') {
          try { ce.focus(); } catch (e) { }
          if (crec.caret !== null && crec.caret !== undefined) { setCaretOffset(ce, crec.caret); }
        }
      }
      for (var sk in state) {
        if (sk.indexOf('scroll:') !== 0) continue;
        var targetId = sk.slice(7);
        if (targetId === '__root') {
          root.scrollTop = state[sk].sTop;
          root.scrollLeft = state[sk].sLeft;
          continue;
        }
        var target = document.getElementById(targetId);
        if (target) {
          target.scrollTop = state[sk].sTop;
          target.scrollLeft = state[sk].sLeft;
        }
      }
      for (var fk in state) {
        if (fk.indexOf('focus:') !== 0) continue;
        var focusEl = document.getElementById(fk.slice(6));
        if (focusEl && typeof focusEl.focus === 'function') {
          try { focusEl.focus(); } catch (e) { }
        }
        break;
      }
      if (focusTarget && typeof focusTarget.focus === 'function') {
        try {
          focusTarget.focus();
          if (focusState && focusState.selectionStart !== undefined && focusState.selectionEnd !== undefined) {
            safeSetSelectionRange(focusTarget, focusState.selectionStart, focusState.selectionEnd);
          }
        } catch (e) { }
      }
      var restoredOpen = {};
      if (root.tagName === 'DETAILS' && state['details:r']) {
        restoredOpen['details:r'] = true;
        if (!!root.open !== !!state['details:r'].open) { root.open = !!state['details:r'].open; }
      }
      var detailsNow = root.querySelectorAll('details');
      for (var dn = 0; dn < detailsNow.length; dn++) {
        var det = detailsNow[dn];
        var dk = 'details:' + detailsKey(det, dn);
        var rec = state[dk];
        if (!rec) continue;
        restoredOpen[dk] = true;
        if (!!det.open !== !!rec.open) { det.open = !!rec.open; }
      }
      var retained = RETAINED_OPEN[fragmentId];
      if (retained) {
        for (var rk in retained) {
          if (restoredOpen[rk]) { delete retained[rk]; continue; }
          var rel = findDroppedDetail(rk);
          if (!rel) continue;
          if (!!rel.open !== !!retained[rk]) { rel.open = !!retained[rk]; }
          delete retained[rk];
        }
        if (!Object.keys(retained).length) delete RETAINED_OPEN[fragmentId];
      }
      for (var ok in state) {
        if (ok.indexOf('details:') !== 0 || restoredOpen[ok]) continue;
        var dk2 = ok.slice(8);
        if (dk2.indexOf('k:') === 0 || dk2.indexOf('id:') === 0) {
          retainOpen(fragmentId, ok, !!state[ok].open);
          continue;
        }
        if (!state[ok].open) continue;
        var warnKey = fragmentId + '|' + ok;
        if (!LOST_OPEN_WARNED[warnKey]) {
          LOST_OPEN_WARNED[warnKey] = true;
          log.warn('Patch for #' + fragmentId + ' dropped a row with captured open state (' + ok + ') — the state cannot be restored');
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
      var drafts = document.querySelectorAll('[data-draft-id]');
      for (var d = 0; d < drafts.length; d++) {
        if (drafts[d].id) { draftMemo[drafts[d].id] = drafts[d].getAttribute('data-draft-id'); }
      }
      if (!replaced) { return; }
      list = document.querySelectorAll('[data-scroll-key]');
      for (var b = 0; b < list.length; b++) {
        var key = list[b].getAttribute('data-scroll-key');
        if (key) { scrollMemo[key] = list[b].scrollTop; }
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
      syncDrafts();
      var memo = focusMemo;
      focusMemo = null;
      if (!memo || !memo.target) { return; }
      if (memo.active && memo.active.isConnected) { return; }
      var target = document.getElementById(memo.target);
      if (target && target.focus) { try { target.focus(); } catch (e) { } }
    }
