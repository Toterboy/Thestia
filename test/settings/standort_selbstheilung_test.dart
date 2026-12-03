// Die Standort-Selbstheilung für die Entfernungs-Anzeige (Punkt 5).
//
// ANLASS (03.12.2026, Betreiber-Liste): "Entfernung wird nicht
// angezeigt obwohl Feature an". Die Live-Diagnose zeigte: BEIDE Konten
// mit angeschaltetem Schalter hatten KEINE Zeile in
// `profile_locations` - und ohne die Zeile liefert
// `profile_distance_km` dauerhaft null.
//
// WAS HIER GEPRÜFT WIRD: die Verkabelung im Quelltext, in der richtigen
// Reihenfolge. Das Verhalten der Einzelteile prüfen die eigenen
// Testdateien (supabase_database_service_test, einstellungen_
// privatsphaere_test).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/strings/einstellungen.dart';

void main() {
  final einstellungen = File(
    'lib/providers/settings/settings_provider.dart',
  ).readAsStringSync();
  final standort = File(
    'lib/providers/settings/settings_standort.dart',
  ).readAsStringSync();
  final provider = File(
    'lib/providers/settings/standort_anzeige_provider.dart',
  ).readAsStringSync();
  final datenschutz = File(
    'lib/widgets/settings/privacy_section.dart',
  ).readAsStringSync();

  group('Die Selbstheilung (Einstellungen)', () {
    test('refreshServerSwitches startet die Heilung', () {
      expect(
        einstellungen,
        contains('heileStandortFuerEntfernungsAnzeige('),
        reason:
            'Der Schalter wird beim App-Start gespiegelt - dort muss die '
            'Standort-Nachholung mitlaufen, sonst bleibt der Befund für '
            'Bestandskonten dauerhaft bestehen.',
      );
      // Die Heilung liegt in der eigenen Datei (1000-Zeilen-Grenze).
      expect(einstellungen, contains("part 'settings_standort.dart';"));
    });

    test('die Heilung prüft in der richtigen Reihenfolge', () {
      // Erst: überhaupt an? Dann: Zeile da? Dann: Berechtigung. Erst
      // DANACH wird die Position angefragt (keine unnötigen
      // Berechtigungs-Dialoge).
      final iSchalter = standort.indexOf('if (!schalterAn');
      final iZeile = standort.indexOf('hasOwnLocation()');
      final iRecht = standort.indexOf('hasLocationPermission()');
      final iHolen = standort.indexOf('getCurrentLocation()');
      final iSpeichern = standort.indexOf('saveOwnLocation(');

      expect(iSchalter, greaterThan(0), reason: 'Schalter-Weg fehlt.');
      expect(iZeile, greaterThan(iSchalter));
      expect(
        iRecht,
        greaterThan(iZeile),
        reason:
            'Ohne Berechtigung darf nicht geholt werden - vor der ersten '
            'Anfrage gehört die Offenlegung vor den Systemdialog.',
      );
      expect(iHolen, greaterThan(iRecht));
      expect(iSpeichern, greaterThan(iHolen));
    });

    test('Fehler dürfen die Heilung nicht brechen', () {
      expect(
        standort,
        contains('} catch (e) {'),
        reason:
            'Ein Netzfehler beim Nachholen darf den App-Start nicht '
            'auslösen - der Weg ist bewusst Best-Effort.',
      );
    });
  });

  group('Der Provider (Server-Stand)', () {
    test('er fragt die Koordinatenzeile ab und kennt "unbekannt"', () {
      expect(provider, contains('hasOwnLocation()'));
      expect(
        provider,
        contains('SupabaseService.isInitialized'),
        reason:
            'Ohne Supabase (Demo, Test, Limit-Modus) ist der Zustand '
            'unbekannt - dann wird KEIN Hinweis behauptet.',
      );
      expect(provider, contains('FutureProvider<bool?>'));
    });
  });

  group('Der Datenschutz-Screen', () {
    test('nutzt die vier Texte der Warnung', () {
      for (final key in [
        'settings.distanceNoLocation',
        'settings.distanceSaveLocation',
        'settings.distanceLocationSaved',
        'settings.distanceLocationFailed',
      ]) {
        expect(
          datenschutz,
          contains(key),
          reason: 'Der Screen muss $key verwenden.',
        );
      }
      // Der Hinweis hängt am Schalter UND am Server-Stand.
      expect(datenschutz, contains('settings.showDistance && standortFehlt'));
      // Das Nachholen beginnt mit der Offenlegung (Google Play).
      expect(datenschutz, contains('ensureLocationDisclosure('));
      // Nach dem Speichern wird neu geprüft - sonst bleibt der Hinweis.
      expect(
        datenschutz,
        contains('ref.invalidate(standortAufServerProvider)'),
      );
    });

    test('die Texte gibt es in BEIDEN Sprachen', () {
      final de = stringsEinstellungen['de']!;
      final en = stringsEinstellungen['en']!;
      for (final key in [
        'settings.distanceNoLocation',
        'settings.distanceSaveLocation',
        'settings.distanceLocationSaved',
        'settings.distanceLocationFailed',
      ]) {
        expect(de.containsKey(key), isTrue, reason: 'Deutsch: $key fehlt.');
        expect(en.containsKey(key), isTrue, reason: 'Englisch: $key fehlt.');
      }
    });
  });
}
