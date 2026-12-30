import 'package:flutter/material.dart';

import 'package:skylight_wallet/l10n/app_localizations.dart';
import 'package:skylight_wallet/l10n/shared_strings.dart';
import 'package:skylight_wallet/screens/desktop/connection_view.dart';
import 'package:skylight_wallet/util/platform.dart';
import 'package:skylight_wallet/widgets/connection_settings_form.dart';
import 'package:skylight_wallet/widgets/ui/ui.dart';

class ConnectionSetupScreen extends StatelessWidget {
  const ConnectionSetupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final i18n = AppLocalizations.of(context)!;

    void onSaved() {
      Navigator.pushNamed(context, '/create_wallet');
    }

    if (isDesktop) {
      return DesktopConnectionView(
        title: i18n.shared.connectionSetupTitle,
        description: i18n.lwsSetupDescription,
        noteServer: i18n.onboardingConnectionNoteServer,
        noteChangeable: i18n.onboardingConnectionNoteChangeable,
        saveButtonLabel: i18n.shared.continueText,
        onSaved: onSaved,
        onBack: () => Navigator.pop(context),
      );
    }

    return Scaffold(
      backgroundColor: BrandColors.paper,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: BrandSpacing.sm),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: BrandSpacing.xl),
                  child: BrandScreenHeader(
                    onBack: () => Navigator.of(context).pop(),
                    center: const StepDots(count: 6, index: 2),
                  ),
                ),
                const SizedBox(height: BrandSpacing.lg),
                Expanded(
                  // The form scrolls under this, and keeps Continue at the
                  // bottom, like the other steps.
                  child: ConnectionSettingsForm(
                    header: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          container: true,
                          header: true,
                          namesRoute: true,
                          child: Text(i18n.shared.connectionSetupTitle, style: BrandText.title),
                        ),
                        const SizedBox(height: BrandSpacing.sm),
                        Text(i18n.lwsSetupDescription, style: BrandText.bodyMuted),
                        const SizedBox(height: BrandSpacing.xl),
                      ],
                    ),
                    saveButtonLabel: i18n.shared.continueText,
                    onSaved: onSaved,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
