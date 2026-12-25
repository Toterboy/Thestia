// Die offenen Wege des Vorstellungs-Editors (Text + Audio).
//
// ANLASS: Die Coverage-Messung zeigte für
// lib/widgets/profile/intro_editor.dart offene Zeilen - vor allem die
// Fehler- und Abbruchwege rund um die Aufnahme. Genau dort gehen
// Aufnahmen verloren oder bleiben als stille Dateien liegen.
//
// DER WEG: Der Editor wird allein aufgebaut (ohne Profil-Bildschirm).
// Das Aufnahme-Plugin ist eine Attrappe, die per Hand gesteuert wird -
// sie kann langsam antworten, nichts liefern oder Fehler werfen. So
// sind die Wege "Nutzer geht mitten in der Aufnahme weg" und "das
// Plugin streikt" überhaupt erst erreichbar.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Start der Aufnahme kann fehlschlagen (der Nutzer landet
//     wieder im Ruhezustand),
//   * geht der Nutzer während des Starts weg, wird die angefangene
//     Aufnahme gestoppt und die Datei aufgeräumt,
//   * Pause kann fehlschlagen, ohne den Editor zu zerstören,
//   * nach fünf Minuten stoppt die Aufnahme von selbst,
//   * stoppen ohne Datei endet ohne Meldung im Ruhezustand,
//   * eine stille Aufnahme wird verworfen und nachgefragt -
//     "Abbrechen" lässt es dabei bewenden, "Aufnehmen" startet neu,
//   * der Abbruch einer laufenden Aufnahme räumt die Datei auf (auch
//     wenn das Plugin dabei streikt),
//   * eine gespeicherte Aufnahme lässt sich behalten oder entfernen -
//     ein Fehler beim Löschen verschwindet nicht still,
//   * die Frage-Chips helfen beim Formulieren.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/server/supabase_storage_service.dart';
import 'package:thestia/widgets/profile/intro_editor.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Bildschirm-Kanal des Aufnahme-Plugins (wie bei mockAufnahme).
const MethodChannel _kanal = MethodChannel('com.llfbandit.record/messages');

/// Der Speicher-Dienst als Attrappe - er merkt sich seine Aufrufe.
class _FakeSpeicher extends SupabaseStorageService {
  _FakeSpeicher() : super(supabase.Supabase.instance.client);

  /// Wie oft wurde hochgeladen?
  int uploads = 0;

  /// Wie oft wurde gelöscht?
  int loeschungen = 0;

  /// Soll das Hochladen fehlschlagen?
  bool uploadWirft = false;

  /// Soll das Löschen fehlschlagen?
  bool loeschenWirft = false;

  @override
  Future<String> uploadIntroAudio(List<int> data) async {
    if (uploadWirft) throw Exception('Speicher voll');
    uploads++;
    return 'hochgeladen/intro.m4a';
  }

  @override
  Future<void> deleteIntroAudio() async {
    if (loeschenWirft) throw Exception('Kein Zugriff');
    loeschungen++;
  }
}

/// Die Aufnahme-Attrappe mit Sonderwegen.
///
/// Sie bildet mockAufnahme nach - kann aber zusätzlich langsam
/// antworten ([startWartet]), Fehler werfen ([startWirft],
/// [pauseWirft], [stopWirft]) oder gar nichts liefern
/// ([stopLiefertNull]). Jeder Kanal-Aufruf landet in [aufrufe].
void mockAufnahmeSpezial({
  bool erlaubt = true,
  String? dateiBeimStoppen,
  double amplitude = -20,
  bool startWirft = false,
  Completer<void>? startWartet,
  bool pauseWirft = false,
  bool stopWirft = false,
  bool stopLiefertNull = false,
  List<String>? aufrufe,
}) {
  var laeuft = false;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_kanal, (anfrage) async {
        aufrufe?.add(anfrage.method);
        switch (anfrage.method) {
          case 'hasPermission':
            return erlaubt;
          case 'create':
            _mockeEreignisse(anfrage.arguments);
            return null;
          case 'isRecording':
            return laeuft;
          case 'isPaused':
            return false;
          case 'isEncoderSupported':
            return true;
          case 'getAmplitude':
            return <String, dynamic>{'current': amplitude, 'max': -10.0};
          case 'start':
            if (startWirft) {
              throw PlatformException(code: 'record', message: 'kein Mikro');
            }
            if (startWartet != null) {
              await startWartet.future;
            }
            laeuft = true;
            return null;
          case 'resume':
            return null;
          case 'pause':
            if (pauseWirft) {
              throw PlatformException(code: 'record', message: 'gesperrt');
            }
            return null;
          case 'cancel':
          case 'dispose':
            laeuft = false;
            return null;
          case 'stop':
            laeuft = false;
            if (stopWirft) {
              throw PlatformException(code: 'record', message: 'kaputt');
            }
            if (stopLiefertNull) return null;
            return dateiBeimStoppen ??
                '${Directory.systemTemp.path}/thestia_test_aufnahme.m4a';
        }
        return null;
      });
}

