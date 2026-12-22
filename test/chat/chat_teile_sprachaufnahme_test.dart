// Die Sprachaufnahme im Chat: starten, stoppen, scheitern.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/chat/parts/chatsprache.dart 24 offene Zeilen - die
// Fehler- und Randwege der Aufnahme (Stoppen scheitert, Starten
// scheitert, keine Berechtigung, abgebrochene Aufnahme, gelöschte
// Dateien). Das sind genau die Stellen, an denen der Nutzer sonst
// raten würde, was passiert ist.
//
// DER WEG: Das Aufnahme-Plugin ist ein Ersatz, der auf Knopfdruck
// Fehler wirft oder zögert - nur so sind die Ausnahme-Wege
// deterministisch zu treffen. Für echte Datei-Arbeit (Löschen nach der
// Wiedergabe) werden echte Mini-Dateien angelegt.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Mikrofon-Berechtigung sagt die App klar, dass nichts
//     aufgenommen wird,
//   * ein Fehler beim Starten und beim Stoppen wird gemeldet (freundliche
//     Meldung - der Rohfehler geht ins interne appLog, Sicherheits-Runde),
//   * eine gescheiterte Pause wird verschwiegen, die Aufnahme läuft
//     weiter,
//   * die Pegel laufen mit und die Aufnahme stoppt nach fünf Minuten
//     VON SELBST (Obergrenze),
//   * eine verworfene Aufnahme wird gelöscht und nicht gesendet,
//   * eine Aufnahme, die der Nutzer beim Anhören loswird, verschwindet
//     auch dann, wenn der Chat inzwischen weg ist,
//   * die empfangene Datei wird beim Verlassen des Chats gelöscht
//     (Audit M-17),
//   * ein Start, der zu spät fertig wird, baut sauber ab, wenn der
//     Nutzer inzwischen gegangen ist.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/message.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'chat_teile_hilfen.dart';

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
    mockAudioSession();
    mockZeitzone();
    server = FakeSupabaseServer(userId: 'ich');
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
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
    chatTeileMoodClient = supabase.SupabaseClient(
      'https://example.supabase.co',
      'test-key',
    );
  });

  tearDown(() async {
    await chatTeileMoodClient.dispose();
    chatTeileMoodClient = supabase.SupabaseClient(
      'https://example.supabase.co',
      'test-key',
    );
  });

  setUp(() {
    server.rpcAntworten.clear();
  });

  /// Legt eine echte Aufnahme-Datei an (gelöscht wird sie wirklich).
  String aufnahmeDatei(String name) {
    final ordner = Directory.systemTemp.createTempSync('thesia_rec_$name');
    final pfad = '${ordner.path}/aufnahme.m4a';
    File(pfad).writeAsBytesSync(<int>[1, 2, 3, 4]);
    addTearDown(() {
      try {
        if (ordner.existsSync()) {
          ordner.deleteSync(recursive: true);
        }
      } catch (e) {
        // Der Temp-Ordner wird ohnehin geräumt.
        debugPrint('Der Temp-Ordner blieb liegen: $e');
      }
    });
    return pfad;
  }

  /// Baut den Chat (die Offenlegung des Mikrofons ist bereits erledigt).
  Future<ChatTeileAufbau> zeigeChat(WidgetTester tester) async {
    final chat = chatTeileChat(anzahl: 1);
    return chatTeilePump(
      tester,
      notifier: chat.notifier,
      match: chat.match,
      settings: <String, dynamic>{'micDisclosureAccepted': true},
    );
  }

  /// Tippt das Mikrofon an und wartet, bis die Aufnahme läuft.
  Future<void> aufnahmeStarten(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.add_circle_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.mic));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Zeigt das Aufnahme-Panel (startet also wirklich).
  Future<void> panelSichtbar(WidgetTester tester) async {
    await aufnahmeStarten(tester);
    expect(
      find.text(L10n.tWithoutContext('intro.recordingState')),
      findsOneWidget,
      reason: 'Die Aufnahme muss am Panel sichtbar laufen.',
    );
  }

  group('Die Aufnahme, die nicht startet', () {
    testWidgets('ohne Mikrofon sagt die App klar Bescheid', (tester) async {
      // KEINE BERECHTIGUNG: Das Plugin verweigert.
      mockAufnahme(erlaubt: false);
      addTearDown(() => mockAufnahme());

      await zeigeChat(tester);
      await aufnahmeStarten(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('intro.micDenied')),
        findsOneWidget,
        reason:
            'Ohne Mikrofon darf nichts aufgenommen werden - und der Nutzer '
            'muss den Grund sehen, sonst glaubt er, die Aufnahme sei kaputt.',
      );
      expect(
        find.text(L10n.tWithoutContext('intro.recordingState')),
        findsNothing,
        reason: 'Ohne Berechtigung läuft KEINE Aufnahme.',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('ein Fehler beim Starten wird gemeldet', (tester) async {
      final protokoll = <String>[];
      mockAufnahmeSonder(startWirft: true, protokoll: protokoll);
      addTearDown(() => mockAufnahme());

      await zeigeChat(tester);
      await aufnahmeStarten(tester);
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      // Der Rohfehler ("Start kaputt") steht nicht mehr im Text - er geht
      // ins interne appLog (Sicherheits-Runde). Geprüft wird der
      // Schlüssel 'chat.voiceStartFailed': DER FEHLER IST SICHTBAR.
      expect(
        find.text(L10n.tWithoutContext('chat.voiceStartFailed')),
        findsOneWidget,
        reason:
            'Ein Fehler beim Starten muss gemeldet werden - sonst wirkt '
            'der Knopf tot.',
      );
      expect(
        find.textContaining('Start kaputt'),
        findsNothing,
        reason: 'Der Rohfehler gehört nicht auf den Bildschirm (appLog).',
      );
      expect(protokoll, contains('start'));

      await chatTeileAufraeumen(tester);
    });
  });

  group('Die laufende Aufnahme', () {
    testWidgets('ein Fehler beim Stoppen wird gemeldet', (tester) async {
      final pfad = aufnahmeDatei('stopfehler');
      mockAufnahmeSonder(stopWirft: true, dateiBeimStoppen: pfad);
      addTearDown(() => mockAufnahme());

      await zeigeChat(tester);
      await panelSichtbar(tester);
      await tester.pump(const Duration(seconds: 2));

      await tester.tap(find.text(L10n.tWithoutContext('intro.stopListen')));
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      // Wenn das Stoppen scheitert, ist die Aufnahme weg - der Nutzer
      // muss das erfahren. Der Rohfehler ("Stop kaputt") geht ins
      // interne appLog (Sicherheits-Runde); geprüft wird der Schlüssel
      // 'chat.voiceRecordFailed': DER FEHLER IST SICHTBAR.
      expect(
        find.text(L10n.tWithoutContext('chat.voiceRecordFailed')),
        findsOneWidget,
        reason:
            'Wenn das Stoppen scheitert, ist die Aufnahme weg - der Nutzer '
            'muss das erfahren.',
      );
      expect(
        find.textContaining('Stop kaputt'),
        findsNothing,
        reason: 'Der Rohfehler gehört nicht auf den Bildschirm (appLog).',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('eine gescheiterte Pause wird verschwiegen', (tester) async {
      mockAufnahmeSonder(pauseWirft: true);
      addTearDown(() => mockAufnahme());

      await zeigeChat(tester);
      await panelSichtbar(tester);

      await tester.tap(find.text(L10n.tWithoutContext('intro.pause')));
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      // Die Aufnahme läuft weiter - kein halber Zustand, keine Meldung.
      expect(
        find.text(L10n.tWithoutContext('intro.recordingState')),
        findsOneWidget,
        reason:
            'Eine Pause, die nicht klappt, darf die Aufnahme nicht '
            'abbrechen - sie läuft dann einfach weiter.',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('die Pegel laufen mit und die Zeit zaehlt', (tester) async {
      mockAufnahme();
      addTearDown(() => mockAufnahme());

      await zeigeChat(tester);
      await panelSichtbar(tester);

      // Fünf Sekunden: die Pegel-Timer (100 ms) feuern fleissig und
      // laufen aus dem Pegelfenster (24 Balken) - genau das sorgt
      // dafür, dass die Balken eine LEISTE zeigen und nicht wachsen.
      await tester.pump(const Duration(seconds: 5));

      expect(tester.takeException(), isNull);
      expect(
        find.text('0:05'),
        findsOneWidget,
        reason: 'Die aufgelaufene Zeit steht am Panel.',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('nach fuenf Minuten stoppt die Aufnahme von selbst', (
      tester,
    ) async {
      final pfad = aufnahmeDatei('auszeit');
      mockAufnahme(dateiBeimStoppen: pfad);

      await zeigeChat(tester);
      await panelSichtbar(tester);

      // DIE OBERGRENZE (300 s): Danach stoppt die Aufnahme ohne Zutun -
      // niemand nimmt endlos auf.
      await tester.pump(const Duration(seconds: 301));
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('intro.review.title')),
        findsOneWidget,
        reason:
            'Nach der Obergrenze hört die Aufnahme von selbst auf und '
            'kommt zum Anhören - der Nutzer kann sie dann senden.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Die fertige Aufnahme', () {
    testWidgets('verworfen wird sie geloescht und nicht gesendet', (
      tester,
    ) async {
      final pfad = aufnahmeDatei('verworfen');
      mockAufnahme(dateiBeimStoppen: pfad);
      addTearDown(() => mockAufnahme());

      final aufbau = await zeigeChat(tester);
      await panelSichtbar(tester);
      await tester.pump(const Duration(seconds: 2));

      await tester.tap(find.text(L10n.tWithoutContext('intro.stopListen')));
      await chatTeileEchteZeit(tester);

      // DAS ANHÖREN: erst danach wird gesendet (oder eben nicht).
      expect(find.byType(BottomSheet), findsOneWidget);

      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('intro.review.discard')),
      );
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('intro.review.discard')));
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      final existiert = await tester.runAsync(() => File(pfad).exists());
      expect(
        existiert,
        isFalse,
        reason: 'Die verworfene Aufnahme muss gelöscht werden.',
      );
      expect(
        aufbau.notifier
            .messagesFor(aufbau.match.id)
            .where((m) => m.type == MessageType.voice),
        isEmpty,
        reason: 'Eine verworfene Aufnahme darf nicht gesendet werden.',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('verschwindet auch, wenn der Chat weg ist', (tester) async {
      // DER FALL (Zeile 294): Die Aufnahme ist fertig, der Nutzer hört
      // sie an - aber der Chat ist inzwischen aufgelöst. Dann darf die
      // Datei nicht liegen bleiben und nichts gesendet werden.
      final pfad = aufnahmeDatei('weg');
      mockAufnahme(dateiBeimStoppen: pfad);
      addTearDown(() => mockAufnahme());

      final aufbau = await zeigeChat(tester);
      await panelSichtbar(tester);
      await tester.pump(const Duration(seconds: 2));

      // Der Funke wird aufgelöst (z. B. von der Gegenseite).
      aufbau.notifier.dissolveMatch(aufbau.match.id);

      await tester.tap(find.text(L10n.tWithoutContext('intro.stopListen')));
      await chatTeileEchteZeit(tester);

      expect(
        find.text(L10n.tWithoutContext('intro.review.title')),
        findsOneWidget,
        reason: 'Das Anhören-Blatt steht auch ohne noch vorhandenen Chat.',
      );

      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('intro.review.send')),
      );
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('intro.review.send')));
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      final existiert = await tester.runAsync(() => File(pfad).exists());
      expect(
        existiert,
        isFalse,
        reason:
            'Ohne Chat gibt es nichts zu senden - die Datei wird '
            'trotzdem gelöscht.',
      );
      expect(
        aufbau.notifier
            .messagesFor(aufbau.match.id)
            .where((m) => m.type == MessageType.voice),
        isEmpty,
        reason: 'Ohne Match kann keine Nachricht gesendet werden.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Empfangene Sprachdateien', () {
    testWidgets('werden beim Verlassen des Chats geloescht', (tester) async {
      final aufbau = await zeigeChat(tester);

      // DER PARTNER schickt eine Sprachnachricht (über den Kanal).
      aufbau.p2p.empfangeBinaer(
        Uint8List.fromList(<int>[1, 2, 3, 4]),
        contentType: 'audio/m4a',
        metadata: <String, dynamic>{'durationSeconds': 3},
      );
      await chatTeileEchteZeit(tester);

      final stimmen = aufbau.notifier
          .messagesFor(aufbau.match.id)
          .where((m) => m.type == MessageType.voice)
          .toList();
      expect(stimmen, hasLength(1));
      final pfad = stimmen.first.mediaUrl!;
      final liegt = await tester.runAsync(() => File(pfad).exists());
      expect(
        liegt,
        isTrue,
        reason: 'Die empfangene Datei liegt zum Anhören im Temp-Ordner.',
      );

      // VERLASSEN: die Datei wird gelöscht (Audit M-17).
      await chatTeileAufraeumen(tester);
      final weg = await tester.runAsync(() => File(pfad).exists());
      expect(
        weg,
        isFalse,
        reason:
            'Entschlüsselte Sprache darf nach dem Verlassen nicht im '
            'Temp-Ordner liegen bleiben.',
      );
    });
  });

  group('Der Start, der zu spaet fertig wird', () {
    testWidgets('baut sauber ab, wenn der Nutzer gegangen ist', (tester) async {
      final protokoll = <String>[];
      mockAufnahmeSonder(
        startMitVerzoegerung: true,
        dateiBeimStoppen: aufnahmeDatei('spaet'),
        protokoll: protokoll,
      );
      addTearDown(() => mockAufnahme());

      await zeigeChat(tester);
      // EIN PUMP GENÜGT: Die Kette bleibt am zögerlichen Start hängen
      // (echte hunderte Millisekunden am Gerät) - die Wartezeit des
      // Standard-Aufbaus würde den Start hier schon fertig lassen.
      await tester.tap(find.byIcon(Icons.add_circle_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.mic));
      await tester.pump();
      // SOFORT WEG: Der Nutzer drückt zurück, während das Plugin noch
      // startet.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      expect(
        protokoll,
        contains('start'),
        reason: 'Der Start war unterwegs, als der Nutzer ging.',
      );
      expect(
        protokoll,
        contains('stop'),
        reason:
            'Der abgebrochene Start muss die Aufnahme wieder stoppen - '
            'sonst läuft das Mikrofon im Hintergrund weiter.',
      );
    });
  });

  group('Die Aufnahme ohne Bildschirm', () {
    testWidgets('wird geloescht, wenn der Nutzer beim Stoppen geht', (
      tester,
    ) async {
      // DER FALL (Zeile 275): Das Stoppen läuft, die Datei wird geprüft
      // - und inzwischen ist der Bildschirm weg. Dann darf die Datei
      // nicht liegen bleiben.
      final pfad = aufnahmeDatei('wegbeimstoppen');
      final protokoll = <String>[];
      mockAufnahmeSonder(
        dateiBeimStoppen: pfad,
        stopMitVerzoegerung: true,
        protokoll: protokoll,
      );
      addTearDown(() => mockAufnahme());

      await zeigeChat(tester);
      await panelSichtbar(tester);
      await tester.pump(const Duration(seconds: 2));

      await tester.tap(find.text(L10n.tWithoutContext('intro.stopListen')));
      // DIE KETTE BRAUCHT ECHTE UMDREHUNGEN: Der Sprung über die
      // Abo-Kündigung hängt an der echten Ereignisschleife (fake
      // Pumping allein bringt sie nicht voran). Erst wenn das Plugin
      // das Stoppen übernommen hat (es zögert hier bewusst 200 ms),
      // darf der Bildschirm weg - sonst kehrt die Kette an der
      // Mounted-Prüfung um und räumt nichts auf.
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump();
      }
      // DER NUTZER GEHT: Der Bildschirm ist weg, während das Plugin
      // noch stoppt (das dauert real einige hundert Millisekunden).
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      await chatTeileEchteZeit(tester);
      await tester.pump(const Duration(milliseconds: 100));
      final existiert = await tester.runAsync(() => File(pfad).exists());
      expect(
        existiert,
        isFalse,
        reason:
            'Auch ohne noch sichtbaren Bildschirm wird die Aufnahme '
            'gelöscht - entschlüsselte Reste dürfen nicht bleiben.',
      );
    });
  });
}
