// Die offenen Wege des Profil-Providers.
//
// ANLASS: Die Coverage-Messung zeigte für
// lib/providers/profile/profile_provider.dart offene Zeilen - und zwar
// genau die, die über Datenverlust entscheiden: die einmalige
// Alt-Daten-Migration, der Umgang mit kaputten Daten und die
// Übernahme der Serverwerte (Verifikation, Vorstellung, Musik).
//
// DER WEG: Der Notifier wird direkt getrieben (ohne Bildschirm) - die
// Speicher sind Attrappen, die MITZEICHNEN, was geschrieben und
// gelöscht wurde. Der Server ist der Fake-Server: er spiegelt die
// geschriebenen Zeilen zurück, so wie es der echte tut.
//
// WAS HIER GEPRÜFT WIRD:
//   * der alte Klartext-Eintrag wird in den sicheren Speicher
//     übernommen und aus dem Klartext entfernt (Migration),
//   * das Profil wird aus dem sicheren Speicher geladen und der
//     Geburtstagshinweis neu berechnet,
//   * kaputte Daten werden verworfen (kein halber Zustand),
//   * die Serverwerte (Verifikation, Vorstellung, Lieblingssong,
//     Geburtstagsstil, Stimmung) werden übernommen,
//   * leere Serverwerte überschreiben vorhandene Werte NICHT,
//   * Interessen umschalten, Foto hinzufügen und entfernen landen
//     im Profil und im Speicher.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Der Speicher im RAM - er merkt sich Schreiben und Löschungen.
class _NotizSpeicher implements LocalStorage {
  final Map<String, String> _daten = <String, String>{};

  /// Die geschriebenen Einträge in der Reihenfolge.
  final List<String> geschrieben = <String>[];

  /// Die gelöschten Schlüssel in der Reihenfolge.
  final List<String> geloescht = <String>[];

  @override
  Future<void> saveString(String key, String value) async {
    geschrieben.add(key);
    _daten[key] = value;
  }

  @override
  Future<String?> getString(String key) async => _daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      _daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) async =>
      _daten[key] == null ? null : _daten[key] == 'true';

  @override
  Future<void> remove(String key) async {
    geloescht.add(key);
    _daten.remove(key);
  }

  @override
  Future<void> saveInt(String key, int value) async =>
      _daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      _daten[key] == null ? null : int.tryParse(_daten[key]!);
}

/// Der Keystore im RAM - ebenfalls mit Mitschrift.
class _NotizKeystore extends SecureProfileStore {
  /// Der Anfangsinhalt des Keystore (null = leer).
  _NotizKeystore({this.inhalt});

  String? inhalt;

  /// Die geschriebenen Werte in der Reihenfolge.
  final List<String> geschrieben = <String>[];

  /// Wurde der Eintrag gelöscht?
  bool geloescht = false;

  @override
  Future<String?> read() async => inhalt;

  @override
  Future<void> write(String value) async {
    geschrieben.add(value);
    inhalt = value;
  }

