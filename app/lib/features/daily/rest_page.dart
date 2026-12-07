import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../design/widgets.dart';
import '../home_page.dart';

/// Ruhe-Bildschirm: fast schwarz, nichts bewegt sich, nur der Notruf bleibt erreichbar.
class RestPage extends StatelessWidget {
  const RestPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    const dim = Color(0xFF6E6A63);
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SosBanners(),
              const Spacer(),
              const Icon(Icons.bedtime_outlined, size: 44, color: dim),
              const SizedBox(height: 12),
              const Text('Ruhezeit', textAlign: TextAlign.center, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: dim)),
              const SizedBox(height: 6),
              const Text('Der Kreis sieht, dass du ruhst.', textAlign: TextAlign.center, style: TextStyle(fontSize: 17, color: dim)),
              const Spacer(),
              SosButton(onTriggered: () {
                if (s.activeSos.any((e) => e.value['_cby'] == s.deviceId)) return;
                s.raiseSos();
              }),
              const SizedBox(height: 16),
              OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: dim, side: const BorderSide(color: dim)),
                onPressed: () => Navigator.pop(context),
                child: const Text('Ruhe beenden'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
