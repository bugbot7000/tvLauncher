/**
 * Amadi staff remote: the "All TVs" page for staff phones, plus where each TV is on the
 * hotel network. Lives in the SAME Apps Script project as the guest-names and TV list
 * scripts (same /exec link). All names here are unique, so nothing clashes.
 *
 * Set up (once):
 *  1. In the Apps Script project: + (Add a file) > Script, name it tv-staff-remote,
 *     paste this whole file, save.
 *  2. In the guest-names script's doGet(e), add this as the very FIRST line inside it
 *     (above the existing TV list line, which stays):
 *        if (e && e.parameter && /^(tvip|tvlist|staff)$/.test(e.parameter.action || '')) return amadiTvStaffGet(e);
 *  3. Deploy > Manage deployments > edit (pencil) > Version: New version > Deploy.
 *  4. On your iPhone open the /exec link with ?action=staff at the end, then
 *     Share > Add to Home Screen.
 *
 * action=tvip   (sent by each TV): wifi, eth (MACs), ip, room. Writes the TV's address and
 *               the time into the "IP Address" and "Last Seen" columns of its row in the
 *               TVs tab (the columns are added if missing). Never adds rows or changes rooms.
 * action=tvlist JSON list of TVs: room, model, ip, seen.
 * action=staff  The All TVs page.
 */
var AMADI_STAFF_SHEET_ID = '1907vOmNeuiRroHDYzcmXfz-iiv_MSmO4xDxoeSG57Q8';
var AMADI_STAFF_TAB = 'TVs';
var AMADI_STAFF_PORT = 8090;

function amadiTvStaffGet(e) {
  var p = (e && e.parameter) || {};
  if (p.action === 'tvip') return amadiStaffSaveIp_(p);
  if (p.action === 'tvlist') {
    return ContentService.createTextOutput(JSON.stringify(amadiStaffTvs_()))
        .setMimeType(ContentService.MimeType.JSON);
  }
  return amadiStaffPage_();
}

/** Column numbers (1-based) found by header text; adds IP Address / Last Seen if missing. */
function amadiStaffCols_(sh, add) {
  var lastCol = Math.max(sh.getLastColumn(), 1);
  var head = sh.getRange(1, 1, 1, lastCol).getValues()[0].map(function (h) { return String(h).trim().toLowerCase(); });
  var find = function (test) {
    for (var i = 0; i < head.length; i++) if (test(head[i])) return i + 1;
    return 0;
  };
  var c = {
    model: find(function (h) { return h.indexOf('model') >= 0; }),
    wifi: find(function (h) { return h.indexOf('wireless') >= 0; }),
    eth: find(function (h) { return h.indexOf('wired') >= 0; }),
    room: find(function (h) { return h.indexOf('room') >= 0; }),
    ip: find(function (h) { return h === 'ip address'; }),
    seen: find(function (h) { return h === 'last seen'; })
  };
  if (add && !c.ip) { c.ip = ++lastCol; sh.getRange(1, c.ip).setValue('IP Address'); }
  if (add && !c.seen) { c.seen = ++lastCol; sh.getRange(1, c.seen).setValue('Last Seen'); }
  return c;
}

function amadiStaffMac_(s) { return String(s || '').trim().toLowerCase().replace(/-/g, ':'); }

function amadiStaffSaveIp_(p) {
  var wifi = amadiStaffMac_(p.wifi), eth = amadiStaffMac_(p.eth);
  var ip = String(p.ip || '').trim();
  if ((!wifi && !eth) || !/^\d+\.\d+\.\d+\.\d+$/.test(ip)) return ContentService.createTextOutput('error: missing');
  var lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    var sh = SpreadsheetApp.openById(AMADI_STAFF_SHEET_ID).getSheetByName(AMADI_STAFF_TAB);
    var c = amadiStaffCols_(sh, true);
    var rows = sh.getDataRange().getValues();
    for (var i = 1; i < rows.length; i++) {
      var w = c.wifi ? amadiStaffMac_(rows[i][c.wifi - 1]) : '';
      var d = c.eth ? amadiStaffMac_(rows[i][c.eth - 1]) : '';
      if ((wifi && w === wifi) || (eth && d === eth)) {
        sh.getRange(i + 1, c.ip).setNumberFormat('@').setValue(ip);
        sh.getRange(i + 1, c.seen).setValue(new Date());
        return ContentService.createTextOutput('ok');
      }
    }
    return ContentService.createTextOutput('ok: no row for this TV yet');
  } finally {
    lock.releaseLock();
  }
}

function amadiStaffTvs_() {
  var sh = SpreadsheetApp.openById(AMADI_STAFF_SHEET_ID).getSheetByName(AMADI_STAFF_TAB);
  var c = amadiStaffCols_(sh, false);
  var rows = sh.getDataRange().getValues();
  var out = [];
  for (var i = 1; i < rows.length; i++) {
    var ip = c.ip ? String(rows[i][c.ip - 1] || '').trim() : '';
    var room = c.room ? String(rows[i][c.room - 1] || '').trim() : '';
    if (!room && !ip) continue;
    var seen = c.seen ? rows[i][c.seen - 1] : '';
    out.push({
      room: room,
      model: c.model ? String(rows[i][c.model - 1] || '').trim() : '',
      ip: ip,
      seen: seen instanceof Date ? seen.getTime() : 0
    });
  }
  out.sort(function (a, b) {
    var x = parseInt(a.room, 10), y = parseInt(b.room, 10);
    if (isNaN(x) || isNaN(y)) return a.room < b.room ? -1 : a.room > b.room ? 1 : 0;
    return x - y;
  });
  return out;
}

