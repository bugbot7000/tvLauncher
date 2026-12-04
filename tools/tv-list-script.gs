/**
 * Amadi TV list: each room TV calls this once to add itself to the "TVs" tab of the
 * Front Office Requests & Complaints Log.
 *
 * Set up (once):
 *  1. Open https://script.new (signed in as the sheet's owner), delete what's there,
 *     paste this whole file, and save (name it "Amadi TV list").
 *  2. Deploy > New deployment > type: Web app.
 *     Execute as: Me. Who has access: Anyone. Deploy, and allow access when asked.
 *  3. Copy the Web app URL (ends in /exec) and send it to Claude.
 *
 * A TV sends: model, wifi (MAC), eth (MAC), room. If a row already has the same Wi-Fi
 * or wired MAC address, that row is updated (e.g. the TV moved rooms); otherwise a new
 * row is added. Columns: TV Model | Mac Address Wireless | Mac Address Wired | Room Number
 */
const SHEET_ID = '1907vOmNeuiRroHDYzcmXfz-iiv_MSmO4xDxoeSG57Q8';
const TAB = 'TVs';

function doGet(e) {
  const p = (e && e.parameter) || {};
  if (p.action !== 'tv') return ContentService.createTextOutput('Amadi TV list');
  const mac = (s) => String(s || '').trim().toLowerCase();
  const wifi = mac(p.wifi), eth = mac(p.eth);
  if (!wifi && !eth) return ContentService.createTextOutput('error: no MAC address');
  const lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    const sh = SpreadsheetApp.openById(SHEET_ID).getSheetByName(TAB);
    const rows = sh.getDataRange().getValues();
    let row = -1;
    for (let i = 1; i < rows.length; i++) {
      const w = mac(rows[i][1]), d = mac(rows[i][2]);
      if ((wifi && w === wifi) || (eth && d === eth)) { row = i + 1; break; }
    }
    if (row < 0) row = sh.getLastRow() + 1;
    const range = sh.getRange(row, 1, 1, 4);
    range.setNumberFormat('@'); // keep room numbers and addresses as typed
    range.setValues([[String(p.model || ''), wifi, eth, String(p.room || '')]]);
    return ContentService.createTextOutput('ok');
  } finally {
    lock.releaseLock();
  }
}
