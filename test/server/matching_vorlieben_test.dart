// Regressionstest für das Matching (Migration 242, 11.12.2026).
//
// BEFUNDE, die hier festgehalten werden:
//
//   [REGRESSION] "Find your Spark" sortierte seit Migration 088 rein
//     zufällig - das Scoring aus 074/076 (Nähe, gemeinsame Interessen,
//     Musik) ging bei einer Überarbeitung verloren. Der Betreiber:
//     "Es soll ja eigentlich mehr so gefiltert sein, nach dem was man
//     selbst eingestellt hat."
//   [MEDIUM] Der Zufallschat ignorierte die Gender-Präferenzen und
//     paarte nicht nach gemeinsamen Interessen - dabei ist dort der
//     Wunsch "herausfinden, was wir gemeinsam haben".
//   [ALTERSSCHUTZ] Die Kategorien-Ansichten zeigten auch Konten ohne
//     Altersnachweis und rechneten mit dem DEKLARIERTEN statt mit dem
//     effektiven Alter - gegen die Regel "keine Vorschlagsliste ohne
//     Altersnachweis" aus 234.
//
// Der Test ist statisch: er liest die Migrationsdatei wie sie ist.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Migration 242: Matching nach den eigenen Einstellungen', () {
    late String migration;

    setUpAll(() {
      migration = File('supabase/migrations/242_matching_preferences.sql')
          .readAsStringSync();
    });

    /// Der Rumpf einer Funktion (ohne Kommentare - die erwähnen alte
    /// Zustände nur in der Erklärung).
    String rumpf(String funktion) {
      final klein = migration.toLowerCase();
      final start = klein.indexOf('function public.$funktion');
      expect(start, greaterThan(-1), reason: '$funktion fehlt');
      final asMarker = klein.indexOf(r'as $$', start);
      expect(
        asMarker,
        greaterThan(start),
        reason: '$funktion ist nicht zu Ende',
      );
      final ende = migration.indexOf(r'$$;', asMarker);
      expect(
        ende,
        greaterThan(asMarker),
        reason: '$funktion ist nicht zu Ende',
      );
      return migration
          .substring(asMarker, ende)
          .replaceAll(RegExp(r'--[^\n]*'), '');
    }

    test('Find your Spark sortiert nach Score, nicht nach Zufall', () {
      final koerper = rumpf('get_find_match_candidates');
      expect(
        koerper.contains('match_score'),
        isTrue,
        reason:
            'Das Scoring (Nähe, gemeinsame Interessen, Musik) ist seit '
            '088 verloren - ohne es ignoriert die Reihenfolge alles, was '
            'der Nutzer eingestellt hat.',
      );
      expect(
        koerper.contains('ORDER BY match_score DESC, random()'),
        isTrue,
        reason: 'Zufall bleibt nur der Gleichstands-Tiebreaker.',
      );
    });

    test('die Kategorien-Ansicht sortiert ebenfalls nach Score', () {
      final koerper = rumpf('get_find_match_by_category');
      expect(koerper.contains('match_score'), isTrue);
      expect(koerper.contains('ORDER BY match_score DESC, random()'), isTrue);
    });

    test('keine Vorschlagsliste ohne Altersnachweis', () {
      for (final funktion in [
        'get_find_match_by_category',
        'get_find_match_categories',
      ]) {
        final koerper = rumpf(funktion);
        expect(
          koerper.contains('coalesce(cand.is_verified, false)'),
          isTrue,
          reason:
              '$funktion: ein Konto ohne Altersnachweis darf in keiner '
              'Vorschlagsliste auftauchen (Regel aus 234).',
        );
        expect(
          koerper.contains(
            'public.profile_effective_age(cand.birth_date, cand.verified_age)',
          ),
          isTrue,
          reason:
              '$funktion: das Alter zählt als effektives Alter - ein '
              'erfundenes Geburtsdatum darf die Altersgrenze nicht '
              'auflösen.',
        );
      }
    });

    test('der Zufallschat achtet auf die Gender-Präferenzen', () {
      final koerper = rumpf('random_chat_pair_allowed');
      expect(
        koerper.contains('gender_preferences'),
        isTrue,
        reason:
            '"Ich suche Frauen" galt im Zufallschat bisher nicht - dort '
            'wurde nur nach Alter gepaart.',
      );
      expect(
        RegExp('pb\\.gender = ANY\\(pa\\.gender_preferences\\)')
            .hasMatch(koerper),
        isTrue,
        reason: 'Die Prüfung muss in BEIDE Richtungen gehen.',
      );
      expect(
        RegExp('pa\\.gender = ANY\\(pb\\.gender_preferences\\)')
            .hasMatch(koerper),
        isTrue,
      );
    });

    test('der Zufallschat bevorzugt gemeinsame Interessen', () {
      final koerper = rumpf('join_random_chat');
      expect(
        koerper.contains('interests'),
        isTrue,
        reason:
            'Unter den passenden Wartenden sollen die mit den meisten '
            'Gemeinsamkeiten zuerst kommen.',
      );
      expect(
        koerper.contains('DESC'),
        isTrue,
        reason: 'Die Überschneidungen zählen absteigend.',
      );
    });
  });

  group('Migration 243: Dating-Hour-Traits', () {
    late String migration;

    setUpAll(() {
      migration = File('supabase/migrations/243_dating_hour_traits.sql')
          .readAsStringSync();
    });

    test('die gesuchte Eigenschaft fließt als weicher Faktor ein', () {
      // Die Einstellung verspricht es wörtlich ("Dies fließt als
      // weicher Faktor bei den Funken-Vorschlägen ein") - vorher wurde
      // nur nach Alter und Gender-Mix gepaart.
      expect(migration.contains('preferredTrait'), isTrue);
      expect(
        migration.contains('v_user_trait'),
        isTrue,
        reason: 'Die Eigenschaft muss in die Paarung einfließen.',
      );
      expect(
        migration.contains('intro_text'),
        isTrue,
        reason:
            'Gesucht wird, wer die Eigenschaft in seiner Vorstellung '
            'nennt ("Humor" gesucht -> die Vorstellung erwähnt Humor).',
      );
    });

    test('die harten Regeln bleiben unverändert', () {
      expect(
        migration.contains('verification_granted(v_user.user_id)'),
        isTrue,
      );
      expect(migration.contains('dh_gender_compatible'), isTrue);
      expect(
        migration.contains('guardian_usage_time_allows(q.user_id)'),
        isTrue,
      );
      expect(migration.contains('age_compatible_bidirectional'), isTrue);
    });
  });
}
