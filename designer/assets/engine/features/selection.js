// attrs: data-selection-quote data-clamp data-component-id
    var BEHAVIORS = {};
    var selectionQuoteRegions = [];
    var selectionQuotePill = null;
    var selectionQuotePending = 0;

    function sendTyped(el, name, data) {
      var id = el.getAttribute('data-component-id');
      var live = host.liveEngine();
      if (!id || !live || !live.eventDelegator || typeof live.eventDelegator.sendEvent !== 'function') { return; }
      live.eventDelegator.sendEvent(id, name, data);
    }

    function selectionQuoteRoot(node) {
      for (var i = 0; i < selectionQuoteRegions.length; i++) {
        var region = selectionQuoteRegions[i];
        if (region.root && node && region.root.contains(node)) { return region; }
      }
      return null;
    }

    function selectionQuoteEligible(node) {
      if (!node) { return false; }
      var el = node.nodeType === 1 ? node : node.parentElement;
      if (!el || !el.closest) { return false; }
      return el.closest('input, textarea, [contenteditable="true"]') === null;
    }

    function selectionQuoteHide() {
      if (selectionQuotePill) { selectionQuotePill.classList.remove('visible'); }
    }

    function selectionQuotePillEl() {
      if (selectionQuotePill && document.body.contains(selectionQuotePill)) { return selectionQuotePill; }
      selectionQuotePill = document.createElement('button');
      selectionQuotePill.type = 'button';
      selectionQuotePill.className = 'selected-text-reply-btn';
      selectionQuotePill.style.position = 'fixed';
      selectionQuotePill.style.zIndex = '2000';
      selectionQuotePill.addEventListener('mousedown', function (e) { e.preventDefault(); });
      selectionQuotePill.addEventListener('click', function () {
        var region = selectionQuotePill.__webuiRegion;
        var text = selectionQuotePill.__webuiText || '';
        selectionQuoteHide();
        var sel = window.getSelection && window.getSelection();
        if (sel && sel.removeAllRanges) { sel.removeAllRanges(); }
        if (region && text) {
          selectionQuotePill.setAttribute('data-component-id', region.component);
          sendTyped(selectionQuotePill, 'click', { payload: text });
        }
      });
      document.body.appendChild(selectionQuotePill);
      return selectionQuotePill;
    }

    function selectionQuoteUpdate() {
      var sel = window.getSelection && window.getSelection();
      if (!sel || sel.isCollapsed || !sel.rangeCount) { selectionQuoteHide(); return; }
      var range = sel.getRangeAt(0);
      var start = selectionQuoteRoot(range.startContainer);
      var end = selectionQuoteRoot(range.endContainer);
      if (!start || start !== end) { selectionQuoteHide(); return; }
      if (!selectionQuoteEligible(range.startContainer) || !selectionQuoteEligible(range.endContainer)) {
        selectionQuoteHide(); return;
      }
      var text = String(sel.toString() || '').replace(/\u00a0/g, ' ').trim();
      if (!text) { selectionQuoteHide(); return; }
      var rect = range.getBoundingClientRect();
      if (!rect || (!rect.width && !rect.height)) { selectionQuoteHide(); return; }
      var pill = selectionQuotePillEl();
      pill.textContent = start.label;
      pill.setAttribute('aria-label', start.label);
      pill.__webuiRegion = start;
      pill.__webuiText = text;
      pill.classList.add('visible');
      var gap = 8;
      var w = pill.offsetWidth || 150;
      var h = pill.offsetHeight || 32;
      var left = Math.min(Math.max(gap, rect.left + (rect.width / 2) - (w / 2)),
        Math.max(gap, window.innerWidth - w - gap));
      var top = Math.max(gap, rect.top - h - gap);
      pill.style.left = left + 'px';
      pill.style.top = top + 'px';
    }

    function selectionQuoteSchedule() {
      if (selectionQuotePending) { return; }
      selectionQuotePending = window.requestAnimationFrame(function () {
        selectionQuotePending = 0;
        selectionQuoteUpdate();
      });
    }

    function onSelectionQuoteScroll() { selectionQuoteHide(); }

    document.addEventListener('selectionchange', selectionQuoteSchedule);
    document.addEventListener('mouseup', selectionQuoteSchedule);
    document.addEventListener('keyup', selectionQuoteSchedule);
    document.addEventListener('scroll', onSelectionQuoteScroll, true);
    window.addEventListener('resize', onSelectionQuoteScroll);

    BEHAVIORS['data-selection-quote'] = function (el) {
      if (el.__webuiSelectionQuote) { return; }
      var raw = el.getAttribute('data-selection-quote') || '';
      var cut = raw.indexOf('|');
      var component = cut === -1 ? raw : raw.slice(0, cut);
      var label = cut === -1 ? 'Reply with Section' : raw.slice(cut + 1);
      if (!component) { return; }
      el.__webuiSelectionQuote = true;
      selectionQuoteRegions.push({ root: el, component: component, label: label });
    };

    BEHAVIORS['data-clamp'] = function (el) {
      var parts = (el.getAttribute('data-clamp') || '').split(',');
      var min = Number(parts[0]);
      var max = Number(parts[1]);
      function clamp() {
        if (el.value === '') { return; }
        var value = Number(el.value);
        if (isNaN(value)) { return; }
        if (!isNaN(min) && value < min) { value = min; }
        if (!isNaN(max) && value > max) { value = max; }
        if (String(value) !== el.value) { el.value = String(value); }
      }
      el.addEventListener('change', clamp);
      el.addEventListener('blur', clamp);
    };
    for (var behaviorName in BEHAVIORS) {
      if (Object.prototype.hasOwnProperty.call(BEHAVIORS, behaviorName)) { host.behavior(behaviorName, BEHAVIORS[behaviorName]); }
    }
    return function () {
      document.removeEventListener('selectionchange', selectionQuoteSchedule);
      document.removeEventListener('mouseup', selectionQuoteSchedule);
      document.removeEventListener('keyup', selectionQuoteSchedule);
      document.removeEventListener('scroll', onSelectionQuoteScroll, true);
      window.removeEventListener('resize', onSelectionQuoteScroll);
      if (selectionQuotePill && selectionQuotePill.parentNode) {
        selectionQuotePill.parentNode.removeChild(selectionQuotePill);
      }
      selectionQuotePill = null;
      selectionQuoteRegions = [];
    };
