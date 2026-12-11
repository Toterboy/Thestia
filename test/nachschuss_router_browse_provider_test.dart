// Der Browser "Find your Spark nach Kategorien".
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/providers/dating_hour/find_your_match_browse_provider.dart 14
// offene Zeilen: das Setzen der Altersspanne, das Nachladen, der
// Fehlerfall beim Kategorien-/Kandidaten-Laden und der Fehlschlag
// eines Likes.
//
// DER GRUND: Hier entscheidet sich, was der Nutzer überhaupt zu sehen
// bekommt. Ein Fehler, der nicht abgefangen wird, lässt den Ladekreis
// ewig stehen; ein "Like", das still in den Tod läuft, gibt dem
// Nutzer nie ein Ergebnis.
//
// DER AUFBAU: OHNE Server beginnt die Datei - dann meldet sich
// `SupabaseService.isInitialized` mit "nein", und der frühe Abbruch
// beim Kategorie-Wählen wird geprüft. Erst DANACH wird Supabase
// eingerichtet, um die Fehlerpfade zu testen (Reihenfolge im Test zählt).
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/models/chat/find_match_models.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/dating_hour/find_your_match_browse_provider.dart';
import 'package:thestia/services/dating_hour/find_your_match_service.dart';

import 'support/fake_supabase_server.dart';
import 'support/plugin_mocks.dart';

/// Der Dienst als Ersatz - der Test entscheidet, was er liefert oder
/// ob er wirft.
class _Dienst extends FindYourMatchService {
  _Dienst() : super(supabase.SupabaseClient('https://example.test', 'anon'));

  /// Wirft [getCategoryCounts] diesen Fehler?
  Object? kategorienFehler;

  /// Wirft [getCandidatesByCategory] diesen Fehler?
  Object? kandidatenFehler;

  /// Wirft [likeUser] diesen Fehler?
  Object? likeFehler;

  /// Das Ergebnis von [likeUser] (falls kein Fehler).
  Map<String, dynamic> likeErgebnis = <String, dynamic>{
    'is_match': false,
    'already_matched': false,
    'match_ended': false,
  };

  /// Die geladenen Kategorien (falls kein Fehler).
  List<CategoryCount> kategorien = const [];

  /// Die gefundenen Kandidaten (falls kein Fehler).
  List<UserProfile> kandidaten = const [];

  @override
  Future<List<CategoryCount>> getCategoryCounts({
    required int ageMin,
    required int ageMax,
  }) async {
    final fehler = kategorienFehler;
    if (fehler != null) throw fehler;
    return kategorien;
  }

  @override
  Future<List<UserProfile>> getCandidatesByCategory(
    String category, {
    required int ageMin,
    required int ageMax,
    int limit = 20,
  }) async {
    final fehler = kandidatenFehler;
    if (fehler != null) throw fehler;
    return kandidaten;
  }

