import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:wallet_domain/wallet_domain.dart' show SeedSource;

import 'package:skylight_wallet/l10n/app_localizations.dart';
import 'package:skylight_wallet/l10n/shared_strings.dart';
import 'package:skylight_wallet/models/fiat_rate_model.dart';
import 'package:skylight_wallet/screens/create_wallet_password.dart';
import 'package:skylight_wallet/screens/desktop/onboarding_steps.dart';
import 'package:skylight_wallet/util/logging.dart';
import 'package:skylight_wallet/util/platform.dart';
import 'package:skylight_wallet/util/secure_screen.dart';
import 'package:skylight_wallet/wallet_core_glue.dart';
import 'package:skylight_wallet/widgets/ui/ui.dart';

class GenerateSeedScreen extends StatefulWidget {
  const GenerateSeedScreen({super.key});

  @override
  State<GenerateSeedScreen> createState() => _GenerateSeedScreenState();
}

class _GenerateSeedScreenState extends State<GenerateSeedScreen> with SecureScreenMixin {
  List<String>? _seed;
  ({SeedSource seed, DateTime restoreDate})? _generated;
  bool _committing = false;

  @override
  void initState() {
    super.initState();
    // Generate the seed in memory only — nothing is written to disk until the
    // password step commits the wallet (password-last flow).
    final generated = generateWalletSeed(context);
    _generated = generated;
    _seed = generated.seed.mnemonic.split(' ');
  }

  /// Linux and Windows add a password step (password-last flow). Elsewhere there
  /// is no password screen — a generated password is guarded by the device's
  /// App Lock — so it commits the wallet directly from here. That includes
  /// macOS and the iOS build on a Mac, which show the desktop layout.
  void _continue() {
    final generated = _generated;
    if (generated == null) return;
    if (typesWalletPassword) {
      Navigator.pushNamed(
        context,
        '/create_wallet_password',
        arguments: CreateWalletPasswordArgs(
          commit: (ctx) =>
              commitGeneratedWallet(ctx, seed: generated.seed, restoreDate: generated.restoreDate),
        ),
      );
      return;
    }
    _commitOnMobile(generated);
  }

  Future<void> _commitOnMobile(({SeedSource seed, DateTime restoreDate}) generated) async {
    if (_committing) return;
    setState(() => _committing = true);
    try {
      final restoreHeight = await commitGeneratedWallet(
        context,
        seed: generated.seed,
        restoreDate: generated.restoreDate,
      );
      if (!mounted) return;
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
    } catch (error) {
      if (!mounted) return;
      setState(() => _committing = false);
      var errorMsg = 'Sorry, something went wrong.';
      if (error.toString().contains('failedToLoadHeight')) {
        errorMsg = 'Check your internet connection.';
      } else {
        log(LogLevel.error, error.toString());
      }
      showBrandToast(context, errorMsg);
    }
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppLocalizations.of(context)!;

    if (isDesktop) {
      return DesktopGenerateSeedView(
        logo: SvgPicture.asset('assets/logo_nobg.svg', height: 52, excludeFromSemantics: true),
        step: 5,
        totalSteps: desktopOnboardingSteps,
        title: i18n.shared.generateSeedTitle,
        description: i18n.shared.generateSeedSubtitleRevealed,
        coveredTitle: i18n.shared.generateSeedTitleCovered,
        coveredDescription: i18n.generateSeedSubtitleCovered,
        seedWords: _seed ?? const [],
        birthdayLabel: i18n.shared.generateSeedBirthdayLabel,
        birthdayReason: i18n.shared.generateSeedBirthdayReason,
        birthdayValue: _generated != null
            ? formatMonth(_generated!.restoreDate, locale: dateLocaleOf(context))
            : null,
        confirmLabel: i18n.shared.generateSeedConfirm(_seed?.length ?? 0),
        passwordNote: typesWalletPassword
            ? i18n.shared.generateSeedPasswordNote(appShortName)
            : null,
        revealLabel: i18n.shared.generateSeedReveal,
        continueText: i18n.shared.continueText,
        loading: _committing,
        onContinue: _continue,
        onBack: () => Navigator.pop(context),
      );
    }

    return GenerateSeedView(
      stepCount: 6,
      stepIndex: 4,
      seedWords: _seed,
      birthdayCard: null,
      onContinue: _continue,
      continueLoading: _committing,
      labels: GenerateSeedLabels(
        titleCovered: i18n.shared.generateSeedTitleCovered,
        titleRevealed: i18n.shared.generateSeedTitle,
        subtitleCovered: i18n.generateSeedSubtitleCovered,
        subtitleRevealed: i18n.shared.generateSeedSubtitleRevealed,
        reveal: i18n.shared.generateSeedReveal,
        screenshotNote: i18n.shared.generateSeedScreenshotNote,
        confirm: i18n.shared.generateSeedConfirm(_seed?.length ?? 0),
        continueText: i18n.shared.continueText,
      ),
    );
  }
}
