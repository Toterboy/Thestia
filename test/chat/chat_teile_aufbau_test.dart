// Der Aufbau des Chat-Bildschirms: Wege, Karten, Quiz, Ideen-Rad.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/chat/parts/chatdetailaufbau.dart 31 offene Zeilen -
// Stellen, die nur bei bestimmten Karten und Knöpfen passieren: der
// "Zurück"-Weg mit einem VORHERIGEN Bildschirm, die technische
// Diagnose, der Freunde-Badge, die Vorstellung mit Ton, die eigene
// Eisbrecher-Bubble, der Quiz-Knopf und das Ideen-Rad mit seinem
// Sync-Date-Vorschlag (chateisbrecher 358, 382-391).
//
// DER WEG: Der Bildschirm läuft mit GoRouter (er navigiert!), die
// Server-Anteile kommen vom Ersatz-Server. Das Ideen-Rad dreht echte
// Runden - der Test dreht so lange, bis eine SYNC-Idee fällt (drei
// von dreizehn Feldern), denn nur daraus wird ein Date-Vorschlag.
//
// WAS HIER GEPRÜFT WIRD:
//   * "Zurück" geht zur VORHERIGEN Seite (nicht immer zur Funken-Liste),
//   * die Diagnose zeigt den ICE-Zustand und den letzten Fehler,
//   * der Freunde-Badge schaltet den Funken-Typ um (und meldet es),
//   * die Vorstellung führt zum Profil; mit Ton steht der Titel da,
//   * eine eigene Eisbrecher-Bubble nennt "Du" als Absender,
//   * der Quiz-Knopf öffnet die Prüfung,
//   * das Ideen-Rad schlägt ein Sync-Date vor - mit Zeitvorschlag.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// webrtc_interface kommt als Transitivum über flutter_webrtc - der Test
// braucht nur die ICE-Zustände.
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/dating_hour/sync_date.dart';
import 'package:thestia/widgets/profile/intro_audio_player.dart';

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
    server.rpcAufrufe.clear();
    server.zeilen.clear();
  });

  /// Der Server-Funke, den die Ersatz-RPC liefert.
  void serverFunke({int matchId = 7, String kind = 'spark'}) {
    server.rpcAntworten['list_my_matches_with_state'] = <dynamic>[
      chatTeileServerFunke(matchId: matchId, kind: kind),
    ];
  }

  group('Der Weg zurueck', () {
    testWidgets('geht zur Seite davor', (tester) async {
      // EINE SEITE DARUNTER: der Chat wurde gepusht (nicht als erster
      // Bildschirm geöffnet).
      final chat = chatTeileChat(anzahl: 1);
      await chatTeilePump(
        tester,
        notifier: chat.notifier,
        match: chat.match,
        mitStartSeite: true,
      );

      await tester.tap(find.text('Startseite'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // ZURÜCK: genau auf die Seite davor (v0.9.1).
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.text('Startseite'),
        findsOneWidget,
        reason:
            'Wer den Chat gepusht hat, kommt beim Zurück genau dorthin '
            'zurück - nicht immer auf die Funken-Liste.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Die Verbindungs-Diagnose', () {
    testWidgets('zeigt den ICE-Zustand und den letzten Fehler', (tester) async {
      final chat = chatTeileChat(anzahl: 1);
      final aufbau = await chatTeilePump(
        tester,
        notifier: chat.notifier,
        match: chat.match,
      );
      // DER FEHLER kommt vom gescheiterten Handshake, der ICE-Zustand
      // aus dem WebRTC-Dienst.
      aufbau.p2p
        ..handshakeWirft = true
        ..letzterIce = RTCIceConnectionState.RTCIceConnectionStateChecking;
      await tester.pump(const Duration(seconds: 3));
      await chatTeileEchteZeit(tester);

      // AUFKLAPPEN: die technische Diagnose steht nur offen.
      final hinweis = find.text(L10n.tWithoutContext('chat.relayBannerShort'));
      await tester.ensureVisible(hinweis);
      await tester.pump();
      await tester.tap(hinweis);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('Checking'),
        findsWidgets,
        reason:
            'Der ICE-Zustand muss sichtbar sein - nur so ist zu sehen, '
            'wie weit der Verbindungsaufbau gekommen ist.',
      );
      expect(
        find.textContaining('Handshake gescheitert'),
        findsWidgets,
        reason:
            'Der letzte Fehler steht in der Diagnose - sonst muss man im '
            'Log suchen, woran der Aufbau hängt.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Der Freunde-Badge', () {
    testWidgets('schaltet den Funken-Typ um', (tester) async {
      serverFunke(kind: 'friends');
      final chat = chatTeileChat(serverFunke: true, anzahl: 1);
      await chatTeilePump(tester, notifier: chat.notifier, match: chat.match);
      await chatTeileEchteZeit(tester);

      // DER BADGE: der Funken ist als Freundschaft markiert.
      final badge = find.text(L10n.tWithoutContext('friends.badge'));
      await tester.ensureVisible(badge);
      await tester.pump();
      await tester.tap(badge);
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      expect(
        server.rpcAufrufe.any(
          (a) => a['funktion'] == 'set_match_kind' && a['p_kind'] == 'spark',
        ),
        isTrue,
        reason:
            'Der Umschalter muss den Typ WIRKLICH auf dem Server ändern - '
            'sonst bleibt die Freundschaftsmarkierung für beide Seiten '
            'stehen.',
      );
      expect(
        find.text(L10n.tWithoutContext('friends.toggleHint')),
        findsOneWidget,
        reason: 'Der Nutzer bekommt die Bestätigung für den Wechsel.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Die Vorstellung des Partners', () {
    testWidgets('fuehrt zum Profil', (tester) async {
      final chat = chatTeileChat(vorstellung: 'Ich bin Mira und koche gern');
      await chatTeilePump(tester, notifier: chat.notifier, match: chat.match);

      await tester.tap(find.text('Ich bin Mira und koche gern'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.text('Profil'),
        findsOneWidget,
        reason:
            'Die Vorstellung ist der Einstieg ins Profil - dort steht '
            'alles Weitere.',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('mit Ton zeigt sie den Titel und den Player', (tester) async {
      // OHNE TEXT, ABER MIT TON: dann steht der Titel als Platzhalter.
      // BREITER BILDSCHIRM: die Karte trägt Text UND Player - auf
      // schmalen Geräten liegt der Player gedrängt daneben.
      final chat = chatTeileChat(tonDerVorstellung: '/tmp/intro.m4a');
      await chatTeilePump(
        tester,
        notifier: chat.notifier,
        match: chat.match,
        breite: 600,
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('chat.introTitle')),
        findsOneWidget,
        reason:
            'Ohne Text bleibt der Titel als Anker - die Karte soll nicht '
            'leer wirken.',
      );
      expect(
        find.byType(IntroAudioPlayer),
        findsOneWidget,
        reason:
            'Mit Ton steht der Player in der Karte - die Vorstellung soll '
            'auch im Chat anhörbar sein.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Die eigene Eisbrecher-Bubble', () {
    testWidgets('nennt einen selbst als Absender', (tester) async {
      final chat = chatTeileChat(anzahl: 1);
      chatTeileNachricht(
        chat.notifier,
        chat.match,
        id: 'eis_1',
        text: 'Was war dein schönster Urlaub?',
        type: MessageType.icebreaker,
        senderId: 'ich',
      );
      await chatTeilePump(tester, notifier: chat.notifier, match: chat.match);

      expect(tester.takeException(), isNull);
      expect(
        find.text('Was war dein schönster Urlaub?'),
        findsOneWidget,
        reason: 'Die geteilte Frage steht als Bubble in der Mitte.',
      );
      expect(
        find.text(L10n.tWithoutContext('chat.you')),
        findsOneWidget,
        reason:
            'Auch bei einer eigenen Eisbrecher-Frage steht der Absender '
            '- beide Seiten sollen sehen, wer sie eingebracht hat.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Das Quiz', () {
    testWidgets('der Knopf oeffnet die Pruefung', (tester) async {
      // EIN GESPERRTER SERVER-FUNKE: das Quiz schaltet frei.
      server.rpcAntworten['get_match_quiz_state'] = <String, dynamic>{
        'matchId': 7,
        'partnerId': 'partner-1',
        'createdVia': 'find_match',
        'unlockLevel': 0,
      };
      serverFunke();
      // VIELE NACHRICHTEN: das Quiz-Banner kommt erst nach 50-70.
      final chat = chatTeileChat(serverFunke: true, anzahl: 80);
      await chatTeilePump(tester, notifier: chat.notifier, match: chat.match);
      await chatTeileEchteZeit(tester);

      final knopf = find.text(L10n.tWithoutContext('chat.quizOpen'));
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.text('Quiz'),
        findsOneWidget,
        reason:
            'Der Knopf muss zur Prüfung führen - sonst bleibt der Chat '
            'gesperrt, ohne dass der Nutzer weiß, warum.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Das Ideen-Rad', () {
    testWidgets('schlaegt ein Sync-Date mit Zeitvorschlag vor', (tester) async {
      serverFunke();
      // VIELE NACHRICHTEN: das Rad kommt erst nach 50-70.
      final chat = chatTeileChat(serverFunke: true, anzahl: 80);
      await chatTeilePump(tester, notifier: chat.notifier, match: chat.match);
      await chatTeileEchteZeit(tester);

      await tester.tap(find.text(L10n.tWithoutContext('chat.ideaWheelBtn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AlertDialog), findsOneWidget);

      // DREHEN: Das Rad landet zufällig - dreht so lange, bis eine
      // SYNC-Idee fällt (drei der dreizehn Felder). Nur daraus wird
      // ein Date-Vorschlag.
      final syncTexte = <String>[
        for (final idee in SyncDateIdee.values)
          L10n.tWithoutContext(idee.textKey),
      ];
      var gefunden = false;
      for (var i = 0; i < 40 && !gefunden; i++) {
        final knopf = i == 0
            ? find.text(L10n.tWithoutContext('chat.wheelSpin'))
            : find.text(L10n.tWithoutContext('chat.wheelAgain'));
        await tester.tap(knopf);
        // Der Dreh läuft über abnehmende Zyklen - die Zeit vorspulen.
        for (var k = 0; k < 150; k++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        gefunden = syncTexte.any((t) => find.text(t).evaluate().isNotEmpty);
      }
      expect(
        gefunden,
        isTrue,
        reason:
            'Das Rad muss irgendwann auf einer Sync-Idee landen - sie '
            'sind drei der dreizehn Felder.',
      );

      // SENDEN: der Vorschlag geht als DATE raus (nicht als Text).
      await tester.tap(find.text(L10n.tWithoutContext('chat.wheelSend')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // DIE ZEITWAHL: ein kurzer Zeitvorschlag (heute 20 Uhr).
      await tester.tap(find.text(L10n.tWithoutContext('sync.timeToday')));
      await tester.pump();
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('sync.proposedOwn')),
        findsOneWidget,
        reason:
            'Nach dem Zeitvorschlag bestätigt die App den Vorschlag - '
            'sonst weiß der Nutzer nicht, ob etwas passiert ist.',
      );
      expect(
        server.rpcAufrufe.any((a) => a['funktion'] == 'set_sync_date'),
        isTrue,
        reason:
            'Der Termin wird beim Server hinterlegt - beide Seiten '
            'müssen denselben Vorschlag sehen.',
      );

      await chatTeileAufraeumen(tester);
    });
  });
}
