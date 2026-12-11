// Der Bogen "Nachricht überdenken" (Einstellungen und Dialog).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/widgets/chat/nachricht_ueberdenken.dart 32 offene Zeilen - der
// komplette Einstellungs-Bogen war ungetestet: die Geltung (für alle /
// nur für diesen Kontakt), das Speichern des Modus, die Schwelle mit
// dem Regler und der "Fertig"-Knopf. Genau diese Stellen entscheiden,
// ob die Prüfung im Alltag gilt oder nur so aussieht.
//
// DER WEG: Der Bogen wird über seine öffentliche Funktion
// [zeigeNachrichtPruefEinstellungen] geöffnet - genau wie im Chat. Die
// Einstellungen kommen aus einem RAM-Speicher (LocalStorage-Ersatz),
// und was gespeichert wurde, wird am Ende AUS DEM SPEICHER gelesen.
// So ist die Prüfung nicht "es ist nichts abgestürzt", sondern "die
// Auswahl steht danach wirklich im Speicher".
//
// WAS HIER GEPRÜFT WIRD:
//   * hat der Kontakt eine Ausnahme, startet der Bogen bei ihr (und
//     nicht beim globalen Wert),
//   * die Geltung folgt der Auswahl: bei "nur für diesen Kontakt" gilt
//     die Ausnahme, bei "für alle" der globale Wert,
//   * ein gewählter Modus wird gespeichert - global oder als Ausnahme
//     für genau diesen Kontakt,
//   * die Schwelle erscheint nur im Modus "ab Zeichen" und der Regler
//     speichert seinen Wert,
//   * "Fertig" schließt den Bogen,
//   * "Zurück" im Prüf-Dialog schickt die Nachricht NICHT raus.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/settings/nachricht_ueberdenken.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/utils/common/constants.dart';
import 'package:thestia/widgets/chat/nachricht_ueberdenken.dart';

/// Der Speicher im RAM (die Einstellungen werden dort gespeichert).
class TestSpeicher implements LocalStorage {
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

/// Das Ergebnis des Prüf-Dialogs (aufgezeichnet für den Test).
bool? _dialogErgebnis;

/// Der Bildschirm mit den zwei Knöpfen (Bogen und Prüf-Dialog).
class _Host extends ConsumerWidget {
  const _Host();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: Column(
        children: [
          TextButton(
            onPressed: () => zeigeNachrichtPruefEinstellungen(
              context,
              ref,
              kontaktId: 'partner-1',
              kontaktName: 'Mira',
            ),
            child: const Text('Bogen oeffnen'),
          ),
          TextButton(
            onPressed: () async {
              _dialogErgebnis = await frageNachrichtNach(
                context,
                text: 'hallo du',
              );
            },
            child: const Text('Dialog oeffnen'),
          ),
        ],
      ),
    );
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  setUp(() {
    _dialogErgebnis = null;
  });

  /// Baut den Bildschirm mit den vorgegebenen Einstellungen und öffnet
  /// den Bogen.
  Future<TestSpeicher> zeigeBogen(
    WidgetTester tester, {
    Map<String, dynamic> einstellungen = const <String, dynamic>{},
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final speicher = TestSpeicher();
    if (einstellungen.isNotEmpty) {
      await speicher.saveString(
        AppConstants.prefsSettingsKey,
        jsonEncode(einstellungen),
      );
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [localStorageProvider.overrideWithValue(speicher)],
        child: const MaterialApp(home: _Host()),
      ),
    );
    await tester.pump();
    // DIE GELADENEN EINSTELLUNGEN: Der Bogen liest sie beim Öffnen.
    // Ohne Warten zeigt er die Vorgabewerte statt der gewünschten.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(_Host)),
    );
    await container.read(settingsProvider.notifier).whenLoaded();

