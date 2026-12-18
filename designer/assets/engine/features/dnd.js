// attrs: data-reorder data-drag-source data-drop-target data-drop-input data-copy data-copy-rich data-dragging data-drop-active data-webui-toast
    var dragItem = null;
    var dndItem = null;
    var dndGroup = '';
    var dndTarget = null;
    var dndLine = null;
    var dndScrollTimer = null;
    var dndScrollEl = null;
    var dndScrollDir = 0;

    function toast(text) {
      var el = document.querySelector('[data-webui-toast]');
      if (!el) {
        el = document.createElement('div');
        el.setAttribute('data-webui-toast', '');
        el.setAttribute('role', 'status');
        document.body.appendChild(el);
      }
      el.textContent = text;
      if (el.__webuiTimer) { clearTimeout(el.__webuiTimer); }
      el.__webuiTimer = setTimeout(function () {
        if (el.parentNode) { el.parentNode.removeChild(el); }
      }, 2000);
    }

    function copyText(text) {
      var area = document.createElement('textarea');
      area.value = text;
      area.setAttribute('readonly', '');
      area.style.position = 'fixed';
      area.style.opacity = '0';
      document.body.appendChild(area);
      var copied = false;
      try { area.select(); copied = document.execCommand('copy') !== false; } catch (e) { copied = false; }
      document.body.removeChild(area);
      return copied;
    }

    BEHAVIORS['data-reorder'] = function (el) {
      function mark() {
        for (var i = 0; i < el.children.length; i++) {
          if (el.children[i].id) { el.children[i].draggable = true; }
        }
      }
      mark();
      el.addEventListener('dragstart', function (e) {
        var item = e.target.closest ? e.target.closest('[id]') : null;
        if (item && item.parentNode === el) { dragItem = item; }
      });
      el.addEventListener('dragend', function () { dragItem = null; });
      el.addEventListener('dragover', function (e) { if (dragItem) { e.preventDefault(); } });
      el.addEventListener('drop', function (e) {
        if (!dragItem) { return; }
        e.preventDefault();
        var over = e.target.closest ? e.target.closest('[id]') : null;
        if (!over || over.parentNode !== el) { over = null; }
        if (over === dragItem) { over = null; }
        if (over) {
          var box = over.getBoundingClientRect();
          el.insertBefore(dragItem, e.clientY > box.top + box.height / 2 ? over.nextSibling : over);
        } else {
          el.appendChild(dragItem);
        }
        dragItem = null;
        mark();
        var ids = [];
        for (var i = 0; i < el.children.length; i++) { if (el.children[i].id) { ids.push(el.children[i].id); } }
        var input = document.getElementById(el.getAttribute('data-reorder') || '');
        if (input) {
          input.value = ids.join(',');
          input.dispatchEvent(new Event('change', { bubbles: true }));
        }
      });
    };

    function dndLineRemove() {
      if (dndLine && dndLine.parentNode) { dndLine.parentNode.removeChild(dndLine); }
      dndLine = null;
    }

    function dndScrollStop() {
      if (dndScrollTimer) { clearInterval(dndScrollTimer); dndScrollTimer = null; }
      dndScrollEl = null;
      dndScrollDir = 0;
    }

    function dndClear() {
      if (dndItem) { dndItem.removeAttribute('data-dragging'); }
      if (dndTarget) { dndTarget.removeAttribute('data-drop-active'); }
      dndLineRemove();
      dndScrollStop();
      dndItem = null;
      dndGroup = '';
      dndTarget = null;
    }

    function dndScrollable(el) {
      var node = el;
      while (node && node !== document.body && node !== document.documentElement) {
        if (node.nodeType === 1) {
          var style = window.getComputedStyle(node);
          var oy = style.overflowY;
          if ((oy === 'auto' || oy === 'scroll' || oy === 'overlay') &&
              node.scrollHeight > node.clientHeight + 1) { return node; }
        }
        node = node.parentNode;
      }
      var sc = document.scrollingElement || document.documentElement;
      if (sc && sc.scrollHeight > sc.clientHeight + 1) { return sc; }
      return null;
    }

    function dndEdgeScroll(target, y) {
      var box = target.getBoundingClientRect();
      var edge = 28;
      var dir = 0;
      if (y < box.top + edge) { dir = -1; }
      else if (y > box.bottom - edge) { dir = 1; }
      if (!dir) { dndScrollStop(); return; }
      var scroller = dndScrollable(target);
      if (!scroller) { dndScrollStop(); return; }
      dndScrollEl = scroller;
      dndScrollDir = dir;
      if (dndScrollTimer) { return; }
      dndScrollTimer = setInterval(function () {
        if (!dndScrollEl || !dndScrollDir) { dndScrollStop(); return; }
        dndScrollEl.scrollTop += dndScrollDir * 12;
      }, 16);
    }

    function dndPlaceLine(target, y) {
      var kids = target.children;
      var ref = null;
      var last = null;
      for (var i = 0; i < kids.length; i++) {
        var kid = kids[i];
        if (!kid.id || kid === dndItem) { continue; }
        if (kid.getClientRects().length === 0) { continue; }
        var box = kid.getBoundingClientRect();
        if (!ref && y < box.top + box.height / 2) { ref = kid; }
        last = kid;
      }
      var lineY;
      if (ref) { lineY = ref.getBoundingClientRect().top; }
      else if (last) { lineY = last.getBoundingClientRect().bottom; }
      else { lineY = target.getBoundingClientRect().top; }
      var host = target.getBoundingClientRect();
      if (!dndLine) {
        dndLine = document.createElement('div');
        dndLine.className = 'webui-drop-line';
        dndLine.style.position = 'fixed';
        dndLine.style.height = '2px';
        dndLine.style.zIndex = '2147483647';
        dndLine.style.pointerEvents = 'none';
        dndLine.style.background = 'var(--accent, #4f8cff)';
        dndLine.style.borderRadius = '1px';
        document.body.appendChild(dndLine);
      }
      dndLine.style.left = host.left + 'px';
      dndLine.style.width = host.width + 'px';
      dndLine.style.top = lineY + 'px';
      return ref;
    }

    function dndWriteOrder(target) {
      var inputID = target.getAttribute('data-drop-input') || '';
      if (!inputID) { return; }
      var input = document.getElementById(inputID);
      if (!input) { return; }
      var group = target.getAttribute('data-drop-target') || '';
      var map = {};
      var containers = document.querySelectorAll('[data-drop-target]');
      for (var i = 0; i < containers.length; i++) {
        var box = containers[i];
        if (box.getAttribute('data-drop-target') !== group || !box.id) { continue; }
        var ids = [];
        for (var j = 0; j < box.children.length; j++) {
          if (box.children[j].id) { ids.push(box.children[j].id); }
        }
        map[box.id] = ids;
      }
      input.value = JSON.stringify(map);
      input.dispatchEvent(new Event('change', { bubbles: true }));
    }

    function dndOnDragStart(e) {
      var target = e.target;
      if (!target || !target.closest) { return; }
      var source = target.closest('[data-drag-source]');
      if (!source) { return; }
      var node = target;
      while (node && node.parentNode !== source) { node = node.parentNode; }
      if (!node || node === source || !node.id) { return; }
      dndItem = node;
      dndGroup = source.getAttribute('data-drag-source') || '';
      node.setAttribute('data-dragging', '');
      if (e.dataTransfer) {
        try {
          e.dataTransfer.setData('application/x-webui-drag', JSON.stringify({ group: dndGroup, id: node.id }));
          e.dataTransfer.setData('text/plain', node.id);
          e.dataTransfer.effectAllowed = 'move';
        } catch (err) { }
      }
    }

    function dndOnDragOver(e) {
      if (!dndItem) { return; }
      var target = e.target && e.target.closest ? e.target.closest('[data-drop-target]') : null;
      if (!target || target.getAttribute('data-drop-target') !== dndGroup) {
        dndLineRemove();
        dndScrollStop();
        if (dndTarget) { dndTarget.removeAttribute('data-drop-active'); dndTarget = null; }
        return;
      }
      e.preventDefault();
      if (e.dataTransfer) { e.dataTransfer.dropEffect = 'move'; }
      if (dndTarget !== target) {
        if (dndTarget) { dndTarget.removeAttribute('data-drop-active'); }
        dndTarget = target;
        target.setAttribute('data-drop-active', '');
      }
      dndPlaceLine(target, e.clientY);
      dndEdgeScroll(target, e.clientY);
    }

    function dndOnDragLeave(e) {
      if (!dndItem || !dndTarget) { return; }
      var target = e.target && e.target.closest ? e.target.closest('[data-drop-target]') : null;
      if (!target || target !== dndTarget) { return; }
      if (e.relatedTarget && target.contains(e.relatedTarget)) { return; }
      dndLineRemove();
      dndScrollStop();
      target.removeAttribute('data-drop-active');
      dndTarget = null;
    }

    function dndOnDrop(e) {
      if (!dndItem) { return; }
      var target = e.target && e.target.closest ? e.target.closest('[data-drop-target]') : null;
      if (!target || target.getAttribute('data-drop-target') !== dndGroup) { dndClear(); return; }
      e.preventDefault();
      var ref = dndPlaceLine(target, e.clientY);
      var moved = dndItem;
      if (ref) { target.insertBefore(moved, ref); }
      else { target.appendChild(moved); }
      dndClear();
      dndWriteOrder(target);
    }

    function dndOnDragEnd() { dndClear(); }

    document.addEventListener('dragstart', dndOnDragStart, true);
    document.addEventListener('dragover', dndOnDragOver, false);
    document.addEventListener('dragleave', dndOnDragLeave, false);
    document.addEventListener('drop', dndOnDrop, false);
    document.addEventListener('dragend', dndOnDragEnd, true);

    BEHAVIORS['data-drag-source'] = function (el) {
      for (var i = 0; i < el.children.length; i++) {
        if (el.children[i].id) { el.children[i].draggable = true; }
      }
    };

    BEHAVIORS['data-drop-target'] = function () { };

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
    return function () {
      document.removeEventListener('dragstart', dndOnDragStart, true);
      document.removeEventListener('dragover', dndOnDragOver, false);
      document.removeEventListener('dragleave', dndOnDragLeave, false);
      document.removeEventListener('drop', dndOnDrop, false);
      document.removeEventListener('dragend', dndOnDragEnd, true);
      dndClear();
      dragItem = null;
    };
