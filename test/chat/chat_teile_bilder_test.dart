// Der Bildversand, der schiefläuft: Fehler beim Auswählen.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/chat/parts/chatbilder.dart offene Zeilen im CATCH-Block
// des Bildversands (136-161) - dem Weg, den man nur geht, wenn die
// Bildauswahl selbst scheitert (Plugin kaputt, Berechtigung weg).
//
// DER GRUND: Ein Fehler beim Auswählen war vorher ein stilles
// "nichts passiert": der Knopf wirkte tot. Erst der Dialog sagt dem
// Nutzer, dass etwas schiefging - und der Wiederholen-Knopf gibt ihm
// einen Weg zurück.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein Fehler bei der Bildauswahl wird als Dialog gemeldet (freundliche
//     Meldung - der Rohfehler geht ins interne appLog, Sicherheits-Runde),
//   * "Wiederholen" öffnet die Quell-Frage erneut,
//   * "Abbrechen" schließt den Fehler ohne Rest,
//   * es wird nichts gesendet (kein Bild im Verlauf).
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Das Plattform-Interface wird von image_picker exportiert, aber nicht
// weitergereicht - der Test setzt die Attrappe darüber.
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/message.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import 'chat_teile_hilfen.dart';

/// Der Bildauswahl-Ersatz, der beim Tippen scheitert.
///
/// DER GRUND: Das echte Plugin öffnet auf dem Testrechner eine Datei-
/// auswahl (oder gar nichts). Hier wirft die Auswahl selbst - genau der
/// Fall, für den der Catch-Block da ist.
class _KaputterBildauswahl extends ImagePickerPlatform {
  int versuche = 0;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    versuche++;
    throw StateError('Die Bildauswahl ist kaputt');
  }
}

void main() {
  late FakeSupabaseServer server;
  late ImagePickerPlatform original;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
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

  setUp(() {
    original = ImagePickerPlatform.instance;
  });

  tearDown(() async {
    ImagePickerPlatform.instance = original;
    await chatTeileMoodClient.dispose();
    chatTeileMoodClient = supabase.SupabaseClient(
      'https://example.supabase.co',
      'test-key',
    );
  });

  testWidgets('ein Fehler beim Auswahlen wird gemeldet und wiederholbar', (
    tester,
  ) async {
    final auswahl = _KaputterBildauswahl();
    ImagePickerPlatform.instance = auswahl;

    final chat = chatTeileChat();
    // BREITER BILDSCHIRM: Der Titel des Fehler-Dialogs besteht aus
    // Symbol + langem Text in einer Reihe - auf schmalen Geräten läuft
    // die Reihe über. Der Test prüft den Fehlerweg, nicht die
    // Umbrüche der Dialogzeile.
    await chatTeilePump(
      tester,
      notifier: chat.notifier,
      match: chat.match,
      breite: 800,
    );

    // DER BILD-KNOPF: erst die Frage nach der Quelle.
    // (02.12.2026: Foto steckt im "+"/-Menü - erst das Menü öffnen,
    // dann den Eintrag antippen.)
    await tester.tap(find.byTooltip(L10n.tWithoutContext('chat.attach')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(L10n.tWithoutContext('chat.imageSend')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(L10n.tWithoutContext('chat.gallery')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // DER FEHLER: als Dialog, mit freundlicher Meldung (Schlüssel
    // 'chat.imageSendFailed' / 'chat.imageSendFailedBody'). Der Rohfehler
    // ("Die Bildauswahl ist kaputt") geht ins interne appLog - der
    // Prüfgehalt bleibt: DER FEHLER IST SICHTBAR, der Knopf wirkt nicht tot.
    expect(tester.takeException(), isNull);
    expect(
      find.text(L10n.tWithoutContext('chat.imageSendFailed')),
      findsOneWidget,
      reason:
          'Wenn die Bildauswahl scheitert, muss der Nutzer es sehen - sonst '
          'wirkt der Knopf tot.',
    );
    expect(
      find.text(L10n.tWithoutContext('chat.imageSendFailedBody')),
      findsOneWidget,
      reason:
          'Die freundliche Meldung muss dastehen - sie ist die Rückmeldung '
          'auf das gescheiterte Auswählen.',
    );
    expect(
      find.textContaining('Die Bildauswahl ist kaputt'),
      findsNothing,
      reason: 'Der Rohfehler gehört nicht auf den Bildschirm (appLog).',
    );

    // WIEDERHOLEN: die Quell-Frage kommt zurück.
    await tester.tap(find.text(L10n.tWithoutContext('chat.retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.text(L10n.tWithoutContext('chat.gallery')),
      findsOneWidget,
      reason:
          'Nach "Wiederholen" muss der Weg von vorn gehen - der Nutzer '
          'soll eine zweite Chance bekommen.',
    );

    // NOCH EINMAL kaputt - und diesmal ABRECHEN.
    await tester.tap(find.text(L10n.tWithoutContext('chat.gallery')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text(L10n.tWithoutContext('common.cancel')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
    expect(
      find.text(L10n.tWithoutContext('chat.imageSendFailed')),
      findsNothing,
      reason: '"Abbrechen" muss den Fehler wegräumen.',
    );
    expect(
      auswahl.versuche,
      2,
      reason:
          'Der Wiederholen-Knopf muss die Auswahl WIRKLICH ein zweites Mal '
          'starten - sonst ist er nur dekorativ.',
    );

    // UND KEIN BILD: eine gescheiterte Auswahl darf nichts senden.
    expect(
      chat.notifier
          .messagesFor(chat.match.id)
          .where((m) => m.type == MessageType.image),
      isEmpty,
      reason:
          'Ein gescheitertes Auswählen darf kein Bild in den Verlauf '
          'legen - es gibt ja keins.',
    );

    await chatTeileAufraeumen(tester);
  });
}
