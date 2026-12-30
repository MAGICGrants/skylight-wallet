// What Send shows of who is paid, and what Confirm Send says will leave the
// wallet. On the desktop form, which is what a test host lays out; the cards are
// the phone's too. Nothing leaves the machine: the Monero wallet is wallet-core's
// FakeMoneroBackend.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
    show
        BrandButton,
        ConfirmSendView,
        SendAmountCard,
        SendToCard,
        WalletUiLocalizations,
        shortAddress;

void main() {
  late Directory tmp;
  late FakeMoneroBackend backend;
  late WalletManager manager;

  // This backend's validator accepts any 95 characters starting with '4'.
  final address = '4${'A' * 47}${'b' * 47}';
  var clipboard = '';

  final onDesktop = Platform.isLinux || Platform.isMacOS || Platform.isWindows;

  setUpAll(() => WalletFileCrypto.kdf = const FastTestPbkdf2());
  tearDownAll(() => WalletFileCrypto.kdf = null);

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('send_form');
    SharedPreferencesService.store = MemoryPreferenceStore();
    WalletSecrets.store = MemorySecretStore();
    WalletAppConfig.install(WalletAppConfig.skylight, directories: FixedDirectories(tmp));
    useTestCaBundle();
    WalletLog.sink = MemoryLogSink();
    backend = FakeMoneroBackend()
      ..addressValidator = ((a, _) => a.length == 95 && a.startsWith('4'));
    final wallet = MoneroWallet(backend: backend);
    backend.existingWalletPaths.add(await wallet.resolveWalletPath());
    await wallet.openExisting(password: 'pw');
    // ignore: invalid_use_of_protected_member
    wallet.setUnlockedBalanceBaseUnits(BigInt.from(10) * BigInt.from(10).pow(12));
    backend.pendingAmount = BigInt.from(10).pow(12);
    backend.pendingFee = BigInt.from(30000001);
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
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? <String, dynamic>{'text': clipboard} : null,
    );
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
              arguments: SendScreenArgs(destinationAddress: ''),
            ),
            builder: (_) => const SendScreen(),
          ),
        ),
      ),
    );
    await settle(tester, 2);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  final toField = find.descendant(of: find.byType(SendToCard), matching: find.byType(TextField));

  for (final typed in [true, false]) {
    testWidgets('an address that was ${typed ? 'typed' : 'pasted'} shows short, and clears', (
      tester,
    ) async {
      clipboard = address;
      await openSend(tester);
      final strings = l10n(tester).shared;
      expect(find.text(strings.sendToHint), findsOneWidget);

      if (typed) {
        await tester.enterText(toField, address);
      } else {
        await tester.tap(find.text(strings.sendPasteButton));
      }
      await settle(tester, 2);

      // The short address stands in for the field and its buttons, and the
      // whole one is still what the form holds.
      expect(find.text(shortAddress(address)), findsOneWidget);
      expect(toField, findsNothing);
      expect(find.text(strings.sendPasteButton), findsNothing);
      expect(find.text(strings.sendContactsButton), findsNothing);
      expect(tester.widget<SendToCard>(find.byType(SendToCard)).controller.text, address);

      await tester.tap(find.bySemanticsLabel(strings.a11yClear));
      await settle(tester, 2);
      expect(find.text(shortAddress(address)), findsNothing);
      expect(tester.widget<SendToCard>(find.byType(SendToCard)).controller.text, isEmpty);
      expect(toField, findsOneWidget);
      expect(find.text(strings.sendPasteButton), findsOneWidget);

      await close(tester);
    }, skip: !onDesktop);
  }

  testWidgets('what is no address stays in the field, to be seen and corrected', (tester) async {
    clipboard = 'not an address';
    await openSend(tester);
    await tester.tap(find.text(l10n(tester).shared.sendPasteButton));
    await settle(tester, 2);
    expect(tester.widget<TextField>(toField).controller!.text, 'not an address');
    await close(tester);
  }, skip: !onDesktop);

  testWidgets('with OpenAlias turned off there is no name to type, only the buttons', (
    tester,
  ) async {
    await OpenAliasMode.disabled.save();
    clipboard = address;
    await openSend(tester);
    final strings = l10n(tester).shared;
    expect(find.text(strings.sendToHint), findsNothing);
    expect(toField, findsNothing);

    await tester.tap(find.text(strings.sendPasteButton));
    await settle(tester, 2);
    expect(find.text(shortAddress(address)), findsOneWidget);
    await close(tester);
  }, skip: !onDesktop);

  testWidgets('a pasted OpenAlias name is looked up at once, before there is an amount', (
    tester,
  ) async {
    await OpenAliasMode.clearnet.save();
    var lookups = 0;
    CryptoWallet.aliasResolver =
        ({
          required String alias,
          required String network,
          required String asset,
          required int? socksPort,
          String? nativeAsset,
        }) async {
          lookups++;
          return alias == 'alice@example.com' ? ResolvedAlias(address: address) : null;
        };
    addTearDown(CryptoWallet.resetInjectablesForTesting);

    clipboard = 'alice@example.com';
    await openSend(tester);
    final strings = l10n(tester).shared;
    await tester.tap(find.text(strings.sendPasteButton));
    await settle(tester);
    expect(lookups, 1);
    // The name stands for the address, as an address would, and the buttons go.
    expect(find.text('alice@example.com'), findsOneWidget);
    expect(toField, findsNothing);
    expect(find.text(strings.sendPasteButton), findsNothing);
    await close(tester);

    clipboard = 'nobody@example.com';
    await openSend(tester);
    await tester.tap(find.text(l10n(tester).shared.sendPasteButton));
    await settle(tester);
    expect(find.text(l10n(tester).shared.sendOpenAliasResolveError), findsOneWidget);
    expect(toField, findsOneWidget);
    await close(tester);
  }, skip: !onDesktop);

  testWidgets('OpenAlias turned back on while Send is open brings the field back', (tester) async {
    await OpenAliasMode.disabled.save();
    clipboard = 'alice@example.com';
    await openSend(tester);
    expect(find.text(l10n(tester).shared.sendToHint), findsNothing);

    // Settings opens over Send on desktop.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      navigator.push(
        DialogRoute<void>(context: navigator.context, builder: (_) => const Text('settings')),
      ),
    );
    await settle(tester);
    await OpenAliasMode.torOnly.save();
    navigator.pop();
    await settle(tester);
    expect(find.text(l10n(tester).shared.sendToHint), findsOneWidget);
    await close(tester);
  }, skip: !onDesktop);

  testWidgets('Confirm Send adds up what leaves the wallet, and shows the whole address', (
    tester,
  ) async {
    clipboard = address;
    await openSend(tester);
    final strings = l10n(tester).shared;
    await tester.tap(find.text(strings.sendPasteButton));
    await tester.enterText(
      find.descendant(of: find.byType(SendAmountCard), matching: find.byType(TextField)),
      '1',
    );
    await settle(tester);
    await tester.tap(find.widgetWithText(BrandButton, strings.sendSendButton));
    await settle(tester);

    Finder inSheet(Finder f) => find.descendant(of: find.byType(ConfirmSendView), matching: f);
    expect(inSheet(find.text('1 XMR')), findsOneWidget);
    expect(inSheet(find.text('0.000030000001 XMR')), findsOneWidget);
    // To the last piconero: added in base units, not as doubles.
    expect(inSheet(find.text(strings.confirmSendTotal)), findsOneWidget);
    expect(inSheet(find.text('1.000030000001 XMR')), findsOneWidget);
    expect(inSheet(find.text(address, findRichText: true)), findsOneWidget);
    // The button says what it does.
    expect(find.widgetWithText(BrandButton, strings.confirmSendButton('1 XMR')), findsOneWidget);
    await close(tester);
  }, skip: !onDesktop);
}
