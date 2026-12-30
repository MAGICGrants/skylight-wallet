// Wallet Setup, on the phone and on desktop: nothing is picked for the user, and
// Continue does nothing until they have.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:skylight_wallet/screens/desktop/wallet_setup_view.dart';
import 'package:skylight_wallet/widgets/ui/ui.dart';

const _labels = CreateWalletLabels(
  title: 'Wallet Setup',
  subtitle: 'Which one?',
  createNew: 'Create',
  createNewDesc: 'A new phrase.',
  restore: 'Restore',
  restoreDesc: 'Your phrase.',
  continueText: 'Continue',
);

void main() {
  final picked = <String>[];

  final views = <String, Widget Function()>{
    'phone': () => CreateWalletView(
      labels: _labels,
      stepCount: 6,
      stepIndex: 3,
      onCreateNew: () => picked.add('new'),
      onRestore: () => picked.add('restore'),
    ),
    'desktop': () => DesktopWalletSetupView(
      labels: _labels,
      continueText: 'Continue',
      noteGenerated: '',
      noteRestore: '',
      onCreateNew: () => picked.add('new'),
      onRestore: () => picked.add('restore'),
    ),
  };

  for (final MapEntry(key: name, value: build) in views.entries) {
    testWidgets('$name: Continue is off until one is picked, then goes there', (tester) async {
      picked.clear();
      if (name == 'desktop') {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
      }
      await tester.pumpWidget(MaterialApp(home: build()));
      final button = find.widgetWithText(BrandButton, 'Continue');
      expect(tester.widget<BrandButton>(button).onPressed, isNull);
      await tester.tap(button);
      expect(picked, isEmpty);

      // Picking alone goes nowhere.
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(picked, isEmpty);
      await tester.tap(button);
      expect(picked, ['new']);

      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();
      await tester.tap(button);
      expect(picked, ['new', 'restore']);
    });
  }
}
