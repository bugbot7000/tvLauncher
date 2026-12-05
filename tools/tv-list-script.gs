/**
 * Amadi TV list: each room TV calls this once to add itself to the "TVs" tab of the
 * Front Office Requests & Complaints Log.
 *
 * This file lives in the SAME Apps Script project as the guest-names script (same /exec
 * link). Names here are all unique so nothing clashes with that script.
 *
 * Set up:
 *  1. Replace the contents of this file in the project with this text and save.
 *  2. In the guest-names script's doGet(e), make this the very first line inside it
 *     (replacing the earlier routing line):
 *        if (e && e.parameter && (e.parameter.action === 'tv' || e.parameter.action === 'tvroom')) return amadiTvListGet(e);
 *  3. Deploy > Manage deployments > edit (pencil) > Version: New version > Deploy.
 *     (Same link as before.)
 *
 * A TV asks with action=tvroom&wifi=..&eth=.. to read its room number (changes nothing).
 * A TV sends: action=tv, model, wifi (MAC), eth (MAC), room. If a row already has the
 * same Wi-Fi or wired MAC address, that row is updated (e.g. the TV moved rooms);
 * otherwise a new row is added.
 * Columns: TV Model | Mac Address Wireless | Mac Address Wired | Room Number
 */
var AMADI_TVLIST_SHEET_ID = '1907vOmNeuiRroHDYzcmXfz-iiv_MSmO4xDxoeSG57Q8';
var AMADI_TVLIST_TAB = 'TVs';

function amadiTvListGet(e) {
  var p = (e && e.parameter) || {};
  var mac = function (s) { return String(s || '').trim().toLowerCase(); };
  var wifi = mac(p.wifi), eth = mac(p.eth);
  if (!wifi && !eth) return ContentService.createTextOutput('error: no MAC address');
  // action=tvroom: only read. Answers "room:<room number>" for this TV's row ("room:" if none).
  if (p.action === 'tvroom') {
    var sheet = SpreadsheetApp.openById(AMADI_TVLIST_SHEET_ID).getSheetByName(AMADI_TVLIST_TAB);
    var all = sheet.getDataRange().getValues();
    for (var k = 1; k < all.length; k++) {
      var kw = mac(all[k][1]), kd = mac(all[k][2]);
      if ((wifi && kw === wifi) || (eth && kd === eth)) {
        return ContentService.createTextOutput('room:' + String(all[k][3] || '').trim());
      }
    }
    return ContentService.createTextOutput('room:');
  }
  var lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    var sh = SpreadsheetApp.openById(AMADI_TVLIST_SHEET_ID).getSheetByName(AMADI_TVLIST_TAB);
    var rows = sh.getDataRange().getValues();
    var row = -1;
    for (var i = 1; i < rows.length; i++) {
      var w = mac(rows[i][1]), d = mac(rows[i][2]);
      if ((wifi && w === wifi) || (eth && d === eth)) { row = i + 1; break; }
    }
    if (row < 0) row = sh.getLastRow() + 1;
    var range = sh.getRange(row, 1, 1, 4);
    range.setNumberFormat('@'); // keep room numbers and addresses as typed
    range.setValues([[String(p.model || ''), wifi, eth, String(p.room || '')]]);
    return ContentService.createTextOutput('ok');
  } finally {
    lock.releaseLock();
  }
}
