// attrs: data-anchor data-anchor-to data-overlay-trigger data-overlay-hover data-overlay-context data-overlay-open-class data-webui-anchor-mode data-webui-layer data-open data-active data-submenu-for data-dismiss data-component-id
    var BEHAVIORS = {};
    var num = host.num;
    var unreachable = host.unreachable;
    var aSeq = 0, mSeq = 0, sQueued = 0, aWatch = null, sPend = null, sTimer = null, tText = '', tTimer = null;

    function canAnchor() {
      return !!(window.CSS && typeof CSS.supports === 'function' && CSS.supports('anchor-name: --webui-anchor'));
    }

    function canPopover(el) { return typeof el.showPopover === 'function' && typeof el.hidePopover === 'function'; }

    function declOf(el) {
      var p = (el.getAttribute('data-anchor') || '').split(/\s+/), o = num(p[2]), c = num(p[4]);
      return { side: p[0] || 'bottom', align: p[1] || 'start', offset: o === null ? 4 : o, flip: p[3] !== 'none', pad: c === null ? 8 : c };
    }

    function byID(id) { return id ? document.getElementById(id) : null; }

    function panelFor(el, attr) {
      var p = byID(el.getAttribute(attr) || '');
      if (p) { return p; }
      for (var n = el.nextElementSibling; n; n = n.nextElementSibling) {
        if (n.hasAttribute && n.hasAttribute('data-anchor')) { return n; }
      }
      return el.parentElement ? el.parentElement.querySelector('[data-anchor]') : null;
    }

    function openOnes() { return document.querySelectorAll('[data-anchor][data-open]'); }

    function anchorBox(el) {
      if (el.__cursor) { var c = el.__cursor; return { left: c.x, top: c.y, right: c.x, bottom: c.y, width: 0, height: 0 }; }
      var id = el.getAttribute('data-anchor-to') || '', a = id ? byID(id) : el.__anchor;
      return a ? a.getBoundingClientRect() : null;
    }

    function resolved(el, r) {
      var d = declOf(el), w = el.offsetWidth || 1, h = el.offsetHeight || 1, vw = window.innerWidth, vh = window.innerHeight;
      var s = d.side, dir = 'ltr';
      try { dir = getComputedStyle(el).direction || 'ltr'; } catch (e) { }
      if (s === 'leading') { s = dir === 'rtl' ? 'right' : 'left'; }
      else if (s === 'trailing') { s = dir === 'rtl' ? 'left' : 'right'; }
      var other = { top: 'bottom', bottom: 'top', left: 'right', right: 'left' };
      function fits(x) {
        return x === 'bottom' ? r.bottom + d.offset + h <= vh - d.pad
          : x === 'top' ? r.top - d.offset - h >= d.pad
          : x === 'right' ? r.right + d.offset + w <= vw - d.pad
          : r.left - d.offset - w >= d.pad;
      }
      var side = s;
      if (!fits(side) && d.flip && fits(other[side])) { side = other[side]; }
      var left = 0, top = 0;
      if (side === 'bottom') { top = r.bottom + d.offset; }
      else if (side === 'top') { top = r.top - d.offset - h; }
      else if (side === 'right') { left = r.right + d.offset; }
      else { left = r.left - d.offset - w; }
      if (side === 'bottom' || side === 'top') {
        left = d.align === 'start' ? r.left : d.align === 'end' ? r.right - w : r.left + (r.width - w) / 2;
      } else {
        top = d.align === 'start' ? r.top : d.align === 'end' ? r.bottom - h : r.top + (r.height - h) / 2;
      }
      left = Math.min(Math.max(left, d.pad), Math.max(d.pad, vw - d.pad - w));
      top = Math.min(Math.max(top, d.pad), Math.max(d.pad, vh - d.pad - h));
      return { left: left, top: top };
    }

    function areaOf(side, align) {
      if (side === 'bottom' || side === 'top') {
        return side + (align === 'start' ? ' span-right' : align === 'end' ? ' span-left' : '');
      }
      return side + (align === 'start' ? ' span-bottom' : align === 'end' ? ' span-top' : '');
    }

    function place(el) {
      var r = anchorBox(el);
      if (!r) { return; }
      var d = declOf(el);
      el.style.position = 'fixed';
      el.style.inset = 'auto';
      el.style.margin = '0';
      el.style.translate = '';
      if (!el.__cursor && el.__anchor && canAnchor()) {
        var a = el.__anchor, name = a.__aname;
        if (!name) { aSeq += 1; name = '--webui-a' + aSeq; a.__aname = name; a.style.setProperty('anchor-name', name); }
        var s = d.side, dir = 'ltr';
        try { dir = getComputedStyle(a).direction || 'ltr'; } catch (e) { }
        if (s === 'leading') { s = dir === 'rtl' ? 'right' : 'left'; }
        else if (s === 'trailing') { s = dir === 'rtl' ? 'left' : 'right'; }
        el.style.setProperty('position-anchor', name);
        el.style.setProperty('position-area', areaOf(s, d.align));
        el.style.setProperty('position-try-fallbacks', 'flip-block, flip-inline, flip-block flip-inline');
        if (s === 'bottom') { el.style.marginBlockStart = d.offset + 'px'; }
        else if (s === 'top') { el.style.marginBlockEnd = d.offset + 'px'; }
        else if (s === 'right') { el.style.marginInlineStart = d.offset + 'px'; }
        else { el.style.marginInlineEnd = d.offset + 'px'; }
        el.setAttribute('data-webui-anchor-mode', 'css');
        var b = el.getBoundingClientRect(), dx = 0, dy = 0;
        if (b.left < d.pad) { dx = d.pad - b.left; }
        if (b.right > window.innerWidth - d.pad) { dx = window.innerWidth - d.pad - b.right; }
        if (b.top < d.pad) { dy = d.pad - b.top; }
        if (b.bottom > window.innerHeight - d.pad) { dy = window.innerHeight - d.pad - b.bottom; }
        if (dx || dy) { el.style.translate = dx + 'px ' + dy + 'px'; }
        return;
      }
      var q = resolved(el, r);
      el.style.left = q.left + 'px';
      el.style.top = q.top + 'px';
      el.setAttribute('data-webui-anchor-mode', el.__cursor ? 'cursor' : 'js');
    }

    function promote(el) {
      if (canPopover(el)) {
        try {
          if (el.getAttribute('popover') !== 'manual') { el.setAttribute('popover', 'manual'); }
          if (!el.matches(':popover-open')) { el.showPopover(); }
          el.setAttribute('data-webui-layer', 'popover');
          return;
        } catch (e) { }
      }
      el.style.position = 'fixed';
      el.style.zIndex = '2147483000';
      el.setAttribute('data-webui-layer', 'positioned');
    }

    function demote(el) {
      try { if (el.matches(':popover-open')) { el.hidePopover(); } } catch (e) { }
      el.removeAttribute('data-webui-layer');
    }

    function cleanup(el, keepFocus) {
      demote(el);
      var marked = el.querySelectorAll('[data-active]');
      for (var i = 0; i < marked.length; i++) { marked[i].removeAttribute('data-active'); }
      el.removeAttribute('aria-activedescendant');
      el.style.display = 'none';
      el.style.translate = '';
      el.style.position = '';
      el.style.inset = '';
      el.style.left = '';
      el.style.top = '';
      el.style.margin = '';
      el.style.zIndex = '';
      el.removeAttribute('data-webui-anchor-mode');
      var opener = el.__opener;
      if (opener && opener.setAttribute) { opener.setAttribute('aria-expanded', 'false'); }
      var cls = el.getAttribute('data-overlay-open-class') || '';
      if (cls && el.parentElement) {
        var names = cls.split(/\s+/);
        for (var j = 0; j < names.length; j++) { if (names[j]) { el.parentElement.classList.remove(names[j]); } }
      }
      if (!keepFocus) {
        var active = document.activeElement;
        if (opener && typeof opener.focus === 'function' && (!active || active === document.body || el.contains(active))) {
          try { opener.focus(); } catch (e) { }
        }
      }
      el.__anchor = null;
      el.__cursor = null;
    }

    function closeLayer(el, keepFocus) {
      if (!el || !el.hasAttribute('data-open')) { return; }
      var subs = el.querySelectorAll('[data-submenu-for][data-open]');
      for (var i = 0; i < subs.length; i++) { closeLayer(subs[i], true); }
      el.removeAttribute('data-open');
      cleanup(el, keepFocus);
    }

    function menuItems(el) {
      var all = el.querySelectorAll('[role=menuitem]'), out = [];
      for (var i = 0; i < all.length; i++) {
        if (all[i].disabled || unreachable(all[i])) { continue; }
        if (!all[i].id) { mSeq += 1; all[i].id = 'webui-menuitem-' + mSeq; }
        out.push(all[i]);
      }
      return out;
    }

    function setActive(el, item) {
      var prior = el.getAttribute('aria-activedescendant');
      if (prior) { var p = document.getElementById(prior); if (p) { p.removeAttribute('data-active'); } }
      if (item) { el.setAttribute('aria-activedescendant', item.id); item.setAttribute('data-active', ''); }
      else { el.removeAttribute('aria-activedescendant'); }
    }

    function prepareMenu(el, focus) {
      if (!el.hasAttribute('tabindex')) { el.setAttribute('tabindex', '-1'); }
      var items = menuItems(el);
      if (!items.length) { return; }
      setActive(el, items[0]);
      if (focus !== false && document.activeElement !== el) {
        try { el.focus({ preventScroll: true }); } catch (e) { try { el.focus(); } catch (e2) { } }
      }
    }

    function openLayer(el, anchor, opts) {
      if (!el) { return; }
      var open = openOnes();
      for (var i = 0; i < open.length; i++) {
        if (open[i] !== el && !open[i].contains(el) && !el.contains(open[i])) { closeLayer(open[i]); }
      }
      el.__anchor = anchor || el.__anchor || null;
      el.__cursor = opts && opts.cursor ? { x: opts.x, y: opts.y } : null;
      el.__opener = opts && opts.opener ? opts.opener : anchor;
      if (!el.hasAttribute('data-open')) { el.setAttribute('data-open', ''); }
      el.style.display = 'block';
      promote(el);
      place(el);
      var opener = el.__opener;
      if (opener && opener.setAttribute) { opener.setAttribute('aria-expanded', 'true'); }
      var cls = el.getAttribute('data-overlay-open-class') || '';
      if (cls && el.parentElement) {
        var names = cls.split(/\s+/);
        for (var j = 0; j < names.length; j++) { if (names[j]) { el.parentElement.classList.add(names[j]); } }
      }
      if (el.getAttribute('role') === 'menu' && el.querySelector('[role=menuitem]')) {
        prepareMenu(el, !opts || opts.focus !== false);
      }
    }

    function submenuOf(item) {
      for (var n = item.nextElementSibling; n; n = n.nextElementSibling) {
        if (n.hasAttribute && n.hasAttribute('data-submenu-for')) { return n; }
        if (n.getAttribute && n.getAttribute('role') === 'menuitem') { return null; }
      }
      return null;
    }

    function openSubmenu(item, focus) {
      var el = submenuOf(item);
      if (!el || el.hasAttribute('data-open')) { return; }
      var parent = item.closest('[role=menu]');
      openLayer(el, item, { opener: item, focus: focus });
      el.__parentMenu = parent;
      item.setAttribute('aria-expanded', 'true');
    }

    function cancelSub() {
      if (sTimer) { clearTimeout(sTimer); sTimer = null; }
      sPend = null;
    }

    function inTri(x, y, ax, ay, bx, by, cx, cy) {
      var d1 = (x - bx) * (ay - by) - (ax - bx) * (y - by);
      var d2 = (x - cx) * (by - cy) - (bx - cx) * (y - cy);
      var d3 = (x - ax) * (cy - ay) - (cx - ax) * (y - ay);
      return !((d1 < 0 || d2 < 0 || d3 < 0) && (d1 > 0 || d2 > 0 || d3 > 0));
    }

    function subClose(item) {
      var el = submenuOf(item);
      if (!el || !el.hasAttribute('data-open')) { return; }
      cancelSub();
      var ir = item.getBoundingClientRect(), pr = el.getBoundingClientRect();
      var entry = { kind: 'item', item: item, el: el, right: ir.right, top: ir.top, bottom: ir.bottom, px: pr.left, ptop: pr.top, pbottom: pr.bottom };
      sPend = entry;
      sTimer = setTimeout(function () {
        if (sPend !== entry) { return; }
        sPend = null; sTimer = null;
        closeLayer(el, true);
        item.setAttribute('aria-expanded', 'false');
      }, 260);
    }

    function panelClose(el) {
      if (!el || !el.hasAttribute('data-open')) { return; }
      cancelSub();
      var entry = { kind: 'panel', item: el.__opener, el: el };
      sPend = entry;
      sTimer = setTimeout(function () {
        if (sPend !== entry) { return; }
        sPend = null; sTimer = null;
        closeLayer(el, true);
        if (entry.item && entry.item.setAttribute) { entry.item.setAttribute('aria-expanded', 'false'); }
      }, 220);
    }

    function onSubMove(e) {
      var entry = sPend;
      if (!entry) { return; }
      if (entry.el.contains(e.target)) { cancelSub(); return; }
      if (entry.item && entry.item.contains(e.target)) { cancelSub(); return; }
      if (entry.kind !== 'item') { return; }
      var x = e.clientX, y = e.clientY;
      if (inTri(x, y, entry.right, entry.top, entry.right, entry.bottom, entry.px, entry.ptop) ||
          inTri(x, y, entry.right, entry.bottom, entry.px, entry.ptop, entry.px, entry.pbottom)) { return; }
      cancelSub();
      closeLayer(entry.el, true);
      entry.item.setAttribute('aria-expanded', 'false');
    }

    function menuKey(e) {
      var t = e.target;
      if (t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA' || t.isContentEditable)) { return; }
      var active = document.activeElement;
      var el = active && active.closest ? active.closest('[data-anchor][role=menu][data-open]') : null;
      if (!el) { return; }
      var items = menuItems(el);
      if (!items.length) { return; }
      var current = null, aid = el.getAttribute('aria-activedescendant');
      if (aid) { current = document.getElementById(aid); }
      var index = items.indexOf(current);
      if (e.key === 'ArrowDown') { index = index < 0 ? 0 : (index + 1) % items.length; }
      else if (e.key === 'ArrowUp') { index = index <= 0 ? items.length - 1 : index - 1; }
      else if (e.key === 'Home') { index = 0; }
      else if (e.key === 'End') { index = items.length - 1; }
      else if (e.key === 'ArrowRight' && current && current.getAttribute('aria-haspopup') === 'menu') {
        e.preventDefault(); e.stopImmediatePropagation();
        openSubmenu(current, true);
        return;
      } else if (e.key === 'ArrowLeft' && el.__parentMenu) {
        e.preventDefault(); e.stopImmediatePropagation();
        var parent = el.__parentMenu, opener = el.__opener;
        closeLayer(el, true);
        if (opener) { try { opener.focus(); } catch (err) { } setActive(parent, opener); }
        return;
      } else if (e.key === 'Enter' || e.key === ' ') {
        if (current && typeof current.click === 'function') {
          e.preventDefault(); e.stopImmediatePropagation();
          current.click();
          return;
        }
      } else if (e.key && e.key.length === 1 && !e.metaKey && !e.ctrlKey && !e.altKey) {
        tText += e.key.toLowerCase();
        if (tTimer) { clearTimeout(tTimer); }
        tTimer = setTimeout(function () { tText = ''; tTimer = null; }, 600);
        var found = null;
        for (var i = 0; i < items.length; i++) {
          var label = (items[i].textContent || '').replace(/^\s+|\s+$/g, '').toLowerCase();
          if (label.indexOf(tText) === 0) { found = items[i]; break; }
        }
        if (found) { setActive(el, found); }
        e.preventDefault(); e.stopImmediatePropagation();
        return;
      } else { return; }
      e.preventDefault(); e.stopImmediatePropagation();
      setActive(el, items[index]);
    }

    function overlayKey(e) {
      if (e.key === 'Escape') {
        var open = openOnes();
        if (!open.length) { return; }
        e.preventDefault(); e.stopImmediatePropagation();
        closeLayer(open[open.length - 1]);
        return;
      }
      menuKey(e);
    }

    function onOverlayClick(e) {
      var t = e.target;
      if (!t || !t.closest || t.closest('[data-overlay-trigger]')) { return; }
      var open = openOnes();
      if (!open.length) { return; }
      for (var i = 0; i < open.length; i++) { if (open[i].contains(t)) { return; } }
      for (var j = 0; j < open.length; j++) { closeLayer(open[j]); }
    }

    function onSubOver(e) {
      var t = e.target;
      if (!t || !t.closest) { return; }
      var item = t.closest('[role=menuitem][aria-haspopup=menu]');
      if (item && submenuOf(item)) { cancelSub(); openSubmenu(item, false); }
      if (t.closest('[data-submenu-for]')) { cancelSub(); }
    }

    function onSubOut(e) {
      var t = e.target;
      if (!t || !t.closest) { return; }
      var item = t.closest('[role=menuitem][aria-haspopup=menu]');
      if (item && submenuOf(item) && !item.contains(e.relatedTarget)) { subClose(item); }
      var panel = t.closest('[data-submenu-for]');
      if (panel && !panel.contains(e.relatedTarget)) {
        var opener = panel.__opener;
        if (opener && opener.contains && opener.contains(e.relatedTarget)) { cancelSub(); }
        else { panelClose(panel); }
      }
    }

    function onLayerScroll() {
      if (sQueued || !document.querySelector('[data-anchor][data-open]')) { return; }
      var run = function () {
        sQueued = 0;
        var open = openOnes();
        for (var i = 0; i < open.length; i++) { place(open[i]); }
      };
      sQueued = window.requestAnimationFrame ? window.requestAnimationFrame(run) : setTimeout(run, 16);
    }

    function watchLayers() {
      if (aWatch || typeof MutationObserver !== 'function') { return; }
      aWatch = new MutationObserver(function (records) {
        for (var i = 0; i < records.length; i++) {
          var el = records[i].target;
          if (!el || !el.hasAttribute || !el.hasAttribute('data-anchor')) { continue; }
          if (el.hasAttribute('data-open')) {
            if (!el.getAttribute('data-webui-layer')) {
              el.style.display = 'block';
              promote(el);
              place(el);
              if (el.getAttribute('role') === 'menu' && el.querySelector('[role=menuitem]')) { prepareMenu(el); }
            }
          } else if (el.getAttribute('data-webui-layer')) {
            cleanup(el);
          }
        }
      });
      aWatch.observe(document, { attributes: true, subtree: true, attributeFilter: ['data-open'] });
    }

    BEHAVIORS['data-anchor'] = function (el) {
      watchLayers();
      if (el.hasAttribute('data-open')) { el.style.display = 'block'; promote(el); place(el); }
      else { el.style.display = 'none'; }
    };

    BEHAVIORS['data-overlay-trigger'] = function (el) {
      var panel = panelFor(el, 'data-overlay-trigger');
      if (!panel) { return; }
      if (panel.id && !el.hasAttribute('aria-controls')) { el.setAttribute('aria-controls', panel.id); }
      if (!el.hasAttribute('aria-haspopup')) { el.setAttribute('aria-haspopup', 'menu'); }
      el.setAttribute('aria-expanded', panel.hasAttribute('data-open') ? 'true' : 'false');
      el.addEventListener('click', function (e) {
        e.preventDefault();
        e.stopImmediatePropagation();
        if (panel.hasAttribute('data-open')) { closeLayer(panel); }
        else { openLayer(panel, el, { opener: el }); }
      });
    };

    BEHAVIORS['data-overlay-hover'] = function (el) {
      var panel = panelFor(el, 'data-overlay-hover');
      if (!panel) { return; }
      var showTimer = null, hideTimer = null;
      function show() {
        if (hideTimer) { clearTimeout(hideTimer); hideTimer = null; }
        if (panel.hasAttribute('data-open')) { return; }
        showTimer = setTimeout(function () { showTimer = null; openLayer(panel, el, { opener: el }); }, 120);
      }
      function hide() {
        if (showTimer) { clearTimeout(showTimer); showTimer = null; }
        hideTimer = setTimeout(function () {
          hideTimer = null;
          if (panel.matches(':hover')) { return; }
          closeLayer(panel);
        }, 160);
      }
      el.addEventListener('mouseenter', show);
      el.addEventListener('mouseleave', hide);
      el.addEventListener('focus', show);
      el.addEventListener('blur', hide);
      panel.addEventListener('mouseenter', function () { if (hideTimer) { clearTimeout(hideTimer); hideTimer = null; } });
      panel.addEventListener('mouseleave', hide);
    };

    BEHAVIORS['data-overlay-context'] = function (el) {
      var panel = byID(el.getAttribute('data-overlay-context') || '');
      if (!panel) { return; }
      el.addEventListener('contextmenu', function (e) {
        e.preventDefault();
        e.stopImmediatePropagation();
        openLayer(panel, null, { cursor: true, x: e.clientX, y: e.clientY, opener: el });
      });
    };

    document.addEventListener('click', onOverlayClick, true);
    document.addEventListener('keydown', overlayKey, true);
    document.addEventListener('mouseover', onSubOver, true);
    document.addEventListener('mouseout', onSubOut, true);
    document.addEventListener('pointermove', onSubMove, true);
    window.addEventListener('scroll', onLayerScroll, true);
    window.addEventListener('resize', onLayerScroll);
    var OPENER_TTL = 2000;
    var openerPending = null;
    var popoverWatch = null;

    function clickControl(target) {
      if (!target || !target.closest) { return null; }
      return target.closest('button, a, [role=button], [data-component-id]');
    }

    function openPopoverLayers() {
      return document.querySelectorAll('[data-open][data-dismiss]:not(button):not(a):not(input):not(select):not(textarea):not([role=button])');
    }

    function sameOpener(rec, hit, target) {
      if (!rec) { return false; }
      var component = hit.getAttribute('data-component-id') || '';
      if (rec.node === hit) { return true; }
      if (rec.id && rec.id === hit.id) { return true; }
      if (rec.component && rec.component === component) { return true; }
      if (component && rec.component && component !== rec.component) { return false; }
      return !!(rec.node && rec.node.contains && rec.node.contains(target));
    }

    function scanOpened(node) {
      if (!node || node.nodeType !== 1) { return; }
      var list = node.hasAttribute('data-open') ? [node] : [];
      var inner = node.querySelectorAll('[data-open]');
      for (var i = 0; i < inner.length; i++) { list.push(inner[i]); }
      for (var j = 0; j < list.length; j++) {
        var el = list[j].hasAttribute('data-dismiss') ? list[j] : (list[j].closest ? list[j].closest('[data-dismiss]') : null);
        if (!el || !el.hasAttribute('data-open') || el.__webuiOpener) { continue; }
        if (!openerPending) { return; }
        if (Date.now() - openerPending.at > OPENER_TTL) { openerPending = null; return; }
        el.__webuiOpener = openerPending;
        openerPending = null;
      }
    }

    function onPopoverMutation(records) {
      for (var i = 0; i < records.length; i++) {
        var rec = records[i];
        if (rec.type === 'attributes') {
          if (rec.target.hasAttribute('data-open')) { scanOpened(rec.target); }
          else { rec.target.__webuiOpener = null; }
          continue;
        }
        for (var j = 0; j < rec.addedNodes.length; j++) { scanOpened(rec.addedNodes[j]); }
      }
    }

    function onPopoverClick(e) {
      var hit = clickControl(e.target);
      if (!hit) { return; }
      var list = openPopoverLayers();
      for (var i = 0; i < list.length; i++) {
        if (!sameOpener(list[i].__webuiOpener, hit, e.target)) { continue; }
        list[i].removeAttribute('data-open');
        openerPending = null;
        e.preventDefault();
        e.stopImmediatePropagation();
        return;
      }
      openerPending = {
        node: hit,
        id: hit.id || '',
        component: hit.getAttribute ? (hit.getAttribute('data-component-id') || '') : '',
        at: Date.now()
      };
    }

    if (typeof MutationObserver === 'function') {
      popoverWatch = new MutationObserver(onPopoverMutation);
      popoverWatch.observe(document, { attributes: true, childList: true, subtree: true, attributeFilter: ['data-open'] });
    }
    document.addEventListener('click', onPopoverClick, true);
    for (var behaviorName in BEHAVIORS) {
      if (Object.prototype.hasOwnProperty.call(BEHAVIORS, behaviorName)) { host.behavior(behaviorName, BEHAVIORS[behaviorName]); }
    }
    return function () {
      document.removeEventListener('click', onPopoverClick, true);
      document.removeEventListener('click', onOverlayClick, true);
      document.removeEventListener('keydown', overlayKey, true);
      document.removeEventListener('mouseover', onSubOver, true);
      document.removeEventListener('mouseout', onSubOut, true);
      document.removeEventListener('pointermove', onSubMove, true);
      window.removeEventListener('scroll', onLayerScroll, true);
      window.removeEventListener('resize', onLayerScroll);
      if (aWatch) { aWatch.disconnect(); aWatch = null; }
      cancelSub();
      if (tTimer) { clearTimeout(tTimer); tTimer = null; }
      tText = '';
      if (popoverWatch) { popoverWatch.disconnect(); popoverWatch = null; }
      openerPending = null;
    };
