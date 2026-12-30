// Settings > Delete Wallet: one tap must not delete the wallet. The button stays
// off until "I have my recovery phrase." is ticked, which starts empty each time.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:wallet_backup_platform/backup_ui.dart' show BackupLocalizations;
import 'package:wallet_domain/wallet_domain.dart';
import 'package:wallet_fhse/security_keys_ui.dart';
import 'package:wallet_infra/testing.dart';
import 'package:wallet_infra/wallet_infra.dart';
import 'package:wallet_monero/wallet_monero.dart';

import 'package:skylight_wallet/l10n/app_localizations.dart';
import 'package:skylight_wallet/l10n/shared_strings.dart';
import 'package:skylight_wallet/models/fiat_rate_model.dart';
import 'package:skylight_wallet/screens/settings.dart';
import 'package:skylight_wallet/widgets/ui/ui.dart' show BrandButton, WalletUiLocalizations;

void main() {
  late Directory tmp;
  late WalletManager manager;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('delete_wallet_sheet');
    SharedPreferencesService.store = MemoryPreferenceStore();
    WalletSecrets.store = MemorySecretStore();
    WalletAppConfig.install(WalletAppConfig.skylight, directories: FixedDirectories(tmp));
    WalletLog.sink = MemoryLogSink();
    final wallet = MoneroWallet(backend: FakeMoneroBackend());
    manager = WalletManager(coins: () => [wallet]);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/local_auth'),
      (call) async => call.method == 'getAvailableBiometrics' ? <String>[] : true,
    );
  });

  tearDown(() {
    WalletAppConfig.resetForTesting();
    SharedPreferencesService.resetForTesting();
    WalletSecrets.resetForTesting();
    WalletLog.resetForTesting();
    tmp.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('Delete Wallet is off until the box is ticked, each time', (tester) async {
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      if (!details.exceptionAsString().contains('overflowed')) previousOnError?.call(details);
    };
    addTearDown(() => FlutterError.onError = previousOnError);
    await tester.binding.setSurfaceSize(const Size(1000, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<WalletManager>.value(value: manager),
          ChangeNotifierProvider(create: (_) => LanguageModel()),
          ChangeNotifierProvider(create: (_) => ThemeModel()),
          ChangeNotifierProvider(create: (_) => FiatRateModel()),
          ChangeNotifierProvider(
            create: (_) => ContactModel(read: () async => [], write: (_) async {}),
          ),
          ChangeNotifierProvider(create: (_) => AddressLabelModel()),
        ],
        child: const MaterialApp(
          localizationsDelegates: [
            AppLocalizations.delegate,
            WalletUiLocalizations.delegate,
            FhseLocalizations.delegate,
            BackupLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SettingsScreen(asModal: true)),
        ),
      ),
    );
    await settle(tester);

    final strings = AppLocalizations.of(tester.element(find.byType(SettingsScreen)))!.shared;
    final button = find.widgetWithText(BrandButton, strings.settingsDeleteWalletDialogDeleteButton);
    final row = find.text(strings.settingsDeleteWalletButton);

    for (var time = 0; time < 2; time++) {
      await tester.tap(row.first);
      await settle(tester);
      expect(tester.widget<BrandButton>(button).onPressed, isNull);
      await tester.tap(button);
      await settle(tester);
      expect(button, findsOneWidget, reason: 'the sheet is still there');

      await tester.tap(find.text(strings.settingsDeleteWalletHavePhrase));
      await tester.pump();
      expect(tester.widget<BrandButton>(button).onPressed, isNotNull);

      await tester.tap(find.widgetWithText(BrandButton, strings.cancel));
      await settle(tester);
      expect(button, findsNothing);
    }

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
