import 'package:flutter_test/flutter_test.dart';
import 'package:budget_tracker/core/i18n/app_strings.dart';

void main() {
  test('English returns the text unchanged', () {
    expect(tr(AppLanguage.en, 'Dashboard'), 'Dashboard');
  });

  test('unknown text falls back to English, never blank', () {
    expect(tr(AppLanguage.hi, 'Some new label'), 'Some new label');
    expect(tr(AppLanguage.ta, 'Some new label'), 'Some new label');
  });

  test('known text is translated', () {
    expect(tr(AppLanguage.hi, 'Settings'), isNot('Settings'));
    expect(tr(AppLanguage.ta, 'Settings'), isNot('Settings'));
  });

  test('both tables cover the same keys', () {
    expect(kHindi.keys.toSet(), kTamil.keys.toSet());
  });

  test('no translation is empty', () {
    for (final v in [...kHindi.values, ...kTamil.values]) {
      expect(v.trim(), isNotEmpty);
    }
  });

  test('language code lookup', () {
    expect(AppLanguage.fromCode('ta'), AppLanguage.ta);
    expect(AppLanguage.fromCode('xx'), AppLanguage.en);
    expect(AppLanguage.fromCode(null), AppLanguage.en);
  });
}
