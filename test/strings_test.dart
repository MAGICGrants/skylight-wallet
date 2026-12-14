import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wallet_ui/testing.dart';

/// Commas that start a clause rather than end a list: looked at, and allowed
/// by their exact words, so an edit that turns one into a list is caught.
const _clauses = <String, List<String>>{};

/// The app's own English strings use the serial comma, as wallet-core's do
/// (wallet-core docs/strings.md, "Lists").
void main() {
  test('English strings put a comma before the last "and" or "or" of a list', () {
    final json = jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync()) as Map<String, Object?>;
    final misses = [
      for (final MapEntry(:key, value: found) in arbSerialCommaMisses(json).entries)
        for (final words in found)
          if (!(_clauses[key]?.contains(words) ?? false)) '$key: "$words"',
    ];
    expect(misses, isEmpty, reason: 'add the comma before the last "and" or "or"');
  });
}
