// Die Sprachnachricht im Verlauf: anhören, anhalten, fertig.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/chat/parts/voicemessagestate.dart 43 offene Zeilen -
// den kompletten Weg der Wiedergabe. Die Blase wurde bisher nie bis
// zum Ende durchgespielt: die meisten Stellen (Pause, "zu Ende",
// Einmal-Vermerk, Fehlertext) sind nur im echten Ablauf zu sehen.
//
// DER WEG: Der Audio-Player ist eine Hand-Attrappe - der Test gibt die
// Dauer vor und schiebt die Ereignisse selbst (Position, "zu Ende").
// Nur so lässt sich eine Wiedergabe deterministisch bis zum Ende
// bringen.
//
// WAS HIER GEPRÜFT WIRD:
//   * beim Abspielen zeigt die Blase Pause und die Dauer aus der
//     Datei (nicht nur die Metadaten),
//   * Pause hält an, der zweite Tap setzt fort,
//   * nach dem Ende ist die Nachricht als "angehört" markiert (und die
//     entschlüsselte Datei gelöscht, Audit M-17),
//   * ein zweites Anhören gibt es NICHT (Einmal-Hinweis),
//   * eine nicht abspielbare Datei meldet sich - sie verschwindet
//     nicht still.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/utils/media/sichere_audiodatei.dart';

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
    // DIE AUDIO-SESSION: just_audio aktiviert sie beim Abspielen - ohne
    // Ersatz bleibt der Aufruf am unbeantworteten Kanal hängen und die
    // Wiedergabe käme nie an.
    mockAudioSession();
    mockAufnahme();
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
  ///
  /// AUDIT 15.12.2026: Die Datei wird VERSCHLÜSSELT angelegt
  /// (SichereAudiodatei) - genau wie im Betrieb, wo die Sprachnachricht
  /// nur als Chiffre auf der Platte liegt.
  Future<String> aufnahmeDatei(String name) async {
    final ordner = Directory.systemTemp.createTempSync('thesia_voice_$name');
    final pfad = '${ordner.path}/aufnahme.enc';
    await SichereAudiodatei.schreiben(
      pfad,
      Uint8List.fromList(<int>[1, 2, 3, 4]),
    );
    addTearDown(() {
      try {
        if (ordner.existsSync()) {
          ordner.deleteSync(recursive: true);
        }
      } catch (e) {
        // Der Temp-Ordner wird ohnehin geräumt - das Löschen darf den
        // Test nicht scheitern lassen.
        debugPrint('Der Temp-Ordner blieb liegen: $e');
      }
    });
    return pfad;
  }

  /// Baut den Chat mit EINER Sprachnachricht des Partners.
  Future<ChatTeileAufbau> zeigeStimme(
    WidgetTester tester, {
    required String pfad,
    bool ladefehler = false,
  }) async {
    final chat = chatTeileChat();
    chatTeileNachricht(
      chat.notifier,
      chat.match,
      id: 'stimme_1',
      text: '',
      type: MessageType.voice,
      mediaUrl: pfad,
      durationSeconds: 5,
    );
    return chatTeilePump(
      tester,
      notifier: chat.notifier,
      match: chat.match,
      audioDauer: const Duration(seconds: 2),
      audioLadefehler: ladefehler,
    );
  }

  testWidgets('die Wiedergabe laeuft bis zum Ende und wird vermerkt', (
    tester,
  ) async {
    final pfad = await aufnahmeDatei('lauf');
    final aufbau = await zeigeStimme(tester, pfad: pfad);

    // DER ANFANG: Die Dauer aus den Metadaten (5 s).
    expect(
      find.text('0:05'),
      findsOneWidget,
      reason:
          'Ohne Wiedergabe zählt die Metadaten-Dauer - der Nutzer soll '
          'wissen, wie lang die Nachricht ist.',
    );

    // ABSPIELEN.
    await tester.tap(find.byIcon(Icons.play_arrow));
    await chatTeileEchteZeit(tester);

    expect(tester.takeException(), isNull);
    expect(
      find.byTooltip(L10n.tWithoutContext('intro.review.pause')),
      findsOneWidget,
      reason:
          'Während der Wiedergabe muss der Pause-Knopf da sein - sonst '
          'kann man nicht anhalten.',
    );
    expect(
      find.text('0:02'),
      findsOneWidget,
      reason:
          'Die Dauer kommt jetzt aus der DATEI (2 s) - die Metadaten '
          'fehlen auf alten Geräten, angezeigt wird trotzdem die echte '
          'Länge.',
    );

    // PAUSE.
    await tester.tap(find.byIcon(Icons.pause));
    await chatTeileEchteZeit(tester);
    expect(
      find.byTooltip(L10n.tWithoutContext('intro.review.listen')),
      findsOneWidget,
      reason: 'Nach der Pause heißt der Knopf wieder "Anhören".',
    );

    // WEITER bis zum Ende.
    await tester.tap(find.byIcon(Icons.play_arrow));
    await chatTeileEchteZeit(tester);
    aufbau.audio.letzter.fertig();
    await chatTeileEchteZeit(tester);

    expect(tester.takeException(), isNull);
    expect(
      find.text(L10n.tWithoutContext('chat.voiceListened')),
      findsOneWidget,
      reason:
          'Nach dem Ende ist die Nachricht als angehört markiert - die '
          'entschlüsselte Datei darf nicht mehr liegen (Audit M-17).',
    );
    final existiert = await tester.runAsync(() => File(pfad).exists());
    expect(
      existiert,
      isFalse,
      reason:
          'Die abgespielte Datei wird gelöscht - entschlüsselte Sprache '
          'darf nicht im Temp-Ordner liegen bleiben.',
    );

    // NOCHMAL? Geht nicht - der Hinweis kommt.
    await tester.tap(find.byIcon(Icons.play_arrow));
    await chatTeileEchteZeit(tester);
    expect(
      find.text(L10n.tWithoutContext('chat.voiceOnce')),
      findsOneWidget,
      reason:
          'Die Aufnahme ist einmalig - ein zweites Anhören gibt es nicht, '
          'und der Nutzer erfährt den Grund.',
    );

    await chatTeileAufraeumen(tester);
  });

  testWidgets('eine kaputte Datei meldet sich', (tester) async {
    final pfad = await aufnahmeDatei('kaputt');
    await zeigeStimme(tester, pfad: pfad, ladefehler: true);

    await tester.tap(find.byIcon(Icons.play_arrow));
    await chatTeileEchteZeit(tester);

    expect(tester.takeException(), isNull);
    expect(
      find.text(L10n.tWithoutContext('chat.voiceOnlyOnce')),
      findsOneWidget,
      reason:
          'Eine nicht abspielbare Datei darf nicht still scheitern - der '
          'Nutze muss wissen, dass nichts zu hören war.',
    );
    // Und die Blase zeigt weiter den Anhören-Knopf (kein Schein-Play).
    expect(
      find.byTooltip(L10n.tWithoutContext('intro.review.listen')),
      findsOneWidget,
    );

    await chatTeileAufraeumen(tester);
  });
}
