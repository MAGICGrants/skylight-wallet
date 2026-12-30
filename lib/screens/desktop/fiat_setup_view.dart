import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:wallet_fiat/wallet_fiat.dart';

import 'package:skylight_wallet/screens/desktop/onboarding_steps.dart';
import 'package:skylight_wallet/widgets/ui/ui.dart';

/// Desktop Step 2 of 6 — price-display choice (Tor-Only / Clearnet / Disabled)
/// plus the display currency. Reuses the mobile [FiatSetupLabels] and callbacks.
class DesktopFiatSetupView extends StatelessWidget {
  final FiatSetupLabels labels;
  final String noteRatesOnly;
  final String noteTor;
  final List<FiatCurrency> currencies;
  final int modeIndex;
  final String currency;
  final bool offerTorOnly;
  final ValueChanged<int> onModeChanged;
  final ValueChanged<String> onCurrencyChanged;
  final VoidCallback onContinue;
  final VoidCallback? onBack;

  const DesktopFiatSetupView({
    super.key,
    required this.labels,
    required this.noteRatesOnly,
    required this.noteTor,
    this.currencies = FiatCurrency.all,
    required this.modeIndex,
    required this.currency,
    required this.offerTorOnly,
    required this.onModeChanged,
    required this.onCurrencyChanged,
    required this.onContinue,
    this.onBack,
  });

  static const _torOnly = 0, _clearnet = 1, _disabled = 2;

  @override
  Widget build(BuildContext context) {
    return DesktopOnboardingScaffold(
      logo: SvgPicture.asset('assets/logo_nobg.svg', height: 52, excludeFromSemantics: true),
      title: labels.title,
      description: labels.subtitle,
      step: 2,
      totalSteps: desktopOnboardingSteps,
      continueLabel: labels.continueText,
      onBack: onBack,
      onContinue: onContinue,
      notes: [
        OnboardingNote(Icons.price_change_outlined, noteRatesOnly),
        OnboardingNote(Icons.lock_outline, noteTor),
      ],
      content: ListView(
        padding: EdgeInsets.zero,
        children: [
          if (offerTorOnly) ...[
            OnboardingRadioCard(
              selected: modeIndex == _torOnly,
              icon: Icons.lock_outline,
              title: labels.torOnly,
              description: labels.torOnlyDesc,
              onTap: () => onModeChanged(_torOnly),
            ),
            const SizedBox(height: 10),
          ],
          OnboardingRadioCard(
            selected: modeIndex == _clearnet,
            icon: Icons.public,
            title: labels.clearnet,
            description: labels.clearnetDesc,
            onTap: () => onModeChanged(_clearnet),
          ),
          const SizedBox(height: 10),
          OnboardingRadioCard(
            selected: modeIndex == _disabled,
            icon: Icons.money_off,
            title: labels.disabled,
            description: labels.disabledDesc,
            onTap: () => onModeChanged(_disabled),
          ),
          if (modeIndex != _disabled) ...[
            const SizedBox(height: 24),
            FiatCurrencyBox(
              label: labels.currencyLabel,
              currencies: currencies,
              currency: currency,
              onChanged: onCurrencyChanged,
            ),
          ],
        ],
      ),
    );
  }
}
