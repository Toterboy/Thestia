// Der Eisbrecher im Chat: Vorschlag, Sammlung, Kontext, Funke beenden.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/chat/parts/chateisbrecher.dart 44 offene Zeilen - die
// Knöpfe des Vorschlags-Dialogs, den Weg über die Fragensammlung, den
// Kontext-Eisbrecher bis zum Ende und das Kühlen eines Funkes mit
// seinen beiden Sonderfällen (Serverfehler, bereits gekühlt).
//
// DER WEG: Der Vorschlag kommt nach fünf Minuten Stille - die Testuhr
// wird vorgespult. Die Fragensammlung ist eine Platzhalter-Seite, die
// eine Frage ZURÜCKGIBT (so wie die echte Sammlung). Das Kühlen
// antwortet der Ersatz-Server wahlweise mit Erfolg oder Fehler.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Vorschlag lässt sich ablehnen (ohne Rest),
//   * der Vorschlag lässt sich senden - als GEMEINSAME Eisbrecher-
//     Bubble (mit der Art "icebreaker" auch über das Relay),
//   * die Fragensammlung schickt ihre Frage in den Chat,
//   * der Kontext-Eisbrecher schickt wirklich eine Nachricht,
//   * ein Serverfehler beim Kühlen wird gemeldet (der Funke bleibt),
//   * ein bereits gekühlter Funke gilt als erledigt und führt zur
//     Funken-Liste.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/services/chat/message_envelope.dart';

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
    server.rpcFehler.clear();
    server.fehlerAntworten.clear();
    server.zeilen.clear();
  });

  /// Baut einen frischen Chat (der Vorschlag läuft über die Zeit).
  Future<ChatTeileAufbau> frischerChat(
    WidgetTester tester, {
    bool serverFunke = false,
    List<String> partnerInteressen = const <String>[],
    UserProfile? profil,
  }) async {
    final chat = chatTeileChat(
      serverFunke: serverFunke,
      anzahl: 1,
      partnerInteressen: partnerInteressen,
    );
    return chatTeilePump(
      tester,
      notifier: chat.notifier,
      match: chat.match,
      profil: profil,
    );
  }

  /// Spult die Zeit vor, bis der Vorschlag-Dialog steht.
  Future<void> bisZumVorschlag(WidgetTester tester) async {
    // Der Bootstrap braucht echte Zeit (Hive) - erst dann startet der
    // Fünf-Minuten-Timer. Deshalb abwechselnd echte Zeit geben und die
    // Uhr vorspulen.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(minutes: 1));
      if (find.byType(AlertDialog).evaluate().isNotEmpty) break;
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.text(L10n.tWithoutContext('chat.icebreakerSuggestTitle')),
      findsOneWidget,
      reason: 'Nach fünf Minuten Stille kommt der Vorschlag.',
    );
  }

  group('Der Vorschlag nach fuenf Minuten', () {
    testWidgets('laesst sich ablehnen', (tester) async {
      final aufbau = await frischerChat(tester);
      await bisZumVorschlag(tester);

      await tester.tap(
        find.text(L10n.tWithoutContext('chat.icebreakerSuggestLater')),
      );
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason: '"Später" schließt den Vorschlag ohne Rest.',
      );
      expect(
        aufbau.notifier
            .messagesFor(aufbau.match.id)
            .any((m) => m.type == MessageType.icebreaker),
        isFalse,
        reason: 'Wer ablehnt, bekommt keine Eisbrecher-Nachricht.',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('laesst sich senden - als gemeinsame Bubble', (tester) async {
      final aufbau = await frischerChat(tester);
      await bisZumVorschlag(tester);

      await tester.tap(
        find.text(L10n.tWithoutContext('chat.icebreakerSuggestSend')),
      );
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      // ALS EISBRECHER: die Frage wandert als gemeinsame Bubble mit.
      final eisbrecher = aufbau.notifier
          .messagesFor(aufbau.match.id)
          .where((m) => m.type == MessageType.icebreaker);
      expect(
        eisbrecher,
        hasLength(1),
        reason:
            'Die Frage muss als Eisbrecher-Nachricht in den Chat - beide '
            'Seiten sehen sie in der Mitte.',
      );
      expect(
        eisbrecher.first.text,
        isNotEmpty,
        reason: 'Die gesendete Frage steht in der Nachricht.',
      );
      // ÜBER DAS RELAY: die Art bleibt als "icebreaker" erhalten.
      expect(
        aufbau.relay.gespeichert,
        isNotEmpty,
        reason: 'Die Frage geht E2E verschlüsselt raus.',
      );
      expect(
        aufbau.relay.gespeichert.first.kind,
        'icebreaker',
        reason:
            'Auch über das Relay muss die Art "icebreaker" bleiben - '
            'sonst wird die gemeinsame Bubble zur normalen Nachricht.',
      );
      final draht = parseEnvelope(aufbau.relay.gespeichert.first.text);
      expect(draht.kind, WireKind.icebreaker);

      await chatTeileAufraeumen(tester);
    });
  });

  group('Die Fragensammlung', () {
    testWidgets('schickt die gewaehlte Frage in den Chat', (tester) async {
      // EIN SERVER-FUNKE: nur dann gibt es die Sammlung.
      final aufbau = await frischerChat(tester, serverFunke: true);

      await chatTeileMenue(tester);
      await chatTeileMenuePunkt(tester, 'chat.spiceTooltip');
      // DIE SAMMLUNG (Platzhalter) gibt eine Frage zurück.
      await tester.tap(find.text('Frage waehlen'));
      await tester.pump();
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      final eisbrecher = aufbau.notifier
          .messagesFor(aufbau.match.id)
          .where((m) => m.type == MessageType.icebreaker);
      expect(
        eisbrecher,
        hasLength(1),
        reason:
            'Die gewählte Frage geht als gemeinsame Bubble in den Chat - '
            'sonst bliebe die Auswahl folgenlos.',
      );
      expect(eisbrecher.first.text, 'Welche Farbe magst du?');

      await chatTeileAufraeumen(tester);
    });
  });

  group('Der Kontext-Eisbrecher', () {
    testWidgets('schickt eine Nachricht auf Basis des gemeinsamen Interesses', (
      tester,
    ) async {
      final aufbau = await frischerChat(
        tester,
        partnerInteressen: const <String>['Musik'],
        profil: UserProfile(
          id: 'ich',
          name: 'Lena',
          bio: 'Hallo',
          birthDate: DateTime(1995, 6, 1),
          interests: const <String>['Musik'],
        ),
      );

      await tester.tap(find.textContaining('Gemeinsam:'));
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      // DER TEXT: er nennt das gemeinsame Interesse.
      expect(
        find.textContaining('Musik'),
        findsWidgets,
        reason:
            'Der Vorschlag soll das gemeinsame Interesse nennen - sonst '
            'wirkt er wie ein Blindtext.',
      );
      expect(
        aufbau.notifier
            .messagesFor(aufbau.match.id)
            .any((m) => m.text.contains('Musik')),
        isTrue,
        reason:
            'Der Vorschlag geht als echte Nachricht raus - nicht nur als '
            'Chip auf dem Bildschirm.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Das Kuehlen des Funkens', () {
    /// Öffnet "Funke beenden" und bestätigt das Kühlen.
    Future<void> funkeKuehlen(WidgetTester tester) async {
      await chatTeileMenue(tester);
      await chatTeileMenuePunkt(tester, 'chat.end');
      final knopf = find.text(L10n.tWithoutContext('chat.coolSpark'));
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await chatTeileEchteZeit(tester);
    }

    testWidgets('ein Serverfehler wird gemeldet', (tester) async {
      server.fehlerAntworten['/rest/v1/rpc/cool_match'] = (
        status: 500,
        body: '{"message": "Kuehlen gescheitert"}',
      );
      await frischerChat(tester, serverFunke: true);
      await funkeKuehlen(tester);

      expect(tester.takeException(), isNull);
      // Der Rohfehler des Servers steht nicht mehr im Text - er geht ins
      // interne appLog (Sicherheits-Runde). Geprüft wird der Schlüssel
      // 'chat.coolSparkError': DER FEHLER IST SICHTBAR, sonst glaubt der
      // Nutzer, der Funke sei ruhig gestellt.
      expect(
        find.text(L10n.tWithoutContext('chat.coolSparkError')),
        findsOneWidget,
        reason:
            'Beim Kühlen schiefgegangen? Der Nutzer muss es sehen - die '
            'freundliche Meldung genügt, der Rohfehler bleibt im Log.',
      );
      expect(
        find.textContaining('Kuehlen gescheitert'),
        findsNothing,
        reason: 'Der Rohfehler gehört nicht auf den Bildschirm (appLog).',
      );
      expect(
        find.text('Interessen'),
        findsNothing,
        reason:
            'Nach einem Fehler bleibt der Nutzer im Chat - er soll es '
            'erst noch einmal versuchen können.',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('ein bereits gekuehlter Funke gilt als erledigt', (
      tester,
    ) async {
      // DER SONDERFALL: Der Funke ist schon gekühlt (z. B. von der
      // Liste aus) - das ist KEIN Fehler.
      server.fehlerAntworten['/rest/v1/rpc/cool_match'] = (
        status: 400,
        body: '{"message": "bereits gekuehlt"}',
      );
      await frischerChat(tester, serverFunke: true);
      await funkeKuehlen(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('chat.coolSparkDone')),
        findsOneWidget,
        reason:
            'Ein schon gekühlter Funke ist erledigt - der Nutzer bekommt '
            'die Bestätigung statt einer Fehlermeldung.',
      );
      expect(
        find.text('Interessen'),
        findsOneWidget,
        reason:
            'Der Weg geht weiter zur Funken-Liste - der gekühlte Funke '
            'darf nicht "verschwunden" wirken.',
      );

      await chatTeileAufraeumen(tester);
    });
  });
}
