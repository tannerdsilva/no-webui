  var EVENT_TYPES = ['click', 'input', 'change', 'submit', 'keydown', 'keyup', 'keypress', 'focus', 'blur', 'focusin', 'focusout', 'mouseover', 'mouseout', 'mousedown', 'mouseup', 'pointerdown', 'pointermove', 'pointerup', 'pointercancel', 'touchstart', 'touchmove', 'touchend', 'dragstart', 'drag', 'dragend', 'dragover', 'drop', 'copy', 'cut', 'paste', 'wheel', 'dblclick', 'contextmenu', 'animationend', 'transitionend'];
  var EVENT_CAPTURE_TYPES = ['pointerenter', 'pointerleave', 'dragenter', 'dragleave', 'scroll', 'play', 'pause', 'ended', 'timeupdate', 'loadedmetadata', 'error'];
  function createEventDelegator(log, sendMessage, fragmentPatcher, behaviors, router) {
    var inputTimers = {};
    var listeners = [];
    var config = {};

    function mount() {
      EVENT_TYPES.forEach(function (eventType) {
        var listener = function (e) { handleEvent(e); };
        document.addEventListener(eventType, listener, false);
        listeners.push({ type: eventType, listener: listener });
      });
      EVENT_CAPTURE_TYPES.forEach(function (eventType) {
        var listener = function (e) { handleEvent(e); };
        document.addEventListener(eventType, listener, true);
        listeners.push({ type: eventType, listener: listener });
      });
      log.debug('Event delegation mounted for: ' + EVENT_TYPES.concat(EVENT_CAPTURE_TYPES).join(', '));
    }

    function unmount() {
      listeners.forEach(function (entry) {
        document.removeEventListener(entry.type, entry.listener, false);
      });
      listeners = [];

      for (var key in inputTimers) {
        if (inputTimers.hasOwnProperty(key) && inputTimers[key].timer) {
          clearTimeout(inputTimers[key].timer);
        }
      }
      inputTimers = {};
      log.debug('Event delegation unmounted');
    }

    function applyPrediction(componentEl, componentId) {
      var raw = componentEl.getAttribute('data-optimistic');
      if (!raw) return;
      var pred;
      try {
        pred = JSON.parse(raw);
      } catch (e) {
        log.warn('invalid data-optimistic json on #' + componentId);
        return;
      }
      if (!Array.isArray(pred)) {
        log.warn('data-optimistic payload is not an array on #' + componentId);
        return;
      }
      fragmentPatcher.patch(pred, null, true);
    }

    function effectiveTypes(event) {
      var types = [event.type];
      if (event.type === 'focusin') types.push('focus');
      if (event.type === 'focusout') types.push('blur');
      return types;
    }

    function declaredEventSpec(el) {
      if (!el || typeof el.getAttribute !== 'function') return null;
      if (el.hasAttribute && el.hasAttribute('data-events')) {
        var raw = el.getAttribute('data-events') || '';
        var parts = raw.split(',');
        var names = [];
        for (var i = 0; i < parts.length; i++) {
          var name = parts[i].replace(/^\s+|\s+$/g, '');
          if (name) names.push(name);
        }
        return { names: names, multi: true };
      }
      var single = el.getAttribute('data-event');
      if (single) return { names: [single], multi: false };
      return null;
    }

    function specAccepts(spec, event) {
      if (!spec) return true;
      var types = effectiveTypes(event);
      for (var i = 0; i < types.length; i++) {
        if (spec.names.indexOf(types[i]) !== -1) return true;
      }
      return false;
    }

    function eventPath(event) {
      if (typeof event.composedPath === 'function') {
        return event.composedPath();
      }
      var path = [];
      var el = event.target;
      while (el && el !== document) {
        path.push(el);
        el = el.parentNode;
      }
      path.push(document);
      return path;
    }

    function findDropPassthroughComponent(event, nearest) {
      if (specAccepts(declaredEventSpec(nearest), event)) return nearest;
      var path = eventPath(event);
      var pastNearest = false;
      for (var i = 0; i < path.length; i++) {
        var current = path[i];
        if (!current || current.nodeType !== 1 || !current.hasAttribute) continue;
        if (!current.hasAttribute('data-component-id')) continue;
        if (!pastNearest) {
          if (current === nearest) pastNearest = true;
          continue;
        }
        if (current.hasAttribute('data-drop-passthrough') && specAccepts(declaredEventSpec(current), event)) {
          return current;
        }
      }
      return nearest;
    }

    function handleEvent(event) {
      if (event.type === 'keydown') {
        var keyBinding = keymapMatch(event, config);
        if (keyBinding) {
          event.preventDefault();
          var keyData = extractEventData(event, null);
          keyData.action = keyBinding.action;
          sendFrame(keyBinding.component, 'keymap', keyData);
          return;
        }
        if (event.isComposing || event.keyCode === 229) { return; }
      }

      if (event.type === 'keydown' && event.key === 'Escape') {
        behaviors.escape(event);
      }

      var componentEl = findComponent(event);
      if (!componentEl) {
        if (event.type === 'click' && router && router.interceptLink && router.interceptLink(event)) { return; }
        warnUnwiredControl(event);
        return;
      }
      if (event.type === 'dragover' || event.type === 'drop') {
        componentEl = findDropPassthroughComponent(event, componentEl);
      }

      var componentId = componentEl.getAttribute('data-component-id');
      if (!componentId) return;

      var declaredSpec = declaredEventSpec(componentEl);
      if (!specAccepts(declaredSpec, event)) return;
      var declaredEvent = declaredSpec ? (declaredSpec.multi ? event.type : declaredSpec.names[0]) : event.type;

      if (event.type === 'contextmenu') {
        event.preventDefault();
      }

      if (event.type === 'click') {
        var link = event.target.closest('a');
        if (link) {
          if (link.hasAttribute('download')) return;
          var href = link.getAttribute('href');
          if (href && href.startsWith('#')) return;
          if (link.getAttribute('target') === '_blank') return;
          if ((event.metaKey || event.ctrlKey || event.shiftKey) && href) return;
          event.preventDefault();
        }
      }

      if (event.type === 'keydown' && event.key === 'Enter') {
        var editTarget = event.target && (event.target.tagName === 'TEXTAREA' || event.target.isContentEditable);
        if (!editTarget && componentEl.getAttribute('data-prevent-enter') !== 'false') {
          event.preventDefault();
        }
      }

      if (event.type === 'submit') {
        var form = event.target && event.target.closest ? (event.target.closest('form') || event.target) : event.target;
        if (form && form.getAttribute('action') && form.method === 'post' && form.querySelector('input[type="file"]')) {
          return;
        }
        event.preventDefault();
        flushPendingInputs(form, componentId);
      }

      if (event.type === 'dragover' || event.type === 'drop') {
        event.preventDefault();
      }

      var eventData = extractEventData(event, componentEl);

      var actionEl = event.target;
      while (actionEl && actionEl !== componentEl && actionEl.nodeType === 1 && !actionEl.hasAttribute('data-action')) {
        actionEl = actionEl.parentNode;
      }
      if (actionEl && actionEl !== componentEl && actionEl.nodeType === 1) {
        var actionKey = actionEl.getAttribute('data-action');
        if (actionKey) { eventData.actionKey = actionKey; }
      }

      if (event.type === 'input') {
        debounceInput(componentId, event, eventData);
        return;
      }

      if (event.type === 'wheel' || event.type === 'scroll' || event.type === 'timeupdate') {
        throttleEvent(componentId, declaredEvent, eventData);
        return;
      }

      if (event.type === 'click') {
        applyPrediction(componentEl, componentId);
      }

      sendFrame(componentId, declaredEvent, eventData);
    }

    var throttled = {};

    function throttleEvent(componentId, eventType, eventData) {
      var key = componentId + ':' + eventType;
      throttled[key] = eventData;
      if (throttled[key + ':raf']) { return; }
      throttled[key + ':raf'] = true;
      var flushKey = key;
      var flush = function () {
        delete throttled[flushKey + ':raf'];
        var pending = throttled[flushKey];
        delete throttled[flushKey];
        if (pending) { sendFrame(componentId, eventType, pending); }
      };
      if (typeof window.requestAnimationFrame === 'function') {
        window.requestAnimationFrame(flush);
      } else {
        setTimeout(flush, 16);
      }
    }

    function sendFrame(componentId, eventType, eventData) {
      var eventMsg = {
        type: 'event',
        component: componentId,
        event: eventType,
        data: eventData,
      };
      if (config.renderToken) eventMsg.token = config.renderToken;
      sendMessage(eventMsg);
    }

    function sendNavigate(url, replace) {
      var navigateMsg = { type: 'navigate', url: url, replace: !!replace };
      if (config.renderToken) navigateMsg.token = config.renderToken;
      sendMessage(navigateMsg);
    }


    function findComponent(event) {
      var path = [];
      if (typeof event.composedPath === 'function') {
        path = event.composedPath();
      } else {
        var el = event.target;
        while (el && el !== document) {
          path.push(el);
          el = el.parentNode;
        }
        path.push(document);
      }

      var maxDepth = 20;
      for (var i = 0; i < path.length && maxDepth > 0; i++) {
        var current = path[i];
        if (current && current.hasAttribute && current.hasAttribute('data-component-id')) {
          return current;
        }
        maxDepth--;
      }

      var target = event.target;
      if (target && target.nodeType === 1) {
        var labels = null;
        try {
          if (target.labels && target.labels.length) {
            labels = target.labels;
          }
        } catch (e) {
          labels = null;
        }
        if ((!labels || !labels.length) && target.id) {
          labels = document.querySelectorAll('label[for="' + target.id + '"]');
        }
        if (labels && labels.length) {
          for (var j = 0; j < labels.length; j++) {
            if (labels[j].hasAttribute && labels[j].hasAttribute('data-component-id')) {
              return labels[j];
            }
          }
        }
      }
      return null;
    }

    function clickTargetData(target, componentEl) {
      var data = {};
      var owner = target;
      while (owner && owner !== componentEl && owner.nodeType === 1 && !owner.id) {
        owner = owner.parentNode;
      }
      if (owner && owner !== componentEl && owner.nodeType === 1 && owner.id) data.targetId = owner.id;
      if (target && typeof target.className === 'string' && target.className) data.targetClass = target.className;
      return data;
    }

    var UNWIRED_WARNED = (typeof WeakSet !== 'undefined') ? new WeakSet() : null;
    function warnUnwiredControl(event) {
      if (event.type !== 'click') return;
      var el = event.target;
      if (!el || el.nodeType !== 1) return;
      var tag = el.tagName;
      if (tag !== 'BUTTON' && !(el.getAttribute && el.getAttribute('role') === 'button')) return;
      if (el.closest && el.closest('form[action]')) return;
      for (var k in BEHAVIORS) { if (el.hasAttribute(k)) return; }
      if (UNWIRED_WARNED && UNWIRED_WARNED.has(el)) return;
      if (UNWIRED_WARNED) UNWIRED_WARNED.add(el);
      log.warn('click on unwired control' + (el.id ? ' #' + el.id : ' <' + tag.toLowerCase() + '>') + ' — no data-component-id: wire it with onTap/onClick/controlAttributes.');
    }

    function extractEventData(event, componentEl) {
      var target = event.target;
      switch (event.type) {
        case 'click':
          var clickData = clickTargetData(target, componentEl);
          if (event.shiftKey) { clickData.shiftKey = true; }
          if (event.ctrlKey) { clickData.ctrlKey = true; }
          if (event.altKey) { clickData.altKey = true; }
          if (event.metaKey) { clickData.metaKey = true; }
          return clickData;

        case 'input':
        case 'change':
          if (target.type === 'checkbox' || target.type === 'radio') {
            return { value: target.value, checked: target.checked };
          }
          return { value: target.value || '' };

        case 'submit':
          return extractFormData(target);

        case 'keydown':
        case 'keyup':
        case 'keypress':
          return {
            key: event.key,
            code: event.code || '',
            ctrlKey: String(event.ctrlKey),
            shiftKey: String(event.shiftKey),
            altKey: String(event.altKey),
            metaKey: String(event.metaKey),
            repeat: !!event.repeat,
            isComposing: !!(event.isComposing || event.keyCode === 229),
          };

        case 'focus':
        case 'blur':
        case 'mouseover':
        case 'mouseout':
        case 'mousedown':
        case 'mouseup':
          return {};

        case 'pointerdown':
        case 'pointermove':
        case 'pointerup':
        case 'pointercancel':
        case 'pointerenter':
        case 'pointerleave':
        case 'dblclick':
        case 'contextmenu':
          return {
            x: (typeof event.clientX === 'number' && isFinite(event.clientX)) ? event.clientX : 0,
            y: (typeof event.clientY === 'number' && isFinite(event.clientY)) ? event.clientY : 0,
            button: (typeof event.button === 'number') ? event.button : 0,
            buttons: (typeof event.buttons === 'number') ? event.buttons : 0,
          };

        case 'touchstart':
        case 'touchmove':
        case 'touchend':
          var changedTouch = (event.changedTouches && event.changedTouches.length) ? event.changedTouches[0] : null;
          return {
            x: changedTouch && typeof changedTouch.clientX === 'number' ? changedTouch.clientX : 0,
            y: changedTouch && typeof changedTouch.clientY === 'number' ? changedTouch.clientY : 0,
            identifier: changedTouch && typeof changedTouch.identifier === 'number' ? changedTouch.identifier : 0,
            touches: (event.touches && event.touches.length) || 0,
          };

        case 'dragstart':
        case 'drag':
        case 'dragend':
        case 'dragenter':
        case 'dragover':
        case 'dragleave':
        case 'drop':
          return extractDragData(event.dataTransfer);

        case 'copy':
        case 'cut':
        case 'paste':
          return extractClipboardData(event.clipboardData);

        case 'wheel':
          return {
            deltaX: (typeof event.deltaX === 'number' && isFinite(event.deltaX)) ? event.deltaX : 0,
            deltaY: (typeof event.deltaY === 'number' && isFinite(event.deltaY)) ? event.deltaY : 0,
          };

        case 'scroll':
          return {
            scrollTop: target && typeof target.scrollTop === 'number' ? target.scrollTop : 0,
            scrollLeft: target && typeof target.scrollLeft === 'number' ? target.scrollLeft : 0,
          };

        case 'animationend':
          return { animationName: event.animationName || '' };

        case 'transitionend':
          return {
            propertyName: event.propertyName || '',
            elapsedTime: Number(event.elapsedTime) || 0,
          };

        case 'play':
        case 'pause':
        case 'ended':
        case 'timeupdate':
        case 'loadedmetadata':
        case 'error':
          return extractMediaData(target);

        default:
          return {};
      }
    }

    function extractDragData(dt) {
      var data = {};
      var files = [];
      if (dt) {
        var types = dt.types || [];
        for (var i = 0; i < types.length; i++) {
          var type = types[i];
          if (typeof type !== 'string') { continue; }
          try { data[type] = dt.getData(type) || ''; } catch (e) { }
        }
        var list = dt.files || [];
        for (var j = 0; j < list.length; j++) {
          var f = list[j];
          files.push({ name: f.name, size: f.size, type: f.type });
        }
      }
      return { data: data, files: files };
    }

    function extractClipboardData(cd) {
      var text = null;
      var html = null;
      var data = {};
      var count = 0;
      if (cd && typeof cd.getData === 'function') {
        var types = [];
        try { types = cd.types || []; } catch (e) { types = []; }
        for (var i = 0; i < types.length; i++) {
          var type = types[i];
          if (typeof type !== 'string' || type.indexOf('text/') !== 0) { continue; }
          try {
            data[type] = cd.getData(type) || '';
            count++;
          } catch (e) { }
        }
        try { text = cd.getData('text/plain') || null; } catch (e) { }
        try { html = cd.getData('text/html') || null; } catch (e) { }
        if (text !== null && !data['text/plain']) { data['text/plain'] = text; count++; }
        if (html !== null && !data['text/html']) { data['text/html'] = html; count++; }
      }
      var out = { text: text, html: html };
      if (count) { out.data = data; }
      return out;
    }

    function extractMediaData(el) {
      var duration = el && typeof el.duration === 'number' && isFinite(el.duration) ? el.duration : 0;
      var currentTime = el && typeof el.currentTime === 'number' && isFinite(el.currentTime) ? el.currentTime : 0;
      var readyState = el && typeof el.readyState === 'number' ? el.readyState : 0;
      var code = null;
      if (el && el.error && typeof el.error.code === 'number') { code = el.error.code; }
      return { currentTime: currentTime, duration: duration, readyState: readyState, code: code };
    }

    function extractFormData(form) {
      if (!form || typeof form.elements === 'undefined') return {};
      var data = {};
      for (var i = 0; i < form.elements.length; i++) {
        var el = form.elements[i];
        if (!el.name || el.disabled) continue;
        if (el.type === 'checkbox' || el.type === 'radio') {
          if (el.checked) {
            data[el.name] = el.value;
          }
        } else if (el.type === 'select-multiple') {
          var values = [];
          for (var j = 0; j < el.options.length; j++) {
            if (el.options[j].selected) values.push(el.options[j].value);
          }
          data[el.name] = values.join(',');
        } else if (el.type === 'file') {

          continue;
        } else {
          data[el.name] = el.value;
        }
      }
      return data;
    }

    function debounceInput(componentId, event, eventData) {
      var fieldKey = event.target.name || event.target.id || '';
      var key = componentId + ':' + fieldKey;
      var now = Date.now();

      if (!inputTimers[key]) {
        inputTimers[key] = { timer: null, data: eventData, eventType: event.type, lastSent: now, el: event.target, flush: null };
      }
      var entry = inputTimers[key];
      entry.data = eventData;
      entry.eventType = event.type;
      entry.el = event.target;

      entry.flush = function () {
        if (entry.timer) {
          clearTimeout(entry.timer);
          entry.timer = null;
        }
        entry.flush = null;
        entry.lastSent = Date.now();
        sendFrame(componentId, entry.eventType, entry.data);
      };

      if (now - entry.lastSent >= config.debounceMaxWaitMs) {
        entry.flush();
        return;
      }

      if (entry.timer) {
        clearTimeout(entry.timer);
      }
      entry.timer = setTimeout(entry.flush, config.debounceInputMs);
    }

    function flushPendingInputs(formEl, componentId) {
      for (var key in inputTimers) {
        var entry = inputTimers[key];
        if (!entry || !entry.timer || !entry.flush) continue;
        var sameField = formEl && entry.el && formEl.contains && formEl.contains(entry.el);
        var sameComponent = componentId && key.indexOf(componentId + ':') === 0;
        if (sameField || sameComponent) {
          entry.flush();
        }
      }
    }

    function reset(config_) {
      config = config_;
    }

    return { mount: mount, unmount: unmount, reset: reset, sendNavigate: sendNavigate, sendEvent: sendFrame };
  }

