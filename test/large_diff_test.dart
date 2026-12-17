import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/report.dart';

String _diff(int files, int added) => [
  for (var i = 0; i < files; i++) 'FILE: lib/f$i.dart (modified +$added -0)',
].join('\n');

void main() {
  test('small PRs are not sent to Claude automatically', () {
    expect(largeDiffReason(_diff(2, 20)), isNull);
    expect(largeDiffReason(''), isNull);
  });

  test('many files or many lines make a PR large', () {
    expect(largeDiffReason(_diff(8, 1)), contains('8 files'));
    expect(largeDiffReason(_diff(2, 250)), contains('500'));
  });
}
