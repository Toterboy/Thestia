// Der Relay-Weg - Versand, Abholung und Entschlüsselung.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/chat/relay_service.dart 60 offene Zeilen. Getestet war
// nur der Abbruchpfad (unlesbare Nachricht) - der GLÜCKLICHE Weg (eine
// echte, verschlüsselte Nachricht wird abgeholt und entschlüsselt),
// das Ablegen (storeText) und das Quittieren waren offen.
//
// DER GRUND: Das Relay ist der Ersatzweg, wenn der Datenkanal nicht
// steht. "Nachrichten kommen nicht an" war der Betreiber-Befund, an
// dem dieser Weg gewachsen ist. Eine Nachricht, die hier verschluckt
// wird, ist weg - es gibt keine zweite Kopie.
//
// DER WEG: Der Server ist der [FakeSupabaseServer] (test/support/
// fake_supabase_server.dart). Die Gegenseite ist ein echter
// Signal-Protokoll-Teilnehmer im Arbeitsspeicher (wie in
// test/chat/signal_first_message_test.dart): sie verschlüsselt mit
// echten Schlüsseln an das Bundle des Dienstes. So sitzen die
// Entschlüsselung und die Nachrichtentypen (PreKey-Nachricht und
// Sitzungsnachricht) wirklich auf dem Prüfstand.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Server wird nichts abgeholt und nichts abgelegt,
//   * storeText verschlüsselt und legt die Chiffre beim Server ab,
//   * eine echte PreKey-Nachricht wird abgeholt und entschlüsselt,
//   * eine Sitzungsnachricht (zweiter Typ) wird ebenfalls gelesen,
//   * kaputte Zeilen werden übersprungen, ohne zu quittieren,
//   * Zeilen eines anderen Chats bleiben liegen,
//   * fehlgeschlagene Entschlüsselungen werden nach fünf Versuchen
//     verworfen (sonst wächst das Relay endlos),
//   * das Quittieren geht an den Server und verschluckt Fehler.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/signal/signal_key_models.dart';
import 'package:thestia/services/chat/encryption_service.dart';
import 'package:thestia/services/chat/prekey_service.dart';
import 'package:thestia/services/chat/relay_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Ein Signal-Protokoll-Teilnehmer im Arbeitsspeicher - die Gegenseite.
///
/// Der Test braucht einen echten Absender: nur so ist die Entschlüsselung
/// mehr als "wirft nicht". (Muster aus
/// test/chat/signal_first_message_test.dart.)
class _Teilnehmer {
  _Teilnehmer(this.id) {
    final keys = Curve.generateKeyPair();
    _keys = keys;
    identityKeyPair = IdentityKeyPair(
      IdentityKey(keys.publicKey),
      keys.privateKey,
    );
    store = InMemorySignalProtocolStore(identityKeyPair, 31337);
  }

  final String id;
  late final dynamic _keys;
  late final IdentityKeyPair identityKeyPair;
  late final InMemorySignalProtocolStore store;
  late final dynamic _preKey;
  late final dynamic _signedPreKey;

  SignalProtocolAddress get address => SignalProtocolAddress(id, 1);

  Future<void> init() async {
    await store.saveIdentity(address, identityKeyPair.getPublicKey());
    final preKey = Curve.generateKeyPair();
    final signedPreKey = Curve.generateKeyPair();
    await store.preKeyStore.storePreKey(1, PreKeyRecord(1, preKey));
    final signatur = Curve.calculateSignature(
      _keys.privateKey,
      signedPreKey.publicKey.serialize(),
    );
    await store.signedPreKeyStore.storeSignedPreKey(
      1,
      SignedPreKeyRecord(1, Int64(0), signedPreKey, signatur),
    );
    _preKey = preKey;
    _signedPreKey = signedPreKey;
  }

  /// Das Bundle für den Aufbau der Gegenseite.
  PreKeyBundle bundle() => PreKeyBundle(
    31337,
    1,
    1,
    _preKey.publicKey,
    1,
    _signedPreKey.publicKey,
    Curve.calculateSignature(
      _keys.privateKey,
      _signedPreKey.publicKey.serialize(),
    ),
    identityKeyPair.getPublicKey(),
  );

