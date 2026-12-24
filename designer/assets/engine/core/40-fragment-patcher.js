  var LOST_ANCHOR_WARNED = {};
  var REPLACEMENT_ID_WARNED = {};
  var NO_KEY_WARNED = {};

  document.addEventListener('document', function (e) {
    var msg = e && e.detail;
    if (!msg) { return; }
    var root = document.documentElement;
    if (!root) { return; }
    if (msg.lang !== undefined && msg.lang !== null) { root.lang = String(msg.lang); }
    if (msg.dir !== undefined && msg.dir !== null) { root.dir = String(msg.dir); }
  });

  function createCleanMorph(log) {
    var radioMorphPlans = null;

    function owns(object, key) {
      return Object.prototype.hasOwnProperty.call(object, key);
    }

    function cloneValue(value, kind) {
      if (kind === 'select') { return Array.isArray(value) ? value.slice() : []; }
      return value;
    }

    function equalValue(a, b, kind) {
      if (kind === 'select') {
        var left = Array.isArray(a) ? a.slice().sort() : [];
        var right = Array.isArray(b) ? b.slice().sort() : [];
        if (left.length !== right.length) { return false; }
        for (var i = 0; i < left.length; i++) { if (left[i] !== right[i]) { return false; } }
        return true;
      }
      return a === b;
    }

    function formScope(el) {
      var form = null;
      try { form = el.form || (el.closest ? el.closest('form') : null); } catch (e) { form = null; }
      if (!form) { return ''; }
      return form.id || form.getAttribute('name') || '';
    }

    function tagType(el) {
      var type = el.getAttribute ? (el.getAttribute('type') || '') : '';
      return String(el.tagName || '') + ':' + type;
    }

    function controlKind(el) {
      if (!el || el.nodeType !== 1) { return null; }
      var tag = el.tagName;
      if (tag === 'INPUT') {
        var type = (el.getAttribute('type') || 'text').toLowerCase();
        if (type === 'file') { return 'file'; }
        if (type === 'checkbox') { return 'checkbox'; }
        if (type === 'radio') { return 'radio'; }
        return 'text';
      }
      if (tag === 'TEXTAREA') { return 'textarea'; }
      if (tag === 'SELECT') { return 'select'; }
      if (tag === 'DETAILS') { return 'details'; }
      if (el.hasAttribute && el.hasAttribute('contenteditable')) {
        var editable = el.getAttribute('contenteditable');
        if (editable !== null && String(editable).toLowerCase() !== 'false') { return 'contenteditable'; }
      }
      return null;
    }

    function controlKey(el) {
      if (el.id) { return 'id:' + el.id; }
      var name = el.getAttribute ? (el.getAttribute('name') || '') : '';
      var scope = formScope(el);
      if (scope && name) {
        if (el.type === 'radio') { return 'fn:' + scope + '|' + name + '|' + (el.value || ''); }
        return 'fn:' + scope + '|' + name;
      }
      var key = el.getAttribute ? el.getAttribute('data-webui-key') : null;
      if (key) { return 'k:' + key; }
      var ancestor = el.closest ? el.closest('[data-webui-key]') : null;
      if (ancestor) {
        var ancestorKey = ancestor.getAttribute('data-webui-key');
        if (ancestorKey) {
          if (name) { return 'ak:' + ancestorKey + '|' + name; }
          return 'ak:' + ancestorKey + '|' + tagType(el);
        }
      }
      return null;
    }

    function radioGroupKey(el) {
      var name = el.getAttribute ? (el.getAttribute('name') || '') : '';
      return 'rg:' + formScope(el) + '|' + name;
    }

    function isFocused(el, kind) {
      var active = null;
      try { active = document.activeElement; } catch (e) { active = null; }
      if (!active) { return false; }
      if (active === el) { return true; }
      if (kind === 'contenteditable' && el.contains) { return el.contains(active); }
      return false;
    }

    function skipsRestore(el) {
      return !!(el.hasAttribute && el.hasAttribute('data-no-restore'));
    }

    function warnNoKey(el, kind) {
      var label = kind + '|' + tagType(el);
      if (!NO_KEY_WARNED[label]) {
        NO_KEY_WARNED[label] = true;
        log.debug('clean morph: control without a stable controlKey (' + label + ') cannot restore across replacements');
      }
    }

    function serverSelectValues(node) {
      var out = [];
      var options = node.querySelectorAll ? node.querySelectorAll('option') : (node.options || []);
      for (var i = 0; i < options.length; i++) {
        if (options[i].hasAttribute && options[i].hasAttribute('selected')) { out.push(options[i].value); }
      }
      if (!node.multiple && !out.length && options.length) { out.push(options[0].value); }
      return out;
    }

    function defaultSelectValues(select) {
      var out = [];
      var options = select.options || [];
      for (var i = 0; i < options.length; i++) {
        if (options[i].defaultSelected) { out.push(options[i].value); }
      }
      if (!select.multiple && !out.length && options.length) { out.push(options[0].value); }
      return out;
    }

    function liveSelectValues(select) {
      var out = [];
      var options = select.options || [];
      for (var i = 0; i < options.length; i++) {
        if (options[i].selected) { out.push(options[i].value); }
      }
      return out;
    }

    function applySelectValues(select, values) {
      var list = Array.isArray(values) ? values : [];
      var options = select.options || [];
      for (var i = 0; i < options.length; i++) {
        options[i].selected = list.indexOf(options[i].value) !== -1;
      }
    }

    function serverValue(node, kind) {
      if (!node) { return null; }
      if (kind === 'text') {
        if (!node.getAttribute) { return ''; }
        var attr = node.getAttribute('value');
        return attr === null ? '' : attr;
      }
      if (kind === 'textarea' || kind === 'contenteditable') {
        return node.textContent === null || node.textContent === undefined ? '' : node.textContent;
      }
      if (kind === 'checkbox' || kind === 'radio') {
        return !!(node.hasAttribute && node.hasAttribute('checked'));
      }
      if (kind === 'select') { return serverSelectValues(node); }
      if (kind === 'details') { return !!(node.hasAttribute && node.hasAttribute('open')); }
      return null;
    }

    function readBefore(el, kind) {
      if (el.__webuiServer !== undefined) { return cloneValue(el.__webuiServer, kind); }
      if (kind === 'text' || kind === 'textarea') {
        return el.defaultValue === undefined ? '' : el.defaultValue;
      }
      if (kind === 'checkbox' || kind === 'radio') { return !!el.defaultChecked; }
      if (kind === 'select') { return defaultSelectValues(el); }
      if (kind === 'contenteditable') { return el.textContent || ''; }
      if (kind === 'details') { return !!el.open; }
      return null;
    }

    function readLive(el, kind) {
      if (kind === 'text' || kind === 'textarea') { return el.value; }
      if (kind === 'checkbox' || kind === 'radio') { return !!el.checked; }
      if (kind === 'select') { return liveSelectValues(el); }
      if (kind === 'contenteditable') { return el.textContent || ''; }
      if (kind === 'details') { return !!el.open; }
      return null;
    }

    function setTextValue(el, value) {
      var next = value === null || value === undefined ? '' : String(value);
      try {
        if (el.value !== next) { el.value = next; }
      } catch (e) {
        log.warn('Could not set value for ' + (el.id || el.name || 'input') + ': ' + e);
      }
    }

    function writeLive(el, kind, value) {
      if (kind === 'text' || kind === 'textarea') { setTextValue(el, value); return; }
      if (kind === 'checkbox' || kind === 'radio') { el.checked = !!value; return; }
      if (kind === 'select') { applySelectValues(el, value); return; }
      if (kind === 'contenteditable') {
        el.textContent = value === null || value === undefined ? '' : String(value);
        return;
      }
      if (kind === 'details') { el.open = !!value; return; }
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

    function captureSelection(el) {
      var rec = {};
      try {
        rec.selectionStart = el.selectionStart;
        rec.selectionEnd = el.selectionEnd;
      } catch (e) { }
      return rec;
    }

    function restoreSelection(el, rec) {
      if (!rec || rec.selectionStart === undefined || rec.selectionStart === null) { return; }
      try {
        if (typeof el.setSelectionRange === 'function') {
          el.setSelectionRange(rec.selectionStart, rec.selectionEnd === undefined ? rec.selectionStart : rec.selectionEnd);
        }
      } catch (e) { }
    }

    function schedulePending(el, kind, server, live) {
      el.__webuiPending = {
        kind: kind,
        serverValue: cloneValue(server, kind),
        liveValue: cloneValue(live, kind)
      };
      if (el.__webuiPendingBound) { return; }
      el.__webuiPendingBound = true;
      el.addEventListener('compositionstart', function () { el.__webuiComposing = true; });
      el.addEventListener('compositionend', function () { el.__webuiComposing = false; });
      el.addEventListener('blur', function () {
        var pending = el.__webuiPending;
        el.__webuiPending = null;
        if (!pending || el.__webuiComposing) { return; }
        var now = readLive(el, pending.kind);
        if (equalValue(now, pending.liveValue, pending.kind)) {
          writeLive(el, pending.kind, pending.serverValue);
          el.__webuiServer = cloneValue(pending.serverValue, pending.kind);
        }
      });
    }

    function clearPending(el) {
      el.__webuiPending = null;
    }

    function makePlan(el, source, kind) {
      var incoming = serverValue(source, kind);
      var before = readBefore(el, kind);
      var live = readLive(el, kind);
      var dirty = !equalValue(live, before, kind);
      var focused = isFocused(el, kind);
      var decision = 'adopt';
      if (focused) { decision = 'keep'; }
      else if (dirty && !equalValue(incoming, before, kind)) { decision = 'adopt'; }
      else if (dirty) { decision = 'keep'; }
      var plan = {
        kind: kind,
        serverValue: incoming,
        serverValueBefore: before,
        dirty: dirty,
        focused: focused,
        decision: decision,
        liveValue: cloneValue(live, kind),
        pendingServerValue: focused ? cloneValue(incoming, kind) : null
      };
      if (kind === 'text' || kind === 'textarea') {
        var sel = captureSelection(el);
        plan.selectionStart = sel.selectionStart;
        plan.selectionEnd = sel.selectionEnd;
      }
      if (kind === 'contenteditable') { plan.caret = caretOffset(el); }
      return plan;
    }

    function applyControl(el, plan) {
      var kind = plan.kind;
      if (kind === 'text' || kind === 'textarea') {
        if (kind === 'textarea') {
          try { el.defaultValue = plan.serverValue === null ? '' : String(plan.serverValue); } catch (e) { }
        }
        if (plan.decision === 'adopt') {
          setTextValue(el, plan.serverValue);
        } else if (el.value !== plan.liveValue) {
          setTextValue(el, plan.liveValue);
        }
        if (plan.focused) { restoreSelection(el, plan); }
        el.__webuiServer = plan.serverValue === null ? '' : plan.serverValue;
        if (plan.focused) { schedulePending(el, kind, plan.serverValue, plan.liveValue); }
        else { clearPending(el); }
        return;
      }
      if (kind === 'checkbox' || kind === 'radio') {
        el.checked = plan.decision === 'keep' ? !!plan.liveValue : !!plan.serverValue;
        el.__webuiServer = !!plan.serverValue;
        if (plan.focused) { schedulePending(el, kind, plan.serverValue, plan.liveValue); }
        return;
      }
      if (kind === 'select') {
        writeLive(el, kind, plan.decision === 'keep' ? plan.liveValue : plan.serverValue);
        el.__webuiServer = cloneValue(plan.serverValue, kind);
        if (plan.focused) { schedulePending(el, kind, plan.serverValue, plan.liveValue); }
        return;
      }
      if (kind === 'contenteditable') {
        if (plan.decision === 'adopt') {
          var text = plan.serverValue === null || plan.serverValue === undefined ? '' : String(plan.serverValue);
          if (el.textContent !== text) { el.textContent = text; }
        } else if (plan.focused && plan.caret !== null && plan.caret !== undefined) {
          setCaretOffset(el, plan.caret);
        }
        el.__webuiServer = plan.serverValue === null || plan.serverValue === undefined ? '' : plan.serverValue;
        if (plan.focused) { schedulePending(el, kind, plan.serverValue, plan.liveValue); }
        return;
      }
      if (kind === 'details') {
        el.open = plan.decision === 'keep' ? !!plan.liveValue : !!plan.serverValue;
        el.__webuiServer = !!plan.serverValue;
        return;
      }
    }

    function applyServerDirect(el, source, kind) {
      if (kind === 'file') { return; }
      var incoming = serverValue(source, kind);
      if (kind === 'textarea') {
        try { el.defaultValue = incoming === null ? '' : String(incoming); } catch (e) { }
      }
      writeLive(el, kind, incoming);
      el.__webuiServer = cloneValue(incoming, kind);
    }

    function controlsIn(root) {
      var out = [];
      if (!root) { return out; }
      var selector = 'input, textarea, select, details, [contenteditable]';
      if (root.nodeType === 1 && root.matches && root.matches(selector)) { out.push(root); }
      if (root.querySelectorAll) {
        var list = root.querySelectorAll(selector);
        for (var i = 0; i < list.length; i++) { out.push(list[i]); }
      }
      return out;
    }

    function beginMorph(targetRoot, incomingRoot) {
      radioMorphPlans = null;
      var controls = controlsIn(targetRoot);
      var targetRadios = [];
      for (var i = 0; i < controls.length; i++) {
        if (controlKind(controls[i]) === 'radio') { targetRadios.push(controls[i]); }
      }
      if (!targetRadios.length) { return; }
      var incomingRadios = [];
      var incomingControls = controlsIn(incomingRoot);
      for (var j = 0; j < incomingControls.length; j++) {
        if (controlKind(incomingControls[j]) === 'radio') { incomingRadios.push(incomingControls[j]); }
      }
      var groups = {};
      var groupOrder = [];
      for (var r = 0; r < targetRadios.length; r++) {
        var radio = targetRadios[r];
        var groupKey = radioGroupKey(radio);
        var group = groups[groupKey];
        if (!group) {
          group = { radios: [], incoming: [], anyFocused: false, anyDirty: false };
          groups[groupKey] = group;
          groupOrder.push(groupKey);
        }
        var before = readBefore(radio, 'radio');
        var live = readLive(radio, 'radio');
        var dirty = !equalValue(live, before, 'radio');
        if (isFocused(radio, 'radio')) { group.anyFocused = true; }
        if (dirty) { group.anyDirty = true; }
        group.radios.push({ el: radio, live: live, before: before, dirty: dirty });
      }
      for (var k = 0; k < incomingRadios.length; k++) {
        var incoming = incomingRadios[k];
        var incomingGroup = radioGroupKey(incoming);
        if (groups[incomingGroup]) { groups[incomingGroup].incoming.push(incoming); }
      }
      radioMorphPlans = new Map();
      for (var gi = 0; gi < groupOrder.length; gi++) {
        var current = groups[groupOrder[gi]];
        var decision = (current.anyFocused || current.anyDirty) ? 'keep' : 'adopt';
        for (var ri = 0; ri < current.radios.length; ri++) {
          var entry = current.radios[ri];
          var entryKey = controlKey(entry.el);
          var sourceRadio = null;
          for (var si = 0; si < current.incoming.length; si++) {
            var candidate = current.incoming[si];
            if (entryKey && controlKey(candidate) === entryKey) { sourceRadio = candidate; break; }
            if (entry.el.value === candidate.value) { sourceRadio = candidate; }
          }
          var serverChecked = sourceRadio ? !!(sourceRadio.hasAttribute && sourceRadio.hasAttribute('checked')) : false;
          radioMorphPlans.set(entry.el, {
            kind: 'radio',
            serverValue: serverChecked,
            serverValueBefore: entry.before,
            dirty: entry.dirty,
            focused: isFocused(entry.el, 'radio'),
            decision: decision,
            liveValue: entry.live,
            pendingServerValue: null
          });
        }
      }
    }

    function endMorph() {
      radioMorphPlans = null;
    }

    function planFor(target, source, kind) {
      if (kind === 'radio' && radioMorphPlans && radioMorphPlans.has(target)) {
        return radioMorphPlans.get(target);
      }
      return makePlan(target, source, kind);
    }

    function saveInputState(root) {
      var state = { controls: {}, radios: {}, scrollers: [], focusId: null };
      if (!root) { return state; }
      var controls = controlsIn(root);
      var radioGroups = {};
      var radioOrder = [];
      var active = null;
      try { active = document.activeElement; } catch (e) { active = null; }
      for (var i = 0; i < controls.length; i++) {
        var el = controls[i];
        if (skipsRestore(el)) { continue; }
        if (el.type === 'file') { continue; }
        var kind = controlKind(el);
        if (!kind || kind === 'file') { continue; }
        var key = controlKey(el);
        if (!key) { warnNoKey(el, kind); continue; }
        if (kind === 'radio') {
          var groupKey = radioGroupKey(el);
          var group = radioGroups[groupKey];
          if (!group) {
            group = { anyFocused: false, anyDirty: false, checked: {}, focusedKey: null };
            radioGroups[groupKey] = group;
            radioOrder.push(groupKey);
          }
          var radioBefore = readBefore(el, kind);
          var radioLive = readLive(el, kind);
          var radioDirty = !equalValue(radioLive, radioBefore, kind);
          var radioFocused = isFocused(el, kind);
          if (radioFocused) { group.anyFocused = true; group.focusedKey = key; }
          if (radioDirty) { group.anyDirty = true; }
          group.checked[key] = radioLive;
          continue;
        }
        var before = readBefore(el, kind);
        var live = readLive(el, kind);
        var dirty = !equalValue(live, before, kind);
        var focused = isFocused(el, kind);
        if (!dirty && !focused) { continue; }
        var rec = {
          kind: kind,
          key: key,
          value: live,
          live: live,
          before: before,
          dirty: dirty,
          focused: focused
        };
        if (kind === 'text' || kind === 'textarea') {
          var sel = captureSelection(el);
          rec.selectionStart = sel.selectionStart;
          rec.selectionEnd = sel.selectionEnd;
        }
        if (kind === 'contenteditable') { rec.caret = caretOffset(el); }
        state.controls[key] = rec;
      }
      for (var rg = 0; rg < radioOrder.length; rg++) {
        var radioGroup = radioGroups[radioOrder[rg]];
        if (radioGroup.anyFocused || radioGroup.anyDirty) {
          state.radios[radioOrder[rg]] = radioGroup;
        }
      }
      if (active && root.contains && root.contains(active)) {
        var tag = active.tagName;
        var isForm = tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT';
        if (!isForm && active.id) { state.focusId = active.id; }
      }
      var scrollers = root.querySelectorAll ? root.querySelectorAll('[data-scroll-key], [id]') : [];
      for (var s = 0; s < scrollers.length; s++) {
        var scroller = scrollers[s];
        if (scroller.tagName === 'TEXTAREA') { continue; }
        if (!scroller.scrollTop && !scroller.scrollLeft) { continue; }
        var scrollKey = scroller.getAttribute('data-scroll-key') || scroller.id;
        if (!scrollKey) { continue; }
        state.scrollers.push({
          key: scrollKey,
          sTop: scroller.scrollTop,
          sLeft: scroller.scrollLeft,
          html: scroller.innerHTML
        });
      }
      if (root.scrollTop || root.scrollLeft) {
        state.scrollers.push({
          key: '__root',
          sTop: root.scrollTop,
          sLeft: root.scrollLeft,
          html: root.innerHTML
        });
      }
      return state;
    }

    function restoreInputState(fragmentId, state) {
      if (!state) { return; }
      var root = document.getElementById(fragmentId);
      if (!root) { return; }
      restoreInputStateIn(root, state, fragmentId);
    }

    function restoreInputStateIn(root, state, fragmentId) {
      if (!state || !root) { return; }
      var controls = controlsIn(root);
      var focusRadio = null;
      for (var i = 0; i < controls.length; i++) {
        var el = controls[i];
        if (skipsRestore(el)) { continue; }
        if (el.type === 'file') { continue; }
        var kind = controlKind(el);
        if (!kind || kind === 'file') { continue; }
        var key = controlKey(el);
        if (!key) { continue; }
        if (kind === 'radio') {
          var group = state.radios[radioGroupKey(el)];
          if (!group) { continue; }
          var radioServer = serverValue(el, kind);
          var radioChoice = radioServer;
          if (group.anyFocused || group.anyDirty) {
            if (owns(group.checked, key)) { radioChoice = !!group.checked[key]; }
          }
          el.checked = !!radioChoice;
          el.__webuiServer = !!radioServer;
          if (group.focusedKey === key) { focusRadio = el; }
          continue;
        }
        var saved = state.controls[key];
        if (!saved || saved.kind !== kind) { continue; }
        var server = serverValue(el, kind);
        var adopt = true;
        if (saved.focused) { adopt = false; }
        else if (saved.dirty) { adopt = !equalValue(server, saved.before, kind); }
        if (kind === 'text' || kind === 'textarea') {
          if (kind === 'textarea') {
            try { el.defaultValue = server === null ? '' : String(server); } catch (e) { }
          }
          if (!adopt && saved.value !== undefined && el.value !== saved.value) {
            try {
              el.value = saved.value;
            } catch (e) {
              log.warn('Could not restore value for ' + (el.id || el.name || 'input') + ': ' + e);
            }
          } else if (adopt && el.value !== server) {
            setTextValue(el, server);
          }
          if (saved.focused) {
            if (typeof el.focus === 'function') { try { el.focus(); } catch (e) { } }
            restoreSelection(el, saved);
            schedulePending(el, kind, server, saved.value);
          }
          el.__webuiServer = server === null ? '' : server;
          continue;
        }
        if (kind === 'checkbox') {
          el.checked = adopt ? !!server : !!saved.value;
          el.__webuiServer = !!server;
          if (saved.focused) {
            if (typeof el.focus === 'function') { try { el.focus(); } catch (e) { } }
            schedulePending(el, kind, server, saved.value);
          }
          continue;
        }
        if (kind === 'select') {
          applySelectValues(el, adopt ? server : saved.value);
          el.__webuiServer = cloneValue(server, kind);
          if (saved.focused) {
            if (typeof el.focus === 'function') { try { el.focus(); } catch (e) { } }
            schedulePending(el, kind, server, saved.value);
          }
          continue;
        }
        if (kind === 'contenteditable') {
          var text = adopt ? server : saved.value;
          var next = text === null || text === undefined ? '' : String(text);
          if (el.textContent !== next) { el.textContent = next; }
          el.__webuiServer = server === null || server === undefined ? '' : server;
          if (saved.focused) {
            if (typeof el.focus === 'function') { try { el.focus(); } catch (e) { } }
            if (saved.caret !== null && saved.caret !== undefined) { setCaretOffset(el, saved.caret); }
            schedulePending(el, kind, server, saved.value);
          }
          continue;
        }
        if (kind === 'details') {
          el.open = adopt ? !!server : !!saved.value;
          el.__webuiServer = !!server;
          continue;
        }
      }
      if (focusRadio && typeof focusRadio.focus === 'function') {
        try { focusRadio.focus(); } catch (e) { }
      }
      if (state.focusId) {
        var focusEl = document.getElementById(state.focusId);
        if (focusEl && typeof focusEl.focus === 'function') { try { focusEl.focus(); } catch (e) { } }
      }
      if (state.scrollers && state.scrollers.length) {
        for (var s = 0; s < state.scrollers.length; s++) {
          var rec = state.scrollers[s];
          var target = null;
          if (rec.key === '__root') {
            target = root;
          } else {
            var pool = root.querySelectorAll ? root.querySelectorAll('[data-scroll-key], [id]') : [];
            for (var p = 0; p < pool.length; p++) {
              if (pool[p].id === rec.key || pool[p].getAttribute('data-scroll-key') === rec.key) {
                target = pool[p];
                break;
              }
            }
            if (!target) { target = document.getElementById(rec.key); }
          }
          if (!target) { continue; }
          if (target.innerHTML !== rec.html) { continue; }
          target.scrollTop = rec.sTop;
          target.scrollLeft = rec.sLeft;
        }
      }
    }

    return {
      controlKind: controlKind,
      controlKey: controlKey,
      serverValue: serverValue,
      skipsRestore: skipsRestore,
      beginMorph: beginMorph,
      endMorph: endMorph,
      planFor: planFor,
      applyControl: applyControl,
      applyServerDirect: applyServerDirect,
      saveInputState: saveInputState,
      restoreInputState: restoreInputState,
      restoreInputStateIn: restoreInputStateIn
    };
  }

  function createFragmentPatcher(log) {
    var stateRestore = createCleanMorph(log);
    var lastSeq = -1;
    var pending = {};
    var settleMs = 5000;
    var transitionInFlight = false;
    var callbackPending = false;
    var queued = [];

    var OPS = { replace: 1, append: 1, text: 1, morph: 1, setAttr: 1, removeAttr: 1, setStyle: 1, toggleClass: 1, setProp: 1, reorder: 1, remove: 1 };
    var COALESCE = { replace: 1, morph: 1, text: 1 };

    function patch(fragments, seq, optimistic) {
      if (!fragments || !fragments.length) return;

      if (seq !== undefined && seq !== null) {
        if (seq <= lastSeq) {
          log.warn('Dropping duplicate/out-of-order update seq=' + seq + ' (last=' + lastSeq + ')');
          return;
        }
        lastSeq = seq;
      }

      log.debug('Patching ' + fragments.length + ' fragment(s)' + (seq !== undefined ? ' seq=' + seq : ''));

      if (optimistic) {
        applyFragments(fragments, true);
        return;
      }
      enqueue(fragments);
    }

    function enqueue(fragments) {
      for (var i = 0; i < fragments.length; i++) {
        var f = fragments[i];
        var coalesced = false;
        if (owns(COALESCE, f.op === undefined || f.op === null ? 'replace' : String(f.op))) {
          for (var j = 0; j < queued.length; j++) {
            if (queued[j].id === f.id) { queued[j] = f; coalesced = true; break; }
          }
        }
        if (!coalesced) { queued.push(f); }
      }
      flush(false);
    }

    function flush(waited) {
      if (!queued.length) return;
      if (callbackPending) return;
      var batch = queued;
      queued = [];
      if (!waited && !transitionInFlight && wantsTransition(batch)) {
        runTransition(batch);
        return;
      }
      applyFragments(batch, false);
    }

    function wantsTransition(fragments) {
      if (typeof document.startViewTransition !== 'function') return false;
      var mm = (typeof window.matchMedia === 'function') ? window.matchMedia : null;
      if (mm && mm('(prefers-reduced-motion: reduce)').matches) return false;
      for (var i = 0; i < fragments.length; i++) {
        var f = fragments[i];
        if (f && f.op !== undefined && f.op !== null && f.op !== 'replace' && f.op !== 'morph' && f.op !== 'remove') return false;
        if (f && f.transition === false) return false;
        var el = f && f.id ? regionElement(f.id) : null;
        if (el && el.closest && el.closest('[data-webui-transition="off"]')) return false;
      }
      return true;
    }

    function runTransition(fragments) {
      transitionInFlight = true;
      callbackPending = true;
      var started = false;
      var done = function () { transitionInFlight = false; callbackPending = false; flush(true); };
      try {
        var vt = document.startViewTransition(function () {
          applyFragments(fragments, false);
          callbackPending = false;
          flush(true);
        });
        started = true;
        var fin = vt && vt.finished;
        if (fin && typeof fin.then === 'function') {
          fin.then(done, done);
        } else {
          transitionInFlight = false;
          callbackPending = false;
        }
      } catch (e) {
        started = false;
      }
      if (!started) {
        transitionInFlight = false;
        callbackPending = false;
        applyFragments(fragments, false);
        flush(true);
      }
    }

    function fragmentValid(f, op) {
      if (!f.id) { return false; }
      switch (op) {
        case 'replace':
        case 'append':
        case 'morph': return typeof f.html === 'string';
        case 'text': return f.text !== undefined && f.text !== null;
        case 'setAttr':
        case 'setStyle':
        case 'setProp': return typeof f.name === 'string' && f.name.length > 0 && f.value !== undefined && f.value !== null;
        case 'removeAttr':
        case 'toggleClass': return typeof f.name === 'string' && f.name.length > 0;
        case 'reorder': return Array.isArray(f.order);
        case 'remove': return true;
        default: return false;
      }
    }

    function applyFragments(fragments, optimistic) {
      if (beforePatchHooks.length) { runHooks(beforePatchHooks, fragments); }
      var changed = [];
      var removedAny = false;
      for (var i = 0; i < fragments.length; i++) {
        var f = fragments[i];
        if (!f) { continue; }
        var op = (f.op === undefined || f.op === null) ? 'replace' : String(f.op);
        if (!owns(OPS, op)) {
          log.warn('Unknown fragment op "' + op + '" for #' + f.id + ' \u2014 skipped');
          continue;
        }
        if (!fragmentValid(f, op)) {
          if (optimistic) { continue; }
          log.warn('Invalid fragment at index ' + i);
          continue;
        }
        var existed = (op === 'replace' || op === 'morph' || op === 'remove') ? !!regionElement(f.id) : false;
        if (optimistic) {
          if (op === 'replace' || op === 'morph') { armPending(f.id); }
        } else {
          clearPending(f.id);
        }
        var node = null;
        try {
          switch (op) {
            case 'text':
              setTextContent(f.id, f.text === undefined || f.text === null ? '' : String(f.text));
              node = document.getElementById(f.id);
              break;
            case 'append':
              node = appendChildFragment(f.id, f.html, f.before);
              break;
            case 'morph':
              node = morphElement(f.id, f.html);
              break;
            case 'setAttr':
              node = setAttrOp(f.id, f.name, f.value);
              break;
            case 'removeAttr':
              node = removeAttrOp(f.id, f.name);
              break;
            case 'setStyle':
              node = setStyleOp(f.id, f.name, f.value);
              break;
            case 'toggleClass':
              node = toggleClassOp(f.id, f.name, f.force);
              break;
            case 'setProp':
              node = setPropOp(f.id, f.name, f.value);
              break;
            case 'reorder':
              node = reorderOp(f.id, f.order);
              break;
            case 'remove':
              node = removeOp(f.id);
              break;
            default:
              replaceElement(f.id, f.html);
              node = regionElement(f.id);
              break;
          }
        } catch (e) {
          log.warn('Fragment op "' + op + '" failed for #' + f.id + ': ' + e);
        }
        if (node) { changed.push(node); }
        else if (existed) { removedAny = true; }
      }
      if (changed.length || removedAny) { refreshIslandRegions(changed); }
      runHooks(afterPatchHooks, changed);
    }

    function setTextContent(id, value, scope) {
      var el = regionElement(id, scope);
      if (!el) { log.warn('Element not found: #' + id); return; }
      if (el.textContent === value) { return; }
      if (el.childNodes.length === 1 && el.firstChild.nodeType === 3) {
        el.firstChild.data = value;
        return;
      }
      el.textContent = value;
    }

    function appendChildFragment(id, html, before, scope) {
      var container = regionElement(id, scope);
      if (!container) { log.warn('Element not found: #' + id); return null; }
      var fragment = sanitizeFragment(html, container);
      var first = fragment.firstChild;
      if (!first) { return null; }
      if (first.nodeType === 1 && first.id && document.getElementById(first.id)) {
        return null;
      }
      var anchor = null;
      if (before) {
        anchor = regionElement(before, scope);
        if (anchor && !container.contains(anchor)) { anchor = null; }
        if (!anchor) { log.warn('append anchor #' + before + ' not found in #' + id + ' — appended at the end'); }
      }
      if (anchor) { container.insertBefore(fragment, anchor); }
      else { container.appendChild(fragment); }
      return first.nodeType === 1 ? first : container;
    }

    function armPending(id) {
      var el = regionElement(id);
      if (!el) return;
      clearPending(id);
      pending[id] = { html: el.outerHTML, timer: null };
      var record = pending[id];
      record.timer = setTimeout(function () {
        if (!pending[id]) return;
        var saved = pending[id].html;
        delete pending[id];
        replaceElement(id, saved);
        log.warn('optimistic patch for #' + id + ' rolled back (no confirmation)');
      }, settleMs);
    }

    function clearPending(id) {
      var record = pending[id];
      if (!record) return;
      if (record.timer) clearTimeout(record.timer);
      delete pending[id];
    }

    function sanitizeFragment(html, el) {
      var range = document.createRange();
      range.selectNode(el);
      var frag = range.createContextualFragment(html);
      var offenders = Array.prototype.slice.call(frag.querySelectorAll('*'));
      var pendingTemplates = Array.prototype.slice.call(frag.querySelectorAll('template'));
      while (pendingTemplates.length) {
        var t = pendingTemplates.shift();
        pendingTemplates = pendingTemplates.concat(Array.prototype.slice.call(t.content.querySelectorAll('template')));
        offenders = offenders.concat(Array.prototype.slice.call(t.content.querySelectorAll('*')));
      }
      for (var i = 0; i < offenders.length; i++) {
        var node = offenders[i];
        if (tagRefused(node)) {
          if (node.parentNode) { node.parentNode.removeChild(node); }
          continue;
        }
        var attrs = node.attributes;
        for (var j = attrs.length - 1; j >= 0; j--) {
          var name = attrs[j].name;
          if (attrNameRefused(node, name)) {
            node.removeAttribute(name);
            continue;
          }
          if (attrValueRefused(name, node.getAttribute(name))) {
            if (String(name).toLowerCase() === 'style') { node.removeAttribute(name); }
            else { node.setAttribute(name, ''); }
          }
        }
      }
      return frag;
    }

    function scopeAllows(scope, el) {
      if (!el) { return false; }
      if (el === document.documentElement || el === document.body) { return false; }
      var region = el.closest ? el.closest('[data-webui-island]') : null;
      if (region) {
        var owned = false;
        for (var r = 0; r < scope.length; r++) {
          if (scope[r] === region) { owned = true; break; }
        }
        if (!owned) { return false; }
      }
      for (var i = 0; i < scope.length; i++) {
        var root = scope[i];
        if (!root) { continue; }
        if (el === root) { return true; }
        if (root.contains && root.contains(el)) { return true; }
      }
      return false;
    }

    function scopeOwnsRoot(scope, el) {
      for (var i = 0; i < scope.length; i++) {
        if (scope[i] === el) { return true; }
      }
      return false;
    }

    function regionElement(id, scope) {
      if (!id) { return null; }
      var el = document.getElementById(id);
      if (!el) {
        var escaped = String(id).replace(/["\\]/g, '\\$&');
        el = document.querySelector('[data-component-id="' + escaped + '"]');
      }
      if (!el) { return null; }
      if (scope && !scopeAllows(scope, el)) { return null; }
      return el;
    }

    function replaceElement(id, html, scope) {
      var el = regionElement(id, scope);
      if (!el) {
        log.warn('Element not found: #' + id);
        return;
      }

      var fragment = sanitizeFragment(html, el);

      if (!fragment.firstChild) {
        el.remove();
        log.debug('Removed #' + id);
        return;
      }

      var root = fragment.firstElementChild || null;
      if (!root) {
        var rootKids = fragment.childNodes;
        for (var ri = 0; ri < rootKids.length; ri++) {
          if (rootKids[ri].nodeType === 1) { root = rootKids[ri]; break; }
        }
      }
      if (root && root.id !== id) {
        root.setAttribute('id', id);
        if (!REPLACEMENT_ID_WARNED[id]) {
          REPLACEMENT_ID_WARNED[id] = true;
          log.warn('Replacement for #' + id + ' lacked id="' + id + '" on its root — re-stamped id on the replacement root');
        }
      }

      if (el.hasAttribute && el.hasAttribute('data-component-id')) {
        var anchor = null;
        if (el.nodeType === 1) anchor = el.getAttribute('data-component-id');
        var nt = fragment.firstChild.nodeType;
        var wired = nt === 1 && fragment.firstChild.hasAttribute && fragment.firstChild.hasAttribute('data-component-id');
        if (!wired && anchor && !LOST_ANCHOR_WARNED[anchor]) {
          LOST_ANCHOR_WARNED[anchor] = true;
          log.warn('Patch for #' + id + ' dropped routing anchor data-component-id=' + anchor + ' — its events are no longer routed');
        }
      }

      var savedState = stateRestore.saveInputState(el);

      unobserveIsland(el);
      var oldIslands = el.querySelectorAll ? el.querySelectorAll('[data-webui-island]') : [];
      for (var oi = 0; oi < oldIslands.length; oi++) { unobserveIsland(oldIslands[oi]); }
      if (el.__webuiIslandTimer) { clearTimeout(el.__webuiIslandTimer); el.__webuiIslandTimer = null; }

      el.parentNode.replaceChild(fragment, el);

      stateRestore.restoreInputState(id, savedState);

      log.debug('Replaced #' + id);
    }
    var ATOMIC_TAGS = { CANVAS: 1, VIDEO: 1, AUDIO: 1, IFRAME: 1, OBJECT: 1, EMBED: 1 };
    var BOOL_PROPS = { checked: 1, disabled: 1, readOnly: 1, selected: 1, hidden: 1, open: 1, indeterminate: 1, muted: 1 };
    var NUM_PROPS = { volume: 1, currentTime: 1, scrollTop: 1, scrollLeft: 1 };
    var PROP_NAMES = { value: 1, checked: 1, disabled: 1, readOnly: 1, selected: 1, hidden: 1, open: 1, textContent: 1, scrollTop: 1, scrollLeft: 1, indeterminate: 1, muted: 1, volume: 1, currentTime: 1 };

    function owns(object, key) {
      return Object.prototype.hasOwnProperty.call(object, key);
    }

    function childKey(node) {
      if (node.nodeType !== 1) { return null; }
      if (node.id) { return 'i:' + node.id; }
      var key = node.getAttribute('data-webui-key');
      return key ? 'k:' + key : null;
    }

    function lisKeep(sequence) {
      var count = sequence.length;
      var tails = [];
      var previous = [];
      for (var i = 0; i < count; i++) {
        var low = 0;
        var high = tails.length;
        while (low < high) {
          var mid = (low + high) >> 1;
          if (sequence[tails[mid]] < sequence[i]) { low = mid + 1; } else { high = mid; }
        }
        previous[i] = low > 0 ? tails[low - 1] : -1;
        tails[low] = i;
      }
      var keep = [];
      for (var k = 0; k < count; k++) { keep[k] = false; }
      var at = tails.length ? tails[tails.length - 1] : -1;
      while (at !== -1) { keep[at] = true; at = previous[at]; }
      return keep;
    }

    function reorderChildren(parent, desired) {
      var position = new Map();
      var kids = parent.childNodes;
      var i;
      for (i = 0; i < kids.length; i++) { position.set(kids[i], i); }
      var sequence = [];
      var nodes = [];
      for (i = 0; i < desired.length; i++) {
        var at = position.get(desired[i]);
        if (at === undefined) { continue; }
        sequence.push(at);
        nodes.push(desired[i]);
      }
      var keep = lisKeep(sequence);
      var anchor = null;
      for (i = nodes.length - 1; i >= 0; i--) {
        if (keep[i]) { anchor = nodes[i]; continue; }
        parent.insertBefore(nodes[i], anchor);
        anchor = nodes[i];
      }
    }

    function syncAttributes(target, source) {
      var incoming = Object.create(null);
      var i;
      for (i = 0; i < source.attributes.length; i++) {
        var attribute = source.attributes[i];
        incoming[attribute.name] = attribute.value;
      }
      for (i = target.attributes.length - 1; i >= 0; i--) {
        var name = target.attributes[i].name;
        if (name === 'id' || name === 'data-component-id') { continue; }
        if (!owns(incoming, name)) { target.removeAttribute(name); }
      }
      for (var key in incoming) {
        if (target.getAttribute(key) === incoming[key]) { continue; }
        target.setAttribute(key, incoming[key]);
      }
    }

    function morphChildren(target, source) {
      if (ATOMIC_TAGS[target.tagName]) { return; }
      var keyed = Object.create(null);
      var elements = [];
      var texts = [];
      var current = [];
      var kids = target.childNodes;
      var i;
      for (i = 0; i < kids.length; i++) {
        var kid = kids[i];
        if (kid.nodeType === 1) {
          elements.push(kid);
          current.push(kid);
          var key = childKey(kid);
          if (key) { keyed[key] = kid; }
        } else if (kid.nodeType === 3) {
          texts.push(kid);
          current.push(kid);
        }
      }
      var used = new Set();
      var desired = [];
      var elementAt = 0;
      var textAt = 0;
      var sourceKids = Array.prototype.slice.call(source.childNodes);
      for (i = 0; i < sourceKids.length; i++) {
        var incoming = sourceKids[i];
        if (incoming.nodeType === 3) {
          var text = texts[textAt++];
          if (text && !used.has(text)) { used.add(text); }
          else { text = document.createTextNode(incoming.data); target.appendChild(text); }
          if (text.data !== incoming.data) { text.data = incoming.data; }
          desired.push(text);
          continue;
        }
        if (incoming.nodeType !== 1) { continue; }
        var match = null;
        var incomingKey = childKey(incoming);
        if (incomingKey && keyed[incomingKey] && !used.has(keyed[incomingKey])) { match = keyed[incomingKey]; }
        if (!match) {
          var candidate = elements[elementAt++];
          if (candidate && !used.has(candidate) && candidate.tagName === incoming.tagName) { match = candidate; }
        }
        if (match && match.tagName === incoming.tagName) {
          used.add(match);
          morphInto(match, incoming);
          desired.push(match);
          continue;
        }
        var fresh = incoming.cloneNode(true);
        if (match && match.parentNode === target) {
          used.add(match);
          target.replaceChild(fresh, match);
        } else {
          target.appendChild(fresh);
        }
        desired.push(fresh);
      }
      for (i = 0; i < current.length; i++) {
        if (!used.has(current[i]) && current[i].parentNode === target) { target.removeChild(current[i]); }
      }
      reorderChildren(target, desired);
    }

    function morphInto(target, source) {
      var kind = stateRestore.controlKind(target);
      if (kind === 'contenteditable') {
        var skipEditable = stateRestore.skipsRestore(target);
        var editablePlan = skipEditable ? null : stateRestore.planFor(target, source, kind);
        syncAttributes(target, source);
        if (editablePlan) { stateRestore.applyControl(target, editablePlan); }
        else { stateRestore.applyServerDirect(target, source, kind); }
        return;
      }
      if (kind === 'file') {
        syncAttributes(target, source);
        return;
      }
      var skip = stateRestore.skipsRestore(target);
      var plan = null;
      if (kind && !skip) { plan = stateRestore.planFor(target, source, kind); }
      syncAttributes(target, source);
      if (kind === 'textarea') {
        if (plan) { stateRestore.applyControl(target, plan); }
        else if (kind && skip) { stateRestore.applyServerDirect(target, source, kind); }
        return;
      }
      morphChildren(target, source);
      if (plan) { stateRestore.applyControl(target, plan); }
      else if (kind && skip) { stateRestore.applyServerDirect(target, source, kind); }
    }

    function morphElement(id, html, scope) {
      var el = regionElement(id, scope);
      if (!el) { log.warn('Element not found: #' + id); return null; }
      var fragment = sanitizeFragment(html, el);
      var first = fragment.firstChild;
      if (!first) { el.remove(); log.debug('Removed #' + id); return null; }
      if (first.nodeType !== 1) { el.parentNode.replaceChild(fragment, el); return regionElement(id, scope); }
      if (first.tagName !== el.tagName) { replaceElement(id, html, scope); return regionElement(id, scope); }
      stateRestore.beginMorph(el, first);
      morphInto(el, first);
      stateRestore.endMorph();
      return el;
    }

    function islandMorphInto(el, html) {
      var fragment = sanitizeFragment(html, el);
      var first = fragment.firstChild;
      if (!first) {
        while (el.firstChild) { el.removeChild(el.firstChild); }
        return el;
      }
      if (first.nodeType !== 1) {
        while (el.firstChild) { el.removeChild(el.firstChild); }
        el.appendChild(fragment);
        return el;
      }
      if (first.id && first.id === el.id && first.tagName === el.tagName) {
        stateRestore.beginMorph(el, first);
        morphInto(el, first);
        stateRestore.endMorph();
        return el;
      }
      stateRestore.beginMorph(el, fragment);
      morphChildren(el, fragment);
      stateRestore.endMorph();
      return el;
    }

    function decodeBinaryOps(bytes) {
      if (!bytes || bytes.length < 3 || bytes.length > 1048576 || bytes[0] !== 1) { return null; }
      var count = readU16LE(bytes, 1);
      if (count < 1 || count > 1024) { return null; }
      var at = 3;
      var ops = [];
      function u8() {
        if (at + 1 > bytes.length) { return -1; }
        var value = bytes[at];
        at += 1;
        return value;
      }
      function u16() {
        if (at + 2 > bytes.length) { return -1; }
        var value = readU16LE(bytes, at);
        at += 2;
        return value;
      }
      function u32() {
        if (at + 4 > bytes.length) { return -1; }
        var value = readU32LE(bytes, at);
        at += 4;
        return value;
      }
      function utf8(start, length) {
        try {
          return new TextDecoder('utf-8', { fatal: true }).decode(bytes.subarray(start, start + length));
        } catch (e) {
          return null;
        }
      }
      function string16() {
        var length = u16();
        if (length < 0 || at + length > bytes.length) { return null; }
        var text = utf8(at, length);
        at += length;
        return text;
      }
      function id16() {
        var length = u16();
        if (length <= 0 || length > 256 || at + length > bytes.length) { return null; }
        var text = utf8(at, length);
        at += length;
        return text;
      }
      function string32() {
        var length = u32();
        if (length < 0 || length > 1048576 || at + length > bytes.length) { return null; }
        var text = utf8(at, length);
        at += length;
        return text;
      }
      for (var i = 0; i < count; i++) {
        var code = u8();
        if (code < 0) { return null; }
        var id = id16();
        if (id === null) { return null; }
        var op = { code: code, id: id };
        if (code === 1 || code === 2 || code === 4) {
          op.html = string32();
          if (op.html === null) { return null; }
          if (code === 2) {
            var beforeLength = u16();
            if (beforeLength < 0) { return null; }
            if (beforeLength === 65535) {
              op.before = null;
            } else {
              if (at + beforeLength > bytes.length) { return null; }
              op.before = utf8(at, beforeLength);
              if (op.before === null) { return null; }
              at += beforeLength;
            }
          }
        } else if (code === 3) {
          op.text = string32();
          if (op.text === null) { return null; }
        } else if (code === 5) {
          op.name = string16();
          op.value = string32();
          if (op.name === null || op.value === null || !attrNameValid(op.name)) { return null; }
        } else if (code === 7) {
          op.name = string16();
          op.value = string32();
          if (op.name === null || op.value === null || !styleNameValid(op.name)) { return null; }
        } else if (code === 9) {
          op.name = string16();
          op.value = string32();
          if (op.name === null || op.value === null) { return null; }
        } else if (code === 6) {
          op.name = string16();
          if (op.name === null || !attrNameValid(op.name)) { return null; }
        } else if (code === 8) {
          op.name = string16();
          var force = u8();
          if (op.name === null || force < 0 || force > 2) { return null; }
          op.force = force === 2 ? undefined : force === 1;
        } else if (code === 10) {
          var orderCount = u16();
          if (orderCount < 0 || orderCount > 4096) { return null; }
          op.order = [];
          for (var k = 0; k < orderCount; k++) {
            var childId = id16();
            if (childId === null) { return null; }
            op.order.push(childId);
          }
        } else if (code !== 11) {
          return null;
        }
        ops.push(op);
      }
      if (at !== bytes.length) { return null; }
      return ops;
    }

    function applyBinaryOps(bytes, scope) {
      var ops = decodeBinaryOps(bytes);
      if (!ops) { return { applied: 0, refused: 0, malformed: true }; }
      var applied = 0;
      var refused = 0;
      var changed = [];
      var removedAny = false;
      for (var i = 0; i < ops.length; i++) {
        var op = ops[i];
        var node = null;
        var accepted = false;
        try {
          if (op.code === 1) {
            var target = regionElement(op.id, scope);
            if (target && !(scope && scopeOwnsRoot(scope, target))) { replaceElement(op.id, op.html, scope); accepted = true; node = regionElement(op.id, scope); }
          } else if (op.code === 2) {
            node = appendChildFragment(op.id, op.html, op.before, scope);
            accepted = !!node;
          } else if (op.code === 3) {
            if (regionElement(op.id, scope)) { setTextContent(op.id, op.text, scope); accepted = true; node = regionElement(op.id, scope); }
          } else if (op.code === 4) {
            var morphTarget = regionElement(op.id, scope);
            if (morphTarget && !(scope && scopeOwnsRoot(scope, morphTarget))) { node = morphElement(op.id, op.html, scope); accepted = true; }
          } else if (op.code === 5) {
            node = setAttrOp(op.id, op.name, op.value, scope);
            accepted = !!node;
          } else if (op.code === 6) {
            node = removeAttrOp(op.id, op.name, scope);
            accepted = !!node;
          } else if (op.code === 7) {
            node = setStyleOp(op.id, op.name, op.value, scope);
            accepted = !!node;
          } else if (op.code === 8) {
            node = toggleClassOp(op.id, op.name, op.force, scope);
            accepted = !!node;
          } else if (op.code === 9) {
            node = setPropOp(op.id, op.name, op.value, scope);
            accepted = !!node;
          } else if (op.code === 10) {
            node = reorderOp(op.id, op.order, scope);
            accepted = !!node;
          } else if (op.code === 11) {
            var doomed = regionElement(op.id, scope);
            if (doomed && !(scope && scopeOwnsRoot(scope, doomed))
                && doomed !== document.body && doomed !== document.documentElement) {
              doomed.remove(); accepted = true; removedAny = true;
            }
          }
        } catch (error) {
          accepted = false;
          node = null;
          log.warn('dom_apply op ' + op.code + ' on #' + op.id + ' failed: ' + error);
        }
        if (accepted) { applied++; if (node) { changed.push(node); } }
        else { refused++; }
      }
      if (changed.length || removedAny) { refreshIslandRegions(changed); runHooks(afterPatchHooks, changed); }
      return { applied: applied, refused: refused, malformed: false };
    }

    function surgicalTarget(id, scope) {
      var el = regionElement(id, scope);
      if (!el) { log.warn('Element not found: #' + id); }
      return el;
    }

    function setAttrOp(id, name, value, scope) {
      var el = surgicalTarget(id, scope);
      if (!el) { return null; }
      if (attrNameRefused(el, name)) { log.warn('setAttr refused ' + name + ' on #' + id); return null; }
      if (attrValueRefused(name, value)) { log.warn('setAttr refused an unsafe ' + name + ' on #' + id); return null; }
      el.setAttribute(name, value);
      return el;
    }

    function removeAttrOp(id, name, scope) {
      var el = surgicalTarget(id, scope);
      if (!el) { return null; }
      el.removeAttribute(name);
      return el;
    }

    function setStyleOp(id, name, value, scope) {
      var el = surgicalTarget(id, scope);
      if (!el) { return null; }
      if (STYLE_URL.test(value)) { log.warn('setStyle refused an unsafe url on #' + id); return null; }
      try { el.style.setProperty(name, value); } catch (e) { log.warn('setStyle failed on #' + id + ': ' + e); return null; }
      return el;
    }

    function toggleClassOp(id, name, force, scope) {
      var el = surgicalTarget(id, scope);
      if (!el) { return null; }
      if (/\s/.test(name)) { log.warn('toggleClass refused a whitespace class on #' + id); return null; }
      try {
        if (force === undefined || force === null) { el.classList.toggle(name); }
        else { el.classList.toggle(name, !!force); }
      } catch (e) { log.warn('toggleClass failed on #' + id + ': ' + e); return null; }
      return el;
    }

    function setPropOp(id, name, value, scope) {
      var el = surgicalTarget(id, scope);
      if (!el) { return null; }
      if (!owns(PROP_NAMES, name)) { log.warn('setProp refused property "' + name + '" on #' + id); return null; }
      var next = value;
      if (owns(BOOL_PROPS, name)) { next = !(value === 'false' || value === '0' || value === ''); }
      else if (owns(NUM_PROPS, name)) {
        next = Number(value);
        if (isNaN(next)) { log.warn('setProp refused a non-numeric ' + name + ' on #' + id); return null; }
      } else { next = String(value); }
      try { el[name] = next; } catch (e) { log.warn('setProp failed on #' + id + ': ' + e); return null; }
      return el;
    }

    function reorderOp(id, order, scope) {
      var el = surgicalTarget(id, scope);
      if (!el) { return null; }
      var desired = [];
      for (var i = 0; i < order.length; i++) {
        var child = document.getElementById(order[i]);
        if (!child || child.parentNode !== el) { log.warn('reorder: #' + order[i] + ' is not a child of #' + id + ' \u2014 skipped'); continue; }
        desired.push(child);
      }
      if (desired.length) { reorderChildren(el, desired); }
      return el;
    }

    function removeOp(id) {
      var el = surgicalTarget(id);
      if (!el) { return null; }
      el.remove();
      return null;
    }




    function reset() {
      lastSeq = -1;
      for (var id in pending) {
        if (pending.hasOwnProperty(id) && pending[id].timer) {
          clearTimeout(pending[id].timer);
        }
      }
      pending = {};
      queued = [];
      transitionInFlight = false;
      callbackPending = false;
    }

    function setSettle(ms) {
      settleMs = ms;
    }

    return {
      patch: patch,
      reset: reset,
      setSettle: setSettle,
      sanitize: sanitizeFragment,
      saveState: stateRestore.saveInputState,
      restoreState: stateRestore.restoreInputStateIn,
      morphInto: islandMorphInto,
      binary: applyBinaryOps
    };
  }
  function isSafeUrl(url) {
    return !UNSAFE_PROTOCOLS.test(stripUrlControlChars(url));
  }
  var HTML_BLOCKED_TAGS = { script: 1, style: 1, iframe: 1, object: 1, embed: 1, base: 1, meta: 1, link: 1 };
  var URL_ATTRS = ['href', 'src', 'action', 'formaction', 'xlink:href', 'srcset', 'poster', 'background', 'dynsrc'];
  var STYLE_URL = /url\s*\(\s*['"]?\s*(javascript|vbscript):/i;

  function tagRefused(node) {
    return Object.prototype.hasOwnProperty.call(HTML_BLOCKED_TAGS, String(node.localName || node.tagName || '').toLowerCase());
  }

  function attrNameRefused(el, name) {
    var lower = String(name).toLowerCase();
    if (lower === 'srcdoc' || lower === 'ping' || /^on/i.test(lower)) { return true; }
    return lower === 'data' && !!el && String(el.tagName || '').toUpperCase() === 'OBJECT';
  }

  function attrValueRefused(name, value) {
    var lower = String(name).toLowerCase();
    if (lower === 'srcset') { return !srcsetSafe(value); }
    if (URL_ATTRS.indexOf(lower) !== -1) { return !isSafeUrl(value); }
    return lower === 'style' && STYLE_URL.test(String(value));
  }

  function srcsetSafe(value) {
    var candidates = String(value).split(',');
    for (var i = 0; i < candidates.length; i++) {
      var candidate = candidates[i].replace(/^[\t\n\f\r ]+|[\t\n\f\r ]+$/g, '');
      if (!candidate) { continue; }
      var parts = candidate.split(/[\t\n\f\r ]+/);
      if (!parts[0] || !isSafeUrl(parts[0])) { return false; }
    }
    return true;
  }

  function attrNameValid(name) {
    return typeof name === 'string' && /^[-A-Za-z_:][A-Za-z0-9_.:-]*$/.test(name);
  }

  function styleNameValid(name) {
    return typeof name === 'string' && /^[A-Za-z_-][A-Za-z0-9_-]*$/.test(name) && /[A-Za-z_]/.test(name);
  }
