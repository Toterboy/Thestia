// Der Demo-Anmelde-Dienst (ohne Server).
//
// ANLASS (30.11.2026): Die Coverage-Messung zeigte für
// lib/services/auth/auth_service.dart 25 offene Zeilen bei 54,5 % -
// die Anmeldewege des Demo-Modus waren ungetestet.
//
// WAS HIER GEPRÜFT WIRD:
//   * die Registrierung speichert nur einen SALZIGEN Hash (kein Passwort),
//   * der Login prüft gegen den Hash (falsches Passwort wird abgewiesen),
//   * OHNE registriertes Konto schlägt der Login fehl (kein Auth-Bypass),
//   * die Passkey-Anmeldung sagt, dass sie im Demo-Modus fehlt,
//   * logout/deleteAccount räumen auf.
//
// DIE ZEIT: Der Demo-Hash nutzt PBKDF2 mit 600.000 Iterationen (OWASP).
// Pro Hash sind das mehrere hundert Millisekunden - die Tests bekommen
// deshalb ein großzügiges Zeitlimit.
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/services/auth/auth_exception.dart';
import 'package:thestia/services/auth/auth_service.dart';

void main() {
  /// Ein Speicher im RAM (User-ID + Zugangsdaten).
  final daten = <String, String>{};

  late AuthService dienst;

  setUp(() {
    daten.clear();
    dienst = AuthService(
      () async => daten['userId'],
      (v) async => daten['userId'] = v,
      () async => daten['credentials'],
      (v) async => daten['credentials'] = v,
    );
  });

  group('Die Registrierung', () {
    test('speichert einen salzigen Hash, kein Passwort', () async {
      final profil = await dienst.register(
        name: 'Mira',
        email: 'mira@example.org',
        password: 's3cret!',
        birthDate: DateTime(1998, 5, 12),
      );

      expect(profil.name, 'Mira');
      expect(dienst.isLoggedIn, isTrue);
      final gespeichert = daten['credentials']!;
      expect(gespeichert, contains(r'$'));
      expect(
        gespeichert,
        isNot(contains('s3cret!')),
        reason: 'Das Passwort darf nie im Klartext liegen.',
      );
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('Der Login', () {
    test('akzeptiert die richtigen Zugangsdaten', () async {
      await dienst.register(
        name: 'Mira',
        email: 'mira@example.org',
        password: 's3cret!',
        birthDate: DateTime(1998, 5, 12),
      );
      await dienst.logout();

      await dienst.login(email: 'mira@example.org', password: 's3cret!');
      expect(dienst.isLoggedIn, isTrue);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('weist ein falsches Passwort ab', () async {
      await dienst.register(
        name: 'Mira',
        email: 'mira@example.org',
        password: 's3cret!',
        birthDate: DateTime(1998, 5, 12),
      );
      await dienst.logout();

      await expectLater(
        dienst.login(email: 'mira@example.org', password: 'falsch'),
        throwsA(isA<AppException>()),
      );
      expect(dienst.isLoggedIn, isFalse);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('ohne registriertes Konto schlaegt der Login fehl', () async {
      // AUDIT H7: Vorher akzeptierte der Demo-Login JEDE Kombination -
      // ein Auth-Bypass. Jetzt: fail-closed.
      await expectLater(
        dienst.login(email: 'x@y.z', password: 'egal'),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'Meldung',
            contains('registriere'),
          ),
        ),
      );
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('Die Sonderwege', () {
    test('die Passkey-Anmeldung fehlt im Demo-Modus', () async {
      await expectLater(
        dienst.loginWithPasskey(),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'Meldung',
            contains('Demo-Modus'),
          ),
        ),
      );
    });

    test('logout meldet "ausgeloggt"', () async {
      await dienst.register(
        name: 'Mira',
        email: 'mira@example.org',
        password: 's3cret!',
        birthDate: DateTime(1998, 5, 12),
      );
      await dienst.logout();
      expect(dienst.isLoggedIn, isFalse);

      // Und der Speicher meldet beim nächsten Mal auch "ausgeloggt".
      final frisch = AuthService(
        () async => daten['userId'],
        (v) async => daten['userId'] = v,
        () async => daten['credentials'],
        (v) async => daten['credentials'] = v,
      );
      expect(await frisch.restoreSession(), isFalse);
    });

    test('deleteAccount raeumt den Speicher auf', () async {
      await dienst.register(
        name: 'Mira',
        email: 'mira@example.org',
        password: 's3cret!',
        birthDate: DateTime(1998, 5, 12),
      );
      await dienst.deleteAccount();

      expect(dienst.isLoggedIn, isFalse);
      expect(daten['credentials'], isEmpty);
    });
  });

  group('Der Hash', () {
    test('gleiche Zugangsdaten ergeben denselben Hash', () {
      final a = AuthService.hashCredentialsForTest('a@b.c', 'pw');
      expect(AuthService.verifyCredentialsForTest(a, 'a@b.c', 'pw'), isTrue);
      expect(
        AuthService.verifyCredentialsForTest(a, 'a@b.c', 'falsch'),
        isFalse,
      );
    });

    test('ein kaputter Hash wird abgewiesen', () {
      expect(
        AuthService.verifyCredentialsForTest('muell', 'a@b.c', 'pw'),
        isFalse,
      );
      expect(AuthService.verifyCredentialsForTest('', 'a@b.c', 'pw'), isFalse);
      expect(
        AuthService.verifyCredentialsForTest('zz\$zz', 'a@b.c', 'pw'),
        isFalse,
      );
    });
  });

  test('UserProfile wird mit den Angaben gebaut', () async {
    final profil = await dienst.register(
      name: 'Mira',
      email: 'mira@example.org',
      password: 's3cret!',
      gender: 'female',
      birthDate: DateTime(1998, 5, 12),
    );
    expect(profil, isA<UserProfile>());
    expect(profil.gender, 'female');
    expect(profil.birthDate, DateTime(1998, 5, 12));
  });
}
