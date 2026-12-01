// Das Partner-Bild über den ECHTEN Download-Weg (Pinning-Client).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/server/supabase_storage_service.dart den eigentlichen
// Download des Partner-Avatars offen (Zeilen 278-313). Bisher prüften
// die Tests nur die URL-Kontrolle davor - der Abruf selbst blieb außen
// vor, weil er über Zertifikat-Pinning ins Netz geht (test/server/
// nennt das ausdrücklich als nicht abdeckbar).
//
// DER GRUND: Hier hängt die Zusage "Bild-Partner kommt zu sehen" und
// gleichzeitig die Verschlüsselung: Das Bild wird lokal entschlüsselt,
// der Server kennt nur den Geheimtext. Und: Ein abgelehnter Schlüssel
// soll KEIN leeres Kästchen für immer bedeuten - der nächste Abruf
// versucht es erneut.
//
// DER WEG: Der Abruf läuft über `dart:io` - und dessen `HttpClient`
// geht durch `HttpOverrides` (Muster aus
// test/widgets/rest_pinned_image_test.dart). Der Test schiebt dort
// einen Ersatz ein, der die Bild-Bytes liefert - so läuft DIESE
// Lade-Strecke wirklich, inklusive IOClient und dem gezielten Aufbau
// des Clients über [CertPinning.pinnedHttpClient]. Der Server ist der
// [FakeSupabaseServer], er beantwortet die Edge Function `match-media`.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein Klartext-Bild (ohne Schlüssel) wird geladen und danach aus
//     dem Zwischenspeicher bedient,
//   * ein verschlüsseltes Bild wird lokal entschlüsselt,
//   * ein Schlüssel, der nicht passt, liefert null - und wird NICHT
//     gemerkt (der nächste Abruf geht erneut an den Server),
//   * ein Fehlerstatus liefert kein Bild.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/profile/avatar_crypto.dart';
import 'package:thestia/services/server/supabase_storage_service.dart';

import 'support/fake_supabase_server.dart';
import 'support/plugin_mocks.dart';

/// Die Antwort, die der Ersatz-Client liefern soll.
class _Antwort {
  _Antwort({Uint8List? bytes, this.status = 200})
    : bytes = bytes ?? Uint8List(0);

  final Uint8List bytes;
  final int status;
}

class _FakeHeaders implements HttpHeaders {
  _FakeHeaders(this._werte);
  final Map<String, List<String>> _werte;

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _werte.forEach(action);
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _werte[name] = <String>['$value'];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    // Der Ersatz dient den Feldern, die IOClient wirklich anspricht -
    // alles andere ist ein stiller No-Operation.
    return null;
  }
}

class _FakeAntwort implements HttpClientResponse {
  _FakeAntwort(this._bytes, this._status);

  final Uint8List _bytes;
  final int _status;

  @override
  int get statusCode => _status;

  @override
  int get contentLength => _bytes.length;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => 'Test';

  @override
  List<RedirectInfo> get redirects => const <RedirectInfo>[];

