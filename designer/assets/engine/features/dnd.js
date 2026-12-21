// attrs: data-reorder data-drag-source data-drop-target data-drop-input data-copy data-copy-rich data-dragging data-drop-active data-webui-toast
    var BEHAVIORS = {};
    var toast = host.toast;
    var copyText = host.copyText;

    BEHAVIORS['data-copy'] = function (el) {
      el.addEventListener('click', function (event) {
        var text = el.getAttribute('data-copy') || el.textContent || '';
        var rich = el.getAttribute('data-copy-rich') || '';
        var richType = 'text/html';
        var richBody = rich;
        var bar = rich.indexOf('|');
        if (bar !== -1) {
          var prefix = rich.slice(0, bar);
          if (/^text\/[a-z0-9][a-z0-9.+-]*$/i.test(prefix)) {
            richType = prefix;
            richBody = rich.slice(bar + 1);
          }
        }
        var done = function () { toast('Copied'); };
        var failed = function () { toast('Copy failed'); };
        var summary = el.closest ? el.closest('summary') : null;
        if (summary && summary !== el) { event.preventDefault(); }
        var canRich = richBody && typeof ClipboardItem !== 'undefined' &&
          navigator.clipboard && navigator.clipboard.write;
        if (canRich && typeof ClipboardItem.supports === 'function') {
          try { canRich = ClipboardItem.supports(richType); } catch (e) { canRich = false; }
        }
        if (canRich) {
          try {
            var payload = {};
            payload['text/plain'] = new Blob([text], { type: 'text/plain' });
            payload[richType] = new Blob([richBody], { type: richType });
            navigator.clipboard.write([new ClipboardItem(payload)]).then(done, function () {
              if (navigator.clipboard && navigator.clipboard.writeText) {
                navigator.clipboard.writeText(text).then(done, failed);
              } else if (copyText(text)) {
                done();
              } else {
                failed();
              }
            });
            return;
          } catch (e) { }
        }
        if (navigator.clipboard && navigator.clipboard.writeText) {
          try {
            navigator.clipboard.writeText(text).then(done, failed);
          } catch (e) {
            failed();
          }
          return;
        }
        if (copyText(text)) { done(); } else { failed(); }
      });
    };
    for (var behaviorName in BEHAVIORS) {
      if (Object.prototype.hasOwnProperty.call(BEHAVIORS, behaviorName)) { host.behavior(behaviorName, BEHAVIORS[behaviorName]); }
    }
    return function () {};
