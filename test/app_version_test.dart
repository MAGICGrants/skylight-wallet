import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:skylight_wallet/app_version.dart';

void main() {
  test('the version shown in the app is the one in pubspec.yaml', () {
    final version = RegExp(
      r'^version:\s*(\S+)',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);

    expect('$appVersion+$appBuildNumber', version);
  });
}
