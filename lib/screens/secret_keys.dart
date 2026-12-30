import 'package:flutter/material.dart';

import 'package:skylight_wallet/l10n/app_localizations.dart';
import 'package:skylight_wallet/l10n/shared_strings.dart';
import 'package:skylight_wallet/util/secure_clipboard.dart';
import 'package:skylight_wallet/util/secure_screen.dart';
import 'package:skylight_wallet/wallet_core_glue.dart';
import 'package:skylight_wallet/widgets/ui/ui.dart';
import 'package:wallet_fhse/security_keys_ui.dart' show passAppLock;

/// Desktop: secret keys as a centered modal (opened from Settings), once App
/// Lock passes ([passAppLock]): a sheet is not a route, so the `/secret_keys`
/// AppLockGate does not cover it. Mobile keeps that route.
Future<void> showSecretKeysSheet(BuildContext context) async {
  final reason = AppLocalizations.of(context)!.shared.revealSeedAuthReason;
  if (!await passAppLock(context, reason: reason) || !context.mounted) return;
  return showBrandSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxSheetHeight(ctx)),
      child: const SecretKeysScreen(asModal: true),
    ),
  );
}

class SecretKeysScreen extends StatefulWidget {
  final bool asModal;

  const SecretKeysScreen({super.key, this.asModal = false});

  @override
  State<SecretKeysScreen> createState() => _SecretKeysScreenState();
}

class _SecretKeysScreenState extends State<SecretKeysScreen> with SecureScreenMixin {
  ({
    String? bip39,
    String legacy,
    String polyseed,
    String publicSpendKey,
    String secretSpendKey,
    String publicViewKey,
  })?
  _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final wallet = appWalletOf(context);
    // Sequential to avoid concurrent native reads on the same wallet.
    final stored = await wallet.readStoredSeed();
    final legacy = await wallet.readLegacySeed();
    final polyseed = await wallet.readPolyseed();
    final publicSpendKey = await wallet.readPublicSpendKey();
    final secretSpendKey = await wallet.readSecretSpendKey();
    final publicViewKey = await wallet.readPublicViewKey();
    if (!mounted) return;
    setState(() {
      _data = (
        // The derived legacy seed can't reconstruct a bip39, so show the
        // original words when they were persisted (see SeedStore).
        bip39: stored?.format == 'bip39' ? stored!.mnemonic : null,
        legacy: legacy,
        polyseed: polyseed,
        publicSpendKey: publicSpendKey,
        secretSpendKey: secretSpendKey,
        publicViewKey: publicViewKey,
      );
    });
  }

  void _copy(String value) {
    if (value.isEmpty) return;
    SecureClipboard.copy(value);
    final i18n = AppLocalizations.of(context)!;
    showCopyToast(context, i18n.shared.copiedToClipboard);
  }

  @override
  Widget build(BuildContext context) {
    final i18n = AppLocalizations.of(context)!;
    final data = _data;

    if (data == null) {
      if (widget.asModal) {
        // Bounded height so the modal stays compact while loading, then grows to
        // fit the keys once they're read (an unbounded Center balloons the card).
        return SizedBox(
          height: 160,
          child: Center(child: CircularProgressIndicator(semanticsLabel: i18n.shared.a11yLoading)),
        );
      }
      return Scaffold(
        backgroundColor: BrandColors.paper,
        body: SafeArea(
          child: Center(child: CircularProgressIndicator(semanticsLabel: i18n.shared.a11yLoading)),
        ),
      );
    }

    // Seeds and the secret spend key are blurred until revealed; the public
    // keys are shown outright.
    return KeyRevealView(
      title: i18n.secretKeysTitle,
      description: i18n.secretKeysDescription,
      warning: i18n.secretKeysWarning,
      revealLabel: i18n.shared.generateSeedReveal,
      onCopy: _copy,
      asModal: widget.asModal,
      onBack: widget.asModal ? null : () => Navigator.pop(context),
      fields: [
        // The words that were written down come first: the BIP39 phrase if the
        // wallet was restored from one, or the Polyseed.
        if (data.bip39 != null) _phrase(i18n, 'BIP39', data.bip39!),
        if (data.polyseed.isNotEmpty) _phrase(i18n, 'Polyseed', data.polyseed),
        _phrase(i18n, 'Legacy', data.legacy),
        KeyRevealField(
          label: i18n.secretKeysSecretSpendKey,
          icon: HeadingIcons.keys,
          value: data.secretSpendKey,
          revealable: true,
        ),
        KeyRevealField(
          label: i18n.secretKeysPublicSpendKey,
          icon: HeadingIcons.keys,
          value: data.publicSpendKey,
        ),
        KeyRevealField(
          label: i18n.secretKeysPublicViewKey,
          icon: HeadingIcons.viewKeys,
          value: data.publicViewKey,
        ),
      ],
    );
  }

  KeyRevealField _phrase(AppLocalizations i18n, String format, String words) => KeyRevealField(
    label: '${i18n.secretKeysMnemonic} ($format)',
    icon: HeadingIcons.phrase,
    value: words,
    words: true,
    revealable: true,
  );
}
