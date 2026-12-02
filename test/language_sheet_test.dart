import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:skylight_wallet/l10n/app_localizations.dart';
import 'package:skylight_wallet/l10n/shared_strings.dart';
import 'package:skylight_wallet/models/language_model.dart';
import 'package:skylight_wallet/widgets/language_sheet.dart';

/// Picking a language changes nothing until Save; Save closes the picker and
/// the app follows the language saved, and Cancel leaves it as it was.
class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final language = context.watch<LanguageModel>();
    return MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: Locale.fromSubtags(languageCode: language.language),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('behind:${AppLocalizations.of(context)!.shared.settingsLanguageLabel}'),
                ElevatedButton(
                  onPressed: () => showLanguageSheet(context),
                  child: const Text('open'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void main() {
  Future<LanguageModel> open(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final language = LanguageModel();
    await tester.pumpWidget(
      ChangeNotifierProvider<LanguageModel>.value(value: language, child: const _Root()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return language;
  }

  testWidgets('a picked language applies once saved', (tester) async {
    final language = await open(tester);

    // English chrome: title, subtitle, Save and Cancel.
    expect(find.text('Pick your language and localization.'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    await tester.tap(find.text('Português'));
    await tester.pumpAndSettle();

    // Only the check moved: the sheet is still open, and nothing is in
    // Portuguese yet.
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('behind:Language'), findsOneWidget);
    expect(language.language, 'en');

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Save'), findsNothing);
    expect(find.text('behind:Idioma'), findsOneWidget);
    expect(language.language, 'pt');
  });

  testWidgets('Cancel leaves the language as it was', (tester) async {
    final language = await open(tester);

    await tester.tap(find.text('Português'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Cancel'), findsNothing);
    expect(find.text('behind:Language'), findsOneWidget);
    expect(language.language, 'en');
  });
}
