// Die zweite Sperre der Elternfreigabe: Postfach-Aliasse.
//
// ANLASS (01.12.2026, Sicherheitsprüfung S6): Wer zwei Postfaecher
// besitzt, konnte sich die Freigabe selbst bestätigen - auch mit dem
// ALIAS des eigenen Kontos (kind+eltern@web.de, kind@yahoo neben
// kind@gmail). Migration 228 weist gleiche lokale Teile ab; das ist
// die haerteste Stufe, die der E-Mail-Kanal hergibt (echter
// Zweitfaktor = offene rechtliche Entscheidung, siehe
// docs/technik/offene-entscheidungen.md).
//
// WAS HIER GEPRÜFT WIRD:
//   * der Server-Grund 'same_mailbox_alias' kommt unuebersetzt als
//     eigener Code beim Dienst an,
//   * der Bildschirm zeigt dafür EIGENE Texte (beide Sprachen),
//   * der Schlüssel existiert in Deutsch UND Englisch (zwei Stellen).
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/verification/guardian_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import '../support/l10n_quellen.dart';
import '../support/quelltext.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSupabaseServer server;
  late GuardianService dienst;

  var serverGestartet = false;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    if (!serverGestartet) {
      serverGestartet = true;
      server = FakeSupabaseServer(userId: 'jugendlich');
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
      await alsNutzerAnmelden(supabase.Supabase.instance.client, 'jugendlich');
    }
    dienst = GuardianService(supabase.Supabase.instance.client);
  });

  setUp(() {
    server.fehlerAntworten.clear();
  });

  group('Der Server-Grund kommt als eigener Code an', () {
    test('same_mailbox_alias wird nicht verwechselt mit same_email', () async {
      server.fehlerAntworten['request_guardian_consent'] = (
        status: 400,
        body: '{"message": "same_mailbox_alias"}',
      );

      final ergebnis = await dienst.requestConsent('kind+eltern@web.de');

      expect(
        ergebnis.code,
        'same_mailbox_alias',
        reason:
            'Der neue Grund braucht einen eigenen Code - sonst sieht die '
            'App "deine eigene Adresse" und der Grund geht verloren.',
      );
    });

    test('der klassische Grund same_email bleibt eigen', () async {
      server.fehlerAntworten['request_guardian_consent'] = (
        status: 400,
        body: '{"message": "same_email"}',
      );

      final ergebnis = await dienst.requestConsent('kind@web.de');

      expect(ergebnis.code, 'same_email');
    });
  });

  group('Der Bildschirm erkennt den Code', () {
    test('die Fallzuordnung nennt den Code und den Textschluessel', () {
      final quelle = liesQuelltext(
        'lib/screens/guardian/guardian_consent_screen.dart',
      );

      expect(quelle.contains("case 'same_mailbox_alias':"), isTrue);
      expect(quelle.contains('guardian.errorSameMailbox'), isTrue);
    });

    test('der Textschluessel existiert in Deutsch UND Englisch', () {
      final l10n = liesL10nQuellen();
      final treffer = 'guardian.errorSameMailbox'.allMatches(l10n).length;
      expect(
        treffer,
        greaterThanOrEqualTo(2),
        reason:
            'Beide Sprachen brauchen den Text - eine Sprache fehlt, '
            'das Gate der Paritaet waere sonst der einzige Hinweis.',
      );
    });
  });
}
