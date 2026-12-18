// attrs: data-split-pane data-split-grip data-split-orientation data-split-min data-split-max data-split-default data-split-storage data-split-collapsed data-split-ratio data-split-collapse data-split-dragging
    var BEHAVIORS = {};
    var num = host.num;
    BEHAVIORS['data-split-pane'] = function (el) {
      var grip = el.querySelector('[data-split-grip]');
      if (!grip) { return; }
      var vertical = el.getAttribute('data-split-orientation') === 'vertical';
      var min = num(el.getAttribute('data-split-min'));
      var max = num(el.getAttribute('data-split-max'));
      var fallback = num(el.getAttribute('data-split-default'));
      if (min === null) { min = 0; }
      if (max === null) { max = 100; }
      if (fallback === null) { fallback = 50; }
      if (min > max) { var swap = min; min = max; max = swap; }
      var key = el.getAttribute('data-split-storage') || '';
      var ratio = fallback;
      if (key) {
        try {
          var saved = window.localStorage.getItem('webui-split:' + key);
          var stored = saved === null ? null : Number(saved);
          if (stored !== null && isFinite(stored)) { ratio = stored; }
        } catch (e) { }
      }
      var dragging = false, restore = null;

      function clamp(value) { return Math.min(Math.max(value, min), max); }

      function paint(value) {
        var bounded = el.hasAttribute('data-split-collapsed') ? Math.min(Math.max(value, 0), 100) : clamp(value);
        var pct = Math.round(bounded * 10) / 10;
        el.style.setProperty('--split-ratio', String(pct));
        el.setAttribute('data-split-ratio', String(pct));
        grip.setAttribute('aria-valuenow', String(Math.round(pct)));
        return pct;
      }

      function persist(value) {
        if (!key || el.hasAttribute('data-split-collapsed')) { return; }
        try { window.localStorage.setItem('webui-split:' + key, String(value)); } catch (e) { }
      }

      function set(value, remember) {
        var pct = paint(value);
        if (remember) { persist(pct); }
        return pct;
      }

      function extent() {
        var rect = el.getBoundingClientRect();
        var size = vertical ? rect.height : rect.width;
        return size > 0 ? size : 1;
      }

      function syncExpanded() {
        var collapsed = el.getAttribute('data-split-collapsed') || '';
        var buttons = el.querySelectorAll('[data-split-collapse]');
        for (var i = 0; i < buttons.length; i++) {
          buttons[i].setAttribute('aria-expanded', collapsed === buttons[i].getAttribute('data-split-collapse') ? 'false' : 'true');
        }
      }

      function collapse(side) {
        if ((el.getAttribute('data-split-collapsed') || '') === side) {
          el.removeAttribute('data-split-collapsed');
          set(restore === null ? fallback : restore, true);
          restore = null;
        } else {
          restore = Number(el.getAttribute('data-split-ratio'));
          el.setAttribute('data-split-collapsed', side);
          set(side === 'leading' ? 0 : 100, false);
        }
        syncExpanded();
      }

      grip.addEventListener('pointerdown', function (e) {
        if (e.button !== undefined && e.button !== 0) { return; }
        e.preventDefault();
        dragging = true;
        try { grip.setPointerCapture(e.pointerId); } catch (err) { }
        el.setAttribute('data-split-dragging', '');
      });

      grip.addEventListener('pointermove', function (e) {
        if (!dragging) { return; }
        var rect = el.getBoundingClientRect();
        var size = vertical ? rect.height : rect.width;
        if (size <= 0) { return; }
        var pct = vertical ? ((e.clientY - rect.top) / size) * 100 : ((e.clientX - rect.left) / size) * 100;
        set(pct, false);
      });

      function release() {
        if (!dragging) { return; }
        dragging = false;
        el.removeAttribute('data-split-dragging');
        persist(Number(el.getAttribute('data-split-ratio')));
      }

      grip.addEventListener('pointerup', release);
      grip.addEventListener('pointercancel', release);

      grip.addEventListener('keydown', function (e) {
        var step = (16 / extent()) * 100;
        var current = Number(el.getAttribute('data-split-ratio'));
        var next = null;
        if (e.key === 'Home') { next = min; }
        else if (e.key === 'End') { next = max; }
        else if (!vertical && e.key === 'ArrowLeft') { next = current - step; }
        else if (!vertical && e.key === 'ArrowRight') { next = current + step; }
        else if (vertical && e.key === 'ArrowUp') { next = current - step; }
        else if (vertical && e.key === 'ArrowDown') { next = current + step; }
        else { return; }
        e.preventDefault();
        e.stopPropagation();
        el.removeAttribute('data-split-collapsed');
        set(next, true);
        syncExpanded();
      });

      grip.addEventListener('dblclick', function (e) {
        e.preventDefault();
        el.removeAttribute('data-split-collapsed');
        set(fallback, true);
        syncExpanded();
      });

      var buttons = el.querySelectorAll('[data-split-collapse]');
      for (var b = 0; b < buttons.length; b++) {
        buttons[b].addEventListener('click', function (e) {
          e.preventDefault();
          e.stopPropagation();
          collapse(this.getAttribute('data-split-collapse') || 'leading');
        });
      }

      set(ratio, false);
    };

    for (var behaviorName in BEHAVIORS) {
      if (Object.prototype.hasOwnProperty.call(BEHAVIORS, behaviorName)) { host.behavior(behaviorName, BEHAVIORS[behaviorName]); }
    }

    return function () {
    };
