// Das Senden von Nachrichten: Wege, Zähler, Löschen.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/chat/parts/chatnachrichten.dart 35 offene Zeilen - die
// Stellen NACH dem Tippen auf "Senden" (Transportwege, Zähler,
// Push-Metadaten) und die Lösch-Wege mit ihren Fehlerpfaden. Bisher
// endeten die Tests, bevor die Sendekette durchgelaufen war (die Wege
// warten auf den Server - ohne Ersatz-Dienste laufen sie nie fertig).
//
// DER WEG: P2P- und Relay-Dienst sind Hand-Attrappen - so lässt sich
// jeder der drei Transportwege einzeln stellen (direkt, Relay,
// Warteschlange). Die echte Ereignisschleife bekommt Zeit, damit die
// Sendekette wirklich DURCHLÄUFT.
//
// WAS HIER GEPRÜFT WIRD:
//   * eine gesendete Nachricht erscheint sofort, zählt serverseitig
//     und schickt Push-Metadaten (niemals den Text),
//   * über den direkten Kanal geht sie ohne Umweg,
//   * über das Relay geht die HÜLLE raus (mit der Nachrichten-ID des
//     Senders - sonst geht "für alle löschen" nie durch),
//   * ohne Relay landet sie in der Warteschlange und der Nutzer wird
//     informiert,
//   * "für alle löschen" geht nur bei einem Server-Funke - ein
//     lokaler Kontakt sagt das klar,
//   * ein Fehler beim Löschen wird gemeldet (die Nachricht bleibt),
//   * nicht abrufbare Löschungen stören den Chat nicht,
//   * die Prüfung vor dem Senden schickt nach der Bestätigung
//     wirklich - und der Extra-Knopf dafür ist weg (Betreiber
//     08.12.2026: "Platz fürs Schreibfeld").
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/chat/message_envelope.dart';
import 'package:thestia/widgets/chat/nachricht_ueberdenken.dart';

