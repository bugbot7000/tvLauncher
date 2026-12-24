/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 *
 * The guest's own Wi-Fi password. OmadaPpskSync.gs creates these passwords in Omada from
 * the same First Name cell: this must follow its ppskKeyFor_() exactly, or the TV shows a
 * password that doesn't work.
 */

/// Whole First Name cell, letters only, lowercase, plus 1234: "C K Suman" -> "cksuman1234".
/// Short names get extra digits up to Omada's 8-character minimum: "Raj" -> "raj12345".
/// Null when there is no name (or no Latin letter in it): the guest has no password.
String? wifiPassword(String name) {
  final letters = StringBuffer();
  for (final rune in name.runes) {
    final c = String.fromCharCode(rune);
    letters.write(_plain[c] ?? c);
  }
  final base = letters.toString().replaceAll(RegExp('[^A-Za-z]'), '').toLowerCase();
  if (base.isEmpty) return null;
  var key = '${base}1234';
  for (var d = 5; key.length < 8; d++) {
    key += '${d % 10}';
  }
  return key.length > 63 ? key.substring(0, 63) : key;
}

/// Accented letter -> plain letter.
final Map<String, String> _plain = {
  for (final e in _accented.entries)
    for (final r in e.value.runes) String.fromCharCode(r): e.key,
};

const _accented = {
  'a': 'ÀÁÂÃÄÅàáâãäåĀāĂăĄąǍǎǞǟǠǡǺǻȀȁȂȃȦȧḀḁẠạẢảẤấẦầẨẩẪẫẬậẮắẰằẲẳẴẵẶặ',
  'b': 'ḂḃḄḅḆḇ',
  'c': 'ÇçĆćĈĉĊċČčḈḉ',
  'd': 'ĎďḊḋḌḍḎḏḐḑḒḓ',
  'e': 'ÈÉÊËèéêëĒēĔĕĖėĘęĚěȄȅȆȇȨȩḔḕḖḗḘḙḚḛḜḝẸẹẺẻẼẽẾếỀềỂểỄễỆệ',
  'f': 'Ḟḟ',
  'g': 'ĜĝĞğĠġĢģǦǧǴǵḠḡ',
  'h': 'ĤĥȞȟḢḣḤḥḦḧḨḩḪḫẖ',
  'i': 'ÌÍÎÏìíîïĨĩĪīĬĭĮįİǏǐȈȉȊȋḬḭḮḯỈỉỊị',
  'j': 'Ĵĵǰ',
  'k': 'ĶķǨǩḰḱḲḳḴḵ',
  'l': 'ĹĺĻļĽľḶḷḸḹḺḻḼḽ',
  'm': 'ḾḿṀṁṂṃ',
  'n': 'ÑñŃńŅņŇňǸǹṄṅṆṇṈṉṊṋ',
  'o': 'ÒÓÔÕÖòóôõöŌōŎŏŐőƠơǑǒǪǫǬǭȌȍȎȏȪȫȬȭȮȯȰȱṌṍṎṏṐṑṒṓỌọỎỏỐốỒồỔổỖỗỘộỚớỜờỞởỠỡỢợ',
  'p': 'ṔṕṖṗ',
  'r': 'ŔŕŖŗŘřȐȑȒȓṘṙṚṛṜṝṞṟ',
  's': 'ŚśŜŝŞşŠšȘșṠṡṢṣṤṥṦṧṨṩ',
  't': 'ŢţŤťȚțṪṫṬṭṮṯṰṱẗ',
  'u': 'ÙÚÛÜùúûüŨũŪūŬŭŮůŰűŲųƯưǓǔǕǖǗǘǙǚǛǜȔȕȖȗṲṳṴṵṶṷṸṹṺṻỤụỦủỨứỪừỬửỮữỰự',
  'v': 'ṼṽṾṿ',
  'w': 'ŴŵẀẁẂẃẄẅẆẇẈẉẘ',
  'x': 'ẊẋẌẍ',
  'y': 'ÝýÿŶŷŸȲȳẎẏẙỲỳỴỵỶỷỸỹ',
  'z': 'ŹźŻżŽžẐẑẒẓẔẕ',
};
