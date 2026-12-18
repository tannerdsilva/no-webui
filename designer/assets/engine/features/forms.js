// attrs: data-drawer-toggle data-inline-edit data-autogrow data-submit-on-enter data-clear-on-submit data-open data-editing data-prevent-enter data-draft-id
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

    BEHAVIORS['data-clear-on-submit'] = function () { };

    function onDocSubmit(e) {
      var form = e.target;
      if (!form || !form.querySelectorAll) { return; }
      var list = form.querySelectorAll('[data-clear-on-submit]');
      for (var i = 0; i < list.length; i++) {
        list[i].value = '';
        list[i].checked = false;
        var draft = list[i].getAttribute('data-draft-id');
        if (draft) { try { sessionStorage.removeItem('webui-draft:' + draft); } catch (err) { } }
      }
    }

    document.addEventListener('submit', onDocSubmit);
    return function () {
      document.removeEventListener('submit', onDocSubmit);
    };