  /// Baut die Sitzung zum [ziel] auf (mit dessen Bundle).
  Future<void> verbindeMit(EncryptionService ziel) async {
    final builder = SessionBuilder.fromSignalStore(
      store,
      const SignalProtocolAddress('ich', 1),
    );
    final daten = await ziel.exportPreKeyBundle();
    await builder.processPreKeyBundle(
      PreKeyBundle(
        daten['registrationId'] as int,
        1,
        daten['preKeyId'] as int,
        Curve.decodePoint(base64Decode(daten['preKeyPublic'] as String), 0),
        daten['signedPreKeyId'] as int,
        Curve.decodePoint(
          base64Decode(daten['signedPreKeyPublic'] as String),
          0,
        ),
        base64Decode(daten['signedPreKeySignature'] as String),
        IdentityKey.fromBytes(
          base64Decode(daten['identityKeyPublic'] as String),
          0,
        ),
      ),
    );
  }

  /// Verschlüsselt eine Nachricht an den Dienst (die Chiffre als Base64).
  Future<({String text64, int typ})> verschluessle(
    EncryptionService ziel,
    String text,
  ) async {
    final cipher = SessionCipher.fromStore(
      store,
      const SignalProtocolAddress('ich', 1),
    );
    final nachricht = await cipher.encrypt(
      Uint8List.fromList(utf8.encode(text)),
    );
    return (
      text64: base64Encode(nachricht.serialize()),
      typ: nachricht.getType(),
    );
  }

  /// Entschlüsselt eine Nachricht des Dienstes.
  Future<String> entschluessle(CiphertextMessage nachricht) async {
    final cipher = SessionCipher.fromStore(
      store,
      const SignalProtocolAddress('ich', 1),
    );
    if (nachricht is PreKeySignalMessage) {
      return utf8.decode(await cipher.decrypt(nachricht));
    }
    return utf8.decode(
      await cipher.decryptFromSignal(nachricht as SignalMessage),
    );
  }
}

/// Die Attrappe für den PreKey-Dienst (der echte braucht den Server).
class _PreKeyAttrappe extends PreKeyService {
  _PreKeyAttrappe(super.encryption);

  final List<String> sitze = <String>[];

  @override
  Future<void> ensureSession(String peerId) async {
    sitze.add(peerId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late FakeSupabaseServer server;
  late EncryptionService encryption;
  late _PreKeyAttrappe prekey;
  late ProviderContainer container;
  late RelayService dienst;

  /// Der Server wurde in diesem Prozess noch nicht gestartet.
  var serverGestartet = false;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    Hive.registerAdapter(SignalIdentityKeyPairAdapterAdapter());
    Hive.registerAdapter(SignalPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSignedPreKeyRecordAdapterAdapter());
    Hive.registerAdapter(SignalSessionRecordAdapterAdapter());
    Hive.registerAdapter(SignalSenderKeyRecordAdapterAdapter());
    Hive.registerAdapter(EncryptedMessageAdapterAdapter());
    Hive.registerAdapter(SignalIdentityKeyStoreAdapterAdapter());
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('thesia_relay_dienste');
    Hive.init(temp.path);
    encryption = EncryptionService();
    await encryption.initialize();
    prekey = _PreKeyAttrappe(encryption);
    container = ProviderContainer(
      overrides: [
        encryptionServiceProvider.overrideWithValue(encryption),
        preKeyServiceProvider.overrideWithValue(prekey),
      ],
    );
    addTearDown(container.dispose);
    dienst = container.read(relayServiceProvider);
  });

  tearDown(() async {
    await encryption.dispose();
    await Hive.close();
    if (temp.existsSync()) {
      await temp.delete(recursive: true);
    }
  });

  /// Startet den Fake-Server (einmal pro Prozess).
  Future<void> serverStarten() async {
    if (serverGestartet) return;
    serverGestartet = true;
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
  }

  /// Eine Relay-Zeile für den Fake-Server.
  Map<String, dynamic> zeile({
    int id = 1,
    String sender = 'partner-1',
    String? ciphertext,
    int msgType = CiphertextMessage.prekeyType,
    String kind = 'text',
  }) => <String, dynamic>{
    'id': id,
    'sender': sender,
    'ciphertext': ciphertext,
    'msgType': msgType,
    'kind': kind,
    'createdAt': '2026-11-30T12:00:00Z',
  };

