// A payment the server had refused can turn out to be sent after all. The wallet
// then stops the next one until the user has read that, and the send form is where
// they do: once, when they press Send, in a sheet that they close, and not in place
// of a fee.
//
// On a desktop host, where the whole form is on one screen.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:wallet_domain/wallet_domain.dart';
import 'package:wallet_infra/testing.dart';
import 'package:wallet_infra/wallet_infra.dart';
import 'package:wallet_monero/wallet_monero.dart';

import 'package:skylight_wallet/l10n/app_localizations.dart';
import 'package:skylight_wallet/l10n/shared_strings.dart';
import 'package:skylight_wallet/models/fiat_rate_model.dart';
import 'package:skylight_wallet/screens/send.dart';
import 'package:skylight_wallet/widgets/ui/ui.dart'
    show BrandButton, ConfirmSendView, SendAmountCard, WalletUiLocalizations;

/// Whose wallet file cannot be saved when [diskIsFull].
class _Backend extends FakeMoneroBackend {
  bool diskIsFull = false;

  @override
  Future<void> toldOfRefusedSends(NativeHandle wallet) async {
    if (diskIsFull) throw StateError('no space left');
    await super.toldOfRefusedSends(wallet);
  }
}

void main() {
  late Directory tmp;
  late _Backend backend;
  late WalletManager manager;

  final onDesktop = Platform.isLinux || Platform.isMacOS || Platform.isWindows;

  setUpAll(() => WalletFileCrypto.kdf = const FastTestPbkdf2());
  tearDownAll(() => WalletFileCrypto.kdf = null);

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('send_refused_went_out');
    SharedPreferencesService.store = MemoryPreferenceStore();
    WalletSecrets.store = MemorySecretStore();
    WalletAppConfig.install(WalletAppConfig.skylight, directories: FixedDirectories(tmp));
    useTestCaBundle();
    WalletLog.sink = MemoryLogSink();
    backend = _Backend()
      ..addressValidator = ((a, _) => a.length == 95 && a.startsWith('4'))
      ..pendingAmount = BigInt.from(10).pow(12)
      ..pendingFee = BigInt.from(30000000);
    final wallet = MoneroWallet(backend: backend);
    backend.existingWalletPaths.add(await wallet.resolveWalletPath());
    await wallet.openExisting(password: 'pw');
    // ignore: invalid_use_of_protected_member
    wallet.setUnlockedBalanceBaseUnits(BigInt.from(10) * BigInt.from(10).pow(12));
    manager = WalletManager(coins: () => [wallet]);
  });

  tearDown(() {
    WalletAppConfig.resetForTesting();
    CaBundle.resetForTesting();
    SharedPreferencesService.resetForTesting();
    WalletSecrets.resetForTesting();
    WalletLog.resetForTesting();
    tmp.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester, [int tenths = 20]) async {
    for (var i = 0; i < tenths; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  AppLocalizations l10n(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(SendScreen)))!;

  Future<void> openSend(WidgetTester tester) async {
    // The test font is wider than the app's.
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      if (!details.exceptionAsString().contains('overflowed')) previousOnError?.call(details);
    };
    addTearDown(() => FlutterError.onError = previousOnError);
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<WalletManager>.value(value: manager),
          ChangeNotifierProvider<ContactModel>.value(
            value: ContactModel(read: () async => [], write: (_) async {}),
          ),
          ChangeNotifierProvider<FiatRateModel>(create: (_) => FiatRateModel()),
        ],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            WalletUiLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          onGenerateRoute: (settings) => MaterialPageRoute(
            settings: RouteSettings(
              name: '/send',
              arguments: SendScreenArgs(destinationAddress: '4${'A' * 94}'),
            ),
            builder: (_) => const SendScreen(),
          ),
        ),
      ),
    );
    await settle(tester, 2);
  }

  Future<void> tapSend(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(BrandButton, l10n(tester).shared.sendSendButton).first);
    await settle(tester, 5);
  }

  Future<void> enterAmount(WidgetTester tester) async {
    await tester.enterText(
      find.descendant(of: find.byType(SendAmountCard), matching: find.byType(TextField)),
      '1',
    );
    await settle(tester);
  }

  Future<void> closeSheet(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(BrandButton, l10n(tester).shared.close));
    await settle(tester);
  }

  for (final max in [false, true]) {
    testWidgets('it is said once, when the user sends${max ? ' everything' : ''}', (tester) async {
      backend.refusedSendWentOut = true;
      await openSend(tester);
      final strings = l10n(tester).shared;
      if (max) {
        await tester.tap(find.text(strings.sendMaxButton));
        await settle(tester);
      } else {
        await enterAmount(tester);
      }
      // The fee of a sweep takes a build, which stops too. That is no unknown
      // error, and does not count as read.
      expect(find.text(strings.unknownError), findsNothing);
      expect(find.text(strings.sendFailedToGetFeesError), findsNothing);
      expect(find.text(strings.sendRefusedPaymentWentOutError), findsNothing);
      expect(backend.refusedSendWentOut, isTrue);
      await settle(tester, 60);

      // It is there until the user closes it, however late they look.
      await tapSend(tester);
      await settle(tester, 600);
      expect(find.text(strings.sendRefusedPaymentWentOutError), findsOneWidget);
      expect(find.byType(ConfirmSendView), findsNothing);
      expect(backend.refusedSendWentOut, isTrue);
      await closeSheet(tester);
      expect(find.text(strings.sendRefusedPaymentWentOutError), findsNothing);
      expect(backend.refusedSendWentOut, isFalse);

      await tapSend(tester);
      await settle(tester);
      expect(find.byType(ConfirmSendView), findsOneWidget);
      expect(backend.createTransactionRequests.last.isSweepAll, max);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }, skip: !onDesktop);
  }

  testWidgets('the form goes on working when that it was read is not saved', (tester) async {
    backend
      ..refusedSendWentOut = true
      ..diskIsFull = true;
    await openSend(tester);
    await enterAmount(tester);
    final send = find.widgetWithText(BrandButton, l10n(tester).shared.sendSendButton).first;
    for (var tries = 0; tries < 2; tries++) {
      await tapSend(tester);
      await closeSheet(tester);
      expect(tester.takeException(), isNull);
      expect(tester.widget<BrandButton>(send).loading, isFalse);
    }
    backend.diskIsFull = false;
    await tapSend(tester);
    await closeSheet(tester);
    await tapSend(tester);
    await settle(tester);
    expect(find.byType(ConfirmSendView), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }, skip: !onDesktop);
}
