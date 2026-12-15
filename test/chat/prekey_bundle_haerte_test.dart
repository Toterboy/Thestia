// Ein kaputtes PreKey-Bundle darf den E2E-Aufbau nicht abstürzen lassen.
//
// ANLASS (01.12.2026, Sicherheitsprüfung): Der Bundle-Abruf in
// lib/services/chat/prekey_service.dart castete die Server-Felder
// (`bundle['identityKeyPublic'] as String`, `as int`). Das Bundle kommt
// von FREMDER Hand - der Server liefert es, veröffentlicht hat es im
// Zweifel der Peer selbst. Ein typfremder Wert ließ den Aufbau mit
// einem TypeError sterben ("Ein Cast auf einen fremden Wert ist immer
// ein Fehler", json_leser.dart). Genau das verlangt auch der Fuzzer.
//
// DER WEG: Der Abruf geht über die Edge Function `prekeys`. Im Test
// liefert ein Fake-Server die Antwort; der Verschlüsselungs-Dienst
// bekommt eine Attrappe, die sich merkt, ob sie überhaupt aufgebaut
// wurde.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein vollständiges Bundle wird übernommen (Regression),
//   * ein Bundle mit typfremden Feldern ergibt eine KLARE Meldung
//     statt eines TypeError,
//   * ein unvollständiges Bundle (fehler Schlüssel) wird abgewiesen,
//   * die Felder des guten Bundles kommen unverändert an.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Verschlüsselungs-Dienst als Ersatz: er merkt sich den Aufbau.
class _Attrappe extends EncryptionService {
  /// Die Felder des letzten Aufbau-Versuchs.
  final List<Map<String, dynamic>> aufbauten = <Map<String, dynamic>>[];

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
    aufbauten.add(<String, dynamic>{
      'peerId': peerId,
      'identityKeyPublic': identityKeyPublic,
      'preKeyPublic': preKeyPublic,
      'preKeyId': preKeyId,
      'signedPreKeyPublic': signedPreKeyPublic,
      'signedPreKeyId': signedPreKeyId,
      'signedPreKeySignature': signedPreKeySignature,
      'registrationId': registrationId,
      'pqKemKey': recipientPqKemKeyB64,
      'pqKemSig': recipientPqKemSigB64,
    });
  }
}

/// Ein vollständiges Bundle, wie der Server es liefert.
Map<String, dynamic> _gutesBundle() => <String, dynamic>{
  'identityKeyPublic': 'aWQ=',
  'preKeyPublic': 'cHJl',
  'preKeyId': 7,
  'signedPreKeyPublic': 'c2lnbmVk',
  'signedPreKeyId': 3,
  'signedPreKeySignature': 'c2ln',
  'registrationId': 12345,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSupabaseServer server;
  late _Attrappe encryption;
  late PreKeyService service;

  /// Die Peer-ID des Partners (eine gültige UUID).
  const peerId = 'a1b2c3d4-e5f6-7890-abcd-ef1234567890';

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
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
  });

  /// Die Bundle-Antwort der Edge Function `prekeys/<id>` setzen.
  ///
  /// Der Fake-Server kennt den Function-Namen inklusive Pfad-Rest -
  /// deshalb steht die Peer-ID im Schlüssel.
  void bundle(Map<String, dynamic> inhalt) {
    server.funktionsAntworten['prekeys/$peerId'] = inhalt;
  }

  setUp(() {
    encryption = _Attrappe();
    service = PreKeyService(encryption);
    bundle(_gutesBundle());
  });

  test('ein vollständiges Bundle wird übernommen', () async {
    await service.ensureSession(peerId);

    expect(encryption.aufbauten, hasLength(1));
    final aufbau = encryption.aufbauten.single;
    expect(aufbau['peerId'], peerId);
    // Die Felder kommen unverändert an - keine Erfindung, keine Lücke.
    expect(aufbau['identityKeyPublic'], 'aWQ=');
    expect(aufbau['preKeyId'], 7);
    expect(aufbau['signedPreKeyId'], 3);
    expect(aufbau['registrationId'], 12345);
  });

  test('typfremde Felder ergeben eine klare Meldung', () async {
    // DER FUND: genau so ein Bundle ließ den Aufbau mit
    // "type '_Map' is not a subtype of type 'String'" sterben.
    bundle(<String, dynamic>{
      'identityKeyPublic': <String, dynamic>{'x': 1},
      'preKeyPublic': 42,
      'preKeyId': 'sieben',
      'signedPreKeyPublic': null,
      'signedPreKeyId': <dynamic>[3],
      'signedPreKeySignature': true,
      'registrationId': 'x',
    });

    await expectLater(
      service.ensureSession(peerId),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('unvollständig'),
        ),
      ),
    );
    expect(
      encryption.aufbauten,
      isEmpty,
      reason: 'mit einem kaputten Bundle darf keine Session entstehen',
    );
  });

  test('fehlende Schlüssel werden abgewiesen', () async {
    bundle(<String, dynamic>{'identityKeyPublic': 'aWQ='});

    await expectLater(
      service.ensureSession(peerId),
      throwsA(isA<StateError>()),
    );
    expect(encryption.aufbauten, isEmpty);
  });

  test('leere Schlüssel werden abgewiesen', () async {
    bundle(<String, dynamic>{..._gutesBundle(), 'preKeyPublic': ''});

    await expectLater(
      service.ensureSession(peerId),
      throwsA(isA<StateError>()),
    );
    expect(encryption.aufbauten, isEmpty);
  });
}
