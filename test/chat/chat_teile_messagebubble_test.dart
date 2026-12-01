// Die Blasen des Chat-Verlaufs: Bilder, Einmal-Bilder, Melden.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/chat/parts/messagebubblestate.dart 49 offene Zeilen und
// für lib/screens/chat/parts/chatbilder.dart 40. Das sind genau die
// Stellen, die man nur sieht, wenn man die Bild-Blasen ANTippt: das
// Einmal-Bild mit seinem Schloss, die verpixelten Bilder mit ihrer
// Warnung, das Vollbild mit seinem Schließen-Knopf und der lange Druck
// mit dem Melde-Weg.
//
// DER WEG: Der Verlauf wird mit Bild-Nachrichten bestückt (echte
// winzige PNGs als Daten-URL), dann wird genau das getippt, was ein
// Nutzer tippt.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein Einmal-Bild zeigt das Schloss, öffnet EINMAL und wird nach
//     dem Ansehen durch den Platzhalter ersetzt,
//   * das Schließen des Einmal-Bildes markiert es als angesehen,
//   * ein normales Bild öffnet im Vollbild und lässt sich schließen,
//   * die Bildunterschrift steht unter dem Bild,
//   * ein verpixeltes Bild fragt nach - und "Abbrechen" lässt es
//     verpixelt,
//   * der lange Druck meldet das Bild (mit den letzten Texten als
//     Kontext für das Team).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/verification/report_models.dart';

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
    // DER ADAPTER: Der Meldungs-Store legt seine Zeilen als
    // UserReport-Objekte ab - ohne den Adapter kann Hive sie nicht
    // schreiben (der Melde-Weg eines Bildes braucht das).
    Hive.registerAdapter(UserReportAdapter());
    mockAufnahme();
    mockAudioPlayer();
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
    server.funktionsAufrufe.clear();
  });

  /// Baut den Chat mit EINER Bild-Nachricht des Partners.
  ///
  /// [verpixelt] lässt den Verpixel-Schutz AN (Einstellung
  /// "blurChatImages"). [text] ist die Bildunterschrift.
  Future<ChatTeileAufbau> zeigeBild(
    WidgetTester tester, {
    String id = 'img_1',
    bool viewOnce = false,
    bool verpixelt = false,
    String text = '',
  }) async {
    final chat = chatTeileChat();
    chatTeileNachricht(
      chat.notifier,
      chat.match,
      id: id,
      text: text,
      type: MessageType.image,
      mediaUrl: chatTeileDatenUrl(),
      viewOnce: viewOnce,
    );
    return chatTeilePump(
      tester,
      notifier: chat.notifier,
      match: chat.match,
      settings: <String, dynamic>{'blurChatImages': verpixelt},
    );
  }

  /// Das Bild im Verlauf (nicht das in einem Dialog).
  Finder bildImVerlauf() => find
      .descendant(of: find.byType(ListView), matching: find.byType(Image))
      .first;

  group('Das Einmal-Bild', () {
    testWidgets('zeigt sein Schloss und wird nach dem Ansehen ersetzt', (
      tester,
    ) async {
      await zeigeBild(tester, id: 'img_einmal_a', viewOnce: true);

      // DAS SCHLOSS: Das Bild ist als "einmalig" markiert - der Nutzer
      // soll wissen, dass es nur EINMAL zu sehen ist.
      expect(
        find.text(L10n.tWithoutContext('chat.viewOnce')),
        findsWidgets,
        reason:
            'Ein Einmal-Bild muss sein Schloss zeigen - sonst wundert man '
            'sich, warum es beim nächsten Mal weg ist.',
      );

      // ÖFFNEN: Der Dialog zeigt das Bild und den Hinweis noch einmal.
      await tester.tap(bildImVerlauf());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(find.byType(Dialog), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('chat.viewOnce')),
        findsWidgets,
        reason: 'Auch im Vollbild bleibt der Einmal-Hinweis sichtbar.',
      );
      expect(
        find.byTooltip(L10n.tWithoutContext('chat.closeImageHint')),
        findsOneWidget,
        reason:
            'Das Einmal-Bild braucht einen sichtbaren Schließen-Knopf - '
            'zurückwischen ist sonst nicht möglich.',
      );

      // SCHLIESSEN: Der Knopf markiert das Bild als angesehen.
      await tester.tap(
        find.byTooltip(L10n.tWithoutContext('chat.closeImageHint')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(Dialog), findsNothing);
      // ERSETZT: Der Platzhalter steht statt des Bildes.
      expect(
        find.text(L10n.tWithoutContext('chat.viewedOnce')),
        findsOneWidget,
        reason:
            'Nach dem Ansehen darf das Einmal-Bild nicht wieder kommen - '
            'sonst wäre es kein Einmal-Bild.',
      );

      await chatTeileAufraeumen(tester);
    });

    testWidgets('laesst sich nicht ein zweites Mal oeffnen', (tester) async {
      await zeigeBild(tester, id: 'img_einmal_b', viewOnce: true);

      await tester.tap(bildImVerlauf());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(
        find.byTooltip(L10n.tWithoutContext('chat.closeImageHint')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Der zweite Tap auf den Platzhalter öffnet KEINEN Dialog mehr.
      await tester.tap(find.text(L10n.tWithoutContext('chat.viewedOnce')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.byType(Dialog),
        findsNothing,
        reason:
            'Wer ein Einmal-Bild gesehen hat, darf es nicht wieder öffnen - '
            'die Einmaligkeit gehört dem Sender.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Das normale Bild', () {
    testWidgets('oeffnet im Vollbild und zeigt die Unterschrift', (
      tester,
    ) async {
      await zeigeBild(tester, id: 'img_normal', text: 'Schau mal!');

      // DIE UNTERSCHRIFT: Das Bild kann einen Text tragen.
      expect(
        find.text('Schau mal!'),
        findsOneWidget,
        reason:
            'Die Bildunterschrift muss unter dem Bild stehen - sonst geht '
            'der Satz zum Bild verloren.',
      );

      // VOLLBILD: Der Tap auf das Bild öffnet es groß.
      await tester.tap(bildImVerlauf());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(Dialog), findsOneWidget);

      // UND ZU: Der Knopf oben rechts schließt (NICHT der Knopf des
      // Verbindungs-Hintes, der auch ein "X" trägt).
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byIcon(Icons.close),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(
        find.byType(Dialog),
        findsNothing,
        reason: 'Nach dem Schließen steht wieder der Verlauf da.',
      );

      await chatTeileAufraeumen(tester);
    });
  });

  group('Der Verpixel-Schutz', () {
    testWidgets('fragt nach und "Abbrechen" laesst es verpixelt', (
      tester,
    ) async {
      // SCHUTZ AN (der Standard): Bilder der Gegenseite sind verpixelt.
      await zeigeBild(tester, id: 'img_blur', verpixelt: true);

      // Der Verpixel-Hinweis steht auf dem Bild.
      expect(
        find.text(L10n.tWithoutContext('chat.blurred')),
        findsOneWidget,
        reason:
            'Ohne Hinweis wüsste der Nutzer nicht, warum das Bild unscharf '
            'ist - und wie er es scharf bekommt.',
      );

      // TIPPEN: Die Warnung kommt vor der Freigabe.
      await tester.tap(bildImVerlauf());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(L10n.tWithoutContext('chat.revealTitle')),
        findsOneWidget,
        reason:
            'Ein verpixeltes Bild darf nicht ohne Nachfrage scharf werden - '
            'die Warnung ist der Schutz.',
      );

      // ABBRECHEN: Das Bild bleibt verpixelt.
      await tester.tap(find.text(L10n.tWithoutContext('common.cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(L10n.tWithoutContext('chat.blurred')), findsOneWidget);

      await chatTeileAufraeumen(tester);
    });
  });

  group('Das Melden eines Bildes', () {
    testWidgets('der lange Druck oeffnet den Melde-Weg', (tester) async {
      final chat = chatTeileChat();
      // EIN KONTEXTTEXT: Die letzten Textnachrichten gehen als Kontext
      // für das Moderations-Team mit - dafür müssen sie gezählt werden.
      chatTeileNachricht(
        chat.notifier,
        chat.match,
        id: 'kontext_1',
        text: 'Ein Kontextsatz davor',
      );
      chatTeileNachricht(
        chat.notifier,
        chat.match,
        id: 'img_melden',
        text: 'Hier ist ein Kontext',
        type: MessageType.image,
        mediaUrl: chatTeileDatenUrl(),
      );
      await chatTeilePump(tester, notifier: chat.notifier, match: chat.match);

      // LANGER DRUCK: Das Aktionsmenü des Bildes.
      await tester.longPress(bildImVerlauf());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(L10n.tWithoutContext('chat.reportImage')),
        findsOneWidget,
        reason:
            'Ein unangemessenes Bild muss gemeldet werden können - das ist '
            'der einzige Weg, es zu prüfen (E2E wird nicht gescannt).',
      );

      await tester.tap(find.text(L10n.tWithoutContext('chat.reportImage')));
      await chatTeileEchteZeit(tester);

      expect(tester.takeException(), isNull);
      // DER MELDE-DIALOG: mit dem Namen der gemeldeten Person.
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('Mira'),
        ),
        findsWidgets,
        reason:
            'Der Dialog muss sagen, WESSEN Bild gemeldet wird - sonst geht '
            'die Meldung an die falsche Person.',
      );

      await chatTeileAufraeumen(tester);
    });
  });
}
