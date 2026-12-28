import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skylight_wallet/l10n/app_localizations.dart';
import 'package:skylight_wallet/main.dart';
import 'package:skylight_wallet/screens/unlock.dart';
import 'package:skylight_wallet/theme/palette.dart';
import 'package:skylight_wallet/wallet_core_glue.dart';
import 'package:skylight_wallet/widgets/ui/ui.dart'
    show BrandColors, StartOver, StartupErrorView, WalletUiLocalizations;
import 'package:wallet_backup_platform/backup_ui.dart' show BackupLocalizations;
import 'package:wallet_domain/wallet_domain.dart';
import 'package:wallet_fhse/security_keys_ui.dart';
import 'package:wallet_infra/testing.dart';
import 'package:wallet_infra/wallet_infra.dart';
import 'package:wallet_monero/wallet_monero.dart';

/// A wallet that cannot be opened, or whose files cannot even be asked about:
/// never the welcome screen, which would offer to make a new wallet over it.
class _Manager extends WalletManager {
  _Manager(this.problem) : super(coins: () => const []);

  final WalletFileException? problem;

  @override
  WalletFileException? get openProblem => problem;
  @override
  bool get hasPassword => true;
}

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('wallet_not_opening');
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesService.store = MemoryPreferenceStore();
    WalletSecrets.store = MemorySecretStore();
    WalletSecrets.holdsWalletPassword = true;
    WalletAppConfig.install(WalletAppConfig.skylight, directories: FixedDirectories(tmp));
    WalletLog.sink = MemoryLogSink();
    BrandColors.install(skylightPalette);
    AppSession.lock();
    // The device's own prompt: the user turns it down.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/local_auth'),
      (call) async => switch (call.method) {
        'authenticate' => false,
        'getAvailableBiometrics' => <String>[],
        _ => true,
      },
    );
  });

  tearDown(() {
    SecurityKeysUi.resetForTesting();
    AppSession.resetForTesting();
    WalletAppConfig.resetForTesting();
    SharedPreferencesService.resetForTesting();
    WalletSecrets.resetForTesting();
    WalletLog.resetForTesting();
    tmp.deleteSync(recursive: true);
  });

  group('the unlock screen', () {
    final pushed = <RouteSettings>[];

    Future<void> show(WidgetTester tester, WalletManager manager) async {
      pushed.clear();
      addTearDown(manager.dispose);
      SecurityKeysUi.install(
        SecurityKeysUiConfig(
          appName: 'Skylight',
          walletManagerOf: (_) => manager,
          homeRoute: '/wallet_home',
          logo: (_) => const SizedBox.shrink(),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            ...AppLocalizations.localizationsDelegates,
            FhseLocalizations.delegate,
            BackupLocalizations.delegate,
            WalletUiLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const UnlockScreen(),
          onGenerateRoute: (settings) {
            pushed.add(settings);
            return MaterialPageRoute<void>(builder: (_) => const Scaffold());
          },
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('says why, and leads to the restore screen, keeping the files', (tester) async {
      await show(tester, _Manager(const WalletFileException(WalletFileProblem.damaged)));
      expect(find.textContaining("files can't be opened"), findsOneWidget);
      await tester.tap(find.text('Restore Wallet'));
      await tester.pump();
      expect(pushed.single.name, '/restore_wallet');
      expect(pushed.single.arguments, isA<StartOver>());
    });

    testWidgets('offers no restore where the app or the storage is what is wrong', (tester) async {
      for (final (problem, words) in [
        (WalletFileProblem.newer, 'newer version of Skylight'),
        (WalletFileProblem.io, 'out of storage'),
      ]) {
        await show(tester, _Manager(WalletFileException(problem)));
        expect(find.textContaining(words), findsOneWidget);
        expect(find.text('Restore Wallet'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('an ordinary launch says nothing of the kind', (tester) async {
      await show(tester, _Manager(null));
      expect(find.text('Restore Wallet'), findsNothing);
      expect(find.textContaining("can't be opened"), findsNothing);
    });
  });

  testWidgets('files that cannot be read at launch: an error that asks again', (tester) async {
    final backend = FakeMoneroBackend()
      ..probeError = const WalletFileException(WalletFileProblem.io);
    appCoins = () => [MoneroWallet(backend: backend)];
    installSecurityKeysUi();
    // No prices: nothing here may reach the network.
    await SharedPreferencesService.set<String>(SettingsKeys.fiatApiMode, 'disabled');

    // The files and preferences are real and asynchronous.
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.pumpWidget(const MyApp());
    await settle();
    expect(find.byType(StartupErrorView), findsOneWidget);

    await tester.tap(find.text('Try Again'));
    await settle();
    expect(find.byType(StartupErrorView), findsOneWidget, reason: 'still unreadable');

    // Readable again, and there is a wallet: straight to its lock.
    backend
      ..probeError = null
      ..existingWalletPaths.add('${tmp.path}/mywallet');
    await tester.tap(find.text('Try Again'));
    await settle();
    expect(find.byType(StartupErrorView), findsNothing);
    expect(find.byType(UnlockScreen), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
