import 'package:flutter/widgets.dart';

import '../design/tokens.dart';

enum Role { patient, carer }

/// Lokaler Zustand für den Grundstock. Ab Phase 2 kommt er aus dem Rust-Kern
/// (Automerge-Dokument in SQLCipher), siehe docs/ARCHITECTURE.md.
class AppState extends ChangeNotifier {
  KpTheme theme = KpTheme.nacht;
  int scale = 0;
  bool reduceMotion = true;
  Role? role;
  bool onboarded = false;
  Level level = Level.wenig;
  int battery = 3;

  void update(void Function() change) {
    change();
    notifyListeners();
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
