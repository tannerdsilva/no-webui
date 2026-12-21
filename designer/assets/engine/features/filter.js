// attrs: data-filter-list data-filter-insert data-filter-panel data-filter-template data-filter-clear data-highlight data-open
    var BEHAVIORS = {};
    var filterStops = [];
    BEHAVIORS['data-filter-list'] = function (el) {
      var source = el.getAttribute('data-filter-list') || '';
      var prefix = '';
      var bar = source.indexOf('|');
      if (bar !== -1) { prefix = source.slice(0, bar); source = source.slice(bar + 1); }
      var field = null;
      if (source) {
        try { field = document.querySelector(source); } catch (e) { field = null; }
        if (!field) { field = document.getElementById(source); }
      } else {
        field = el.querySelector('input');
      }
      if (!field) { return; }
      var panel = el.querySelector('.combo__panel');
      var target = el.getAttribute('data-filter-insert') || '';
      var template = el.getAttribute('data-filter-template');
      var clearQuery = el.hasAttribute('data-filter-clear');
      function items() {
        return el.querySelectorAll('[role=option], [role=menuitem], .command-palette__item');
      }
      function tokenAt() {
        var value = String(field.value || '');
        var at = typeof field.selectionStart === 'number' ? field.selectionStart : value.length;
        var run = /\S*$/.exec(value.slice(0, at));
        return run ? run[0] : '';
      }
      function gated() {
        if (!prefix) { return true; }
        return tokenAt().slice(0, prefix.length) === prefix;
      }
      function paint() {
        if (!panel) { return; }
        if (!gated()) { panel.removeAttribute('data-open'); return; }
        if (!panel.hasAttribute('data-open')) { panel.setAttribute('data-open', ''); }
      }
      function apply() {
        var q = '';
        if (!prefix) { q = String(field.value || '').toLowerCase(); }
        else if (gated()) { q = tokenAt().slice(prefix.length).toLowerCase(); }
        var list = items();
        for (var i = 0; i < list.length; i++) {
          list[i].hidden = !!q && String(list[i].textContent).toLowerCase().indexOf(q) === -1;
        }
        if (prefix) { paint(); if (panel && panel.hasAttribute('data-open')) { lightFirst(); } else { light(null); } }
      }
      function insert(item) {
        if (!target || template === null) { return; }
        var dest = document.getElementById(target);
        if (!dest) { return; }
        var value = String(dest.value || '');
        var ranged = typeof dest.selectionStart === 'number' && typeof dest.selectionEnd === 'number';
        var start = ranged ? dest.selectionStart : value.length;
        var head = value.slice(0, start);
        var tail = value.slice(ranged ? dest.selectionEnd : value.length);
        if (clearQuery || prefix) { head = head.replace(/\S*$/, ''); }
        var text = String(item.textContent || '').trim();
        var added = template.split('{value}').join(text);
        dest.value = head + added + tail;
        if (ranged && dest.setSelectionRange) {
          try { dest.setSelectionRange(head.length + added.length, head.length + added.length); } catch (e) { }
        }
        dest.dispatchEvent(new Event('input', { bubbles: true }));
      }
      function select(item) {
        if (!item) { return; }
        if (panel) { panel.removeAttribute('data-open'); }
        if (prefix) { light(null); }
        insert(item);
      }
      function itemAt(node) {
        if (!node || !node.closest) { return null; }
        var hit = node.closest('[role=option], [role=menuitem], .command-palette__item');
        return hit && el.contains(hit) ? hit : null;
      }
      function visibleItems() {
        var list = items();
        var out = [];
        for (var i = 0; i < list.length; i++) { if (!list[i].hidden) { out.push(list[i]); } }
        return out;
      }
      function litItem() {
        var list = items();
        for (var i = 0; i < list.length; i++) { if (list[i].hasAttribute('data-highlight')) { return list[i]; } }
        return null;
      }
      function light(item) {
        var list = items();
        for (var i = 0; i < list.length; i++) {
          if (list[i] === item) { list[i].setAttribute('data-highlight', ''); }
          else if (list[i].hasAttribute('data-highlight')) { list[i].removeAttribute('data-highlight'); }
        }
        if (item && item.id) { field.setAttribute('aria-activedescendant', item.id); }
        else { field.removeAttribute('aria-activedescendant'); }
      }
      function lightFirst() {
        var shown = visibleItems();
        var current = litItem();
        for (var i = 0; i < shown.length; i++) { if (shown[i] === current) { return; } }
        light(shown.length ? shown[0] : null);
      }
      function stepLight(step) {
        var shown = visibleItems();
        if (!shown.length) { return; }
        var at = -1;
        var current = litItem();
        for (var i = 0; i < shown.length; i++) { if (shown[i] === current) { at = i; } }
        var next = at === -1 ? (step > 0 ? 0 : shown.length - 1) : (at + step + shown.length) % shown.length;
        light(shown[next]);
      }
      field.addEventListener('input', apply);
      el.addEventListener('click', function (e) { select(itemAt(e.target)); });
      el.addEventListener('keydown', function (e) {
        if (e.key !== 'Enter') { return; }
        var hit = itemAt(document.activeElement);
        if (!hit) { return; }
        e.preventDefault();
        select(hit);
      });
      var onCaptureKeydown = function (e) {
        if (e.target !== field) { return; }
        if (e.isComposing || e.keyCode === 229) { return; }
        if (!panel || !panel.hasAttribute('data-open')) { return; }
        if (prefix && (e.key === 'ArrowDown' || e.key === 'ArrowUp')) {
          e.preventDefault();
          stepLight(e.key === 'ArrowDown' ? 1 : -1);
          return;
        }
        if (e.key !== 'Enter' || e.shiftKey || e.metaKey || e.ctrlKey || e.altKey) { return; }
        var hit = litItem() || visibleItems()[0];
        if (!hit) { return; }
        e.preventDefault();
        e.stopPropagation();
        if (target && template !== null) { select(hit); }
        else if (typeof hit.click === 'function') { hit.click(); }
      };
      document.addEventListener('keydown', onCaptureKeydown, true);
      filterStops.push(function () { document.removeEventListener('keydown', onCaptureKeydown, true); });
      if (!panel) { return; }
      function open() {
        if (!panel.hasAttribute('data-open')) { panel.setAttribute('data-open', ''); }
      }
      function sync() {
        if (!prefix) { open(); return; }
        if (document.activeElement === field) { apply(); }
      }
      field.addEventListener('focus', sync);
      if (prefix) {
        document.addEventListener('selectionchange', sync);
        filterStops.push(function () { document.removeEventListener('selectionchange', sync); });
      } else { field.addEventListener('input', open); }
      var onWinClick = function (e) {
        if (panel.contains(e.target)) { return; }
        if (el.contains(e.target)) { sync(); }
      };
      window.addEventListener('click', onWinClick);
      filterStops.push(function () { window.removeEventListener('click', onWinClick); });
      var onEscape = function (e) {
        if (e.key === 'Escape' && panel.hasAttribute('data-open')) { panel.removeAttribute('data-open'); }
      };
      document.addEventListener('keydown', onEscape);
      filterStops.push(function () { document.removeEventListener('keydown', onEscape); });
      var onDocClick = function (e) {
        if (!panel.hasAttribute('data-open')) { return; }
        if (el.contains(e.target)) { return; }
        panel.removeAttribute('data-open');
      };
      document.addEventListener('click', onDocClick);
      filterStops.push(function () { document.removeEventListener('click', onDocClick); });
      return;
    };

    for (var behaviorName in BEHAVIORS) {
      if (Object.prototype.hasOwnProperty.call(BEHAVIORS, behaviorName)) { host.behavior(behaviorName, BEHAVIORS[behaviorName]); }
    }

    return function () {
      for (var i = 0; i < filterStops.length; i++) { filterStops[i](); }
      filterStops = [];
    };