  @override
  Future<void> delete() async {
    geloescht = true;
    inhalt = null;
  }
}

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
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
  });

  setUp(() {
    server.rpcAntworten.clear();
    server.zeilen.clear();
    server.schreibvorgaenge.clear();
    server.antwortetMitFehler = false;
  });

  /// Lässt die Hintergrund-Arbeit (Laden, Server-Abgleich) fertig werden.
  Future<void> sacken([int schritte = 6]) async {
    for (var i = 0; i < schritte; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
  }

  group('Die Alt-Daten-Migration', () {
    test('der Klartext-Eintrag wandert in den sicheren Speicher', () async {
      final speicher = _NotizSpeicher();
      final alt = jsonEncode(
        const UserProfile(id: 'ich', name: 'Lena', bio: 'Hallo').toJson(),
      );
      await speicher.saveString('user_profile', alt);
      speicher.geschrieben.clear();
      final keystore = _NotizKeystore();

      ProfileNotifier(speicher, keystore);
      await sacken();

      expect(
        keystore.geschrieben,
        contains(alt),
        reason:
            'Der alte Klartext-Eintrag muss in den verschlüsselten '
            'Speicher übernommen werden - sonst ist das Profil nach '
            'dem Update weg.',
      );
      expect(
        speicher.geloescht,
        contains('user_profile'),
        reason:
            'Die Klartext-Kopie muss verschwinden - sie war das '
            'Datenschutz-Problem.',
      );
    });

    test('das Profil wird aus dem sicheren Speicher geladen', () async {
      final heutigerGeburtstag = DateTime(
        DateTime.now().year - 30,
        DateTime.now().month,
        DateTime.now().day,
      );
      final profil = UserProfile(
        id: 'ich',
        name: 'Mira',
        bio: 'Aus Bremen',
        birthDate: heutigerGeburtstag,
      );
      final keystore = _NotizKeystore(inhalt: jsonEncode(profil.toJson()));

      final notifier = ProfileNotifier(_NotizSpeicher(), keystore);
      await sacken();

      expect(notifier.state.name, 'Mira');
      expect(notifier.state.bio, 'Aus Bremen');
      expect(
        notifier.state.birthdayToday,
        isTrue,
        reason:
            'Der Geburtstagshinweis hängt vom Tagesdatum ab und '
            'wird beim Laden neu berechnet - ein gespeicherter '
            'veralteter Wert darf nicht stehen bleiben.',
      );
    });

    test('kaputte Daten werden verworfen', () async {
      final speicher = _NotizSpeicher();
      final keystore = _NotizKeystore(inhalt: '{das ist kein json');

      final notifier = ProfileNotifier(speicher, keystore);
      await sacken();

      expect(
        keystore.geloescht,
        isTrue,
        reason:
            'Kaputte Daten müssen aus dem Keystore verschwinden - '
            'sonst scheitert jeder Start erneut.',
      );
      expect(
        speicher.geloescht,
        contains('user_profile'),
        reason: 'Auch die Alt-Kopie wird mit aufgeräumt.',
      );
      expect(
        notifier.state.name,
        '',
        reason:
            'Nach kaputten Daten startet das Profil leer - nicht '
            'halb gefüllt.',
      );
    });
  });

  group('Die Serverwerte', () {
    test('Verifikation und Vorstellung werden übernommen', () async {
      server.zeilen['profiles'] = <String, dynamic>{
        'is_verified': true,
        'verification_status': 'approved',
        'intro_text': 'Hallo zusammen, ich bin Mira.',
        'intro_audio_path': 'ich/intro.m4a',
        'favorite_song': 'Nur mir',
        'favorite_band': 'Die Ärzte',
        'birthday_style': 'midnight',
        'mood': 'happy',
      };
      final notifier = ProfileNotifier(_NotizSpeicher(), _NotizKeystore());
      await sacken(10);

      expect(notifier.state.isVerified, isTrue);
      expect(notifier.state.introText, 'Hallo zusammen, ich bin Mira.');
      expect(notifier.state.introAudioPath, 'ich/intro.m4a');
      expect(notifier.state.favoriteSong, 'Nur mir');
      expect(notifier.state.favoriteBand, 'Die Ärzte');
      expect(notifier.state.birthdayStyle, 'midnight');
      expect(
        notifier.state.mood,
        'happy',
        reason:
            'Das sind die Werte, die ANDERE sehen - ohne sie stimmt '
            'die Profilvorschau nicht.',
      );
    });

    test('leere Serverwerte überschreiben vorhandene Werte nicht', () async {
      server.zeilen['profiles'] = <String, dynamic>{
        'is_verified': false,
        'verification_status': 'none',
        'intro_text': '',
        'intro_audio_path': '',
        'favorite_song': '',
        'favorite_band': '',
        'birthday_style': '',
        'mood': '',
      };
      final keystore = _NotizKeystore(
        inhalt: jsonEncode(
          const UserProfile(
            id: 'ich',
            name: 'Mira',
            bio: '',
            introText: 'Meine Vorstellung',
            favoriteSong: 'Mein Lied',
          ).toJson(),
        ),
      );
      final notifier = ProfileNotifier(_NotizSpeicher(), keystore);
      await sacken(10);

      expect(
        notifier.state.introText,
        'Meine Vorstellung',
        reason:
            'Ein leerer Serverwert bedeutet "nichts geschrieben" - '
            'er darf die lokale Vorstellung nicht löschen.',
      );
      expect(notifier.state.favoriteSong, 'Mein Lied');
    });
  });

  group('Die Profil-Änderungen', () {
    test('Interessen lassen sich umschalten', () async {
      final notifier = ProfileNotifier(_NotizSpeicher(), _NotizKeystore());
      await sacken();

      await notifier.toggleInterest('Wandern');
      expect(notifier.state.interests, contains('Wandern'));

      await notifier.toggleInterest('Wandern');
      expect(
        notifier.state.interests,
        isEmpty,
        reason: 'Ein zweites Antippen nimmt das Interesse wieder weg.',
      );
    });

    test('Fotos lassen sich hinzufügen und entfernen', () async {
      final keystore = _NotizKeystore();
      final notifier = ProfileNotifier(_NotizSpeicher(), keystore);
      await sacken();

      await notifier.addPhoto('ich/avatar.jpg');
      await notifier.addPhoto('ich/photos/2.jpg');
      expect(notifier.state.photos, <String>[
        'ich/avatar.jpg',
        'ich/photos/2.jpg',
      ]);

      await notifier.removePhotoAt(0);
      expect(
        notifier.state.photos,
        <String>['ich/photos/2.jpg'],
        reason:
            'Nach dem Entfernen rutscht die Liste zusammen - der '
            'Rest bleibt erhalten.',
      );
      expect(
        keystore.geschrieben,
        isNotEmpty,
        reason:
            'Jede Änderung wird gesichert - sonst ist sie nach '
            'einem Neustart weg.',
      );
    });
  });
}
