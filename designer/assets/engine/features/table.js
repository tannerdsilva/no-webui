// attrs: data-table-enhance data-table-filter
    var BEHAVIORS = {};
    var num = host.num;

    function cellText(row, idx) {
      var td = row.cells[idx];
      return td ? td.textContent.replace(/^\s+|\s+$/g, '') : '';
    }

    function sortBy(table, th) {
      var body = table.tBodies[0];
      var head = th.parentNode;
      if (!body || !head) { return; }
      var idx = 0;
      for (var i = 0; i < head.children.length; i++) { if (head.children[i] === th) { idx = i; } }
      var asc = th.getAttribute('aria-sort') !== 'ascending';
      var rows = [];
      for (var r = 0; r < body.rows.length; r++) { rows.push(body.rows[r]); }
      rows.sort(function (a, b) {
        var x = cellText(a, idx);
        var y = cellText(b, idx);
        var nx = num(x);
        var ny = num(y);
        var c = (nx !== null && ny !== null) ? nx - ny : x.localeCompare(y);
        return asc ? c : -c;
      });
      for (var j = 0; j < rows.length; j++) { body.appendChild(rows[j]); }
      for (var k = 0; k < head.children.length; k++) { head.children[k].removeAttribute('aria-sort'); }
      th.setAttribute('aria-sort', asc ? 'ascending' : 'descending');
    }

    function filterRows(table, query) {
      var body = table.tBodies[0];
      if (!body) { return; }
      var q = String(query).toLowerCase();
      for (var i = 0; i < body.rows.length; i++) {
        var row = body.rows[i];
        row.hidden = !!q && row.textContent.toLowerCase().indexOf(q) === -1;
      }
    }

    BEHAVIORS['data-table-enhance'] = function (el) {
      var mode = el.getAttribute('data-table-enhance') || '';
      var table = el.tagName === 'TABLE' ? el : el.querySelector('table');
      if (!table) { return; }
      if (mode.indexOf('sort') !== -1) {
        el.addEventListener('click', function (e) {
          var th = e.target.closest ? e.target.closest('th') : null;
          if (th && table.tHead && table.tHead.contains(th)) {
            sortBy(table, th);
          }
        });
      }
      if (mode.indexOf('filter') !== -1) {
        var field = el.querySelector('input[data-table-filter]');
        if (field) {
          field.addEventListener('input', function () { filterRows(table, field.value); });
        }
      }
    };

    for (var behaviorName in BEHAVIORS) {
      if (Object.prototype.hasOwnProperty.call(BEHAVIORS, behaviorName)) { host.behavior(behaviorName, BEHAVIORS[behaviorName]); }
    }

    return function () {
    };

