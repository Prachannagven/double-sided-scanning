import 'package:brother_scanner/scanner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reverses the back pass and interleaves every sheet', () {
    expect(interleave(['F1', 'F2', 'F3'], ['B3', '', 'B1']),
        ['F1', 'B1', 'F2', '', 'F3', 'B3']);
  });

  test('rejects a missing back rather than shifting pairs', () {
    expect(() => interleave(['F1', 'F2'], ['B2']), throwsStateError);
  });
}