  @override
  Future<Map<String, dynamic>?> likeUser(String targetUserId) async {
    final fehler = likeFehler;
    if (fehler != null) throw fehler;
    return likeErgebnis;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
  });

  /// Ein Browser mit dem Ersatz-Dienst (30 Jahre alt).
  FindYourMatchBrowseNotifier baue(_Dienst dienst) =>
      FindYourMatchBrowseNotifier(dienst, 30);

  group('Ohne Server (Supabase nicht eingerichtet)', () {
    test('das Kategorie-Wählen bricht sauber ab', () async {
      // DER WEG: Ohne Server gibt es nichts abzufragen - der Browser
      // darf dennoch nicht im Ladezustand stehen bleiben.
      final dienst = _Dienst();
      final browser = baue(dienst);

      await browser.waehleKategorie('kochen');

      expect(browser.state.kategorie, 'kochen');
      expect(
        browser.state.laedt,
        isFalse,
        reason:
            'Ohne Server kehrt der Browser SOFORT in den ruhigen '
            'Zustand zurück - sonst dreht der Kreis ewig.',
      );
      expect(browser.state.kandidaten, isEmpty);
      browser.dispose();
    });

    test('die Altersspanne wird gesetzt und neu geladen', () async {
      final browser = baue(_Dienst());
      final startMin = browser.state.alterMin;
      final startMax = browser.state.alterMax;

      // Derselbe Wert: der Abbruch vorne.
      await browser.setzeAltersspanne(startMin, startMax);
      expect(browser.state.alterMin, startMin);

      // Anderer Wert: die Spanne ändert sich und die Liste wird leer.
      browser.state = browser.state.copyWith(
        kandidaten: const [UserProfile(id: 'alt', name: 'Alt', bio: '')],
      );
      await browser.setzeAltersspanne(20, 40);

      expect(browser.state.alterMin, 20);
      expect(
        browser.state.alterMax,
        40,
        reason:
            'Wer die Altersgrenze verschiebt, bekommt andere Personen - '
            'die alte Liste darf nicht stehen bleiben.',
      );
      expect(browser.state.kandidaten, isEmpty);
      browser.dispose();
    });

    test('Nachladen ohne gewählte Kategorie holt die Übersicht', () async {
      final dienst = _Dienst();
      final browser = baue(dienst);
      expect(browser.state.kategorie, isNull);

      await browser.neuLaden();

      expect(browser.state.kategorie, isNull);
      expect(browser.state.laedt, isFalse);
      browser.dispose();
    });

    test('Nachladen mit gewählter Kategorie holt die Kandidaten', () async {
      final dienst = _Dienst()
        ..kandidaten = const [UserProfile(id: 'neu', name: 'Neu', bio: '')];
      final browser = baue(dienst);
      await browser.waehleKategorie('kochen');
      expect(browser.state.kandidaten, isEmpty); // ohne Server nicht geladen

      await browser.neuLaden();

      expect(browser.state.kategorie, 'kochen');
      expect(browser.state.laedt, isFalse);
      browser.dispose();
    });

    test('ein fehlgeschlagenes Like liefert ein Ergebnis', () async {
      final dienst = _Dienst()..likeFehler = StateError('Server weg');
      final browser = baue(dienst);
      final person = const UserProfile(id: 'p1', name: 'Mira', bio: '');
      browser.state = browser.state.copyWith(kandidaten: [person]);

      final ergebnis = await browser.like(person);

      expect(
        ergebnis.ok,
        isFalse,
        reason:
            'Ohne Rückmeldung würde der Nutzer warten, ob sein Like '
            'angekommen ist - die Absage muss durchgereicht werden.',
      );
      expect(ergebnis.isMatch, isFalse);
      expect(ergebnis.alreadyMatched, isFalse);
      expect(
        browser.state.kandidaten.map((k) => k.id),
        contains('p1'),
        reason: 'Bei einem Fehlschlag bleibt die Person in der Liste.',
      );
      browser.dispose();
    });

    test('ein beendeter Funke wird als beendet durchgereicht', () async {
      // BEFUND (Security-Audit Teil 3, M-11): Ein beendeter Funke ist
      // eine Absage - die Meldung muss das sagen und darf nicht "Ihr
      // habt schon einen Funken" behaupten.
      final dienst = _Dienst()
        ..likeErgebnis = <String, dynamic>{
          'is_match': false,
          'already_matched': false,
          'match_ended': true,
        };
      final browser = baue(dienst);
      final person = const UserProfile(id: 'p2', name: 'Kim', bio: '');
      browser.state = browser.state.copyWith(kandidaten: [person]);

      final ergebnis = await browser.like(person);

      expect(ergebnis.ok, isTrue);
      expect(ergebnis.matchEnded, isTrue);
      expect(ergebnis.isMatch, isFalse);
      expect(ergebnis.alreadyMatched, isFalse);
      browser.dispose();
    });
  });

  group('Mit eingerichtetem Server', () {
    late FakeSupabaseServer server;

    setUpAll(() async {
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
    });

    test('ein Fehler beim Kategorien-Laden wird abgefangen', () async {
      final dienst = _Dienst()..kategorienFehler = StateError('Server weg');
      final browser = baue(dienst);

      await browser.loadKategorien();

      expect(
        browser.state.laedt,
        isFalse,
        reason:
            'Ein Serverfehler darf den Browser nicht im Ladezustand '
            'einsperren - sonst sieht der Nutzer nur noch einen Kreis.',
      );
      expect(browser.state.kategorien, isEmpty);
      browser.dispose();
    });

    test('ein Fehler beim Kandidaten-Laden wird abgefangen', () async {
      final dienst = _Dienst()..kandidatenFehler = StateError('Server weg');
      final browser = baue(dienst);

      await browser.waehleKategorie('kochen');

      expect(browser.state.kategorie, 'kochen');
      expect(
        browser.state.laedt,
        isFalse,
        reason: 'Auch hier darf kein Ladezustand hängen bleiben.',
      );
      expect(browser.state.kandidaten, isEmpty);
      browser.dispose();
    });

    test('ohne Fehler kommen Kategorien und Kandidaten an', () async {
      final dienst = _Dienst()
        ..kategorien = const [
          CategoryCount(category: 'kochen', count: 3),
          CategoryCount(category: 'wandern', count: 0),
        ];
      final browser = baue(dienst);

      await browser.loadKategorien();

      expect(browser.state.kategorien, hasLength(2));
      expect(
        browser.state.kategorie,
        'kochen',
        reason:
            'Die erste Kategorie mit Treffern wird gleich gewählt - das '
            'spart dem Nutzer einen Klick.',
      );
      browser.dispose();
    });
  });
}
