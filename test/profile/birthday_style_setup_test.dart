import 'package:flutter_test/flutter_test.dart';
import 'package:thestia/widgets/common/birthday_style.dart';

import '../support/l10n_quellen.dart';
import '../support/quelltext.dart';

/// Tests für den Geburtstags-Stil und die neue Einrichtungs-Seite.
///
/// Anlass: der Stil wurde bei einer frischen Registrierung nie abgefragt
/// (erst beim App-Update), und die Vorschau war eine 128-px-Kachel -
/// gemeldet als "zeigt nur das kleine Bild".
void main() {
  group('BirthdayStyle', () {
    test('die fuenf Stile sind fest', () {
      expect(BirthdayStyle.values, [
        'classic',
        'midnight',
        'sage',
        'rose',
        'mono',
      ]);
    });

    test('unbekannter Slug faellt auf classic zurueck', () {
      // Der Wert kommt aus der DB (CHECK-Constraint) und aus altem
      // lokalem State. Ein unbekannter Slug darf das Profil nicht
      // unlesbar machen.
      expect(BirthdayStyle.orDefault(null), 'classic');
      expect(BirthdayStyle.orDefault(''), 'classic');
      expect(BirthdayStyle.orDefault('neon'), 'classic');
      expect(BirthdayStyle.orDefault('midnight'), 'midnight');
    });

    test('isKnown unterscheidet echte von fremden Slugs', () {
      for (final s in BirthdayStyle.values) {
        expect(BirthdayStyle.isKnown(s), isTrue, reason: s);
      }
      expect(BirthdayStyle.isKnown('neon'), isFalse);
      expect(BirthdayStyle.isKnown(''), isFalse);
    });

    test('labelKey bildet die Label-Familie', () {
      for (final s in BirthdayStyle.values) {
        expect(BirthdayStyle.labelKey(s), 'birthday.style.$s');
      }
    });
  });

  group('Einrichtungs-Struktur', () {
    final src = liesQuelltext(
      'lib/screens/onboarding/settings_privacy_once_screen.dart',
    );

    test('die Seitenanzahl stimmt mit den Seiten ueberein', () {
      // KURZ-SETUP (11.12.2026): drei Seiten - Filter, Sicherheit,
      // Richtlinien. Stimmt eine der beiden Zahlen nicht, stimmt die
      // Fortschrittsanzeige nicht.
      expect(src.contains('static const int _pageCount = 3;'), isTrue);
      final count = RegExp(r'questionKey:').allMatches(src).length;
      expect(count, 3, reason: 'PageView braucht genau _pageCount Kinder');
    });

    test('die Passkey- und MFA-Sprungziele passen zur neuen Reihenfolge', () {
      // Passkey und 2FA stehen gemeinsam auf der Sicherheits-Seite
      // (Seite 2). Ein alter Zielindex würde den Nutzer ins Leere
      // schicken.
      expect(src.contains('jumpToPage(1); // Sicherheits-Seite'), isTrue);
      expect(src.contains('jumpToPage(7);'), isFalse);
      expect(src.contains('jumpToPage(8);'), isFalse);
    });
  });

  group('L10n-Schluessel', () {
    final src = liesL10nQuellen();

    test('setupq.birthday existiert in DE und EN', () {
      final deMarker = "  'de': {";
      final enMarker = "  'en': {";
      final de = src.substring(src.indexOf(deMarker), src.indexOf(enMarker));
      final en = src.substring(src.indexOf(enMarker));
      expect(de.contains("'setupq.birthday'"), isTrue);
      expect(en.contains("'setupq.birthday'"), isTrue);
      expect(de.contains("'setup.birthdaySub'"), isTrue);
      expect(en.contains("'setup.birthdaySub'"), isTrue);
    });

    test('jeder Stil hat ein Label in beiden Sprachen', () {
      final deMarker = "  'de': {";
      final enMarker = "  'en': {";
      final de = src.substring(src.indexOf(deMarker), src.indexOf(enMarker));
      final en = src.substring(src.indexOf(enMarker));
      for (final style in BirthdayStyle.values) {
        final key = "'birthday.style.$style'";
        expect(de.contains(key), isTrue, reason: 'DE $key');
        expect(en.contains(key), isTrue, reason: 'EN $key');
      }
    });

    test('setupq.music existiert in DE und EN', () {
      final deMarker = "  'de': {";
      final enMarker = "  'en': {";
      final de = src.substring(src.indexOf(deMarker), src.indexOf(enMarker));
      final en = src.substring(src.indexOf(enMarker));
      expect(de.contains("'setupq.music'"), isTrue);
      expect(en.contains("'setupq.music'"), isTrue);
    });
  });

  group('Musik-Schluessel (Slugs, keine Labels)', () {
    // KURZ-SETUP (11.12.2026): Die Musik-Seite der Einrichtung ist
    // entfallen - der Musik-Geschmack wird im Profil-Edit gepflegt.
    // Die Wache gegen alte Labels wandert mit: `presetMusicGenres`
    // sind deutsche Labels, die das Matching nicht erkennt.
    final profilAufbau = liesQuelltext(
      'lib/screens/profile/parts/profileditaufbau.dart',
    );
    final profilSpeichern = liesQuelltext(
      'lib/screens/profile/parts/profileditspeichern.dart',
    );

    test('das Musik-Widget steht im Profil-Edit', () {
      expect(profilAufbau.contains('MusicTasteEditor'), isTrue);
    });

    test('es benutzt das Slug-Widget, nicht die alten Labels', () {
      // Gegenprobe zur Absicht: `presetMusicGenres` sind deutsche
      // Labels. Die wanderten ungefiltert nach profiles.music_liked,
      // wo das Matching Slugs erwartet - die Angabe wirkte dann nicht.
      expect(profilAufbau.contains('presetMusicGenres'), isFalse);
    });

    test('Lied und Band werden serverseitig gespeichert', () {
      expect(profilSpeichern.contains("'favorite_song'"), isTrue);
      expect(profilSpeichern.contains("'favorite_band'"), isTrue);
    });
  });
}
