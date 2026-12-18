  var LOST_ANCHOR_WARNED = {};
  var REPLACEMENT_ID_WARNED = {};
  function createFragmentPatcher(log) {
    var stateRestore = createStateRestore(log);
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

    function setTextContent(id, value) {
      var el = regionElement(id);
      if (!el) { log.warn('Element not found: #' + id); return; }
      if (el.textContent === value) { return; }
      if (el.childNodes.length === 1 && el.firstChild.nodeType === 3) {
        el.firstChild.data = value;
        return;
      }
      el.textContent = value;
    }

    function appendChildFragment(id, html, before) {
      var container = regionElement(id);
      if (!container) { log.warn('Element not found: #' + id); return null; }
      var fragment = sanitizeFragment(html, container);
      var first = fragment.firstChild;
      if (!first) { return null; }
      if (first.nodeType === 1 && first.id && document.getElementById(first.id)) {
        return null;
      }
      var anchor = null;
      if (before) {
        anchor = regionElement(before);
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

    var URL_ATTRS = ['href', 'src', 'action', 'formaction', 'xlink:href'];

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
        if (node.tagName === 'SCRIPT') {
          node.parentNode.removeChild(node);
          continue;
        }
        var attrs = node.attributes;
        for (var j = attrs.length - 1; j >= 0; j--) {
          var name = attrs[j].name;
          if (/^on/i.test(name)) {
            node.removeAttribute(name);
            continue;
          }
          var lower = name.toLowerCase();
          if (URL_ATTRS.indexOf(lower) !== -1 && !isSafeUrl(node.getAttribute(name))) {
            node.setAttribute(name, '');
          }
        }
      }
      return frag;
    }

    function regionElement(id) {
      if (!id) { return null; }
      var el = document.getElementById(id);
      if (el) { return el; }
      var escaped = String(id).replace(/["\\]/g, '\\$&');
      return document.querySelector('[data-component-id="' + escaped + '"]');
    }

    function replaceElement(id, html) {
      var el = regionElement(id);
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

      if (_islandObserver) {
        _islandObserver.unobserve(el);
        var oldIslands = el.querySelectorAll ? el.querySelectorAll('[data-webui-island]') : [];
        for (var oi = 0; oi < oldIslands.length; oi++) { _islandObserver.unobserve(oldIslands[oi]); }
      }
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
      syncAttributes(target, source);
      morphChildren(target, source);
    }

    function morphElement(id, html) {
      var el = regionElement(id);
      if (!el) { log.warn('Element not found: #' + id); return null; }
      var fragment = sanitizeFragment(html, el);
      var first = fragment.firstChild;
      if (!first) { el.remove(); log.debug('Removed #' + id); return null; }
      if (first.nodeType !== 1) { el.parentNode.replaceChild(fragment, el); return regionElement(id); }
      if (first.tagName !== el.tagName) { replaceElement(id, html); return regionElement(id); }
      morphInto(el, first);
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
        morphInto(el, first);
        return el;
      }
      morphChildren(el, fragment);
      return el;
    }

    function decodeBinaryOps(bytes) {
      if (!bytes || bytes.length < 3 || bytes[0] !== 1) { return null; }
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
      function string16() {
        var length = u16();
        if (length < 0 || length > 65536 || at + length > bytes.length) { return null; }
        var text = new TextDecoder().decode(bytes.subarray(at, at + length));
        at += length;
        return text;
      }
      function string32() {
        var length = u32();
        if (length < 0 || length > 1048576 || at + length > bytes.length) { return null; }
        var text = new TextDecoder().decode(bytes.subarray(at, at + length));
        at += length;
        return text;
      }
      for (var i = 0; i < count; i++) {
        var code = u8();
        if (code < 0) { return null; }
        var id = string16();
        if (id === null || id.length === 0 || id.length > 256) { return null; }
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
              op.before = new TextDecoder().decode(bytes.subarray(at, at + beforeLength));
              at += beforeLength;
            }
          }
        } else if (code === 3) {
          op.text = string32();
          if (op.text === null) { return null; }
        } else if (code === 5 || code === 7 || code === 9) {
          op.name = string16();
          op.value = string32();
          if (op.name === null || op.value === null) { return null; }
        } else if (code === 6) {
          op.name = string16();
          if (op.name === null) { return null; }
        } else if (code === 8) {
          op.name = string16();
          var force = u8();
          if (op.name === null || force < 0) { return null; }
          op.force = force === 2 ? undefined : force === 1;
        } else if (code === 10) {
          var orderCount = u16();
          if (orderCount < 0 || orderCount > 4096) { return null; }
          op.order = [];
          for (var k = 0; k < orderCount; k++) {
            var childId = string16();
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

    function applyBinaryOps(bytes) {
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
        if (op.code === 1) {
          if (regionElement(op.id)) { replaceElement(op.id, op.html); accepted = true; node = regionElement(op.id); }
        } else if (op.code === 2) {
          node = appendChildFragment(op.id, op.html, op.before);
          accepted = !!node;
        } else if (op.code === 3) {
          if (regionElement(op.id)) { setTextContent(op.id, op.text); accepted = true; node = document.getElementById(op.id); }
        } else if (op.code === 4) {
          if (regionElement(op.id)) { node = morphElement(op.id, op.html); accepted = true; }
        } else if (op.code === 5) {
          node = setAttrOp(op.id, op.name, op.value);
          accepted = !!node;
        } else if (op.code === 6) {
          node = removeAttrOp(op.id, op.name);
          accepted = !!node;
        } else if (op.code === 7) {
          node = setStyleOp(op.id, op.name, op.value);
          accepted = !!node;
        } else if (op.code === 8) {
          node = toggleClassOp(op.id, op.name, op.force);
          accepted = !!node;
        } else if (op.code === 9) {
          node = setPropOp(op.id, op.name, op.value);
          accepted = !!node;
        } else if (op.code === 10) {
          node = reorderOp(op.id, op.order);
          accepted = !!node;
        } else if (op.code === 11) {
          var doomed = regionElement(op.id);
          if (doomed) { doomed.remove(); accepted = true; removedAny = true; }
        }
        if (accepted) { applied++; if (node) { changed.push(node); } }
        else { refused++; }
      }
      if (changed.length || removedAny) { refreshIslandRegions(changed); runHooks(afterPatchHooks, changed); }
      return { applied: applied, refused: refused, malformed: false };
    }

    function surgicalTarget(id) {
      var el = regionElement(id);
      if (!el) { log.warn('Element not found: #' + id); }
      return el;
    }

    function setAttrOp(id, name, value) {
      var el = surgicalTarget(id);
      if (!el) { return null; }
      if (/^on/i.test(name)) { log.warn('setAttr refused event handler "' + name + '" on #' + id); return null; }
      var lower = String(name).toLowerCase();
      if (lower === 'srcdoc') { log.warn('setAttr refused srcdoc on #' + id); return null; }
      if (URL_ATTRS.indexOf(lower) !== -1 && !isSafeUrl(value)) { log.warn('setAttr refused an unsafe url in ' + name + ' on #' + id); return null; }
      el.setAttribute(name, value);
      return el;
    }

    function removeAttrOp(id, name) {
      var el = surgicalTarget(id);
      if (!el) { return null; }
      el.removeAttribute(name);
      return el;
    }

    function setStyleOp(id, name, value) {
      var el = surgicalTarget(id);
      if (!el) { return null; }
      if (/url\s*\(\s*['"]?\s*(javascript|vbscript):/i.test(value)) { log.warn('setStyle refused an unsafe url on #' + id); return null; }
      try { el.style.setProperty(name, value); } catch (e) { log.warn('setStyle failed on #' + id + ': ' + e); return null; }
      return el;
    }

    function toggleClassOp(id, name, force) {
      var el = surgicalTarget(id);
      if (!el) { return null; }
      if (/\s/.test(name)) { log.warn('toggleClass refused a whitespace class on #' + id); return null; }
      try {
        if (force === undefined || force === null) { el.classList.toggle(name); }
        else { el.classList.toggle(name, !!force); }
      } catch (e) { log.warn('toggleClass failed on #' + id + ': ' + e); return null; }
      return el;
    }

    function setPropOp(id, name, value) {
      var el = surgicalTarget(id);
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

    function reorderOp(id, order) {
      var el = surgicalTarget(id);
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
