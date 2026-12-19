// Die llama.cpp-Karte für den Admin-Screen (Update-Hinweis).
//
// ANLASS (NUTZERWUNSCH 19.12.2026): "Baue im Adminscreen ein, dass
// dort angezeigt wird, wenn es ein llama.cpp update gibt."
//
// DER WEG: eine Karte mit der eingebauten Version und dem Knopf
// "Nach llama.cpp-Updates suchen". GESUCHT WIRD NUR AUF ABRUF -
// kein Hintergrund-Verkehr, keine Prüfung beim Öffnen des Screens.
// Das Ergebnis bleibt stehen, bis erneut gesucht wird.

import 'package:flutter/material.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/server/llama_update_check.dart';
import 'package:thestia/utils/common/llama_version.dart';

/// Die Karte "llama.cpp" im Admin-Screen.
///
/// Die drei Zustände (aktuell, Update verfügbar, keine Verbindung)
/// unterscheiden sich nur im Text der Statuszeile - die Zeile ist
/// eine Live-Region, damit der Screenreader das Ergebnis der Suche
/// ohne Nachfrage vorliest.
class LlamaUpdateKarte extends StatefulWidget {
  /// Erzeugt die Karte.
  const LlamaUpdateKarte({super.key});

  @override
  State<LlamaUpdateKarte> createState() => _LlamaUpdateKarteState();
}

class _LlamaUpdateKarteState extends State<LlamaUpdateKarte> {
  /// Das letzte Ergebnis; null = noch nicht gesucht.
  LlamaUpdateErgebnis? _ergebnis;

  /// Läuft gerade eine Suche?
  bool _sucht = false;

  Future<void> _suchen() async {
    setState(() => _sucht = true);
    final ergebnis = await LlamaUpdateCheck().suchen();
    if (!mounted) return;
    setState(() {
      _sucht = false;
      _ergebnis = ergebnis;
    });
  }

  /// Die Statuszeile zum Zustand.
  String _zeile(BuildContext context) {
    final ergebnis = _ergebnis;
    if (_sucht) return L10n.t(context, 'admin.llamaSucheLaueft');
    if (ergebnis == null) {
      // Noch nicht gesucht: die eingebaute Version, ohne Behauptung
      // über irgendein Release.
      return L10n.tf(context, 'admin.llamaEingebaut', {'tag': llamaCppTag});
    }
    return switch (ergebnis.status) {
      LlamaUpdateStatus.aktuell => L10n.tf(context, 'admin.llamaAktuell', {
        'tag': llamaCppTag,
      }),
      LlamaUpdateStatus.updateVerfuegbar => L10n.tf(
        context,
        'admin.llamaUpdateVerfuegbar',
        {'neu': ergebnis.neuerTag ?? '', 'tag': llamaCppTag},
      ),
      LlamaUpdateStatus.keineVerbindung => L10n.t(
        context,
        'admin.llamaKeineVerbindung',
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              L10n.t(context, 'admin.llamaTitle'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 2),
            Semantics(
              liveRegion: true,
              child: Text(
                _zeile(context),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _sucht ? null : _suchen,
              child: Text(L10n.t(context, 'admin.llamaSucheKnopf')),
            ),
          ],
        ),
      ),
    );
  }
}
