// Die fehlenden Wege des PreKey-Dienstes: der Erfolg, das Hochladen
// und die Drosselung.
//
// ANLASS (30.11.2026): Die Coverage-Messung zeigte für
// lib/services/chat/prekey_service.dart 35 offene Zeilen. Die
// Fehlerwege waren getestet (404, 500, manipulierte ID) - aber nicht
// der ERFOLG (Bundle kommt an, Session wird gebaut) und nicht der
// Upload des eigenen Bundles.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein gültiges Bundle wird zur Session (der Peer landet im Cache),
//   * der zweite Aufruf holt kein neues Bundle (Cache),
//   * das eigene Bundle wird hochgeladen und rotiert,
//   * die Drosselung lässt nur ein Bundle pro Minute raus,
//   * ein Fehler beim Upload blockiert nicht (fail-open),
//   * forget/reset räumen den Cache auf.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Die Verschlüsselung als Ersatz: sie meldet, was der Test will.
class _FakeVerschluesselung extends EncryptionService {
  _FakeVerschluesselung();

  /// Die gebauten Sessions.
  final List<String> gebaut = <String>[];

  /// Wie oft wurde das eigene Bundle exportiert?
  int exporte = 0;

  /// Wie oft wurde die Rotation geprüft?
  int rotationen = 0;

  @override
  Future<void> get initialized => Future<void>.value();

  @override
  Future<bool> hasSession(String peerId) async => false;

  @override
  Future<void> buildSession(
    String peerId,
    String identityKeyPublic,
    String preKeyPublic,
    int preKeyId,
    String signedPreKeyPublic,
    int signedPreKeyId,
    String signedPreKeySignature,
    int registrationId, {
    String? recipientPqKemKeyB64,
    String? recipientPqKemSigB64,
  }) async {
    gebaut.add(peerId);
  }

  @override
  Future<Map<String, dynamic>> exportPreKeyBundle() async {
    exporte++;
    return <String, dynamic>{
      'identityKeyPublic': 'aGVsbG8=',
      'registrationId': 1,
      'preKeyId': 1,
      'preKeyPublic': 'aGVsbG8=',
      'signedPreKeyId': 1,
      'signedPreKeyPublic': 'aGVsbG8=',
      'signedPreKeySignature': 'aGVsbG8=',
    };
  }

  @override
  Future<void> maybeRotatePreKeys() async {
    rotationen++;
  }
}

/// Eine gültige Peer-ID (UUID).
const String peerId = '11111111-2222-3333-4444-555555555555';

/// Das Bundle, wie der Server es liefert.
Map<String, Object?> bundle() => <String, Object?>{
  'identityKeyPublic': 'aGVsbG8=',
  'preKeyPublic': 'aGVsbG8=',
  'preKeyId': 1,
  'signedPreKeyPublic': 'aGVsbG8=',
  'signedPreKeyId': 1,
  'signedPreKeySignature': 'aGVsbG8=',
  'registrationId': 1,
};

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    server = FakeSupabaseServer(userId: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee');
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
    await alsNutzerAnmelden(
      supabase.Supabase.instance.client,
      'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
    );
  });

  setUp(() {
    server.pfade.clear();
    server.funktionsAufrufe.clear();
    server.funktionsAntworten.clear();
    server.fehlerAntworten.clear();
  });

  group('Der Erfolg', () {
    test('ein gueltiges Bundle wird zur Session', () async {
      server.funktionsAntworten['prekeys/$peerId'] = bundle();
      final verschluesselung = _FakeVerschluesselung();
      final dienst = PreKeyService(verschluesselung);

      await dienst.ensureSession(peerId);

      expect(
        verschluesselung.gebaut,
        [peerId],
        reason:
            'Aus dem Bundle muss eine Session werden - sonst kommt '
            'keine Nachricht an.',
      );
    });

    test('der zweite Aufruf holt kein neues Bundle', () async {
      server.funktionsAntworten['prekeys/$peerId'] = bundle();
      final verschluesselung = _FakeVerschluesselung();
      final dienst = PreKeyService(verschluesselung);

      await dienst.ensureSession(peerId);
      final aufrufe = server.funktionsAufrufe.length;
      await dienst.ensureSession(peerId);

      expect(
        server.funktionsAufrufe.length,
        aufrufe,
        reason:
            'Der Cache muss greifen - sonst wird der One-Time-PreKey '
            'des Partners mehrfach verbraucht.',
      );
      expect(verschluesselung.gebaut, hasLength(1));
    });

    test('ein vergessener Peer wird beim naechsten Mal neu geholt', () async {
      server.funktionsAntworten['prekeys/$peerId'] = bundle();
      final verschluesselung = _FakeVerschluesselung();
      final dienst = PreKeyService(verschluesselung);

      await dienst.ensureSession(peerId);
      dienst.forget(peerId);
      final aufrufe = server.funktionsAufrufe.length;
      await dienst.ensureSession(peerId);

      expect(
        server.funktionsAufrufe.length,
        greaterThan(aufrufe),
        reason: 'Nach forget() muss der Bundle-Abruf wieder laufen.',
      );
    });
  });

  group('Das eigene Bundle', () {
    test('wird hochgeladen und rotiert', () async {
      final verschluesselung = _FakeVerschluesselung();
      final dienst = PreKeyService(verschluesselung);

      await dienst.publishOwnPreKeysFromStore();

      expect(verschluesselung.exporte, 1);
      expect(
        server.funktionsAufrufe.any((a) => a['funktion'] == 'prekeys'),
        isTrue,
        reason: 'Ohne Upload kann niemand eine Session zu uns aufbauen.',
      );
      expect(
        verschluesselung.rotationen,
        1,
        reason: 'Die Rotation wird nach dem Upload geprüft.',
      );
    });

    test('die Drosselung laesst nur ein Bundle pro Minute raus', () async {
      final verschluesselung = _FakeVerschluesselung();
      final dienst = PreKeyService(verschluesselung);

      await dienst.ensureOwnBundlePublished();
      await dienst.ensureOwnBundlePublished();

      expect(
        verschluesselung.exporte,
        1,
        reason:
            'Zwei Uploads in derselben Minute sind verschwendete '
            'Arbeit - der Vorrat an One-Time-Keys wird unnötig verbraucht.',
      );
    });

    test('ein Fehler beim Upload blockiert nicht', () async {
      server.fehlerAntworten['/functions/v1/prekeys'] = (
        status: 500,
        body: '{"error":"kaputt"}',
      );
      final verschluesselung = _FakeVerschluesselung();
      final dienst = PreKeyService(verschluesselung);

      // Darf nicht werfen - der Login wird nicht blockiert.
      await dienst.ensureOwnBundlePublished();
    });

    test('reset setzt die Drosselung zurueck', () async {
      final verschluesselung = _FakeVerschluesselung();
      final dienst = PreKeyService(verschluesselung);

      await dienst.ensureOwnBundlePublished();
      dienst.reset();
      await dienst.ensureOwnBundlePublished();

      expect(
        verschluesselung.exporte,
        2,
        reason:
            'Nach reset() (Kontowechsel) darf wieder ein frisches '
            'Bundle raus.',
      );
    });
  });
}
