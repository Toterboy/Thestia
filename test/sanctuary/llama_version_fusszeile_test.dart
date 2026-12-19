// Die dezente Versionszeile im Sanctuary (NUTZERWUNSCH 19.12.2026):
// "Baue bei der Sanctuary unauffällig die aktuelle Versionsnummer ein,
// also einfach nur die in dieser App version verwendete llama.cpp
// version."
//
// WAS HIER GEPRÜFT WIRD:
//   * die Zeile zeigt die eingebaute llama.cpp-Version (grau, klein),
//   * der Screenreader liest "Verwendete Engine: llama.cpp bXXXXX" -
//     der vorgelesene Text ist bewusst länger als der sichtbare,
//   * die Zeile ist nicht klickbar (nur Information),
//   * sie steht unten auf dem Sanctuary-Bildschirm, unter den Karten.
//
// DIE FALSCHEN DIENSTE SIND ERSETZT: Der Bildschirm verwaltet
// Modelldateien (echte Dateiarbeit) und liest die Einstellungen -
// beides läuft hier über Attrappen, wie in
// test/sanctuary/sanctuary_screen_test.dart.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/sanctuary/sanctuary_provider.dart';
import 'package:thestia/screens/sanctuary/sanctuary_screen.dart';
import 'package:thestia/services/sanctuary/sanctuary_modell_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/utils/common/llama_version.dart';
import 'package:thestia/widgets/sanctuary/llama_version_fusszeile.dart';

/// Der schnelle Zwischenspeicher für die Einstellungen.
class _Speicher implements LocalStorage {
  final Map<String, String> _daten = <String, String>{};

  @override
  Future<void> saveString(String key, String value) async =>
      _daten[key] = value;

  @override
  Future<String?> getString(String key) async => _daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      _daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) async =>
      _daten[key] == null ? null : _daten[key] == 'true';

  @override
  Future<void> remove(String key) async => _daten.remove(key);

  @override
  Future<void> saveInt(String key, int value) async =>
      _daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      _daten[key] == null ? null : int.tryParse(_daten[key]!);
}

/// Der Dienst-Ersatz (ohne echte Dateiarbeit): keine Modelle.
class _FakeDienst extends SanctuaryModellService {
  @override
  Future<List<SanctuaryModell>> importierteModelle() async =>
      <SanctuaryModell>[];

  @override
  Future<SanctuaryImportErgebnis> importieren(String pfad) async {
    return const SanctuaryImportErgebnis.fehler(
      SanctuaryImportFehler.dateiFehlt,
    );
  }

  @override
  Future<void> loeschen(String pfad) async {}
}

void main() {
  /// Die sichtbare Zeile: nur der Tag, ohne Zusatz.
  String sichtbar() =>
      L10n.tWithoutContext('engine.versionZeile')
          .replaceAll('{tag}', llamaCppTag);

  /// Der vorgelesene Text: mit "Verwendete Engine".
  String vorgelesen() =>
      L10n.tWithoutContext('engine.versionSemantics')
          .replaceAll('{tag}', llamaCppTag);

  group('Die Versionszeile', () {
    testWidgets('zeigt die eingebaute llama.cpp-Version', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LlamaVersionFusszeile())),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text(sichtbar()), findsOneWidget);
    });

    testWidgets('der Screenreader liest "Verwendete Engine: llama.cpp"', (
      tester,
    ) async {
      final halt = tester.ensureSemantics();

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LlamaVersionFusszeile())),
      );
      await tester.pump();

      expect(find.bySemanticsLabel(vorgelesen()), findsOneWidget);
      // Der Semantics-Handle geht am Ende des Tests zurück - sonst
      // meckert das Test-Gerüst über die offene Prüfung.
      halt.dispose();
    });

    testWidgets('ist nicht klickbar', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LlamaVersionFusszeile())),
      );
      await tester.pump();

      // Keine Reaktionsschicht um die Zeile: sie ist Information.
      expect(
        find.ancestor(
          of: find.byType(LlamaVersionFusszeile),
          matching: find.byType(GestureDetector),
        ),
        findsNothing,
      );
      expect(
        find.ancestor(
          of: find.byType(LlamaVersionFusszeile),
          matching: find.byType(InkWell),
        ),
        findsNothing,
      );
    });
  });

  group('Der Sanctuary-Bildschirm', () {
    testWidgets('trägt die Zeile unten unter den Karten', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStorageProvider.overrideWithValue(_Speicher()),
            sanctuaryModellServiceProvider.overrideWithValue(_FakeDienst()),
          ],
          child: const MaterialApp(home: SanctuaryScreen()),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      // Ganz unten unter den Karten: die Liste baut ihre Zeilen erst
      // beim Scrollen, deshalb zuerst dorthin.
      await tester.scrollUntilVisible(
        find.byType(LlamaVersionFusszeile),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      // Danach steht die Zeile da - als Fußzeile des Sanctuary.
      expect(find.byType(LlamaVersionFusszeile), findsOneWidget);
      expect(find.text(sichtbar()), findsOneWidget);
    });
  });
}
