// Die NSFW-Foto-Moderierung - mit und ohne Feature-Flag.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/profile/photo_moderation_service.dart die Zeilen ab der
// Hash-Bildung offen (Zeilen 35-52, 68, 87-102). Der Grund ist das
// Feature-Flag `NSFW_MODERATION_ENABLED`: es wird zur KOMPILIERZEIT
// aus der Umgebung gelesen und ist im Standard `false` - alles dahinter
// wird aussortiert, bevor der Test es erreichen könnte.
//
// DER GRUND FÜR DIESE DATEI: Der eine Zweig (Flag AUS) muss beweisen,
// was das Flag verspricht - KEIN Serverkontakt, KEIN Eintrag in der
// Admin-Warteschlange. Der andere Zweig (Flag EIN) muss beweisen, dass
// die Warteschlange tatsächlich entsteht: er läuft nur, wenn die
// Testdatei mit `--dart-define=NSFW_MODERATION_ENABLED=true` gebaut
// wird, sonst ist er als übersprungen markiert (der Grund steht beim
// Test).
//
// DER WEG: Der Server ist der [FakeSupabaseServer] (test/support/
// fake_supabase_server.dart). Der Prüfdienst von Hugging Face antwortet
// im Flag-Zustand ohne Netz (fail-closed: "pending_review") - der
// Netzanteil ist damit nicht Teil dieses Tests.
//
// WAS HIER GEPRÜFT WIRD:
//   * Flag AUS: Das Bild geht ungeprüft durch, ohne jeden
//     Serveraufruf und ohne Admin-Warteschlangen-Eintrag,
//   * Flag EIN: Die Prüfung endet in "wird geprüft", der Eintrag
//     entsteht mit dem SHA-256-Hash des Bildes (kein Klartext),
//   * Flag EIN: Ein Datenbankfehler stoppt die Freigabe nicht.
//
// NICHT ABDECKBAR: Die Verstoß-Zählung (Zeilen 68, 87-102) - sie
// verlangt ein Ergebnis "unschuldig UND nicht prüfbar", und genau das
// liefert der HuggingFaceService in keinem Zustand des Flags.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/profile/photo_moderation_service.dart';
import 'package:thestia/utils/common/constants.dart';

import 'support/fake_supabase_server.dart';
import 'support/plugin_mocks.dart';

void main() {
  late FakeSupabaseServer server;
  late PhotoModerationService dienst;

  /// Gründe, warum die jeweils andere Gruppe nicht läuft - je nach
  /// Zustand des Kompilier-Zeit-Flags.
  final String grundAusFaehlt = AppConstants.nsfwModerationEnabled
      ? 'Das Flag ist MIT --dart-define=NSFW_MODERATION_ENABLED=true '
            'an - dieser Test beschreibt den Standardzustand.'
      : '';
  final String grundEinFaehlt = AppConstants.nsfwModerationEnabled
      ? ''
      : 'Das Flag ist aus (Standard). Mit '
            '--dart-define=NSFW_MODERATION_ENABLED=true läuft dieser Test.';

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();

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
    dienst = PhotoModerationService(supabase.Supabase.instance.client);
  });

  setUp(() {
    server.zeilen.clear();
    server.schreibvorgaenge.clear();
    server.antwortetMitFehler = false;
    server.fehlerAntworten.clear();
    server.pfade.clear();
    server.anfragen = 0;
  });

  /// Das Bild, das geprüft werden soll.
  Uint8List bild() => Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8]);

  group('Der ausgeschaltete Zustand (Flag AUS, der Standard)', () {
    test('das Bild geht ohne jeden Serverkontakt durch', () async {
      // DIE ERWARTUNG DES FLAGS: "Bilder werden ohne Prüfung
      // durchgelassen ... und es entsteht KEIN photo_moderation-Eintrag."
      final ergebnis = await dienst.checkNudityContent(
        userId: 'ich',
        imageBytes: bild(),
      );

      expect(
        ergebnis.approved,
        isTrue,
        reason:
            'Ohne Flag wird nichts geprüft und nichts zurückgehalten - '
            'das Bild darf durch.',
      );
      expect(
        server.anfragen,
        0,
        reason:
            'Ohne Flag geht nicht eine Anfrage raus - die Moderierung '
            'sammelt sonst Daten ohne Zweck.',
      );
      expect(
        server.schreibvorgaenge,
        isEmpty,
        reason:
            'Es entsteht KEIN Eintrag in der Admin-Warteschlange (so '
            'verspricht es die Dokumentation des Flags).',
      );
    }, skip: AppConstants.nsfwModerationEnabled ? grundAusFaehlt : false);

    test('das Gesichtsabgleich-Prüfergebnis bleibt "nein"', () async {
      final passt = await dienst.checkFaceMatch(
        userId: 'ich',
        photoUrl: 'https://example.supabase.co/foto.jpg',
        verificationVideoPath: '/tmp/video.mp4',
      );

      expect(
        passt,
        isFalse,
        reason:
            'Ohne echte Prüfung darf nichts als bestanden gelten '
            '(fail-closed) - unabhängig vom Moderierungs-Flag.',
      );
    });
  });

  group('Der eingeschaltete Zustand (Flag EIN)', () {
    test('das Bild landet in der Warteschlange', () async {
      final ergebnis = await dienst.checkNudityContent(
        userId: 'ich',
        imageBytes: bild(),
      );

      expect(
        ergebnis.approved,
        isFalse,
        reason:
            'Mit aktivem Flag wird geprüft - und ohne bestätigtes '
            'Ergebnis geht nichts ungeprüft durch (fail-closed).',
      );
      expect(
        ergebnis.needsReview,
        isTrue,
        reason:
            'Der Prüfdienst ist ohne Serverseite nicht verfügbar - dann '
            'wird die Prüfung angestellt, nicht übersprungen.',
      );
      final eintrag = server.schreibvorgaenge.singleWhere(
        (s) => s['tabelle'] == 'photo_moderation',
      );
      expect(
        eintrag['status'],
        'pending_review',
        reason:
            'Nur so landet das Foto in der Admin-Warteschlange - ohne '
            'Eintrag sieht der Prüfer nichts.',
      );
      expect(
        (eintrag['photo_hash'] as String).length,
        64,
        reason:
            'Gespeichert wird der SHA-256-Hash des Bildes - das Foto '
            'selbst darf in der Tabelle nicht liegen.',
      );
      expect(eintrag['user_id'], 'ich');
    }, skip: AppConstants.nsfwModerationEnabled ? false : grundEinFaehlt);

    test(
      'ein Datenbankfehler stoppt die Anstellung der Prüfung nicht',
      () async {
        // DER FEHLER: Die Schreib-Anfrage scheitert (500) - der Dienst
        // darf die Prüfung deshalb nicht als erledigt behandeln und
        // auch nicht abbrechen.
        server.antwortetMitFehler = true;

        final ergebnis = await dienst.checkNudityContent(
          userId: 'ich',
          imageBytes: bild(),
        );

        expect(
          ergebnis.needsReview,
          isTrue,
          reason:
              'Ohne den Eintrag bleibt die Prüfung angestellt - der '
              'Dienst bricht nicht ab, nur weil die Ablage fehlschlägt.',
        );
        expect(ergebnis.approved, isFalse);
      },
      skip: AppConstants.nsfwModerationEnabled ? false : grundEinFaehlt,
    );
  });
}
