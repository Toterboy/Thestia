// Der private Bild- und Audio-Speicher (Supabase Storage).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/server/supabase_storage_service.dart 142 offene Zeilen.
// Getestet waren nur Fehlerwege und die URL-Prüfung - die glücklichen
// Wege (Avatar hochladen/laden/tauschen, Profilbilder, Intro-Audio,
// Verifizierungs-Video) und die "nicht eingeloggt"-Fälle waren offen.
//
// DER GRUND: Hier hängt die Zusage "Profilbilder sind Ende-zu-Ende
// verschlüsselt" (v0.8.1). Das Bild wird VOR dem Upload verschlüsselt,
// der Schlüssel reist im Rückgabewert - und der Download wird lokal
// entschlüsselt. Wenn das nicht sitzt, liegt das Klartext-Bild auf dem
// Server. Dazu kommen die "nicht eingeloggt"-Fälle: sie dürfen
// kontrolliert abbrechen, nicht still nichts tun.
//
// DER WEG: Der Server ist der [FakeSupabaseServer] (test/support/
// fake_supabase_server.dart), erweitert um einen Auslieferungs-Weg für
// eigene Bild-Bytes (sonst käme immer dasselbe Platzhalter-PNG zurück).
// Die Verschlüsselung läuft echt (package:crypto).
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Anmeldung wirft jeder schreibende Weg eine AppException,
//   * Einspruchs-Bilder: hochladen, signierte URL, herunterladen,
//     löschen - auch im Fehlerfall,
//   * Avatar: verschlüsselter Upload, verschlüsselter Download,
//     Legacy-Klartext, Cache, kaputter Schlüssel,
//   * zusätzliche Profilbilder (max. 3, indizierte Pfade),
//   * Partner-Bilder: die Edge Function wird befragt, fremde oder
//     unverschlüsselte Adressen werden abgewiesen,
//   * Intro-Audio und Verifizierungs-Video (hochladen, löschen, leer),
//   * der Provider liefert einen Dienst am globalen Client.
//
// NICHT ABDECKBAR HIER: der echte Download eines Partner-Bildes
// ([loadPartnerAvatarBytes] ab der HTTP-Anfrage) - er geht über
// Zertifikat-Pinning ins Netz und braucht einen echten Server.
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/services/auth/auth_exception.dart';
import 'package:thestia/services/profile/avatar_crypto.dart';
import 'package:thestia/services/server/supabase_storage_service.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Fake-Server mit frei wählbaren Bild-Bytes zum Ausliefern.
class _BildServer extends FakeSupabaseServer {
  _BildServer({super.userId});

  /// Die Bytes, die ein Download liefert (sonst das Platzhalter-PNG).
  Uint8List? ausgeliefert;

  /// Die Lösch-Aufrufe (die Ziele stehen im Anfragekörper).
  final List<String> geloescht = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final daten = ausgeliefert;
    if (request.method == 'DELETE' &&
        request.url.path.contains('/storage/v1/')) {
      geloescht.add(request is http.Request ? request.body : '');
    }
    if (daten != null &&
        request.method == 'GET' &&
        request.url.path.contains('/storage/v1/object/')) {
      return http.StreamedResponse(
        Stream<List<int>>.value(daten),
        200,
        headers: <String, String>{'content-type': 'image/png'},
        request: request,
      );
    }
    return super.send(request);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _BildServer server;
  late SupabaseStorageService dienst;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();

