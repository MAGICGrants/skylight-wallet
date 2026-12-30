// The server form starts on Tor when the user chose Tor and has not set the
// server up yet, for each kind of server on its own; and the checklist ticks Tor
// only once the server uses it.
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
import 'package:skylight_wallet/widgets/connection_settings_form.dart';
import 'package:skylight_wallet/widgets/security_checklist_setup.dart';
import 'package:skylight_wallet/widgets/ui/ui.dart'
    show ConnectionFormView, SecurityStep, WalletUiLocalizations;

void main() {
  late Directory tmp;
  late MoneroWallet wallet;
  late WalletManager manager;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('connection_settings');
    SharedPreferencesService.store = MemoryPreferenceStore();
    WalletSecrets.store = MemorySecretStore();
    WalletAppConfig.install(WalletAppConfig.skylight, directories: FixedDirectories(tmp));
    useTestCaBundle();
    WalletLog.sink = MemoryLogSink();
    TorSettingsService.sharedInstance.resetForTesting();
    await TorSettingsService.sharedInstance.save(torMode: TorMode.external);
    wallet = MoneroWallet(backend: FakeMoneroBackend());
    manager = WalletManager(coins: () => [wallet]);
  });

  tearDown(() {
    manager.dispose();
    WalletAppConfig.resetForTesting();
    CaBundle.resetForTesting();
    SharedPreferencesService.resetForTesting();
    WalletSecrets.resetForTesting();
    TorSettingsService.sharedInstance.resetForTesting();
    WalletLog.resetForTesting();
    tmp.deleteSync(recursive: true);
  });

  Future<void> show(WidgetTester tester, Widget body) async {
    // The test font is wider than the app's.
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      if (!details.exceptionAsString().contains('overflowed')) previousOnError?.call(details);
    };
    addTearDown(() => FlutterError.onError = previousOnError);
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ChangeNotifierProvider<WalletManager>.value(
        value: manager,
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            WalletUiLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SingleChildScrollView(child: body)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<ConnectionFormView> openForm(WidgetTester tester) async {
    await show(
      tester,
      ConnectionSettingsForm(key: UniqueKey(), saveButtonLabel: 'Save', onSaved: () {}),
    );
    return tester.widget(find.byType(ConnectionFormView));
  }

  Future<ConnectionFormView> select(WidgetTester tester, String type) async {
    tester
        .widget<ConnectionFormView>(find.byType(ConnectionFormView))
        .onSelectType(connectionTypeOptions.indexOf(type));
    await tester.pumpAndSettle();
    return tester.widget(find.byType(ConnectionFormView));
  }

  Future<void> save(String type, {required bool useTor}) async {
    wallet.setConnection(
      address: '$type.example.com',
      proxyPort: '',
      useTor: useTor,
      connectionType: type,
    );
    await wallet.persistCurrentConnection();
  }

  testWidgets('a new server starts on Tor when Tor is on, a saved one as saved', (tester) async {
    expect((await openForm(tester)).useTor, isTrue);

    await save('lws', useTor: false);
    expect((await openForm(tester)).useTor, isFalse, reason: 'the user turned it off');
    expect((await select(tester, 'node')).useTor, isTrue, reason: 'no node set up yet');
    expect((await select(tester, 'lws')).useTor, isFalse);
  });

  testWidgets('not when Tor is off', (tester) async {
    await tester.runAsync(() => TorSettingsService.sharedInstance.save(torMode: TorMode.disabled));
    expect((await openForm(tester)).useTor, isFalse);
    expect((await select(tester, 'node')).useTor, isFalse);
  });

  testWidgets('the checklist ticks Tor once the server uses it', (tester) async {
    await show(tester, const Text('home'));
    final checklist = appSecurityChecklist(tester.element(find.text('home')));
    addTearDown(checklist.dispose);
    Future<bool?> ticked() async {
      await tester.runAsync(checklist.refresh);
      return checklist.steps?[SecurityStep.tor];
    }

    await save('lws', useTor: false);
    expect(await ticked(), isFalse);
    await save('lws', useTor: true);
    expect(await ticked(), isTrue);
    // The manager tells its listeners a moment later.
    await tester.pump(const Duration(seconds: 1));
  });
}
