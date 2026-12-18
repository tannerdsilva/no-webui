// attrs: data-drawer-toggle data-inline-edit data-autogrow data-submit-on-enter data-clear-on-submit data-open data-editing data-prevent-enter data-draft-id
    var BEHAVIORS = {};
    var liveEngine = host.liveEngine;
    BEHAVIORS['data-drawer-toggle'] = function (el) {
      var id = el.getAttribute('data-drawer-toggle') || '';
      var root = id ? document.getElementById(id) : null;
      if (!root) { return; }
      if (!root.__webuiDrawerWatch && typeof MutationObserver === 'function') {
        root.__webuiDrawerWasOpen = root.hasAttribute('data-open');
        root.__webuiDrawerWatch = new MutationObserver(function () {
          var open = root.hasAttribute('data-open');
          if (open === root.__webuiDrawerWasOpen) { return; }
          root.__webuiDrawerWasOpen = open;
          if (open) { return; }
          var back = root.__webuiDrawerToggle;
          if (!back || !back.isConnected) { return; }
          var active = document.activeElement;
          if (active && active !== document.body && !root.contains(active)) { return; }
          try { back.focus(); } catch (e1) { }
        });
        root.__webuiDrawerWatch.observe(root, { attributes: true, attributeFilter: ['data-open'] });
      }
      function panel() { return root.querySelector('.drawer__panel'); }
      function focusPanel() {
        var box = panel();
        if (!box) { return; }
        var list = box.querySelectorAll('a[href], button, input, select, textarea, [tabindex]');
        for (var i = 0; i < list.length; i++) {
          if (list[i].disabled || list[i].getClientRects().length === 0) { continue; }
          try { list[i].focus(); } catch (e2) { }
          if (document.activeElement === list[i]) { return; }
        }
        try { box.focus(); } catch (e3) { }
      }
      el.addEventListener('click', function (e) {
        e.preventDefault();
        if (typeof window.matchMedia !== 'function' || !window.matchMedia('(max-width: 860px)').matches) { return; }
        if (root.hasAttribute('data-open')) { root.removeAttribute('data-open'); return; }
        root.__webuiDrawerToggle = el;
        root.setAttribute('data-open', '');
        focusPanel();
      });
    };

    BEHAVIORS['data-inline-edit'] = function (el) {
      el.addEventListener('click', function (e) {
        var saveBtn = e.target && e.target.closest ? e.target.closest('button.inline-edit__check, button[id$="-save"]') : null;
        if (!saveBtn || !el.contains(saveBtn)) { return; }
        var saveId = saveBtn.getAttribute('data-component-id');
        if (!saveId) { return; }
        var live = liveEngine();
        if (!live || !live.eventDelegator || typeof live.eventDelegator.sendEvent !== 'function') { return; }
        var input = el.querySelector('.inline-edit__input') || el.querySelector('input, textarea');
        var value = input && typeof input.value === 'string' ? input.value : '';
        e.preventDefault();
        e.stopPropagation();
        live.eventDelegator.sendEvent(saveId, saveBtn.getAttribute('data-event') || 'click', { value: value });
        return;
      }, true);
      el.addEventListener('click', function (e) {
        var btn = e.target.closest ? e.target.closest('button, a') : null;
        if (btn) {
          if (btn.getAttribute('type') === 'button' && el.hasAttribute('data-editing')) {
            el.removeAttribute('data-editing');
          }
          return;
        }
        if (el.hasAttribute('data-editing')) { return; }
        el.setAttribute('data-editing', '');
        var field = el.querySelector('input, textarea');
        if (field && field.focus) { try { field.focus(); } catch (err) { } }
      });
      el.addEventListener('keydown', function (e) {
        if (e.key === 'Escape' && el.hasAttribute('data-editing')) { el.removeAttribute('data-editing'); }
      });
      var form = el.closest ? el.closest('form') : null;
      if (form) { form.addEventListener('submit', function () { el.removeAttribute('data-editing'); }); }
    };

    BEHAVIORS['data-autogrow'] = function (el) {
      if (el.tagName !== 'TEXTAREA') { return; }
      el.addEventListener('input', function () {
        el.style.height = 'auto';
        el.style.height = el.scrollHeight + 'px';
      });
      el.style.height = 'auto';
      el.style.height = el.scrollHeight + 'px';
    };

    BEHAVIORS['data-submit-on-enter'] = function (el) {
      el.addEventListener('keydown', function (e) {
        if (e.isComposing || e.keyCode === 229) { return; }
        if (e.key !== 'Enter') { return; }
        if (el.getAttribute('data-prevent-enter') === 'false') { return; }
        var mode = el.getAttribute('data-submit-on-enter') || '';
        var submit = false;
        if (mode === 'plain') { submit = !e.shiftKey; }
        else if (mode === 'meta') { submit = e.metaKey || e.ctrlKey; }
        else { submit = !e.shiftKey && el.tagName !== 'TEXTAREA'; }
        if (!submit) { return; }
        var form = el.form || (el.closest ? el.closest('form') : null);
        if (!form) { return; }
        e.preventDefault();
        if (typeof form.requestSubmit === 'function') { form.requestSubmit(); }
        else { form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true })); }
      });
    };

    function onDocSubmit(e) {
      var form = e.target;
      if (!form || !form.querySelectorAll) { return; }
      var marker = form.hasAttribute && form.hasAttribute('data-clear-on-submit');
      if (!marker && !form.querySelector('[data-clear-on-submit]')) { return; }
      var list = form.querySelectorAll('textarea, input');
      for (var i = 0; i < list.length; i++) {
        var field = list[i];
        var type = String(field.getAttribute('type') || 'text').toLowerCase();
        var textLike = field.tagName === 'TEXTAREA' || type === 'text' || type === 'search' || type === 'email' || type === 'url' || type === 'tel' || type === 'number';
        if (!textLike || field.disabled || field.readOnly) { continue; }
        field.value = '';
      }
      var drafts = form.querySelectorAll('[data-draft-id]');
      for (var d = 0; d < drafts.length; d++) {
        var draft = drafts[d].getAttribute('data-draft-id');
        if (draft) { try { sessionStorage.removeItem('webui-draft:' + draft); } catch (err) { } }
      }
      var ownDraft = form.getAttribute ? form.getAttribute('data-draft-id') : null;
      if (ownDraft) { try { sessionStorage.removeItem('webui-draft:' + ownDraft); } catch (err2) { } }
    }

    document.addEventListener('submit', onDocSubmit);

    for (var behaviorName in BEHAVIORS) {
      if (Object.prototype.hasOwnProperty.call(BEHAVIORS, behaviorName)) { host.behavior(behaviorName, BEHAVIORS[behaviorName]); }
    }

    return function () {
      document.removeEventListener('submit', onDocSubmit);
    };