  group('Ohne Server', () {
    test('ohne Verbindung wird nichts abgeholt', () async {
      expect(
        await dienst.fetchPending(),
        isEmpty,
        reason: 'Ohne Server gibt es kein Relay - die Antwort ist leer.',
      );
    });

    test('ohne Verbindung wird nichts abgelegt', () async {
      await expectLater(
        dienst.storeText(peerId: 'partner-1', text: 'Hallo'),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('Die Nachrichten', () {
    setUp(() async {
      await serverStarten();
      server.rpcAufrufe.clear();
      server.rpcAntworten.clear();
      server.rpcFehler.clear();
    });

    test('storeText legt die verschlüsselte Nachricht ab', () async {
      // Die Sitzung zum Partner: über das eigene Bundle (der Test braucht
      // keine zweite Installation - geprüft wird der WEG zum Server).
      final bundle = await encryption.exportPreKeyBundle();
      await encryption.buildSession(
        'partner-1',
        bundle['identityKeyPublic'] as String,
        bundle['preKeyPublic'] as String,
        bundle['preKeyId'] as int,
        bundle['signedPreKeyPublic'] as String,
        bundle['signedPreKeyId'] as int,
        bundle['signedPreKeySignature'] as String,
        bundle['registrationId'] as int,
      );

      await dienst.storeText(
        peerId: 'partner-1',
        text: 'Hallo über das Relay',
        kind: 'icebreaker',
      );

      expect(
        prekey.sitze,
        contains('partner-1'),
        reason: 'Vor dem Senden braucht es eine Sitzung zum Partner.',
      );
      final aufruf = server.rpcAufrufe.single;
      expect(aufruf['funktion'], 'relay_store');
      expect(aufruf['p_receiver'], 'partner-1');
      expect(aufruf['p_kind'], 'icebreaker');
      expect(aufruf['p_msg_type'], CiphertextMessage.prekeyType);
      expect(
        '${aufruf['p_ciphertext']}',
        isNot(contains('Hallo über das Relay')),
        reason:
            'Nur Chiffre geht raus - der Klartext darf den Server nicht '
            'erreichen.',
      );
    });

    test('eine echte Nachricht wird abgeholt und entschlüsselt', () async {
      final partner = _Teilnehmer('partner-1');
      await partner.init();
      await partner.verbindeMit(encryption);
      final nachricht = await partner.verschluessle(
        encryption,
        'Hallo aus dem Relay',
      );
      server.rpcAntworten['relay_fetch'] = <dynamic>[
        zeile(ciphertext: nachricht.text64, msgType: nachricht.typ),
      ];

      final empfangen = await dienst.fetchPending();

      expect(empfangen, hasLength(1));
      expect(
        empfangen.single.text,
        'Hallo aus dem Relay',
        reason: 'Der Klartext muss ankommen - das ist der Zweck des Relays.',
      );
      expect(empfangen.single.senderId, 'partner-1');
      expect(empfangen.single.kind, 'text');
      expect(
        server.rpcAufrufe.where((a) => a['funktion'] == 'relay_ack'),
        isNotEmpty,
        reason:
            'Eine gelesene Nachricht wird quittiert (sonst kommt sie wieder).',
      );
    });

    test('auch eine Sitzungsnachricht wird gelesen', () async {
      final partner = _Teilnehmer('partner-1');
      await partner.init();
      await partner.verbindeMit(encryption);
      // Die erste Nachricht baut die Sitzung beim Dienst auf ...
      final erste = await partner.verschluessle(encryption, 'Erste');
      server.rpcAntworten['relay_fetch'] = <dynamic>[
        zeile(id: 1, ciphertext: erste.text64, msgType: erste.typ),
      ];
      await dienst.fetchPending();

      // ... die Antwort bestätigt sie auf beiden Seiten ...
      final antwort = await encryption.encryptMessage('partner-1', 'Antwort');
      await partner.entschluessle(antwort);

      // ... und jetzt sendet die Gegenseite eine reine Sitzungsnachricht.
      final zweite = await partner.verschluessle(encryption, 'Zweite');
      expect(
        zweite.typ,
        isNot(CiphertextMessage.prekeyType),
        reason: 'Nach der Antwort muss die Gegenseite ohne PreKey senden.',
      );
      server.rpcAntworten['relay_fetch'] = <dynamic>[
        zeile(id: 2, ciphertext: zweite.text64, msgType: zweite.typ),
      ];

      final empfangen = await dienst.fetchPending();

      expect(
        empfangen.single.text,
        'Zweite',
        reason: 'Beide Nachrichtentypen müssen lesbar sein.',
      );
    });

    test('ein fremder Absender bleibt liegen', () async {
      server.rpcAntworten['relay_fetch'] = <dynamic>[
        zeile(sender: 'partner-2', ciphertext: 'aGVsbG8='),
      ];

      final empfangen = await dienst.fetchPending(from: 'partner-1');

      expect(empfangen, isEmpty);
      expect(
        server.rpcAufrufe.where((a) => a['funktion'] == 'relay_ack'),
        isEmpty,
        reason:
            'Die Zeile gehört einem anderen Chat - quittiert wäre sie '
            'unwiderruflich weg.',
      );
    });

    test('eine kaputte Zeile wird übersprungen', () async {
      server.rpcAntworten['relay_fetch'] = <dynamic>[
        'ganz kaputt',
        zeile(id: 2, ciphertext: ''),
        zeile(id: 3, sender: 'partner-1', ciphertext: '###'),
      ];

      final empfangen = await dienst.fetchPending(ack: false);

      expect(empfangen, isEmpty);
      expect(
        server.rpcAufrufe.where((a) => a['funktion'] == 'relay_ack'),
        isEmpty,
        reason: 'Kaputte Zeilen dürfen nicht quittiert werden.',
      );
    });

    test(
      'unlesbare Nachrichten werden nach fünf Versuchen verworfen',
      () async {
        server.rpcAntworten['relay_fetch'] = <dynamic>[
          zeile(id: 7, ciphertext: ''),
        ];

        for (var i = 0; i < 4; i++) {
          await dienst.fetchPending();
        }
        expect(
          server.rpcAufrufe.where((a) => a['funktion'] == 'relay_ack'),
          isEmpty,
          reason: 'Nach vier Versuchen bleibt die Nachricht noch liegen.',
        );

        await dienst.fetchPending();

        expect(
          server.rpcAufrufe.where((a) => a['funktion'] == 'relay_ack'),
          isNotEmpty,
          reason:
              'Nach fünf Versuchen wird sie verworfen - sonst wächst das '
              'Relay endlos.',
        );
      },
    );
  });

  group('Das Quittieren', () {
    setUp(() async {
      await serverStarten();
      server.rpcAufrufe.clear();
      server.rpcAntworten.clear();
      server.rpcFehler.clear();
    });

    test('geht mit den Zeilen-IDs an den Server', () async {
      await dienst.ackRows(<int>[3, 5]);

      final aufruf = server.rpcAufrufe.single;
      expect(aufruf['funktion'], 'relay_ack');
      expect(aufruf['p_ids'], <int>[3, 5]);
    });

    test('ohne Zeilen wird der Server nicht bemüht', () async {
      await dienst.ackRows(<int>[]);

      expect(server.rpcAufrufe, isEmpty);
    });

    test('ein Fehler beim Quittieren wird verschluckt', () async {
      server.rpcFehler.add('relay_ack');

      // Der Aufrufer soll weitermachen können - die Zeile kommt beim
      // nächsten Poll eben wieder (Redelivery ist vorgesehen).
      await dienst.ackRows(<int>[3]);

      expect(server.rpcAufrufe.single['funktion'], 'relay_ack');
    });
  });

  group('Die Nachricht selbst', () {
    test('liest alle Felder aus der Serverzeile', () {
      final nachricht = RelayMessage.fromJson(<String, dynamic>{
        'id': 42,
        'sender': 'abc-123',
        'text': 'Hallo',
        'kind': 'icebreaker',
        'createdAt': '2026-01-01T12:00:00.000Z',
      });

      expect(nachricht.id, 42);
      expect(nachricht.senderId, 'abc-123');
      expect(nachricht.text, 'Hallo');
      expect(nachricht.kind, 'icebreaker');
      expect(nachricht.createdAt, DateTime.parse('2026-01-01T12:00:00.000Z'));
    });

    test('ist gegen kaputte Felder gefeit', () {
      // Die Zeile kommt vom Server, ihr Inhalt von der GEGENSEITE -
      // falsche Typen dürfen hier nicht werfen.
      final nachricht = RelayMessage.fromJson(<String, dynamic>{
        'id': 'keine Zahl',
        'sender': <dynamic>[],
        'text': <String, dynamic>{},
        'kind': 7,
        'createdAt': 'gestern',
      });

      expect(nachricht.id, 0);
      expect(nachricht.senderId, '');
      expect(nachricht.text, '');
      expect(
        nachricht.kind,
        '7',
        reason: 'Eine Zahl wird als Text gelesen - wichtig ist: kein Wurf.',
      );
      expect(
        nachricht.createdAt.isBefore(
          DateTime.now().add(const Duration(seconds: 1)),
        ),
        isTrue,
        reason: 'Ohne lesbares Datum gilt jetzt.',
      );
    });
  });
}
