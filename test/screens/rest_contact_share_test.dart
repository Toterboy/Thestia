// Die übrigen Wege von "Mit anderen verbinden" (eigene Einträge,
// Teilen, Kopieren, Zwischenablage).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/qr/contact_share_screen.dart offene Zeilen - die
// eigenen Einträge (anlegen, mitteilen, prüfen) und die beiden
// Ausführungswege Teilen und Kopieren samt der Leerung der
// Zwischenablage.
//
// DER GRUND: Die Kontaktdaten sind personenbezogen. Sie stehen nach
// dem Kopieren in der Zwischenablage - und dort bleiben sie, bis ihn
// etwas anderes überschreibt. Deshalb leert die App sie nach 60
// Sekunden (wenn noch immer dasselbe drin steht). Und ein eigener
// Eintrag ohne Namen wäre im geteilten Text eine leere Zeile vor dem
// Handle - das wird vorher abgewiesen.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein gespeicherter eigener Eintrag wird wieder angezeigt,
//   * ein eigener Eintrag wird mitgespeichert (nicht nur angezeigt),
//   * ein halber eigener Eintrag (nur Name oder nur Handle) wird
//     abgewiesen,
//   * das Teilen schickt Telefon und Einträge mit,
//   * kaputte Eingaben werden beim Teilen wie beim Kopieren gemeldet,
//   * ein leeres Profil wird gemeldet (nicht still geteilt),
//   * die Zwischenablage wird nach 60 Sekunden geleert,
//   * die nicht empfohlenen Apps lassen sich einschalten.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/contact_share_profile.dart';
import 'package:thestia/providers/profile/contact_share_provider.dart';
import 'package:thestia/screens/qr/contact_share_screen.dart';
import 'package:thestia/services/storage/secure_contact_share_store.dart';

import '../support/plugin_mocks.dart';

/// Der Kanal des Teilens (das Plugin gibt es auf dem Testrechner nicht).
const MethodChannel shareKanal = MethodChannel(
  'dev.fluttercommunity.plus/share',
);

/// Der Speicher als Attrappe (mit dem Stand, den der Test vorgibt).
class _Speicher extends SecureContactShareStore {
  _Speicher();

  /// Wie oft wurde gespeichert?
  int speicherAufrufe = 0;

  /// Das Profil, das der Speicher hält (und beim Laden liefert).
  ContactShareProfile profil = const ContactShareProfile();

  @override
  Future<ContactShareProfile> load() async => profil;

  @override
  Future<void> save(ContactShareProfile profil) async {
    speicherAufrufe++;
    this.profil = profil;
  }
}

