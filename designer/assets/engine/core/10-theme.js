  (function () {
    var mql = null;
    try { mql = window.matchMedia('(prefers-color-scheme: dark)'); } catch (e) { }
    var savedMode = null, savedScheme = null;
    try {
      savedMode = localStorage.getItem('webui-theme');
      savedScheme = localStorage.getItem('webui-scheme');
    } catch (e) { }
    var serverMode = document.documentElement.getAttribute('data-theme-mode') || document.documentElement.getAttribute('data-theme');
    var mode = (savedMode === 'light' || savedMode === 'dark' || savedMode === 'system')
      ? savedMode
      : (serverMode === 'light' || serverMode === 'dark' || serverMode === 'system') ? serverMode : 'system';
    var scheme = savedScheme || null;
    function prefersDark() {
      try { return !!(mql && mql.matches); } catch (e) { return false; }
    }
    function resolved() {
      return mode === 'system' ? (prefersDark() ? 'dark' : 'light') : mode;
    }

    function reflect() {
      var root = document.documentElement;
      root.setAttribute('data-theme', resolved());
      root.setAttribute('data-theme-mode', mode);
      if (scheme) {
        root.setAttribute('data-scheme', scheme);
      }
    }
    function press() {
      var modes = document.querySelectorAll('[data-theme-choice]');
      for (var i = 0; i < modes.length; i++) {
        modes[i].setAttribute('aria-pressed', modes[i].getAttribute('data-theme-choice') === mode ? 'true' : 'false');
      }
      var schemes = document.querySelectorAll('[data-scheme-choice]');
      for (var j = 0; j < schemes.length; j++) {
        schemes[j].setAttribute('aria-pressed', schemes[j].getAttribute('data-scheme-choice') === scheme ? 'true' : 'false');
      }
    }
    function announce() {
      try {
        document.dispatchEvent(new CustomEvent('webui:theme', {
          detail: { scheme: scheme, mode: mode }
        }));
      } catch (e) { }
    }
    function applyMode(next) {
      mode = next;
      try { localStorage.setItem('webui-theme', next); } catch (e) { }
      reflect();
      press();
      announce();
    }
    function applyScheme(next) {
      scheme = next;
      try { localStorage.setItem('webui-scheme', next); } catch (e) { }
      reflect();
      press();
      announce();
    }
    document.addEventListener('click', function (e) {
      var t = e.target;
      while (t && t !== document.documentElement && !(t.getAttribute &&
             (t.getAttribute('data-theme-choice') || t.getAttribute('data-scheme-choice')))) {
        t = t.parentNode;
      }
      if (!t || t === document.documentElement || !t.getAttribute) { return; }
      var nextScheme = t.getAttribute('data-scheme-choice');
      if (nextScheme) { applyScheme(nextScheme); return; }
      var next = t.getAttribute('data-theme-choice');
      if (next !== 'light' && next !== 'dark' && next !== 'system') { return; }
      applyMode(next);
    });
    if (mql && mql.addEventListener) {
      mql.addEventListener('change', function () {
        if (mode === 'system') { reflect(); announce(); }
      });
    }
    reflect();
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', press);
    } else {
      press();
    }
  })();

