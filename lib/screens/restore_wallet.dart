import 'package:bip39/bip39.dart' as bip39;
// ignore: implementation_imports — the BIP39 English wordlist for per-word checks.
import 'package:bip39/src/wordlists/english.dart' show WORDLIST;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:skylight_wallet/l10n/app_localizations.dart';
import 'package:skylight_wallet/l10n/shared_strings.dart';
import 'package:skylight_wallet/models/fiat_rate_model.dart';
import 'package:skylight_wallet/screens/create_wallet_password.dart';
import 'package:skylight_wallet/screens/desktop/onboarding_steps.dart';
import 'package:skylight_wallet/util/get_height_by_date.dart';
import 'package:skylight_wallet/util/logging.dart';
import 'package:skylight_wallet/util/platform.dart';
import 'package:skylight_wallet/util/secure_screen.dart';
import 'package:skylight_wallet/wallet_core_glue.dart';
import 'package:skylight_wallet/widgets/ui/ui.dart';
import 'package:wallet_domain/wallet_domain.dart' show PolyseedSeed, SeedSource, parseRestoreQr;
import 'package:wallet_backup_platform/backup_ui.dart' show scheduleImportWalletData;

class RestoreWalletScreen extends StatefulWidget {
  const RestoreWalletScreen({super.key});

  @override
  State<RestoreWalletScreen> createState() => _RestoreWalletScreenState();
}

class _RestoreWalletScreenState extends State<RestoreWalletScreen> with SecureScreenMixin {
  static final Set<String> _wordSet = WORDLIST.toSet();

  static final _genesis = DateTime(2014, 4, 18);

  final _restoreWalletController = RestoreWalletController();
  DateTime? _restoreDate; // null once chosen = "I'm not sure" (scan from genesis)
  int _restoreHeight = 0;
  bool _scanChosen = false;
  bool _heightManuallySet = false; // date picked / QR height
  String _seedTypeId = 'polyseed'; // the view's default (first seed type)
  bool _committing = false; // mobile: restoring the wallet directly (no password step)

  bool _validWord(String w) => _wordSet.contains(w);

  Future<void> _scanQrCode() async {
    final result = await Navigator.pushNamed(context, '/scan_qr');
    if (result is! String) return;

    final parsed = parseRestoreQr(result);
    if (parsed == null) return;

    _restoreWalletController.setWords(parsed.seed.trim().split(RegExp(r'\s+')));

    if (parsed.restoreHeight != null) {
      setState(() {
        _restoreHeight = parsed.restoreHeight!;
        _heightManuallySet = true;
      });
    } else {
      // No explicit height in the QR — derive it from a polyseed if possible.
      _applyPolyseedHeight(parsed.seed.trim());
    }
  }

  /// Fills the date/height fields from a polyseed's birthday, when [mnemonic] is
  /// a valid polyseed. No-op otherwise.
  void _applyPolyseedHeight(String mnemonic) {
    final seed = SeedSource.detect(mnemonic);
    if (seed is! PolyseedSeed) return;
    final birthdayDate = seed.birthday;

    setState(() {
      _restoreDate = birthdayDate;
      _scanChosen = true;
      _restoreHeight = getHeightByDate(date: birthdayDate);
    });
  }

  Future<void> _openScanFrom() async {
    final i18n = AppLocalizations.of(context)!;
    final result = await showScanFromSheet(
      context: context,
      initial: _restoreDate,
      chosen: _scanChosen,
      labels: ScanFromSheetLabels(
        title: i18n.shared.restoreScanTitle,
        description: i18n.restoreScanDescription,
        pickMonth: i18n.shared.restoreScanPickMonth,
        notSure: i18n.shared.restoreScanNotSure,
        notSureDesc: i18n.shared.restoreScanNotSureDesc,
        done: i18n.shared.restoreScanDone,
        locale: Localizations.localeOf(context).toString(),
      ),
    );
    if (!mounted) return;
    if (result == null) return;

    setState(() {
      _restoreDate = result.date;
      _scanChosen = true;
      // "I'm not sure" (null) scans from genesis; a month picks that month.
      _restoreHeight = getHeightByDate(date: result.date ?? _genesis);
      _heightManuallySet = true;
    });
  }

  /// Password-last flow: validate the seed, then carry it (with its restore
  /// height) to the password step, which sets the password and writes the wallet.
  void _restore(String mnemonic, String seedTypeId) {
    final i18n = AppLocalizations.of(context)!;

    // Reject an unrecognized seed before advancing to the password step.
    if (SeedSource.detect(mnemonic) == null) {
      showBrandToast(context, i18n.restoreWalletInvalidMnemonic);
      return;
    }

    // Polyseed with no user-chosen restore point: derive height from its birthday.
    if (seedTypeId == 'polyseed' && !_heightManuallySet) {
      _applyPolyseedHeight(mnemonic);
    }
    final restoreHeight = _restoreHeight;
    final startOver = StartOver.of(context);

    // Linux and Windows add a password step; elsewhere there is no password
    // screen (the device's App Lock guards a generated one), so it restores the
    // wallet directly. That includes macOS and the iOS build on a Mac, in the
    // desktop layout.
    if (typesWalletPassword) {
      Navigator.pushNamed(
        context,
        '/create_wallet_password',
        arguments: CreateWalletPasswordArgs(
          commit: (ctx) async {
            await restoreWallet(
              ctx,
              mnemonic: mnemonic,
              restoreHeight: restoreHeight,
              startOver: startOver,
            );
            if (ctx.mounted) scheduleImportWalletData(ctx);
            return restoreHeight;
          },
        ),
      );
      return;
    }
    _restoreOnMobile(mnemonic, restoreHeight);
  }

