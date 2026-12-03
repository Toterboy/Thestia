// Die Vorstellungs-Sichtbarkeit (Punkt 6 der Betreiber-Liste).
//
// ANLASS (03.12.2026, Betreiber): neue Einstellung "Ob andere die
// Vorstellung sehen können".
//
// WAS HIER GEPRÜFT WIRD:
//   * Migration 230 legt die Spalte an und maskiert die Vorstellung an
//     JEDER Ausgabestelle (Projektion, View, Chat-Partner, Quiz),
//   * die kopierten Live-Körper haben nichts vom Vorgänger verloren
//     (Zeitzone, Verifikationsstatus, Sichtbarkeitsfilter),
//   * der App-Schalter kennt den Wert (Default an, JSON, copyWith),
//   * beide Sprachen kennen die Texte.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/l10n/strings/einstellungen.dart';
import 'package:thestia/models/settings/app_settings.dart';

void main() {
  final migration = File(
    'supabase/migrations/230_intro_visibility.sql',
  ).readAsStringSync();

  group('Die Migration 230', () {
    test('legt die Spalte an (Standard: sichtbar)', () {
      expect(
        migration,
        contains(
          'ADD COLUMN IF NOT EXISTS show_intro boolean NOT NULL DEFAULT true',
        ),
        reason:
            'Der Default true hält Bestandskonten unverändert - '
            'dieselbe Regel wie in Migration 222.',
      );
      expect(migration, contains('BEGIN;'));
      expect(migration, contains('COMMIT;'));
    });

    test('maskiert an ALLEN vier Ausgabestellen', () {
      // 1) Die Projektion (deckt get_public_profile/get_public_profiles
      //    und damit Profil-Detail, Likes und Listen ab).
      final jsonb = migration.substring(
        migration.indexOf('CREATE OR REPLACE FUNCTION public.profile_to_jsonb'),
        migration.indexOf('DROP VIEW IF EXISTS'),
      );
      expect(jsonb, contains('show_intro'));
      expect(jsonb, contains("ELSE '' END"), reason: 'Text weg.');
      expect(jsonb, contains('ELSE NULL END'), reason: 'Audio weg.');
      expect(
        jsonb,
        contains('p.user_id = auth.uid()'),
        reason:
            'Der EIGENE Text bleibt sichtbar - der Schalter steuert nur, '
            'was andere sehen.',
      );

      // 2) Die View (deckt Find your Spark, Kategorien und die
      //    Match-Liste ab - dort lesen die Filter die Intro-Spalten).
      final view = migration.substring(
        migration.indexOf('DROP VIEW IF EXISTS'),
        migration.indexOf(
          'CREATE OR REPLACE FUNCTION public.get_match_partner_profile',
        ),
      );
      expect(view, contains('show_intro'));
      expect(
        view,
        contains('REVOKE ALL ON public.public_profiles'),
        reason:
            'Nach dem DROP+CREATE müssen die Rechte wieder entzogen sein '
            '(dieselbe Regel wie in 219/222).',
      );

      // 3) Der Chat-/Quiz-Partner (eigener Körper aus 145).
      final partner = migration.substring(
        migration.indexOf(
          'CREATE OR REPLACE FUNCTION public.get_match_partner_profile',
        ),
        migration.indexOf(
          'CREATE OR REPLACE FUNCTION public.start_quiz_attempt',
        ),
      );
      expect(partner, contains('show_intro'));

      // 4) Der Quiz-Zug (Körper aus 141) - sonst würde das Kennenlern-
      //    Quiz die verborgene Vorstellung zitieren.
      final quiz = migration.substring(
        migration.indexOf(
          'CREATE OR REPLACE FUNCTION public.start_quiz_attempt',
        ),
        migration.indexOf('Fail-Fast'),
      );
      expect(quiz, contains('show_intro'));
      expect(
        quiz,
        contains("case when p.show_intro then coalesce(p.intro_text, '')"),
      );
    });

    test('die kopierten Live-Körper sind vollständig', () {
      // Das sind die Felder, die MIGRATION 219 einmal still verloren
      // hat - ihre Prüfung gehört zum Kopieren dazu (Vorbild 222).
      expect(migration, contains('AT TIME ZONE'), reason: 'Zeitzone fehlt.');
      expect(
        migration,
        contains("'is_verified'"),
        reason: 'Verifikation fehlt.',
      );
      expect(
        migration,
        contains('profile_discovery_visible_full'),
        reason: 'Der Sichtbarkeitsfilter der View fehlt.',
      );
      expect(
        migration,
        contains('profile_effective_age'),
        reason: 'Das wirksame Alter (Jugendschutz) fehlt.',
      );
    });

    test('der Fail-Fast prüft jede Stelle namentlich', () {
      for (final name in [
        'profile_to_jsonb',
        'public_profiles',
        'get_match_partner_profile',
        'start_quiz_attempt',
      ]) {
        expect(
          migration,
          contains(name),
          reason: 'Der Fail-Fast muss $name namentlich prüfen.',
        );
      }
      expect(
        migration,
        contains("RAISE EXCEPTION 'Sicherheitscheck fehlgeschlagen:%'"),
        reason:
            'Ohne Abbruch würde eine spätere Migration die Maske still '
            'zurücknehmen.',
      );
    });
  });

  group('Der App-Schalter', () {
    test('ist standardmäßig an und überlebt den JSON-Weg', () {
      expect(AppSettings.defaults().showIntro, isTrue);
      final aus = AppSettings.defaults().copyWith(showIntro: false);
      expect(aus.showIntro, isFalse);
      final wieder = AppSettings.fromJson(aus.toJson());
      expect(
        wieder.showIntro,
        isFalse,
        reason: 'Sonst springt der Schalter nach Neustart zurück.',
      );
      // copyWith ohne Wert ändert nichts.
      expect(AppSettings.defaults().copyWith().showIntro, isTrue);
    });

    test('beide Sprachen kennen Titel und Untertitel', () {
      final de = stringsEinstellungen['de']!;
      final en = stringsEinstellungen['en']!;
      for (final key in ['settings.showIntro', 'settings.showIntroSub']) {
        expect(de.containsKey(key), isTrue, reason: 'Deutsch: $key fehlt.');
        expect(en.containsKey(key), isTrue, reason: 'Englisch: $key fehlt.');
      }
      // Der Untertitel muss die Folge nennen - sonst tut der Nutzer
      // etwas, dessen Wirkung er nicht kennt.
      expect(de['settings.showIntroSub'], contains('unsichtbar'));
      expect(en['settings.showIntroSub'], contains('hidden'));
    });
  });
}
