import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app/app_state.dart';
import 'design/theme.dart';
import 'design/tokens.dart';
import 'features/onboarding/welcome_page.dart';
import 'features/today/today_page.dart';

void main() => runApp(KissenpostApp(state: AppState()));

class KissenpostApp extends StatelessWidget {
  const KissenpostApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => MaterialApp(
          title: 'Kissenpost',
          debugShowCheckedModeBanner: false,
          locale: const Locale('de'),
          supportedLocales: const [Locale('de')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(kpThemes[state.theme]!),
          builder: (context, child) {
            final mq = MediaQuery.of(context);
            // Animationen: bei der gepflegten Person standardmäßig aus, Systemeinstellung gilt immer.
            final reduce = mq.disableAnimations || (state.role == Role.patient && state.reduceMotion);
            return MediaQuery(
              data: mq.copyWith(
                textScaler: TextScaler.linear(mq.textScaler.scale(1) * kpTextScales[state.scale]),
                disableAnimations: reduce,
              ),
              child: child!,
            );
          },
          home: state.onboarded ? const TodayPage() : const WelcomePage(),
        ),
      ),
    );
  }
}