  Future<void> _restoreOnMobile(String mnemonic, int restoreHeight) async {
    if (_committing) return;
    final i18n = AppLocalizations.of(context)!;
    setState(() => _committing = true);
    try {
      await restoreWallet(
        context,
        mnemonic: mnemonic,
        restoreHeight: restoreHeight,
        startOver: StartOver.of(context),
      );
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() => _committing = false);
      final errorMsg = error.toString().replaceFirst('Exception: ', '');
      showBrandToast(
        context,
        errorMsg == 'Invalid mnemonic.'
            ? i18n.restoreWalletInvalidMnemonic
            : i18n.shared.unknownError,
      );
      return;
    } catch (error) {
      if (!mounted) return;
      log(LogLevel.error, error.toString());
      setState(() => _committing = false);
      showBrandToast(context, i18n.shared.unknownError);
      return;
    }
    if (!mounted) return;
    setState(() => _committing = false);
    // Asks whether to import wallet data (payment details, address book).
    scheduleImportWalletData(context);
    Provider.of<FiatRateModel>(context, listen: false).startService();
    if (appWalletOf(context).isNodeMode) {
      Navigator.pushNamedAndRemoveUntil(context, '/wallet_home', (route) => false);
    } else {
      Navigator.pushNamedAndRemoveUntil(
        context,
        '/lws_details',
        (route) => false,
        arguments: restoreHeight,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppLocalizations.of(context)!;

    final String scanValue;
    final TextStyle scanStyle;
    if (!_scanChosen) {
      scanValue = i18n.shared.restoreWalletNotSet;
      scanStyle = BrandText.body.copyWith(color: BrandColors.inkFaint);
    } else if (_restoreDate != null) {
      scanValue = DateFormat.yMMM(Localizations.localeOf(context).toString()).format(_restoreDate!);
      scanStyle = BrandText.amount;
    } else {
      scanValue = i18n.shared.restoreScanFromStart;
      scanStyle = BrandText.body;
    }

    final view = RestoreWalletView(
      controller: _restoreWalletController,
      restoring: _committing,
      embedded: isDesktop,
      stepCount: isDesktop ? null : 6,
      stepIndex: isDesktop ? null : 4,
      onScan: isMobile ? _scanQrCode : null,
      onSeedTypeChanged: (id) => setState(() {
        _seedTypeId = id;
        _heightManuallySet = false;
      }),
      onRestore: _restore,
      // A scan-from point must be chosen first — except for polyseed, which
      // carries its own birthday to derive the restore height from.
      canRestore: () => _scanChosen || _seedTypeId == 'polyseed',
      labels: RestoreWalletLabels(
        title: i18n.shared.restoreWalletTitle,
        subtitle: i18n.restoreWalletDescription,
        seedLength: i18n.shared.restoreWalletSeedLength,
        paste: i18n.shared.restoreWalletPaste,
        restoreButton: i18n.shared.restoreWalletRestoreButton,
        badWord: (position) => i18n.shared.restoreWalletBadWord(position),
        didYouMean: (word) => i18n.shared.restoreWalletDidYouMean(word),
      ),
      seedTypes: [
        SeedTypeOption(
          id: 'polyseed',
          label: i18n.restoreWalletSeedTypePolyseed,
          fixedWordCount: 16,
        ),
        SeedTypeOption(
          id: 'bip39',
          label: i18n.restoreWalletSeedTypeBip39,
          lengthOptions: const [12, 15, 18, 21, 24],
          defaultLength: 12,
          isValidWord: _validWord,
          mnemonicError: (mnemonic) =>
              bip39.validateMnemonic(mnemonic) ? null : i18n.shared.restoreWalletChecksumError,
        ),
        SeedTypeOption(id: 'legacy', label: i18n.restoreWalletSeedTypeLegacy, fixedWordCount: 25),
      ],
      restorePointFields: ScanFromCard(
        label: i18n.shared.restoreWalletScanFrom,
        reason: i18n.shared.restoreWalletScanFromReason,
        value: scanValue,
        valueStyle: scanStyle,
        onTap: _openScanFrom,
      ),
    );

    if (!isDesktop) return view;

    // Desktop: the shared onboarding shell supplies the header, step dots and
    // Continue; the controller drives its enabled state and triggers restore.
    return ValueListenableBuilder<bool>(
      valueListenable: _restoreWalletController.canRestore,
      builder: (context, valid, _) => DesktopOnboardingScaffold(
        logo: SvgPicture.asset('assets/logo_nobg.svg', height: 52, excludeFromSemantics: true),
        title: i18n.shared.restoreWalletTitle,
        description: i18n.restoreWalletDescription,
        step: 5,
        totalSteps: desktopOnboardingSteps,
        continueLabel: i18n.shared.restoreWalletRestoreButton,
        continueEnabled: valid,
        loading: _committing,
        onBack: () => Navigator.pop(context),
        onContinue: _restoreWalletController.restore,
        content: view,
      ),
    );
  }
}