  @override
  HttpHeaders get headers => _FakeHeaders(<String, List<String>>{});

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable(<List<int>>[_bytes]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeAnfrage implements HttpClientRequest {
  _FakeAnfrage(this._antwort);
  final _Antwort _antwort;

  @override
  HttpHeaders get headers => _FakeHeaders(<String, List<String>>{});

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }

  @override
  Future<HttpClientResponse> close() async {
    return _FakeAntwort(_antwort.bytes, _antwort.status);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this._antwort);
  final _Antwort _antwort;

  /// Die abgerufenen Adressen (zur Kontrolle).
  final List<Uri> abgerufen = <Uri>[];

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    abgerufen.add(url);
    return _FakeAnfrage(_antwort);
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  void close({bool force = false}) {
    // Der Ersatz hält keine Verbindungen offen.
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeOverrides extends HttpOverrides {
  _FakeHttpClient? client;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return client ??= _FakeHttpClient(_Antwort());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSupabaseServer server;
  late SupabaseStorageService dienst;
  late _FakeOverrides ersatz;
  late HttpOverrides? vorher;

  setUpAll(() async {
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
    dienst = SupabaseStorageService(supabase.Supabase.instance.client);
  });

  setUp(() {
    // DER ERSATZ FÜRS NETZ: Ohne ihn ginge der Abruf ins echte Netz
    // (und scheiterte am Pinning) - mit ihm liefert der Ersatz die Bytes.
    vorher = HttpOverrides.current;
    ersatz = _FakeOverrides();
    HttpOverrides.global = ersatz;
    server.funktionsAntworten.clear();
    server.funktionsAufrufe.clear();
    server.fehlerAntworten.clear();
  });

  tearDown(() {
    HttpOverrides.global = vorher;
  });

  /// Stellt die Antwort der Edge Function `match-media` ein.
  void antworteAufMatchMedia(Map<String, dynamic> antwort) {
    server.funktionsAntworten['match-media'] = antwort;
  }

  group('Das Bild des Partners', () {
    test(
      'ein Klartext-Bild wird geladen und danach aus dem Speicher',
      () async {
        final bild = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
        ersatz.client = _FakeHttpClient(_Antwort(bytes: bild));
        antworteAufMatchMedia(<String, dynamic>{
          'url':
              'https://example.supabase.co/storage/v1/object/sign/'
              'avatars/sie/avatar.jpg?token=test',
        });

        final erstes = await dienst.loadPartnerAvatarBytes(
          targetUserId: 'sie',
          path: 'sie/klar.jpg',
        );
        final zweites = await dienst.loadPartnerAvatarBytes(
          targetUserId: 'sie',
          path: 'sie/klar.jpg',
        );

        expect(
          erstes,
          bild,
          reason:
              'Altbestände ohne Schlüssel bleiben lesbar - sonst sieht der '
              'Match das Bild seiner Partnerschaft nicht.',
        );
        expect(zweites, bild);
        expect(
          ersatz.client!.abgerufen,
          hasLength(1),
          reason:
              'Der zweite Abruf kommt aus dem Zwischenspeicher - das Bild '
              'erscheint ohne erneuten Netzwerkweg.',
        );
      },
    );

    test('ein verschlüsseltes Bild wird lokal entschlüsselt', () async {
      final klartext = Uint8List.fromList(<int>[9, 8, 7, 6, 5, 4]);
      final geheim = AvatarCrypto.encrypt(klartext);
      ersatz.client = _FakeHttpClient(_Antwort(bytes: geheim.cipher));
      antworteAufMatchMedia(<String, dynamic>{
        'url':
            'https://example.supabase.co/storage/v1/object/sign/'
            'avatars/sie/avatar.jpg?token=test',
        'keyB64': geheim.keyB64,
        'ivB64': geheim.ivB64,
      });

      final geladen = await dienst.loadPartnerAvatarBytes(
        targetUserId: 'sie',
        path: 'sie/verschluesselt.jpg',
      );

      expect(
        geladen,
        klartext,
        reason:
            'Nur die entschlüsselten Bytes dürfen an die Anzeige gehen - '
            'auf dem Server liegt ausschließlich der Geheimtext.',
      );
    });

    test('ein Schlüssel, der nicht passt, wird nicht gemerkt', () async {
      final klartext = Uint8List.fromList(<int>[4, 4, 4, 4]);
      final geheim = AvatarCrypto.encrypt(klartext);
      final fremder = AvatarCrypto.encrypt(Uint8List.fromList(<int>[1]));
      ersatz.client = _FakeHttpClient(_Antwort(bytes: geheim.cipher));
      antworteAufMatchMedia(<String, dynamic>{
        'url':
            'https://example.supabase.co/storage/v1/object/sign/'
            'avatars/sie/avatar.jpg?token=test',
        // DER NICHT PASSENDE SCHLÜSSEL: z. B. aus einem veralteten
        // Zwischenspeicher des Servers.
        'keyB64': fremder.keyB64,
        'ivB64': fremder.ivB64,
      });

      final erstes = await dienst.loadPartnerAvatarBytes(
        targetUserId: 'sie',
        path: 'sie/kaputt.jpg',
      );
      final zweites = await dienst.loadPartnerAvatarBytes(
        targetUserId: 'sie',
        path: 'sie/kaputt.jpg',
      );

      expect(
        erstes,
        isNull,
        reason:
            'Ein Schlüssel, der nicht zum Bild passt, liefert kein Bild - '
            'kein Absturz, kein Rauschen.',
      );
      expect(zweites, isNull);
      expect(
        ersatz.client!.abgerufen,
        hasLength(2),
        reason:
            'Der Fehlschlag darf NICHT gemerkt werden - sonst bliebe das '
            'Bild dauerhaft leer, obwohl der Server beim nächsten Mal den '
            'richtigen Schlüssel liefern könnte.',
      );
    });

    test('ein Fehlerstatus liefert kein Bild', () async {
      ersatz.client = _FakeHttpClient(
        _Antwort(bytes: Uint8List.fromList(<int>[1, 2, 3]), status: 404),
      );
      antworteAufMatchMedia(<String, dynamic>{
        'url':
            'https://example.supabase.co/storage/v1/object/sign/'
            'avatars/sie/avatar.jpg?token=test',
        'keyB64': base64Encode(<int>[1, 2, 3]),
        'ivB64': base64Encode(<int>[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]),
      });

      final bild = await dienst.loadPartnerAvatarBytes(
        targetUserId: 'sie',
        path: 'sie/fehler.jpg',
      );

      expect(
        bild,
        isNull,
        reason:
            'Ein 404 ist kein Bild - der Nutzer bekommt den Platzhalter, '
            'nicht heruntergeladenen Müll.',
      );
    });

    test('das Verwerfen räumt den Zwischenspeicher auf', () async {
      final bild = Uint8List.fromList(<int>[6, 6, 6]);
      ersatz.client = _FakeHttpClient(_Antwort(bytes: bild));
      antworteAufMatchMedia(<String, dynamic>{
        'url':
            'https://example.supabase.co/storage/v1/object/sign/'
            'avatars/sie/avatar.jpg?token=test',
      });

      await dienst.loadPartnerAvatarBytes(
        targetUserId: 'sie',
        path: 'sie/weg.jpg',
      );
      dienst.invalidatePartnerAvatar(targetUserId: 'sie', path: 'sie/weg.jpg');
      await dienst.loadPartnerAvatarBytes(
        targetUserId: 'sie',
        path: 'sie/weg.jpg',
      );

      expect(
        ersatz.client!.abgerufen,
        hasLength(2),
        reason:
            'Nach dem Verwerfen muss neu geladen werden - der Nutzer will '
            'ein aktuelles Bild sehen, nicht den gemerkten alten Stand.',
      );
    });
  });
}