/// Der Ereignis-Kanal des Aufnahme-Plugins (pro Aufnahme eine ID).
void _mockeEreignisse(Object? argumente) {
  if (argumente is! Map) return;
  final id = argumente['recorderId'];
  if (id is! String || id.isEmpty) return;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler('com.llfbandit.record/events/$id', (
        nachricht,
      ) async {
        final aufruf = const StandardMethodCodec().decodeMethodCall(nachricht);
        if (aufruf.method == 'listen' || aufruf.method == 'cancel') {
          return const StandardMethodCodec().encodeSuccessEnvelope(null);
        }
        return null;
      });
}

void main() {
  late _FakeSpeicher speicher;
  late List<String> aufnahmeDateien;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    final server = FakeSupabaseServer(userId: 'ich');
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
    // DIE AUFNAHMEDATEIEN: echtes Datei-Arbeit muss VOR den Tests
    // passieren - im Test-Bereich läuft die Datei-Arbeit nur begrenzt.
    final ordner = await Directory.systemTemp.createTemp('thesia_intro_rest');
    aufnahmeDateien = <String>[];
    for (var i = 0; i < 7; i++) {
      final datei = File('${ordner.path}/aufnahme-$i.m4a');
      datei.writeAsBytesSync(<int>[1, 2, 3, 4, 5]);
      aufnahmeDateien.add(datei.path);
    }
  });

  setUp(() {
    speicher = _FakeSpeicher();
    mockAufnahme();
    mockAudioPlayer();
  });

  /// Baut den Editor und meldet jede Änderung.
  Future<void> baueEditor(
    WidgetTester tester, {
    void Function(String text, String? pfad)? onChanged,
    String? initialAudioPath,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [supabaseStorageServiceProvider.overrideWithValue(speicher)],
        child: MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: SingleChildScrollView(
              child: IntroEditor(
                initialText: 'Hallo, ich bin Lena.',
                initialAudioPath: initialAudioPath,
                required: true,
                onChanged: onChanged ?? (text, pfad) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Tippt auf einen Knopf (er kann unterhalb der Falz liegen).
  Future<void> knopfTippen(WidgetTester tester, String text) async {
    final knopf = find.text(text);
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Tippt auf einen Knopf mit Symbol/Tooltip (sichtbar gemacht).
  Future<void> symbolTippen(WidgetTester tester, String tooltip) async {
    final knopf = find.byTooltip(tooltip);
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Startet eine Aufnahme und lässt [sekunden] vergehen.
  ///
  /// Kleine Zeitschritte: das Plugin fragt den Pegel zehnmal je
  /// Sekunde ab - ein großer Sprung ließe die Messungen aus, und die
  /// App hielte jede Aufnahme für "still".
  Future<void> aufnehmen(WidgetTester tester, {int sekunden = 1}) async {
    await knopfTippen(tester, L10n.tWithoutContext('intro.record'));
    await tester.pump(const Duration(milliseconds: 200));
    for (var i = 0; i < sekunden * 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// Beendet die laufende Aufnahme und wartet auf die Datei-Arbeit.
  Future<void> stoppen(WidgetTester tester) async {
    await knopfTippen(tester, L10n.tWithoutContext('intro.stopListen'));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Wartet, bis [finder] erscheint (BEFUND 20.12.2026: feste Wartezeiten
  /// sind unter Last zu kurz - der Test soll auf den WERT warten, nicht
  /// auf eine Schleifenzahl). Kleine reale Schritte für die Datei-Arbeit
  /// im Hintergrund, mit Obergrenze gegen das Endloswarten.
  Future<void> warteAuf(
    WidgetTester tester,
    Finder finder, {
    int versuche = 100,
  }) async {
    for (var i = 0; i < versuche; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Wie [warteAuf], nur wartet dieser Helfer auf das VERSCHWINDEN.
  Future<void> warteBisWeg(
    WidgetTester tester,
    Finder finder, {
    int versuche = 100,
  }) async {
    for (var i = 0; i < versuche; i++) {
      if (finder.evaluate().isEmpty) return;
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('Der Start der Aufnahme', () {
    testWidgets('ein Fehler landet wieder im Ruhezustand', (tester) async {
      mockAufnahmeSpezial(startWirft: true);
      await baueEditor(tester);

      await knopfTippen(tester, L10n.tWithoutContext('intro.record'));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('intro.recordingState')),
        findsNothing,
        reason:
            'Nach einem Fehlstart darf keine Aufnahme laufen - '
            'sonst glaubt der Nutzer, es würde aufgenommen.',
      );
      expect(
        find.text(L10n.tWithoutContext('intro.record')),
        findsOneWidget,
        reason:
            'Der Nutzer steht wieder am Anfang und kann es '
            'erneut versuchen.',
      );
    });

    testWidgets('beim Weggehen wird die angefangene Aufnahme gestoppt', (
      tester,
    ) async {
      final aufrufe = <String>[];
      final startWartet = Completer<void>();
      var stopZaehler = 0;
      // Der Ersatz meldet "läuft nicht" - damit stoppt NUR der
      // Abbruch des Starts (und nicht zusätzlich der Aufräum-Lauf
      // des Editors).
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_kanal, (anfrage) async {
            aufrufe.add(anfrage.method);
            switch (anfrage.method) {
              case 'create':
                _mockeEreignisse(anfrage.arguments);
                return null;
              case 'hasPermission':
                return true;
              case 'isRecording':
                return false;
              case 'isPaused':
                return false;
              case 'isEncoderSupported':
                return true;
              case 'getAmplitude':
                return <String, dynamic>{'current': -20.0, 'max': -10.0};
              case 'start':
                await startWartet.future;
                return null;
              case 'stop':
                stopZaehler++;
                return null;
            }
            return null;
          });
      await baueEditor(tester);

      await knopfTippen(tester, L10n.tWithoutContext('intro.record'));
      // Der Start wartet noch - der Nutzer geht weg.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      startWartet.complete();
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
        });
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        stopZaehler,
        1,
        reason:
            'Eine angefangene Aufnahme muss gestoppt werden, wenn '
            'der Nutzer weggeht - sonst bleibt das Mikro offen.',
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Die Aufnahme-Laufzeit', () {
    testWidgets('nach fünf Minuten stoppt die Aufnahme von selbst', (
      tester,
    ) async {
      await baueEditor(tester);
      await aufnehmen(tester, sekunden: 1);

      // Fünf Minuten in Sekunden-Schritten (der Zähler läuft je
      // Sekunde einmal).
      for (var i = 0; i < 300; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
        });
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        find.text(L10n.tWithoutContext('intro.review.title')),
        findsOneWidget,
        reason:
            'Die Höchstdauer von fünf Minuten muss die Aufnahme '
            'beenden - sonst wächst eine Vorstellung ins Endlose.',
      );
    });

    testWidgets('Stoppen ohne Datei endet im Ruhezustand', (tester) async {
      mockAufnahmeSpezial(stopLiefertNull: true);
      await baueEditor(tester);

      await aufnehmen(tester, sekunden: 1);
      await stoppen(tester);

      expect(
        find.text(L10n.tWithoutContext('intro.review.title')),
        findsNothing,
        reason:
            'Ohne Datei gibt es nichts anzuhören - das Prüf-Blatt '
            'darf nicht aufgehen.',
      );
      expect(
        find.text(L10n.tWithoutContext('intro.record')),
        findsOneWidget,
        reason: 'Der Nutzer kann sofort neu aufnehmen.',
      );
    });

    testWidgets('Pause kann fehlschlagen, ohne Schaden', (tester) async {
      mockAufnahmeSpezial(pauseWirft: true);
      await baueEditor(tester);

      await aufnehmen(tester, sekunden: 1);
      await knopfTippen(tester, L10n.tWithoutContext('intro.pause'));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('intro.pause')),
        findsOneWidget,
        reason:
            'Ist die Pause fehlgeschlagen, läuft die Aufnahme '
            'weiter - der Knopf zeigt weiter "Pause".',
      );
      expect(
        find.text(L10n.tWithoutContext('intro.recordingState')),
        findsOneWidget,
        reason:
            'Die Aufnahme darf durch einen Pausen-Fehler nicht '
            'verschwinden.',
      );
    });
  });

  group('Das Weggehen während der Aufnahme', () {
    testWidgets('die Datei wird aufgeräumt', (tester) async {
      final pfad = aufnahmeDateien[0];
      final stopWartet = Completer<void>();
      // Das Stoppen antwortet erst später - so ist der Nutzer vorher
      // schon weg.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_kanal, (anfrage) async {
            switch (anfrage.method) {
              case 'create':
                _mockeEreignisse(anfrage.arguments);
                return null;
              case 'hasPermission':
                return true;
              case 'isRecording':
                return true;
              case 'isPaused':
                return false;
              case 'isEncoderSupported':
                return true;
              case 'getAmplitude':
                return <String, dynamic>{'current': -60.0, 'max': -10.0};
              case 'start':
                return null;
              case 'stop':
                await stopWartet.future;
                return pfad;
              case 'cancel':
              case 'dispose':
                return null;
            }
            return null;
          });
      await baueEditor(tester);

      await knopfTippen(tester, L10n.tWithoutContext('intro.record'));
      await tester.pump(const Duration(milliseconds: 300));
      await knopfTippen(tester, L10n.tWithoutContext('intro.stopListen'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      stopWartet.complete();
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
        });
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        File(pfad).existsSync(),
        isFalse,
        reason:
            'Bleibt die Datei liegen, sammelt das Gerät '
            'Aufnahmen des Nutzers - sie müssen weg.',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('die Datei der STILLEN Aufnahme wird aufgeräumt', (
      tester,
    ) async {
      final pfad = aufnahmeDateien[5];
      final stopWartet = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_kanal, (anfrage) async {
            switch (anfrage.method) {
              case 'create':
                _mockeEreignisse(anfrage.arguments);
                return null;
              case 'hasPermission':
                return true;
              case 'isRecording':
                return true;
              case 'isPaused':
                return false;
              case 'isEncoderSupported':
                return true;
              case 'getAmplitude':
                return <String, dynamic>{'current': -60.0, 'max': -10.0};
              case 'start':
                return null;
              case 'stop':
                await stopWartet.future;
                return pfad;
              case 'cancel':
              case 'dispose':
                return null;
            }
            return null;
          });
      await baueEditor(tester);

      await knopfTippen(tester, L10n.tWithoutContext('intro.record'));
      await tester.pump(const Duration(milliseconds: 300));
      await knopfTippen(tester, L10n.tWithoutContext('intro.stopListen'));
      await tester.pump(const Duration(milliseconds: 100));
      // Das Stoppen ist angekommen, die Datei-Arbeit läuft noch -
      // der Nutzer geht in genau dieser Lücke weg.
      stopWartet.complete();
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
        });
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        File(pfad).existsSync(),
        isFalse,
        reason:
            'Auch die stille Aufnahme muss von der Platte '
            'verschwinden - sie war nie brauchbar.',
      );
      expect(
        tester.takeException(),
        isNull,
        reason:
            'Das Weggehen mitten in der Verarbeitung darf nichts '
            'hinterlassen - nicht einmal einen stillen Fehler.',
      );
    });
  });

  group('Die stille Aufnahme', () {
    testWidgets('Abbrechen lässt es dabei bewenden', (tester) async {
      mockAufnahme(amplitude: -60, dateiBeimStoppen: aufnahmeDateien[1]);
      await baueEditor(tester);

      await aufnehmen(tester, sekunden: 2);
      await stoppen(tester);
      // AUF DEN WERT WARTEN (nicht auf feste Wartezeiten): unter Last
      // erscheint der Dialog später, der feste Warteschritt war zu kurz.
      await warteAuf(
        tester,
        find.text(L10n.tWithoutContext('intro.silentTitle')),
      );

      expect(
        find.text(L10n.tWithoutContext('intro.silentTitle')),
        findsOneWidget,
        reason:
            'Eine Aufnahme ohne verständlichen Ton wird '
            'nachgefragt - nicht still gespeichert.',
      );

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pumpAndSettle();
      await warteBisWeg(
        tester,
        find.text(L10n.tWithoutContext('intro.silentTitle')),
      );

      expect(
        find.text(L10n.tWithoutContext('intro.silentTitle')),
        findsNothing,
        reason: 'Nach "Abbrechen" ist die Sache erledigt.',
      );
      expect(speicher.uploads, 0, reason: 'Still wird nichts gespeichert.');
    });

    testWidgets('Aufnehmen startet eine neue Runde', (tester) async {
      mockAufnahme(amplitude: -60, dateiBeimStoppen: aufnahmeDateien[2]);
      await baueEditor(tester);

      await aufnehmen(tester, sekunden: 2);
      await stoppen(tester);
      await warteAuf(
        tester,
        find.text(L10n.tWithoutContext('intro.silentTitle')),
      );
      expect(
        find.text(L10n.tWithoutContext('intro.silentTitle')),
        findsOneWidget,
      );

      await tester.tap(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('intro.record')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('intro.recordingState')),
        findsOneWidget,
        reason:
            'Nach "Aufnehmen" läuft sofort eine neue Aufnahme - '
            'der Nutzer muss nicht zweimal tippen.',
      );
      expect(speicher.uploads, 0);
    });
  });

  group('Die gespeicherte Aufnahme', () {
    testWidgets('behalten heißt: nichts passiert', (tester) async {
      await baueEditor(tester, initialAudioPath: 'ich/intro.m4a');

      expect(
        find.text(L10n.tWithoutContext('intro.savedState')),
        findsOneWidget,
        reason: 'Die gespeicherte Aufnahme wird angezeigt.',
      );

      await symbolTippen(tester, L10n.tWithoutContext('intro.deleteTooltip'));
      await tester.tap(
        find.widgetWithText(
          TextButton,
          L10n.tWithoutContext('intro.discardKeep'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.text(L10n.tWithoutContext('intro.savedState')),
        findsOneWidget,
        reason: 'Nach "Behalten" ist die Aufnahme noch da.',
      );
      expect(
        speicher.loeschungen,
        0,
        reason: 'Am Server wurde nichts gelöscht.',
      );
    });

    testWidgets('ein Fehler beim Löschen verschwindet nicht still', (
      tester,
    ) async {
      speicher.loeschenWirft = true;
      await baueEditor(tester, initialAudioPath: 'ich/intro.m4a');

      await symbolTippen(tester, L10n.tWithoutContext('intro.deleteTooltip'));
      await tester.tap(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('intro.delete')),
      );
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
        });
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('intro.savedState')),
        findsOneWidget,
        reason:
            'Ist das Löschen fehlgeschlagen, ist die Aufnahme '
            'nicht einfach verschwunden - sie bleibt sichtbar, bis '
            'es klappt.',
      );
    });
  });

  group('Der Abbruch und das Hochladen', () {
    testWidgets('Verwerfen räumt die Datei auf', (tester) async {
      mockAufnahme(dateiBeimStoppen: aufnahmeDateien[3]);
      await baueEditor(tester);

      await aufnehmen(tester, sekunden: 1);
      await symbolTippen(tester, L10n.tWithoutContext('intro.discard'));
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('intro.discard'),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
        });
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        find.text(L10n.tWithoutContext('intro.recordingState')),
        findsNothing,
        reason: 'Nach dem Verwerfen läuft keine Aufnahme mehr.',
      );
      expect(
        File(aufnahmeDateien[3]).existsSync(),
        isFalse,
        reason:
            'Die verworfene Aufnahme muss von der Platte '
            'verschwinden.',
      );
    });

    testWidgets('ein Plugin-Fehler beim Verwerfen ändert daran nichts', (
      tester,
    ) async {
      mockAufnahmeSpezial(stopWirft: true);
      await baueEditor(tester);

      await aufnehmen(tester, sekunden: 1);
      await symbolTippen(tester, L10n.tWithoutContext('intro.discard'));
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('intro.discard'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('intro.recordingState')),
        findsNothing,
        reason:
            'Auch wenn das Plugin beim Stoppen streikt, endet der '
            'Abbruch im Ruhezustand - der Nutzer hängt nicht fest.',
      );
    });

    testWidgets('nach dem Anhören kann der Nutzer verwerfen', (tester) async {
      mockAufnahme(dateiBeimStoppen: aufnahmeDateien[6]);
      Object? unerwartet;
      Object? imKoerper;
      await runZonedGuarded(
        () async {
          try {
            await baueEditor(tester);

            await aufnehmen(tester, sekunden: 12);
            await stoppen(tester);
            expect(
              find.text(L10n.tWithoutContext('intro.review.title')),
              findsOneWidget,
              reason:
                  'Die Aufnahme wird erst angehört - erst danach '
                  'entscheidet der Nutzer.',
            );

            await knopfTippen(
              tester,
              L10n.tWithoutContext('intro.review.discard'),
            );
            for (var i = 0; i < 6; i++) {
              await tester.runAsync(() async {
                await Future<void>.delayed(const Duration(milliseconds: 40));
              });
              await tester.pump(const Duration(milliseconds: 100));
            }
          } catch (e) {
            imKoerper = e;
          }
        },
        (fehler, stapel) {
          // Der Test-Ersatz des Players meldet beim Schließen einen
          // offenen Datenstrom - das ist ein Fehler des Ersatzes.
          if (fehler is StateError &&
              fehler.message.contains('cannot close the subject')) {
            return;
          }
          unerwartet = fehler;
        },
      );

      expect(imKoerper, isNull);
      expect(unerwartet, isNull);
      expect(speicher.uploads, 0, reason: 'Wer verwirft, lädt nichts hoch.');
      expect(
        File(aufnahmeDateien[6]).existsSync(),
        isFalse,
        reason:
            'Die verworfene Aufnahme muss von der Platte '
            'verschwinden.',
      );
    });

    testWidgets('ein Fehler beim Hochladen wird gemeldet', (tester) async {
      speicher.uploadWirft = true;
      mockAufnahme(dateiBeimStoppen: aufnahmeDateien[4]);
      Object? unerwartet;
      Object? imKoerper;
      await runZonedGuarded(
        () async {
          // Ein Fehler DARF nicht aus dem Körper laufen - bei
          // runZonedGuarded würde das Future dann nie enden.
          try {
            await baueEditor(tester);
            await aufnehmen(tester, sekunden: 12);
            await stoppen(tester);
            expect(
              find.text(L10n.tWithoutContext('intro.review.title')),
              findsOneWidget,
              reason: 'Erst nach dem Anhören wird übernommen.',
            );
            await knopfTippen(
              tester,
              L10n.tWithoutContext('intro.review.confirm'),
            );
            for (var i = 0; i < 8; i++) {
              await tester.runAsync(() async {
                await Future<void>.delayed(const Duration(milliseconds: 40));
              });
              await tester.pump(const Duration(milliseconds: 100));
            }
          } catch (e) {
            imKoerper = e;
          }
        },
        (fehler, stapel) {
          // Der Test-Ersatz des Players meldet beim Schließen einen
          // offenen Datenstrom - das ist ein Fehler des Ersatzes.
          if (fehler is StateError &&
              fehler.message.contains('cannot close the subject')) {
            return;
          }
          unerwartet = fehler;
        },
      );

      expect(imKoerper, isNull);
      expect(unerwartet, isNull);
      expect(
        find.textContaining(L10n.tWithoutContext('intro.recordFailed')),
        findsOneWidget,
        reason:
            'Wenn das Hochladen scheitert, muss es der Nutzer '
            'erfahren - sonst denkt er, die Vorstellung sei da.',
      );
    });
  });

  group('Die Frage-Chips', () {
    testWidgets('ein Chip hilft beim Formulieren', (tester) async {
      String? gemeldet;
      await baueEditor(tester, onChanged: (text, pfad) => gemeldet = text);

      final chip = find.byType(ActionChip).first;
      final frage = tester.widget<ActionChip>(chip).label as Text;
      await tester.ensureVisible(chip);
      await tester.pump();
      await tester.tap(chip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        gemeldet,
        contains(frage.data!),
        reason:
            'Die angehängte Frage muss auch an den Editor '
            'gemeldet werden - sonst steht sie nicht im gespeicherten '
            'Text.',
      );
    });
  });
}
