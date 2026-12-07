import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// Chat des Kreises. Ende-zu-Ende verschlüsselt wie alles andere.
class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _send(AppState s) {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    if (t.length > 4000) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Der Text ist zu lang.')));
      return;
    }
    s.sendChat(t);
    _text.clear();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final messages = s.items('chat').reversed.toList();
    return Column(
      children: [
        Expanded(
          child: messages.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('Noch keine Nachrichten.', style: TextStyle(fontSize: 18, color: c.ink2)),
                  ),
                )
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.all(16),
                  itemCount: messages.length,
                  itemBuilder: (context, i) {
                    final m = messages[i].value;
                    final mine = m['_cby'] == s.deviceId;
                    final sent = m['_seq'] != null;
                    return Align(
                      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.82),
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: mine ? c.statusBg[Level.kurz] : c.surface2,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: c.line),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (!mine) Text(s.nameOf(m['_cby'] as String?), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                            Text((m['text'] as String?) ?? '', style: const TextStyle(fontSize: 18, height: 1.3)),
                            const SizedBox(height: 2),
                            Text(
                              '${shortTime(m['_cat'])}${mine && !sent ? ' wird gesendet' : ''}',
                              style: TextStyle(fontSize: 13, color: c.ink2),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(color: c.surface, border: Border(top: BorderSide(color: c.line))),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Semantics(
                  label: 'Nachricht schreiben',
                  child: TextField(
                    controller: _text,
                    minLines: 1,
                    maxLines: 4,
                    textCapitalization: TextCapitalization.sentences,
                    style: TextStyle(fontSize: 18, color: c.ink),
                    cursorColor: c.ink,
                    decoration: InputDecoration(
                      hintText: 'Nachricht',
                      hintStyle: TextStyle(color: c.ink2),
                      filled: true,
                      fillColor: c.surface2,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.line, width: 2)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.line, width: 2)),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.focus, width: 3)),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 56,
                height: 56,
                child: IconButton.filled(
                  onPressed: () => _send(s),
                  tooltip: 'Senden',
                  style: IconButton.styleFrom(backgroundColor: c.ink, foregroundColor: c.bg),
                  icon: const Icon(Icons.send_outlined),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