    await tester.tap(find.text('Bogen oeffnen'));
    await tester.pumpAndSettle();
    return speicher;
  }

  /// Die gespeicherten Einstellungen als Map.
  Future<Map<String, dynamic>> gespeichert(TestSpeicher speicher) async {
    final roh = await speicher.getString(AppConstants.prefsSettingsKey);
    return Map<String, dynamic>.from(jsonDecode(roh!) as Map);
  }

  /// Der Text "Nur für Mira" (der Bogen setzt den Namen ein).
  String nurFuerKontakt() =>
      L10n.tWithoutContext('chat.nachrichtPruefNurKontakt')
          .replaceAll('{name}', 'Mira');

  /// Die Schwelle steht im Bogen (nur im Modus "ab Zeichen").
  Finder schwelle() =>
      find.text(L10n.tWithoutContext('chat.nachrichtPruefSchwelle'));

  group('Der Einstellungs-Bogen', () {
    testWidgets('die Ausnahme des Kontakts bestimmt den Startzustand', (
      tester,
    ) async {
      await zeigeBogen(
        tester,
        einstellungen: <String, dynamic>{
          'nachrichtPruefModus': 'immer',
          'nachrichtPruefAusnahmen': <String, String>{'partner-1': 'abZeichen'},
        },
      );

      // DER GRUND: Startet der Bogen beim globalen Wert, sieht der
      // Nutzer etwas anderes als das, was tatsächlich gilt - und
      // "repariert" beim Speichern die Ausnahme weg.
      expect(
        schwelle(),
        findsOneWidget,
        reason:
            'Die Ausnahme "ab Zeichen" ist aktiv - also muss die Schwelle '
            'stehen (und nicht der globale Modus "immer").',
      );
      expect(find.text(nurFuerKontakt()), findsOneWidget);
    });

    testWidgets('die Geltung bestimmt den angezeigten Modus', (tester) async {
      await zeigeBogen(
        tester,
        einstellungen: <String, dynamic>{
          'nachrichtPruefModus': 'immer',
          'nachrichtPruefAusnahmen': <String, String>{'partner-1': 'abZeichen'},
        },
      );
      expect(schwelle(), findsOneWidget);

      // Zu "für alle" wechseln: jetzt gilt der globale Modus ("immer")
      // - die Schwelle verschwindet.
      await tester.tap(
        find.text(L10n.tWithoutContext('chat.nachrichtPruefGlobal')),
      );
      await tester.pumpAndSettle();
      expect(
        schwelle(),
        findsNothing,
        reason: 'Bei "für alle Kontakte" zählt der globale Modus ("immer").',
      );

      // Und zurück zum Kontakt: die Ausnahme kommt wieder.
      await tester.tap(find.text(nurFuerKontakt()));
      await tester.pumpAndSettle();
      expect(
        schwelle(),
        findsOneWidget,
        reason: 'Bei "nur für Mira" zählt wieder ihre Ausnahme.',
      );
    });

    testWidgets('ohne Ausnahme folgt der Kontakt dem globalen Wert', (
      tester,
    ) async {
      await zeigeBogen(
        tester,
        einstellungen: <String, dynamic>{
          'nachrichtPruefModus': 'abZeichen',
          'nachrichtPruefSchwelle': 250,
        },
      );
      expect(schwelle(), findsOneWidget);

      // DER WEG: Ohne Ausnahme gilt für den Kontakt der globale Wert.
      // Der Bogen darf dann NICHT auf "aus" fallen - sonst stellt das
      // Öffnen und Schließen die Prüfung still ab.
      await tester.tap(find.text(nurFuerKontakt()));
      await tester.pumpAndSettle();

      expect(
        schwelle(),
        findsOneWidget,
        reason:
            'Ohne Ausnahme für Mira bleibt der globale Modus ("ab '
            'Zeichen") - die Schwelle muss also sichtbar bleiben.',
      );
    });

    testWidgets('der Modus wird fuer alle Kontakte gespeichert', (
      tester,
    ) async {
      final speicher = await zeigeBogen(
        tester,
        einstellungen: <String, dynamic>{'nachrichtPruefModus': 'aus'},
      );

      await tester.tap(
        find.text(L10n.tWithoutContext('chat.nachrichtPruefImmer')),
      );
      await tester.pumpAndSettle();

      final daten = await gespeichert(speicher);
      expect(
        daten['nachrichtPruefModus'],
        'immer',
        reason:
            'Die Auswahl muss im Speicher landen - sonst gilt sie nur, '
            'solange der Bogen offen ist.',
      );
    });

    testWidgets('die Ausnahme wird nur fuer diesen Kontakt gespeichert', (
      tester,
    ) async {
      final speicher = await zeigeBogen(
        tester,
        einstellungen: <String, dynamic>{
          'nachrichtPruefModus': 'aus',
          'nachrichtPruefAusnahmen': <String, String>{'partner-1': 'aus'},
        },
      );

      // Der Bogen startet bei der Ausnahme ("Nur für Mira").
      await tester.tap(
        find.text(L10n.tWithoutContext('chat.nachrichtPruefImmer')),
      );
      await tester.pumpAndSettle();

      final daten = await gespeichert(speicher);
      expect(
        (daten['nachrichtPruefAusnahmen'] as Map)['partner-1'],
        'immer',
        reason: 'Die Ausnahme betrifft genau diesen Kontakt.',
      );
      expect(
        daten['nachrichtPruefModus'],
        'aus',
        reason: 'Der globale Wert bleibt unangetastet.',
      );
    });

    testWidgets('die Schwelle laesst sich am Regler einstellen', (
      tester,
    ) async {
      final speicher = await zeigeBogen(
        tester,
        einstellungen: <String, dynamic>{
          'nachrichtPruefModus': 'abZeichen',
          'nachrichtPruefSchwelle': 250,
        },
      );

      expect(schwelle(), findsOneWidget);
      await tester.ensureVisible(find.byType(Slider));
      await tester.drag(find.byType(Slider), const Offset(120, 0));
      await tester.pumpAndSettle();

      final daten = await gespeichert(speicher);
      expect(
        daten['nachrichtPruefSchwelle'],
        isNot(250),
        reason:
            'Der Regler muss seinen Wert speichern - sonst steht die '
            'Schwelle morgen wieder auf 250.',
      );
    });

    testWidgets('Fertig schliesst den Bogen', (tester) async {
      await zeigeBogen(tester);

      await tester.tap(find.text(L10n.tWithoutContext('common.done')));
      await tester.pumpAndSettle();

      expect(
        find.text(L10n.tWithoutContext('chat.nachrichtPruefBogen')),
        findsNothing,
        reason: 'Nach "Fertig" muss der Bogen weg sein.',
      );
    });
  });

  group('Der Pruef-Dialog', () {
    testWidgets('Zurueck schickt die Nachricht nicht raus', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [localStorageProvider.overrideWithValue(TestSpeicher())],
          child: const MaterialApp(home: _Host()),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('Dialog oeffnen'));
      await tester.pumpAndSettle();

      // Die Nachricht steht im Dialog - sonst beantwortet der Nutzer
      // eine Frage zu einem Text, den er nicht sieht.
      expect(find.text('hallo du'), findsOneWidget);
      expect(find.byType(NachrichtPruefDialog), findsOneWidget);

      await tester.tap(
        find.text(L10n.tWithoutContext('chat.nachrichtPruefZurueck')),
      );
      await tester.pumpAndSettle();

      expect(
        _dialogErgebnis,
        isFalse,
        reason:
            '"Zurück" bedeutet: ich will den Text noch ändern - die '
            'Nachricht geht NICHT raus.',
      );
      expect(find.byType(NachrichtPruefDialog), findsNothing);
    });
  });

  group('Die Modi', () {
    test('die Modus-Werte sind rundum lesbar', () {
      // DER GRUND: Die Modi werden als Text gespeichert und wieder
      // gelesen. Ein Tippfehler in den Werten würde die gespeicherte
      // Prüfung still auf "aus" stellen.
      for (final modus in NachrichtPruefModus.values) {
        expect(NachrichtPruefModusWert.ausWert(modus.wert), modus);
      }
    });
  });
}