import '../support/eigene_tastatur_tippen.dart';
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
    server.funktionsAufrufe.clear();
    server.fehlerAntworten.clear();
  });

  /// Baut den Chat und tippt "hi" in die Eingabe.
  Future<ChatTeileAufbau> chatte(
    WidgetTester tester, {
    required bool serverFunke,
    void Function(ChatTeileAufbau aufbau)? einrichten,
  }) async {
    final chat = chatTeileChat(serverFunke: serverFunke, anzahl: 1);
    final aufbau = await chatTeilePump(
      tester,
      notifier: chat.notifier,
      match: chat.match,
    );
    einrichten?.call(aufbau);
    await chatTeileTippeText(tester, 'hi');
    return aufbau;
  }

  /// Tippt den Senden-Knopf und lässt die Sendekette DURCHLAUFEN.
  ///
  /// [fertig] ist das Zeichen, dass die Kette am Ende ist - gewartet
  /// wird darauf, nicht auf die Zeit (Zeit-Flake unter Volllast).
  Future<void> senden(
    WidgetTester tester, {
    required bool Function() fertig,
  }) async {
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
    await chatTeileWarteBis(tester, fertig);
  }

  group('Der Weg der Nachricht', () {
    testWidgets('sie erscheint sofort, zaehlt und kuendigt Push-Metadaten', (
      tester,
    ) async {
      final aufbau = await chatte(tester, serverFunke: true);
      await senden(
        tester,
        fertig: () =>
            server.rpcAufrufe.any(
              (a) => a['funktion'] == 'bump_match_message_count',
            ) &&
            server.funktionsAufrufe.any((f) => f['funktion'] == 'notify-user'),
      );

      expect(tester.takeException(), isNull);
      // SOFORT DA: Die eigene Nachricht steht im Verlauf.
      expect(
        aufbau.notifier.messagesFor(aufbau.match.id).any((m) => m.text == 'hi'),
        isTrue,
        reason:
            'Die eigene Nachricht muss sofort sichtbar sein - sonst '
            'schreibt der Nutzer sie ein zweites Mal.',
      );
      // DER ZÄHLER: genau einmal je Nachrichten-ID auf dem Server.
      expect(
        server.rpcAufrufe.any(
          (a) => a['funktion'] == 'bump_match_message_count',
        ),
        isTrue,
        reason:
            'Die Zahl der Nachrichten muss auf allen Geräten stimmen - '
            'dafür zaehlt der Server.',
      );
      // DAS PUSH: nur Metadaten (niemals der Text).
      final pushes = server.funktionsAufrufe
          .where((f) => f['funktion'] == 'notify-user')
          .toList();
      expect(
        pushes,
        isNotEmpty,
        reason:
            'Der Partner soll informiert werden - ohne Push merkt er die '
            'Nachricht erst beim nächsten Öffnen.',
      );
      expect(
        pushes.first.containsKey('kind'),
        isTrue,
        reason:
            'Das Push traegt nur Metadaten - der Inhalt bleibt E2E im '
            'Chat (Audit H2).',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('ueber den direkten Kanal geht sie ohne Umweg', (tester) async {
      final aufbau = await chatte(
        tester,
        serverFunke: true,
        einrichten: (a) => a.p2p.kanalOffen = true,
      );
      await senden(tester, fertig: () => aufbau.p2p.gesendet.isNotEmpty);

      expect(tester.takeException(), isNull);
      expect(
        aufbau.p2p.gesendet,
        isNotEmpty,
        reason:
            'Bei offenem Kanal geht die Nachricht DIREKT raus - kein '
            'Umweg über den Server.',
      );
      expect(
        aufbau.relay.gespeichert,
        isEmpty,
        reason: 'Über den direkten Kanal wird nichts zwischengespeichert.',
      );
      // Die Hülle trägt Text und Art.
      final draht = parseEnvelope(aufbau.p2p.gesendet.first);
      expect(draht.text, 'hi');
      expect(draht.kind, WireKind.text);

      await chatTeileAufraeumen(tester);
    });

    testWidgets('ueber das Relay geht die Huelle raus', (tester) async {
      final aufbau = await chatte(tester, serverFunke: true);
      await senden(tester, fertig: () => aufbau.p2p.entfernt.isNotEmpty);

      expect(tester.takeException(), isNull);
      expect(
        aufbau.relay.gespeichert,
        isNotEmpty,
        reason:
            'Wenn der direkte Kanal zu ist, speichert das Relay die '
            'Nachricht - der Partner holt sie später ab.',
      );
      // DIE HÜLLE: Die Nachrichten-ID des Senders reist mit - ohne sie
      // ginge "für alle löschen" nie durch und die Nachricht käme bei
      // P2P und Relay doppelt an.
      final gespeichert = aufbau.relay.gespeichert.first;
      final draht = parseEnvelope(gespeichert.text);
      expect(
        draht.fromNewFormat,
        isTrue,
        reason: 'Über das Relay muss die Hülle laufen, nicht der Text.',
      );
      expect(draht.text, 'hi');
      expect(gespeichert.kind, 'text');
      // DOPPEL-SCHUTZ: Der eingereihte Outbox-Eintrag wird entfernt.
      expect(
        aufbau.p2p.entfernt,
        contains(gespeichert.text),
        reason:
            'Nach dem Relay-Erfolg darf die Outbox die Nachricht nicht '
            'noch einmal schicken - sonst kommt sie doppelt an.',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('ein Push-Fehler stoert das Senden nicht', (tester) async {
      // DER SERVER SCHWEIGT auf das Push - die Nachricht darf trotzdem
      // rausgehen (der Push ist nur Metadaten-Hinweis, kein Zustellweg).
      server.fehlerAntworten['/functions/v1/notify-user'] = (
        status: 500,
        body: '{"message": "Push kaputt"}',
      );
      final aufbau = await chatte(tester, serverFunke: true);
      await senden(tester, fertig: () => aufbau.relay.gespeichert.isNotEmpty);

      expect(tester.takeException(), isNull);
      expect(
        aufbau.notifier.messagesFor(aufbau.match.id).any((m) => m.text == 'hi'),
        isTrue,
        reason:
            'Ein Push-Fehler darf das Senden nicht stören - die '
            'Nachricht geht ihren Weg.',
      );
      expect(
        aufbau.relay.gespeichert,
        isNotEmpty,
        reason: 'Die Nachricht ist unterwegs, auch ohne Push.',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('ohne Relay landet sie in der Warteschlange', (tester) async {
      final aufbau = await chatte(
        tester,
        serverFunke: true,
        einrichten: (a) => a.relay.speichernWirft = true,
      );
      await senden(tester, fertig: () => aufbau.p2p.eingereiht.isNotEmpty);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('chat.queuedHint')),
        findsOneWidget,
        reason:
            'Wenn nichts durchgeht, muss der Nutzer wissen, dass die '
            'Nachricht wartet - sonst denkt er, sie sei verloren.',
      );
      expect(
        aufbau.p2p.eingereiht,
        isNotEmpty,
        reason:
            'Die Nachricht wartet in der lokalen Outbox (das erste Mal '
            'bei geschlossenem Kanal, das zweite beim Auslagern).',
      );
      expect(
        aufbau.notifier.messagesFor(aufbau.match.id).any((m) => m.text == 'hi'),
        isTrue,
        reason: 'Auch in der Warteschlange steht die Nachricht im Verlauf.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Das Loeschen fuer alle', () {
    testWidgets('geht nur bei einem Server-Funke', (tester) async {
      // EIN LOKALER KONTAKT (QR): keine Server-Nummer, kein "für alle".
      final chat = chatTeileChat(serverFunke: false, anzahl: 1);
      chatTeileNachricht(
        chat.notifier,
        chat.match,
        id: 'eigen_1',
        text: 'Das war falsch',
        senderId: 'ich',
      );
      await chatTeilePump(tester, notifier: chat.notifier, match: chat.match);

      await tester.longPress(find.text('Das war falsch'));
      await tester.pump();
      await chatTeileWarteAuf(
        tester,
        find.text(L10n.tWithoutContext('chat.deleteForAllAction')),
        was: 'Das Löschen-Menü',
      );
      // Das Blatt blendet noch ein - erst fertig animieren, sonst sitzt
      // der Eintrag noch unterhalb des Randes (BEFUND 20.12.2026).
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(L10n.tWithoutContext('chat.deleteForAllAction')),
      );
      // ZWEI Stufen (BEFUND 20.12.2026): Menü, dann Rückfrage - auf
      // den Dialog warten (das Blatt läuft noch aus), dann bestätigen.
      await chatTeileWarteAuf(
        tester,
        find.byType(AlertDialog),
        was: 'Die Rückfrage',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(L10n.tWithoutContext('chat.deleteForAllAction')),
      );
      await chatTeileWarteAuf(
        tester,
        find.text(L10n.tWithoutContext('chat.deleteForAllNotPossible')),
        was: 'Der Hinweis, warum für alle Löschen nicht geht',
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('chat.deleteForAllNotPossible')),
        findsOneWidget,
        reason:
            'Ohne Server-Funke gibt es kein "fuer alle loeschen" - der '
            'Nutzer muss den Grund sehen.',
      );
      expect(
        chat.notifier
            .messagesFor(chat.match.id)
            .any((m) => m.text == 'Das war falsch'),
        isTrue,
        reason: 'Die Nachricht bleibt stehen - sie wurde ja nicht gelöscht.',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('ein Fehler wird gemeldet und die Nachricht bleibt', (
      tester,
    ) async {
      server.rpcFehler.add('delete_message_for_all');
      final chat = chatTeileChat(serverFunke: true, anzahl: 1);
      chatTeileNachricht(
        chat.notifier,
        chat.match,
        id: 'eigen_2',
        text: 'Das war falsch',
        senderId: 'ich',
      );
      await chatTeilePump(tester, notifier: chat.notifier, match: chat.match);

      await tester.longPress(find.text('Das war falsch'));
      await tester.pump();
      await chatTeileWarteAuf(
        tester,
        find.text(L10n.tWithoutContext('chat.deleteForAllAction')),
        was: 'Das Löschen-Menü',
      );
      // Das Blatt blendet noch ein - erst fertig animieren, sonst sitzt
      // der Eintrag noch unterhalb des Randes (BEFUND 20.12.2026).
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(L10n.tWithoutContext('chat.deleteForAllAction')),
      );
      // ZWEI Stufen (BEFUND 20.12.2026): Menü, dann Rückfrage - auf
      // den Dialog warten (das Blatt läuft noch aus), dann bestätigen.
      await chatTeileWarteAuf(
        tester,
        find.byType(AlertDialog),
        was: 'Die Rückfrage',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(L10n.tWithoutContext('chat.deleteForAllAction')),
      );
      await chatTeileWarteAuf(
        tester,
        find.text(L10n.tWithoutContext('chat.deleteForAllFailed')),
        was: 'Die Fehlermeldung',
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('chat.deleteForAllFailed')),
        findsOneWidget,
        reason:
            'Ein gescheitertes Löschen muss gemeldet werden - sonst glaubt '
            'der Nutzer, die Nachricht sei weg.',
      );
      expect(
        chat.notifier
            .messagesFor(chat.match.id)
            .any((m) => m.text == 'Das war falsch'),
        isTrue,
        reason: 'Ohne Server-Bestätigung bleibt die Nachricht stehen.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Die Loeschungen des Partners', () {
    testWidgets('stoeren den Chat nicht, wenn sie nicht abrufbar sind', (
      tester,
    ) async {
      // DER SERVER SCHWEIGT auf die Abfrage der Löschungen.
      server.rpcFehler.add('list_message_deletions');

      final chat = chatTeileChat(serverFunke: true, anzahl: 1);
      await chatTeilePump(tester, notifier: chat.notifier, match: chat.match);
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      expect(
        chat.notifier.messagesFor(chat.match.id),
        hasLength(1),
        reason:
            'Eine nicht abrufbare Lösch-Liste darf den Verlauf nicht '
            'anfassen - der Chat bleibt vollständig.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Die Nachricht ueberdenken', () {
    testWidgets('der Dialog vor dem Senden schickt nach der Bestaetigung', (
      tester,
    ) async {
      final chat = chatTeileChat(serverFunke: true, anzahl: 1);
      final aufbau = await chatTeilePump(
        tester,
        notifier: chat.notifier,
        match: chat.match,
        settings: <String, dynamic>{'nachrichtPruefModus': 'immer'},
      );
      await chatTeileTippeText(tester, 'hi');

      // BEFUND (08.12.2026, Betreiber): "Nachricht überdenken Knopf
      // weg - Platz fürs Schreibfeld." Der Extra-Knopf ist raus;
      // geprüft wird jetzt nur noch beim Senden (Einstellung im
      // Drei-Punkte-Menü).
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      await chatTeileWarteAuf(
        tester,
        find.byType(NachrichtPruefDialog),
        was: 'Der Prüf-Dialog',
      );

      // DIE DEUTUNG: Ohne sie ist der Senden-Knopf tot. Getippt wird
      // über die EIGENE Tastatur des Dialogs (Audit 4, #6) - readOnly-
      // Felder lassen kein enterText zu.
      await tippeMitEigenerTastatur(
        tester,
        find.byType(NachrichtPruefDialog),
        'freundlich',
      );
      await tester.pump();
      await tester.tap(
        find.text(L10n.tWithoutContext('chat.nachrichtPruefSenden')),
      );
      await chatTeileWarteBis(
        tester,
        () => aufbau.notifier
            .messagesFor(aufbau.match.id)
            .any((m) => m.text == 'hi'),
        was: 'Die gesendete Nachricht',
      );

      expect(tester.takeException(), isNull);
      expect(
        aufbau.notifier.messagesFor(aufbau.match.id).any((m) => m.text == 'hi'),
        isTrue,
        reason:
            'Nach der Bestätigung geht die Nachricht raus - der Dialog '
            'darf sie nicht verschlucken.',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('der Extra-Knopf ist weg', (tester) async {
      final chat = chatTeileChat(serverFunke: true, anzahl: 1);
      await chatTeilePump(
        tester,
        notifier: chat.notifier,
        match: chat.match,
        settings: <String, dynamic>{'nachrichtPruefModus': 'immer'},
      );
      await chatTeileTippeText(tester, 'hi');

      // Platz fürs Schreibfeld: kein Psychologie-Symbol mehr.
      expect(find.byIcon(Icons.psychology), findsNothing);
      expect(find.byIcon(Icons.psychology_alt_outlined), findsNothing);

      await chatTeileAufraeumen(tester);
    });
  });
}