function amadiStaffPage_() {
  var tvs = amadiStaffTvs_();
  var html = '<!doctype html><html><head><meta charset="utf-8">'
    + '<style>'
    + '*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}'
    + 'body{margin:0;background:#0e1517;color:#fff;font-family:-apple-system,Roboto,system-ui,sans-serif}'
    + 'main{max-width:520px;margin:0 auto;padding:22px 18px 40px}'
    + 'h1{font:400 30px Georgia,serif;margin:6px 0 4px}'
    + '.sub{color:rgba(255,255,255,.62);font-size:14px;margin:0 0 18px}'
    + '.bar{display:flex;gap:10px;margin:0 0 16px}'
    + 'input{flex:1;min-width:0;height:48px;border-radius:14px;border:1px solid rgba(255,255,255,.14);background:rgba(255,255,255,.07);color:#fff;font-size:17px;padding:0 14px;outline:none}'
    + '#pin{flex:0 0 120px;text-align:center;letter-spacing:6px}'
    + '.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:12px}'
    + 'a.tv{display:block;text-decoration:none;color:#fff;border-radius:18px;padding:16px;background:rgba(255,255,255,.07);border:1px solid rgba(255,255,255,.14)}'
    + 'a.tv:active{background:rgba(243,217,164,.18)}'
    + '.r{font:400 26px Georgia,serif}.m{font-size:12px;color:rgba(255,255,255,.62);margin-top:6px}'
    + '.s{font-size:12px;margin-top:8px;color:#F3D9A4}.s.old{color:rgba(255,255,255,.45)}'
    + '.none{opacity:.45;pointer-events:none}'
    + '.msg{color:#ffb4a8;font-size:14px;min-height:18px;margin:-6px 0 12px}'
    + '</style></head><body><main>'
    + '<h1>All TVs</h1><p class="sub">Tap a room to open its remote. Your phone must be on the hotel Wi-Fi.</p>'
    + '<div class="bar"><input id="q" type="search" placeholder="Room" inputmode="numeric" aria-label="Find a room">'
    + '<input id="pin" type="password" inputmode="numeric" pattern="[0-9]*" placeholder="PIN" aria-label="Staff PIN"></div>'
    + '<div class="msg" id="msg"></div><div class="grid" id="grid"></div></main>'
    + '<script>var TVS=' + JSON.stringify(tvs).replace(/</g, '\\u003c') + ',PORT=' + AMADI_STAFF_PORT + ';'
    + amadiStaffPageJs_() + '</script></body></html>';
  return HtmlService.createHtmlOutput(html)
      .setTitle('Amadi TVs')
      .addMetaTag('viewport', 'width=device-width, initial-scale=1, maximum-scale=1')
      .setXFrameOptionsMode(HtmlService.XFrameOptionsMode.ALLOWALL);
}

function amadiStaffPageJs_() {
  return [
    '(function(){',
    "var grid=document.getElementById('grid'),q=document.getElementById('q'),pin=document.getElementById('pin'),msg=document.getElementById('msg');",
    "try{pin.value=localStorage.getItem('amadiStaffPin')||'';}catch(e){}",
    "function ago(t){if(!t)return 'not reported yet';var m=Math.round((Date.now()-t)/60000);if(m<2)return 'reported just now';if(m<60)return 'reported '+m+' min ago';var h=Math.round(m/60);if(h<48)return 'reported '+h+' h ago';return 'reported '+Math.round(h/24)+' days ago';}",
    "function draw(){var f=q.value.trim();grid.innerHTML='';",
    'TVS.forEach(function(t){if(f&&String(t.room).indexOf(f)<0)return;',
    "var a=document.createElement('a');a.className='tv'+(t.ip?'':' none');a.target='_top';a.href=t.ip?'http://'+t.ip+':'+PORT+'/staff':'#';",
    "a.addEventListener('click',function(ev){var p=pin.value.replace(/[^0-9]/g,'');if(!p){msg.textContent='Enter the staff PIN first.';pin.focus();ev.preventDefault();return;}",
    "try{localStorage.setItem('amadiStaffPin',p);}catch(e){}a.href='http://'+t.ip+':'+PORT+'/staff#pin='+p;});",
    "var r=document.createElement('div');r.className='r';r.textContent=t.room?'Room '+t.room:'No room';",
    "var m=document.createElement('div');m.className='m';m.textContent=(t.model||'')+(t.ip?' \u00b7 '+t.ip:' \u00b7 address unknown');",
    "var s=document.createElement('div');s.className='s'+(!t.seen||Date.now()-t.seen>864e5?' old':'');s.textContent=ago(t.seen);",
    'a.appendChild(r);a.appendChild(m);a.appendChild(s);grid.appendChild(a);});}',
    "q.addEventListener('input',draw);pin.addEventListener('input',function(){msg.textContent='';});draw();",
    '})();'
  ].join('\n');
}