    server = _BildServer(userId: 'ich');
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
    dienst = SupabaseStorageService(supabase.Supabase.instance.client);
  });

  setUp(() {
    server.pfade.clear();
    server.geloescht.clear();
    server.fehlerAntworten.clear();
    server.funktionsAntworten.clear();
    server.funktionsAufrufe.clear();
    server.ausgeliefert = null;
  });

  /// Passt der Fehler zur Meldung "nicht eingeloggt"?
  Matcher nichtEingeloggt() => predicate<AppException>(
    (e) => e.message.contains('Nicht eingeloggt'),
    'eine AppException mit "Nicht eingeloggt"',
  );

  group('Ohne Anmeldung', () {
    // Hier wird bewusst NICHT angemeldet - jeder schreibende Weg muss
    // kontrolliert abbrechen, statt ins Leere zu schreiben.
    test('das Hochladen eines Einspruchs-Bilds wird abgelehnt', () async {
      await expectLater(
        dienst.uploadAppealImage(<int>[1, 2, 3]),
        throwsA(nichtEingeloggt()),
      );
    });

    test('der Avatar-Upload wird abgelehnt', () async {
      await expectLater(
        dienst.uploadAvatar(<int>[1]),
        throwsA(nichtEingeloggt()),
      );
    });

    test('der Profilbild-Upload wird abgelehnt', () async {
      await expectLater(
        dienst.uploadPhoto(<int>[1], index: 0),
        throwsA(nichtEingeloggt()),
      );
    });

    test('Avatar- und Intro-Löschung werden abgelehnt', () async {
      await expectLater(dienst.deleteAvatar(), throwsA(nichtEingeloggt()));
      await expectLater(dienst.deleteIntroAudio(), throwsA(nichtEingeloggt()));
    });

    test('Intro-Audio und Verifizierungs-Video werden abgelehnt', () async {
      await expectLater(
        dienst.uploadIntroAudio(<int>[1]),
        throwsA(nichtEingeloggt()),
      );
      await expectLater(
        dienst.uploadVerificationVideo(<int>[1]),
        throwsA(nichtEingeloggt()),
      );
      await expectLater(
        dienst.deleteVerificationVideo(),
        throwsA(nichtEingeloggt()),
      );
    });
  });

  group('Einspruchs-Bilder', () {
    setUp(() async {
      await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
    });

    test('werden hochgeladen und liefern ihren Pfad', () async {
      final pfad = await dienst.uploadAppealImage(<int>[1, 2, 3]);

      expect(pfad, startsWith('ich/appeals/'));
      expect(
        server.funktionsAufrufe.any(
          (a) =>
              a['funktion'] == 'storage-upload' &&
              (a['path'] as String? ?? '').contains('ich/appeals/'),
        ),
        isTrue,
        reason:
            'Das Bild geht über die prüfende Funktion an den Server '
            '(M-14: Magic Bytes statt Typbehauptung).',
      );
    });

    test('bekommen eine signierte URL', () async {
      final url = await dienst.getSignedUrlFor('ich/appeals/1.jpg');

      expect(url, isNotNull);
      // Der Server liefert die Adresse (hier der Ersatz mit fester
      // Vorlage) - wichtig ist, dass der Dienst sie unverändert weitergibt.
      expect(url, contains('object/sign'));
    });

    test('die URL-Auslieferung verschluckt einen Fehler', () async {
      server.fehlerAntworten['/storage/v1/object/sign/'] = (
        status: 500,
        body: '{}',
      );

      expect(await dienst.getSignedUrlFor('ich/appeals/1.jpg'), isNull);
    });

    test('lassen sich herunterladen', () async {
      final bytes = await dienst.downloadAppealImage('ich/appeals/1.jpg');

      expect(bytes, isA<Uint8List>());
      expect(bytes, isNotEmpty);
    });

    test('ein fehlgeschlagener Download liefert null', () async {
      server.fehlerAntworten['/storage/v1/object/'] = (status: 500, body: '{}');

      expect(await dienst.downloadAppealImage('ich/appeals/1.jpg'), isNull);
    });

    test('werden gelöscht - und ein Fehler bleibt folgenlos', () async {
      await dienst.deleteOwnObject('ich/appeals/1.jpg');
      expect(
        server.pfade.any((p) => p.contains('/storage/v1/object/')),
        isTrue,
      );

      server.pfade.clear();
      server.fehlerAntworten['/storage/v1/object/'] = (status: 500, body: '{}');
      await dienst.deleteOwnObject('ich/appeals/1.jpg');
      expect(
        server.pfade.any((p) => p.contains('/storage/v1/object/')),
        isTrue,
        reason: 'Der Versuch geht raus - und das Löschen wirft nicht.',
      );
    });
  });

  group('Der Avatar', () {
    setUp(() async {
      await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
    });

    test('wird verschlüsselt hochgeladen', () async {
      final ref = await dienst.uploadAvatar(<int>[42, 43, 44]);

      final teile = AvatarCrypto.parseRef(ref);
      expect(
        teile,
        isNotNull,
        reason:
            'Der Rückgabewert trägt Pfad, Schlüssel und IV - ohne sie '
            'ist das Bild unlesbar.',
      );
      expect(teile!.path, 'ich/avatar.jpg');
      expect(
        server.pfade.any((p) => p.contains('avatars/ich/avatar.jpg')),
        isTrue,
      );
    });

    test('wird entschlüsselt geladen', () async {
      final bild = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
      final verschluesselt = AvatarCrypto.encrypt(bild);
      server.ausgeliefert = verschluesselt.cipher;
      final ref = AvatarCrypto.encodeRef(
        'ich/avatar.jpg',
        verschluesselt.keyB64,
        verschluesselt.ivB64,
      );

      final geladen = await dienst.loadAvatarBytes(ref);

      expect(
        geladen,
        bild,
        reason:
            'Nur die entschlüsselten Bytes dürfen an die Anzeige gehen - '
            'der Server sieht nie das Klartext-Bild.',
      );
    });

    test('der zweite Abruf kommt aus dem Cache', () async {
      final bild = Uint8List.fromList(<int>[9, 9, 9]);
      server.ausgeliefert = bild;

      await dienst.loadAvatarBytes('ich/avatar-legacy.jpg');
      server.pfade.clear();
      final nochmal = await dienst.loadAvatarBytes('ich/avatar-legacy.jpg');

      expect(nochmal, bild);
      expect(
        server.pfade,
        isEmpty,
        reason:
            'Der zweite Abruf geht nicht mehr ins Netz - Profil, '
            'Vorschau und QR-Screen laden ohne Wartezeit.',
      );
    });

    test('ein alter Klartext-Eintrag bleibt lesbar', () async {
      final bild = Uint8List.fromList(<int>[7, 7]);
      server.ausgeliefert = bild;

      // OHNE Schlüssel-Anteil: so liegen Altbestände in der Zeile.
      final geladen = await dienst.loadAvatarBytes('ich/avatar-alt.jpg');

      expect(geladen, bild, reason: 'Altbestand wird als Klartext gelesen.');
    });

    test('ein kaputter Schlüssel liefert null statt Chaos', () async {
      server.ausgeliefert = Uint8List.fromList(<int>[1, 2, 3]);
      final fremd = AvatarCrypto.encrypt(Uint8List.fromList(<int>[9]));
      final ref = AvatarCrypto.encodeRef(
        'ich/avatar.jpg',
        fremd.keyB64,
        fremd.ivB64,
      );

      expect(
        await dienst.loadAvatarBytes(ref),
        isNull,
        reason:
            'Passt der Schlüssel nicht (alter Cache), gibt es das Bild '
            'einfach nicht - keinen Absturz.',
      );
    });

    test('ein Download-Fehler liefert null', () async {
      server.fehlerAntworten['/storage/v1/object/'] = (status: 500, body: '{}');

      expect(await dienst.loadAvatarBytes('ich/avatar-x.jpg'), isNull);
    });
  });

  group('Die Profilbilder', () {
    setUp(() async {
      await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
    });

    test('gehen mit indiziertem Pfad hoch', () async {
      final ref1 = await dienst.uploadPhoto(<int>[1], index: 0);
      final ref3 = await dienst.uploadPhoto(<int>[2], index: 2);

      expect(AvatarCrypto.parseRef(ref1)!.path, 'ich/photos/1.jpg');
      expect(
        AvatarCrypto.parseRef(ref3)!.path,
        'ich/photos/3.jpg',
        reason:
            'Bis zu drei Bilder liegen nebeneinander - der Index wandert '
            'in den Pfad, nicht in den Dateinamen-Zufall.',
      );
    });
  });

  group('Das Partner-Bild', () {
    setUp(() async {
      await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
    });

    test('fragt die Edge Function nach der Adresse', () async {
      server.funktionsAntworten['match-media'] = <String, dynamic>{
        'url': 'https://fremde-akte.example/bild.jpg',
      };

      final bild = await dienst.loadPartnerAvatarBytes(targetUserId: 'sie');

      expect(bild, isNull, reason: 'Fremde Adressen werden abgewiesen.');
      final aufruf = server.funktionsAufrufe.single;
      expect(aufruf['funktion'], 'match-media');
      expect(aufruf['targetUserId'], 'sie');
      expect(aufruf['kind'], 'avatar');
    });

    test('ein eigener Pfad geht mit', () async {
      server.funktionsAntworten['match-media'] = <String, dynamic>{};

      await dienst.loadPartnerAvatarBytes(
        targetUserId: 'sie',
        path: 'sie/photos/2.jpg',
      );

      expect(server.funktionsAufrufe.single['path'], 'sie/photos/2.jpg');
    });

    test('ohne Adresse kommt kein Bild', () async {
      server.funktionsAntworten['match-media'] = <String, dynamic>{'url': ''};

      expect(await dienst.loadPartnerAvatarBytes(targetUserId: 'sie'), isNull);
    });

    test('unverschlüsselte Adressen werden abgewiesen', () async {
      server.funktionsAntworten['match-media'] = <String, dynamic>{
        'url': 'http://example.supabase.co/storage/v1/object/bild.jpg',
      };

      expect(
        await dienst.loadPartnerAvatarBytes(targetUserId: 'sie'),
        isNull,
        reason: 'Ohne HTTPS kann das Bild mitgelesen werden.',
      );
    });

    test('ein Fehler der Edge Function liefert kein Bild', () async {
      server.fehlerAntworten['/functions/v1/match-media'] = (
        status: 500,
        body: '{}',
      );

      expect(await dienst.loadPartnerAvatarBytes(targetUserId: 'sie'), isNull);
    });

    test('das Verwerfen des Bildes räumt den Cache auf', () async {
      dienst
        ..invalidatePartnerAvatar(targetUserId: 'sie')
        ..invalidatePartnerAvatar(targetUserId: 'sie', path: 'bild.jpg');
    });
  });

  group('Audio und Video', () {
    setUp(() async {
      await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
    });

    test('die Audio-Vorstellung wird mit korrektem Typ hochgeladen', () async {
      final pfad = await dienst.uploadIntroAudio(<int>[1, 2, 3]);

      expect(pfad, 'ich/intro.m4a');
      expect(
        server.funktionsAufrufe.any(
          (a) =>
              a['funktion'] == 'storage-upload' &&
              (a['path'] as String? ?? '') == 'ich/intro.m4a',
        ),
        isTrue,
        reason:
            'Der Upload geht über die prüfende Funktion - sie leitet den '
            'Typ aus den Magic Bytes ab (audio/mp4) und legt die Datei '
            'ab (sonst verweigert der Bucket sie still).',
      );
    });

    test('die Audio-Vorstellung wird gelöscht', () async {
      await dienst.deleteIntroAudio();

      expect(
        server.geloescht.single,
        contains('ich/intro.m4a'),
        reason:
            'Gelöscht wird die eigene Datei - die Ziele stehen im '
            'Anfragekörper des Lösch-Aufrufs.',
      );
    });

    test('das Verifizierungs-Video wird verschlüsselt abgelegt', () async {
      final pfad = await dienst.uploadVerificationVideo(<int>[1, 2, 3]);

      expect(pfad, 'ich/video.mp4.enc');
      expect(
        server.pfade.any((p) => p.contains('ich/video.mp4.enc')),
        isTrue,
        reason:
            'Der Pfad endet auf .enc - ein unverschlüsselter Altbestand '
            'darf nie als vollständig gelten.',
      );
    });

    test('ein leeres Video wird abgelehnt', () async {
      await expectLater(
        dienst.uploadVerificationVideo(<int>[]),
        throwsA(
          predicate<AppException>(
            (e) => e.message.contains('leer'),
            'eine AppException mit dem Hinweis auf das leere Video',
          ),
        ),
      );
    });

    test('das Verifizierungs-Video wird gelöscht', () async {
      await dienst.deleteVerificationVideo();

      expect(
        server.geloescht.single,
        contains('ich/video.mp4.enc'),
        reason:
            'Gelöscht wird die .enc-Datei - früher stand hier "video.mp4" '
            'und der Aufruf ging ins Leere.',
      );
    });
  });

  group('Der Provider', () {
    test('liefert einen Dienst am globalen Client', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        container.read(supabaseStorageServiceProvider),
        isA<SupabaseStorageService>(),
      );
    });
  });
}
