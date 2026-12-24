import 'package:flauncher/amadi/wifi_password.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Expected values are what ppskKeyFor_() in OmadaPpskSync.gs returns for these names.
  test('same password as the one created in Omada', () {
    const cases = {
      'Maya': 'maya1234',
      'Raj': 'raj12345',
      'Jo': 'jo123456',
      'A': 'a1234567',
      'C K Suman': 'cksuman1234',
      'C K SUMAN': 'cksuman1234',
      'José': 'jose1234',
      'Zoë': 'zoe12345',
      'Łukasz': 'ukasz1234',
      'Søren': 'sren1234',
      'D\'Souza': 'dsouza1234',
      'Anne-Marie': 'annemarie1234',
      'Нина': null,
      '': null,
      '  Ravi  ': 'ravi1234',
      'Al 2': 'al123456',
      'Nguyễn': 'nguyen1234',
      'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx': 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
    };
    cases.forEach((name, key) => expect(wifiPassword(name), key, reason: '"$name"'));
  });
}
