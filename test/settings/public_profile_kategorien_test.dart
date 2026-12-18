// "Was andere über mich sehen" - in Kategorien (NUTZERWUNSCH 19.12.2026).
//
// DER NUTZERWUNSCH: "Ganz viele Buttons - übersichtlicher machen, in
// Kategorien (z. B. Icon/Überschrift 'Präferenzen' und darunter die
// Buttons zu den Präferenzen, usw.)."
//
// WAS HIER GEPRÜFT WIRD:
//   * die Schalter stehen in drei Kategorien mit Symbol und Überschrift
//     ("Vorstellung", "Musik", "Gewohnheiten"),
//   * jeder Schalter steckt in der Karte seiner Kategorie - die Musik-
//     Schalter bei der Musik, die Gewohnheiten bei den Gewohnheiten,
//   * die Schalter selbst sind unverändert (acht Stück, alle da).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/screens/settings/public_profile_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';

/// Der Speicher im RAM (die Einstellungen werden dort abgelegt).
class _Speicher implements LocalStorage {
  final Map<String, String> _daten = <String, String>{};

  @override
  Future<void> saveString(String key, String value) async =>
      _daten[key] = value;

  @override
  Future<String?> getString(String key) async => _daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      _daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) async =>
      _daten[key] == null ? null : _daten[key] == 'true';

  @override
  Future<void> remove(String key) async => _daten.remove(key);

  @override
  Future<void> saveInt(String key, int value) async =>
      _daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      _daten[key] == null ? null : int.tryParse(_daten[key]!);
}

void main() {
  /// Baut das Untermenü.
  Future<void> zeige(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [localStorageProvider.overrideWithValue(_Speicher())],
        child: const MaterialApp(home: PublicProfileScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Die Karte, in der ein Text steht (null = in keiner).
  Card karteZu(WidgetTester tester, String key) {
    return tester.widget<Card>(
      find.ancestor(
        of: find.text(L10n.tWithoutContext(key)),
        matching: find.byType(Card),
      ),
    );
  }

  testWidgets('die Schalter stehen in drei Kategorien', (tester) async {
    await zeige(tester);

    // NUTZERWUNSCH (19.12.2026): "in Kategorien (z. B.
    // Icon/Überschrift ... und darunter die Buttons)". Die drei
    // Überschriften mit ihren Symbolen sind die Griffe durch die
    // lange Liste.
    for (final kategorie in <String>[
      'settings.kategorieVorstellung',
      'settings.kategorieMusik',
      'settings.kategorieGewohnheiten',
    ]) {
      expect(
        find.text(L10n.tWithoutContext(kategorie)),
        findsOneWidget,
        reason: 'Die Kategorie $kategorie muss als Überschrift da sein.',
      );
    }
    expect(find.byIcon(Icons.record_voice_over_outlined), findsOneWidget);
    expect(find.byIcon(Icons.music_note_outlined), findsOneWidget);
    expect(find.byIcon(Icons.local_cafe_outlined), findsOneWidget);
  });

  testWidgets('jeder Schalter steckt in seiner Kategorie', (tester) async {
    await zeige(tester);

    // MUSIK: vier Schalter in einer Karte.
    final musik = karteZu(tester, 'settings.showMusicLiked');
    expect(
      identical(musik, karteZu(tester, 'settings.showMusicDisliked')),
      isTrue,
    );
    expect(
      identical(musik, karteZu(tester, 'settings.showFavoriteSong')),
      isTrue,
    );
    expect(
      identical(musik, karteZu(tester, 'settings.showFavoriteBand')),
      isTrue,
    );

    // GEWOHNHEITEN: drei Schalter in einer eigenen Karte.
    final gewohnheiten = karteZu(tester, 'settings.showHabitsSmoking');
    expect(
      identical(gewohnheiten, karteZu(tester, 'settings.showHabitsAlcohol')),
      isTrue,
    );
    expect(
      identical(gewohnheiten, karteZu(tester, 'settings.showHabitsDrugs')),
      isTrue,
    );

    // UND GETRENNT: Musik ist nicht Gewohnheit.
    expect(
      identical(musik, gewohnheiten),
      isFalse,
      reason:
          'NUTZERWUNSCH 19.12.2026: "übersichtlicher machen, in '
          'Kategorien" - jede Kategorie hat ihre eigene Karte.',
    );

    // DIE VORSTELLUNG steht allein in ihrer Karte (mit ihrem
    // Untertitel).
    final vorstellung = karteZu(tester, 'settings.showIntro');
    expect(identical(vorstellung, musik), isFalse);
    expect(identical(vorstellung, gewohnheiten), isFalse);
  });

  testWidgets('alle acht Schalter sind da', (tester) async {
    await zeige(tester);

    for (final key in <String>[
      'settings.showIntro',
      'settings.showMusicLiked',
      'settings.showMusicDisliked',
      'settings.showFavoriteSong',
      'settings.showFavoriteBand',
      'settings.showHabitsSmoking',
      'settings.showHabitsAlcohol',
      'settings.showHabitsDrugs',
    ]) {
      expect(
        find.text(L10n.tWithoutContext(key)),
        findsOneWidget,
        reason:
            'Der Schalter $key darf durch die Gruppierung nicht '
            'verloren gehen.',
      );
    }
    expect(find.byType(SwitchListTile), findsNWidgets(8));
  });
}
