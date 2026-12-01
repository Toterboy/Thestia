// Bild-Meldung und Foto-Moderation - die Server-Wege.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/profile/image_report_service.dart 253 offene Zeilen und
// für lib/services/profile/photo_moderation_service.dart 45. Getestet
// waren die Dialoge mit einem GEFÄLSCHTEN Dienst - der echte Weg zur
// Edge Function (Bild raus, KI-Ergebnis rein, Reporter-ID
// pseudonymisiert) und die Admin-Wege der Moderation waren offen.
//
// DER GRUND: Die Bild-Meldung überträgt das EINZELNE gemeldete Bild an
// den Server - mehr nicht. Genau das muss sitzen: das Bild geht erst
// beim Absenden raus (nicht schon beim Öffnen des Dialogs), die
// Reporter-ID geht NIE im Klartext raus (nur als SHA-256), und die
// Moderations-Verwaltung (Freigabe/Ablehnung) schreibt nachvollziehbar
// in die Warteschlange.
//
// DER WEG: Der Server ist der [FakeSupabaseServer] (test/support/
// fake_supabase_server.dart) - die Edge Function "report-image" wird
// über seine Funktions-Antworten gesteuert.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Verbindung wird die Meldung abgelehnt (StateError),
//   * ein zu großes Bild wird abgelehnt,
//   * die Meldung trägt Bild, Grund, Kontext UND die gehashte
//     Reporter-ID an den Server,
//   * das KI-Ergebnis wird sauber zurückübersetzt,
//   * ein unerwarteter Status wird gemeldet, nicht verschluckt,
//   * die Moderation: Prüfliste lesen (auch im Fehlerfall), Foto
//     genehmigen und ablehnen (mit Prüfer und Zeitstempel),
//   * FaceMatch bleibt fail-closed (false), solange es keine echte
//     Implementierung gibt,
//   * die NSFW-Prüfung ist zurzeit per Feature-Flag abgeschaltet - ein
//     Bild geht dann SOFORT durch, ohne DB-Eintrag.
//
// NICHT ABDECKBAR HIER: die Wege hinter dem Feature-Flag
// NSFW_MODERATION_ENABLED (Verwarnungszählung, Auto-Bann) - sie sind
// zurzeit KOMPILIERZEITLICH abgeschaltet.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/profile/image_report_service.dart';
import 'package:thestia/services/profile/photo_moderation_service.dart';
import 'package:thestia/utils/common/constants.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSupabaseServer server;
  late ImageReportService meldeDienst;
  late PhotoModerationService moderationsDienst;

  /// Der Server wurde in diesem Prozess noch nicht gestartet.
  var serverGestartet = false;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
  });

  /// Startet den Fake-Server und meldet den Melder an (einmal pro
  /// Prozess - der Supabase-Client lässt sich nur einmal setzen).
  Future<void> diensteStarten() async {
    if (!serverGestartet) {
      serverGestartet = true;
      server = FakeSupabaseServer(userId: 'melder-1');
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
    }
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'melder-1');
    // Die eigene Nutzer-ID (die Meldung hasht sie vor dem Versand).
    AppConstants.registerUserIdGetter(() => 'melder-1');
    server.funktionsAntworten.clear();
    server.funktionsAufrufe.clear();
    server.fehlerAntworten.clear();
    server.schreibvorgaenge.clear();
    server.zeilen.clear();
    meldeDienst = ImageReportService();
    moderationsDienst = PhotoModerationService(
      supabase.Supabase.instance.client,
    );
  }

  group('Ohne Verbindung', () {
    test('die Meldung wird abgelehnt', () async {
      // DER WEG: Der Dienst wirft, BEVOR das Bild das Gerät verlässt -
      // ein Fehlschlag darf nicht still als "gesendet" durchgehen.
      final dienst = ImageReportService();

      await expectLater(
        dienst.reportChatImage(
          imageBase64: 'aGVsbG8=',
          reportedUserId: 'sie',
          reason: 'Unangemessen',
        ),
        throwsA(
          predicate<StateError>(
            (e) => e.message.contains('keine Verbindung'),
            'eine StateError mit dem Hinweis auf die Verbindung',
          ),
        ),
      );
    });
  });

  group('Die Meldung', () {
    setUp(diensteStarten);

    test('ein zu großes Bild wird abgelehnt', () async {
      final zuGross = 'a' * (4 * 1024 * 1024);

      await expectLater(
        meldeDienst.reportChatImage(
          imageBase64: zuGross,
          reportedUserId: 'sie',
          reason: 'Unangemessen',
        ),
        throwsA(
          predicate<StateError>(
            (e) => e.message.contains('zu groß'),
            'eine StateError mit dem Hinweis auf die Größe',
          ),
        ),
      );
      expect(
        server.funktionsAufrufe,
        isEmpty,
        reason: 'Rausgehen darf bei diesem Fehlschlag nichts.',
      );
    });

    test('geht pseudonymisiert und vollständig an den Server', () async {
      server.funktionsAntworten['report-image'] = <String, dynamic>{
        'available': true,
        'nsfw': true,
        'score': 0.91,
        'notified': true,
      };

      final ergebnis = await meldeDienst.reportChatImage(
        imageBase64: 'aGVsbG8=',
        reportedUserId: 'sie',
        reason: 'Unangemessen',
        details: 'im Chat gesendet',
        contextMessages: <String>['Hallo', 'Schau mal'],
        localScore: 0.8,
      );

      final aufruf = server.funktionsAufrufe.single;
      expect(aufruf['funktion'], 'report-image');
      expect(aufruf['imageBase64'], 'aGVsbG8=');
      expect(aufruf['reportedUserId'], 'sie');
      expect(aufruf['reason'], 'Unangemessen');
      expect(aufruf['details'], 'im Chat gesendet');
      expect(aufruf['escalate'], isFalse);
      expect(aufruf['contextMessages'], <String>['Hallo', 'Schau mal']);
      expect(
        (aufruf['localAi'] as Map)['score'],
        0.8,
        reason: 'Das lokale Ergebnis ist ein Hinweis für das Team.',
      );
      expect(
        aufruf['reporterIdSha256'],
        sha256.convert(utf8.encode('melder-1')).toString(),
        reason:
            'Nur die gehashte Reporter-ID geht raus - die Klartext-ID '
            'darf den Server nicht erreichen.',
      );
      expect('${aufruf['reporterIdSha256']}', isNot(contains('melder-1')));

      // Und das Ergebnis wird sauber zurückübersetzt.
      expect(ergebnis.aiAvailable, isTrue);
      expect(ergebnis.aiAgrees, isTrue);
      expect(ergebnis.score, 0.91);
      expect(ergebnis.operatorNotified, isTrue);
    });

    test('eine KI ohne Ergebnis wird als "nicht verfügbar" gemeldet', () async {
      server.funktionsAntworten['report-image'] = <String, dynamic>{
        'available': false,
        'nsfw': false,
        'notified': false,
      };

      final ergebnis = await meldeDienst.reportChatImage(
        imageBase64: 'aGVsbG8=',
        reportedUserId: 'sie',
        reason: 'Unangemessen',
      );

      expect(ergebnis.aiAvailable, isFalse);
      expect(ergebnis.aiAgrees, isFalse);
      expect(ergebnis.score, 0);
      expect(ergebnis.operatorNotified, isFalse);
    });

    test('eine Eskalation wird mitgeschickt', () async {
      server.funktionsAntworten['report-image'] = <String, dynamic>{
        'available': true,
        'nsfw': false,
        'notified': true,
      };

      await meldeDienst.reportChatImage(
        imageBase64: 'aGVsbG8=',
        reportedUserId: 'sie',
        reason: 'Unangemessen',
        escalate: true,
      );

      expect(
        server.funktionsAufrufe.single['escalate'],
        isTrue,
        reason:
            'Erst die Eskalation überträgt das Bild zur manuellen '
            'Prüfung - vorher geht nichts raus.',
      );
    });

    test('ein unerwarteter Status wird gemeldet', () async {
      server.fehlerAntworten['/functions/v1/report-image'] = (
        status: 201,
        body: '{}',
      );

      await expectLater(
        meldeDienst.reportChatImage(
          imageBase64: 'aGVsbG8=',
          reportedUserId: 'sie',
          reason: 'Unangemessen',
        ),
        throwsA(
          predicate<StateError>(
            (e) => e.message.contains('201'),
            'eine StateError mit dem aufgefangenen Status',
          ),
        ),
      );
    });
  });

  group('Die Moderation', () {
    setUp(diensteStarten);

    test('die Prüfliste kommt vom Server', () async {
      server.zeilen['photo_moderation'] = <String, dynamic>{
        'id': 7,
        'status': 'pending_review',
      };

      final liste = await moderationsDienst.fetchPendingReviews();

      expect(liste, hasLength(1));
      expect(liste.single['id'], 7);
    });

    test('ein Fehler bei der Prüfliste liefert eine leere Liste', () async {
      server.fehlerAntworten['/rest/v1/photo_moderation'] = (
        status: 500,
        body: '{}',
      );

      expect(
        await moderationsDienst.fetchPendingReviews(),
        isEmpty,
        reason:
            'Der Admin-Bereich soll "leer" zeigen statt zu hängen - '
            'die Ursache wird geloggt.',
      );
    });

    test('die Genehmigung schreibt Prüfer und Zeit', () async {
      await moderationsDienst.approvePhoto(7, 'admin-1');

      final schreib = server.schreibvorgaenge.single;
      expect(schreib['tabelle'], 'photo_moderation');
      expect(schreib['status'], 'approved');
      expect(schreib['reviewed_by'], 'admin-1');
      expect(schreib['reviewed_at'], isNotNull);
    });

    test('die Ablehnung schreibt ebenfalls Prüfer und Zeit', () async {
      await moderationsDienst.rejectPhoto(7, 'admin-1');

      final schreib = server.schreibvorgaenge.single;
      expect(schreib['status'], 'rejected');
      expect(schreib['reviewed_by'], 'admin-1');
    });

    test('FaceMatch bleibt fail-closed', () async {
      expect(
        await moderationsDienst.checkFaceMatch(
          userId: 'sie',
          photoUrl: 'https://example.supabase.co/x.jpg',
          verificationVideoPath: 'sie/video.mp4.enc',
        ),
        isFalse,
        reason:
            'Ohne echte Implementierung darf NIEMALS ein Bestehen '
            'vorgetäuscht werden.',
      );
    });

    test('ohne Feature-Flag geht ein Bild sofort durch', () async {
      final ModerationResult ergebnis = await moderationsDienst
          .checkNudityContent(
            userId: 'sie',
            imageBytes: Uint8List.fromList(<int>[1, 2, 3]),
          );

      expect(
        ergebnis.approved,
        isTrue,
        reason:
            'Die NSFW-Moderation ist per Betreiber-Entscheidung '
            'abgeschaltet - das Bild wird ohne Prüfung freigegeben.',
      );
      expect(
        server.schreibvorgaenge,
        isEmpty,
        reason:
            'Ohne Prüfung entsteht KEIN photo_moderation-Eintrag (keine '
            'Warteschlange, keine Datenhalden-Einträge).',
      );
    });
  });

  group('Die Provider', () {
    setUp(diensteStarten);

    test('liefern beide Dienste', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        container.read(imageReportServiceProvider),
        isA<ImageReportService>(),
      );
      expect(
        container.read(photoModerationServiceProvider),
        isA<PhotoModerationService>(),
      );
    });
  });
}