void main() {
  late _Speicher speicher;

  /// Die geteilten Texte (was an das Plugin ging).
  final List<String> geteilteTexte = <String>[];

  /// Der Inhalt der Zwischenablage (was das System gemerkt hat).
  String? zwischenablage;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    mockKeystore();
  });

  setUp(() {
    speicher = _Speicher();
    geteilteTexte.clear();
    zwischenablage = null;

    // DAS TEILEN: Der Ersatz merkt sich den Text - und liefert Erfolg.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareKanal, (anfrage) async {
          if (anfrage.method == 'share') {
            final args = (anfrage.arguments as Map?) ?? const {};
            geteilteTexte.add('${args['text']}');
            return 'geteilt';
          }
          return null;
        });

    // DIE ZWISCHENABLAGE: Ohne Ersatz wartet der Aufruf im Test endlos.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (anfrage) async {
          if (anfrage.method == 'Clipboard.setData') {
            final args = (anfrage.arguments as Map?) ?? const {};
            zwischenablage = '${args['text']}';
            return null;
          }
          if (anfrage.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': zwischenablage};
          }
          return null;
        });
  });

  /// Baut den Screen.
  Future<void> zeigeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          contactShareStoreProvider.overrideWithValue(speicher),
        ],
        child: const MaterialApp(home: ContactShareScreen()),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Lässt die Meldung (SnackBar) verschwinden.
  Future<void> meldungWeg(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.pump();
  }

  /// Tippt einen Knopf am unteren Rand.
  Future<void> knopfTippen(WidgetTester tester, Finder knopf) async {
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Schaltet Signal ein (der erste Schalter der Liste).
  Future<void> signalEinschalten(WidgetTester tester) async {
    final schalter = find.ancestor(
      of: find.text(L10n.tWithoutContext('contactShare.signal')),
      matching: find.byType(SwitchListTile),
    );
    final knopf = find.descendant(of: schalter, matching: find.byType(Switch));
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('Die eigenen Einträge', () {
    testWidgets('ein gespeicherter Eintrag wird wieder angezeigt', (
      tester,
    ) async {
      speicher.profil = const ContactShareProfile(
        entries: [
          ContactShareEntry(
            app: 'custom',
            label: 'Privat',
            handle: '@mia',
            custom: true,
          ),
        ],
      );

      await zeigeScreen(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text('Privat'),
        findsOneWidget,
        reason: 'Der Name des eigenen Eintrags muss wieder da sein.',
      );
      expect(find.text('@mia'), findsOneWidget);
    });

    testWidgets('ein eigener Eintrag wird mitgespeichert', (tester) async {
      await zeigeScreen(tester);

      final neuerEintrag = find.text(
        L10n.tWithoutContext('contactShare.addCustom'),
      );
      await tester.ensureVisible(neuerEintrag);
      await tester.pump();
      await tester.tap(neuerEintrag);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // DIE BEIDEN FELDER DES EIGENEN EINTRAGS: Name und Handle (das
      // Telefonfeld steht davor).
      final felder = find.byType(TextField);
      await tester.enterText(felder.at(1), 'Ferienhaus');
      await tester.enterText(felder.at(2), 'Schlüssel liegt unter der Matte');
      await tester.pump();

      await knopfTippen(
        tester,
        find.text(L10n.tWithoutContext('contactShare.save')),
      );

      expect(
        speicher.speicherAufrufe,
        1,
        reason: 'Der eigene Eintrag muss beim Speichern mitgehen.',
      );
      expect(
        speicher.profil.entries.any(
          (e) => e.custom && e.handle == 'Schlüssel liegt unter der Matte',
        ),
        isTrue,
        reason: 'Der eigene Eintrag steht im gespeicherten Profil.',
      );
    });

    testWidgets('ein halber eigener Eintrag wird abgewiesen', (tester) async {
      await zeigeScreen(tester);

      final neuerEintrag = find.text(
        L10n.tWithoutContext('contactShare.addCustom'),
      );
      await tester.ensureVisible(neuerEintrag);
      await tester.pump();
      await tester.tap(neuerEintrag);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // NUR DER NAME - das Handle fehlt (das Telefonfeld steht davor).
      final felder = find.byType(TextField);
      await tester.enterText(felder.at(1), 'Ferienhaus');
      await tester.pump();

      await knopfTippen(
        tester,
        find.text(L10n.tWithoutContext('contactShare.save')),
      );

      expect(
        find.text(L10n.tWithoutContext('contactShare.customNeedsName')),
        findsOneWidget,
        reason:
            'Ein Eintrag ohne Handle wäre im geteilten Text eine leere '
            'Zeile - er wird vorher abgewiesen.',
      );
      expect(speicher.speicherAufrufe, isZero);
    });
  });

  group('Das Teilen', () {
    testWidgets('schickt Telefon und Einträge mit', (tester) async {
      await zeigeScreen(tester);

      await tester.enterText(find.byType(TextField), '+49 170 1234567');
      await tester.pump();
      await signalEinschalten(tester);
      await tester.enterText(find.byType(TextField).at(1), '@hans');
      await tester.pump();

      await knopfTippen(
        tester,
        find.text(L10n.tWithoutContext('contactShare.share')),
      );

      expect(geteilteTexte, hasLength(1));
      final text = geteilteTexte.single;
      expect(
        text,
        contains('+49 170 1234567'),
        reason: 'Die Telefonnummer gehört in den geteilten Text.',
      );
      expect(
        text,
        contains('Signal: @hans'),
        reason:
            'Jeder Eintrag steht mit seinem Namen im Text - sonst '
            'weiß die andere Seite nicht, was "@hans" bedeutet.',
      );
    });

    testWidgets('eine kaputte Eingabe wird gemeldet', (tester) async {
      await zeigeScreen(tester);

      // SIGNAL OHNE HANDLE: Die Prüfung muss vor dem Teilen greifen.
      await signalEinschalten(tester);
      await knopfTippen(
        tester,
        find.text(L10n.tWithoutContext('contactShare.share')),
      );

      expect(
        find.text(L10n.tWithoutContext('contactShare.handleMissing')),
        findsOneWidget,
      );
      expect(geteilteTexte, isEmpty);
    });

    testWidgets('ein leeres Profil wird gemeldet', (tester) async {
      await zeigeScreen(tester);

      await knopfTippen(
        tester,
        find.text(L10n.tWithoutContext('contactShare.share')),
      );

      expect(
        find.text(L10n.tWithoutContext('contactShare.empty')),
        findsOneWidget,
        reason:
            'Ein leeres Profil zu teilen wäre ein leeres Blatt - es '
            'wird gemeldet statt still geteilt.',
      );
    });
  });

  group('Das Kopieren', () {
    testWidgets('eine kaputte Eingabe wird gemeldet', (tester) async {
      await zeigeScreen(tester);

      await signalEinschalten(tester);
      await knopfTippen(
        tester,
        find.text(L10n.tWithoutContext('contactShare.copy')),
      );

      expect(
        find.text(L10n.tWithoutContext('contactShare.handleMissing')),
        findsOneWidget,
      );
      expect(zwischenablage, isNull);
    });

    testWidgets('ein leeres Profil wird gemeldet', (tester) async {
      await zeigeScreen(tester);

      await knopfTippen(
        tester,
        find.text(L10n.tWithoutContext('contactShare.copy')),
      );

      expect(
        find.text(L10n.tWithoutContext('contactShare.empty')),
        findsOneWidget,
      );
    });

    testWidgets('die Zwischenablage wird nach 60 Sekunden geleert', (
      tester,
    ) async {
      await zeigeScreen(tester);

      await tester.enterText(find.byType(TextField), '+49 170 1234567');
      await tester.pump();
      await knopfTippen(
        tester,
        find.text(L10n.tWithoutContext('contactShare.copy')),
      );

      expect(
        find.text(L10n.tWithoutContext('contactShare.copied')),
        findsOneWidget,
        reason: 'Das Kopieren wird bestätigt.',
      );
      expect(
        zwischenablage,
        contains('+49 170 1234567'),
        reason: 'Die Nummer liegt jetzt in der Zwischenablage.',
      );

      // DIE 60 SEKUNDEN: Danach leert die App die Zwischenablage -
      // aber nur, wenn noch immer dasselbe drin steht.
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(seconds: 6));
      }
      await tester.pump();
      await tester.pump();

      expect(
        zwischenablage,
        '',
        reason:
            'Telefonnummern dürfen nicht in der Zwischenablage '
            'liegen bleiben - wer das Handy in die Hand nimmt, '
            'könnte sie sehen.',
      );
      await meldungWeg(tester);
    });
  });

  group('Die Apps', () {
    testWidgets('die nicht empfohlenen lassen sich einschalten', (
      tester,
    ) async {
      await zeigeScreen(tester);

      // INSTAGRAM: Eine nicht empfohlene App - ihr Schalter sitzt
      // weiter unten in der Liste.
      final schalter = find.ancestor(
        of: find.text(L10n.tWithoutContext('contactShare.instagram')),
        matching: find.byType(SwitchListTile),
      );
      final knopf = find.descendant(
        of: schalter,
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(tester.takeException(), isNull);
      expect(
        tester
            .widget<SwitchListTile>(
              find.ancestor(
                of: find.text(L10n.tWithoutContext('contactShare.instagram')),
                matching: find.byType(SwitchListTile),
              ),
            )
            .value,
        isTrue,
        reason: 'Der Schalter der nicht empfohlenen App muss umgehen.',
      );
    });
  });
}
