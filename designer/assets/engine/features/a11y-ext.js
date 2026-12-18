// attrs: data-focus-into data-focus-on-appear data-skip-to data-reltime data-started data-roving data-scrollspy data-elapsed data-virtual-list data-virtual-count data-virtual-item-height data-virtual-overscan data-virtual-page-height data-virtual-format data-virtual-window data-virtual-sizer data-virtual-row data-virtual-index data-virtual-label
    var spyQueued = false;
    var timers = [];
    function relText(ms) {
      var now = Date.now();
      var diff = now - ms;
      if (diff < 0) { diff = 0; }
      var s = Math.floor(diff / 1000);
      if (s < 60) { return '1m'; }
      if (s < 3600) { return Math.floor(s / 60) + 'm'; }
      if (s < 86400) { return Math.floor(s / 3600) + 'h'; }
      var then = new Date(ms);
      var today = new Date(now);
      var days = Math.round((new Date(today.getFullYear(), today.getMonth(), today.getDate()).getTime() -
        new Date(then.getFullYear(), then.getMonth(), then.getDate()).getTime()) / 86400000);
      if (days < 7) { return Math.max(days, 1) + 'd'; }
      var months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      var out = months[then.getMonth()] + ' ' + then.getDate();
      if (then.getFullYear() !== today.getFullYear()) { out += ', ' + String(then.getFullYear()).slice(2); }
      return out;
    }

    function paintRel(el) {
      el.textContent = relText(Number(el.getAttribute('data-reltime')));
    }

    function paintElapsed(el) {
      var s = Math.max(0, Math.floor((Date.now() - Number(el.getAttribute('data-started'))) / 1000));
      var rest = s % 60;
      el.textContent = Math.floor(s / 60) + ':' + (rest < 10 ? '0' : '') + rest;
    }
    function spy() {
      var hosts = document.querySelectorAll('[data-scrollspy]');
      for (var i = 0; i < hosts.length; i++) {
        var sections = hosts[i].querySelectorAll('section[id]');
        var best = null;
        for (var j = 0; j < sections.length; j++) {
          if (sections[j].getBoundingClientRect().top <= 120) { best = sections[j]; }
          else { break; }
        }
        if (!best && sections.length) { best = sections[0]; }
        var links = document.querySelectorAll('a[href^="#"]');
        for (var k = 0; k < links.length; k++) {
          if (best && links[k].getAttribute('href') === '#' + best.id) {
            links[k].setAttribute('aria-current', 'true');
          } else if (links[k].hasAttribute('aria-current')) {
            links[k].removeAttribute('aria-current');
          }
        }
      }
    }

    function unreachable(el) {
      if (typeof el.checkVisibility === 'function') {
        return !el.checkVisibility({ visibilityProperty: true, contentVisibilityAuto: true });
      }
      if (el.hidden) { return true; }
      if (el.getClientRects && el.getClientRects().length === 0) { return true; }
      var view = el.ownerDocument && el.ownerDocument.defaultView;
      var style = view && view.getComputedStyle ? view.getComputedStyle(el) : null;
      return !!style && (style.display === 'none' || style.visibility === 'hidden');
    }

    function rovingCandidates(el) {
      var list = el.querySelectorAll('button, [href], input, select, textarea, [tabindex]');
      var out = [];
      for (var i = 0; i < list.length; i++) { if (!list[i].disabled) { out.push(list[i]); } }
      return out;
    }

    function rovingKids(el) {
      var all = rovingCandidates(el);
      var out = [];
      for (var j = 0; j < all.length; j++) { if (!unreachable(all[j])) { out.push(all[j]); } }
      return out.length ? out : all;
    }

    function markRoving(kids, active) {
      for (var i = 0; i < kids.length; i++) { kids[i].setAttribute('tabindex', kids[i] === active ? '0' : '-1'); }
    }

    BEHAVIORS['data-virtual-list'] = function (el) {
      var count = parseInt(el.getAttribute('data-virtual-count') || '0', 10);
      var itemH = parseInt(el.getAttribute('data-virtual-item-height') || '0', 10);
      var over = parseInt(el.getAttribute('data-virtual-overscan') || '0', 10);
      var page = parseInt(el.getAttribute('data-virtual-page-height') || '15000000', 10);
      var format = el.getAttribute('data-virtual-format') || '';
      var win = el.querySelector('[data-virtual-window]');
      var sizer = el.querySelector('[data-virtual-sizer]');
      if (!win || !(count > 0) || !(itemH > 0)) { return; }
      var slots = [];
      var queued = false;
      function collect() {
        var found = [];
        for (var i = 0; i < win.children.length; i++) {
          var child = win.children[i];
          if (child.hasAttribute && child.hasAttribute('data-virtual-row')) { found.push(child); }
        }
        return found;
      }
      function relabel(row, index) {
        row.setAttribute('data-virtual-index', String(index));
        row.setAttribute('aria-posinset', String(index + 1));
        row.setAttribute('aria-setsize', String(count));
        if (!format) { return; }
        var text = format.replace(/\{i\}/g, String(index + 1)).replace(/\{n\}/g, String(count));
        var marks = row.querySelectorAll('[data-virtual-label]');
        for (var k = 0; k < marks.length; k++) {
          if (marks[k].textContent !== text) { marks[k].textContent = text; }
        }
      }
      function paint() {
        var total = count * itemH;
        var height = Math.min(total, page);
        var view = el.clientHeight || 0;
        var travel = Math.max(0, height - view);
        var top = Math.max(0, Math.min(el.scrollTop || 0, travel));
        var logical = height > 0 ? Math.floor(top * total / height) : 0;
        var visible = height > 0 ? Math.ceil(view * total / height) : 0;
        var first = Math.max(0, Math.floor(logical / itemH) - over);
        var last = Math.min(count, Math.ceil((logical + visible) / itemH) + over);
        if (last < first) { last = first; }
        if (sizer) { sizer.style.height = height + 'px'; }
        win.style.transform = 'translateY(' + (top - (logical - first * itemH)) + 'px)';
        if (!slots.length || !slots[0].parentNode) { slots = collect(); }
        var need = last - first;
        for (var slot = 0; slot < need; slot++) {
          var row = slots[slot];
          if (!row) {
            row = document.createElement('div');
            row.setAttribute('data-virtual-row', '');
            row.setAttribute('role', 'listitem');
            row.style.position = 'absolute';
            row.style.left = '0';
            row.style.right = '0';
            row.style.top = '0';
            row.style.height = itemH + 'px';
            win.appendChild(row);
            slots.push(row);
          }
          relabel(row, first + slot);
          row.style.transform = 'translateY(' + (slot * itemH) + 'px)';
          row.style.display = '';
        }
        for (var spare = need; spare < slots.length; spare++) { slots[spare].style.display = 'none'; }
      }
      function schedule() {
        if (queued) { return; }
        queued = true;
        var run = function () { queued = false; paint(); };
        if (window.requestAnimationFrame) { requestAnimationFrame(run); } else { setTimeout(run, 16); }
      }
      el.addEventListener('scroll', schedule, { passive: true });
      if (window.ResizeObserver) { new ResizeObserver(schedule).observe(el); }
      paint();
    };

    function intrinsicallyFocusable(el) {
      return !!(el && el.matches && el.matches('a[href], button, input, select, textarea, [tabindex]'));
    }

    BEHAVIORS['data-focus-into'] = function (el) {
      var id = el.getAttribute('data-focus-into') || '';
      var target = id ? document.getElementById(id) : el;
      if (!target || typeof target.focus !== 'function') { return; }
      var live = document.activeElement;
      if (live && live !== document.body && live !== document.documentElement && el.contains(live)) { return; }
      if (!intrinsicallyFocusable(target)) { target.setAttribute('tabindex', '-1'); }
      try { target.focus({ preventScroll: true }); } catch (e) { }
    };

    BEHAVIORS['data-focus-on-appear'] = function (el) {
      if (el.hasAttribute('data-focus-into')) { return; }
      var live = document.activeElement;
      if (live && live !== document.body && live !== document.documentElement) { return; }
      try { el.focus({ preventScroll: true }); } catch (e) { }
      if (typeof el.setSelectionRange !== 'function') { return; }
      var at = String(el.value || '').length;
      try { el.setSelectionRange(at, at); } catch (e) { }
    };

    BEHAVIORS['data-skip-to'] = function (el) {
      el.addEventListener('click', function (e) {
        var target = document.getElementById(el.getAttribute('data-skip-to') || '');
        if (!target) { return; }
        e.preventDefault();
        if (!intrinsicallyFocusable(target)) { target.setAttribute('tabindex', '-1'); }
        try { target.focus(); } catch (err) { }
        try { target.scrollIntoView({ block: 'start' }); } catch (err2) { target.scrollIntoView(); }
      });
    };

    BEHAVIORS['data-reltime'] = function (el) { paintRel(el); };

    BEHAVIORS['data-started'] = function (el) {
      el.setAttribute('data-elapsed', '');
      paintElapsed(el);
    };

    BEHAVIORS['data-roving'] = function (el) {
      var kids = rovingKids(el);
      if (!kids.length) { return; }
      var active = kids[0];
      for (var i = 0; i < kids.length; i++) { if (kids[i].getAttribute('tabindex') === '0') { active = kids[i]; } }
      markRoving(rovingCandidates(el), active);
      el.addEventListener('keydown', function (e) {
        var at = -1;
        for (var j = 0; j < kids.length; j++) { if (kids[j] === document.activeElement) { at = j; } }
        if (at === -1) { return; }
        var step = 0;
        if (e.key === 'ArrowDown' || e.key === 'ArrowRight') { step = 1; }
        else if (e.key === 'ArrowUp' || e.key === 'ArrowLeft') { step = -1; }
        else { return; }
        e.preventDefault();
        var next = kids[(at + step + kids.length) % kids.length];
        markRoving(kids, next);
        try { next.focus(); } catch (err) { }
      });
    };

    BEHAVIORS['data-scrollspy'] = function () { spy(); };

    function onDocScroll() {
      if (spyQueued) { return; }
      spyQueued = true;
      setTimeout(function () { spyQueued = false; spy(); }, 100);
    }

    document.addEventListener('scroll', onDocScroll, true);
    timers.push(setInterval(function () {
      var list = document.querySelectorAll('[data-reltime]');
      for (var i = 0; i < list.length; i++) { paintRel(list[i]); }
    }, 60000));
    timers.push(setInterval(function () {
      var list = document.querySelectorAll('[data-started]');
      for (var i = 0; i < list.length; i++) { paintElapsed(list[i]); }
    }, 1000));
    if (window.WebUIEngine && window.WebUIEngine.on && window.WebUIEngine.on.afterPatch) {
      window.WebUIEngine.on.afterPatch(function () { spy(); if (extensionHost) { extensionHost.scan(); } });
    }
    spy();
    return function () {
      for (var i = 0; i < timers.length; i++) { clearInterval(timers[i]); }
      timers = [];
      document.removeEventListener('scroll', onDocScroll, true);
      spyQueued = false;
    };
