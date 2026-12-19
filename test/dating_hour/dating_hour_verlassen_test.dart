// Das Verlassen der Dating Hour.
//
// NUTZERBEFUND (19.12.2026): "Es gibt keinen Button die Dating Hour
// wieder zu verlassen." Es gab nur vor dem Event-Start einen "Raus"-
// Knopf - während des laufenden Events (wenn gesucht wird) keinen.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Knopf "Dating Hour verlassen" ist da, solange man teilnimmt
//     (vor UND während des Events) - und ohne Teilnahme nicht,
//   * er ist für Screenreader und Zeiger beschriftet (Tooltip),
//   * vor dem Verlassen kommt die Rückfrage "Möchtest du die Dating
//     Hour wirklich verlassen?",
//   * "Nein, ich bleibe" lässt einen drin (nichts wird verlassen),
//   * "Ja, verlassen" verlässt sauber: der Server weiß Bescheid, die
//     Partnersuche hört auf (keine Session-Suche mehr), der Stand ist
//     wie vor "Ich bin dabei",
//   * der Auto-Beitritt holt einen nicht sofort zurück.
//
// DER WEG: Der Dating-Hour-Dienst ist ein Hand-Fake - er merkt sich,
// was aufgerufen wurde. So sieht man, was der Bildschirm wirklich tut.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/dating_hour/dating_hour_models.dart';
import 'package:thestia/models/settings/app_settings.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/dating_hour/dating_hour_event_screen.dart';
import 'package:thestia/services/dating_hour/dating_hour_service.dart';
import 'package:thestia/services/storage/local_storage.dart';

/// Die Einstellungen als Ersatz (der Test gibt sie direkt vor).
class _Einstellungen extends SettingsNotifier {
  _Einstellungen(Ref ref, {bool autoJoin = false})
    : super(_FakeLocalStorage(), ref) {
    if (autoJoin) {
      state = AppSettings.defaults().copyWith(datingHourAutoJoin: true);
    }
  }
}

/// Der Speicher im RAM - die Einstellungen kommen daraus.
class _FakeLocalStorage implements LocalStorage {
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

/// Hand-Fake des Dating-Hour-Dienstes.
///
/// Der echte Dienst spricht mit der Datenbank (leave_dating_hour). Der
/// Fake hält die Teilnahme im RAM und zählt die Aufrufe - so sieht man,
/// ob nach dem Verlassen noch gesucht wird.
class _FakeDatingHourService extends DatingHourService {
  _FakeDatingHourService({this.event, this.teilnahme = false});

  /// Das Event, das der Screen sehen soll (null = kein Event geplant).
  final DatingHourEvent? event;

  /// Ob der Nutzer am Event teilnimmt.
  bool teilnahme;

  /// Wie oft wurde das Event geladen?
  int ladeAufrufe = 0;

  /// Wie oft wurde die aktive Session gesucht (die Partnersuche)?
  int sitzungsAufrufe = 0;

  /// Die Event-IDs, die der Nutzer verlassen hat.
  final List<String> verlassen = [];

  /// Die Event-IDs, die der Nutzer beigetreten ist.
  final List<String> beigetreten = [];

  /// Wenn gesetzt, wirft [leaveEvent] diesen Fehler.
  Object? leaveFehler;

  @override
  Future<DatingHourEvent?> getCurrentOrNextEvent() async {
    ladeAufrufe++;
    return event;
  }

  @override
  Future<bool> isUserParticipating(String eventId) async => teilnahme;

  @override
  Future<void> joinEvent(
    String userId,
    DatingHourPreferences preferences,
  ) async {
    beigetreten.add(event?.id ?? '');
    teilnahme = true;
  }

  @override
  Future<void> leaveEvent(String userId) async {
    final fehler = leaveFehler;
    if (fehler != null) throw fehler;
    verlassen.add(event?.id ?? '');
    teilnahme = false;
  }

  @override
  Future<int> getParticipantCount(String eventId) async => 7;

  @override
  Future<DatingHourSession?> getMyActiveSession(String eventId) async {
    sitzungsAufrufe++;
    return null;
  }
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// Ein Event, das JETZT läuft (Start vor 10 Minuten, Ende in 50).
  DatingHourEvent laufendesEvent() {
    final jetzt = DateTime.now();
    return DatingHourEvent(
      id: 'event-1',
      eventDate: jetzt,
      dayOfWeek: jetzt.weekday % 7,
      startHour: jetzt.subtract(const Duration(minutes: 10)).hour,
      startMinute: jetzt.subtract(const Duration(minutes: 10)).minute,
      endHour: jetzt.add(const Duration(minutes: 50)).hour,
      endMinute: jetzt.add(const Duration(minutes: 50)).minute,
      startsAt: jetzt.subtract(const Duration(minutes: 10)),
      endsAt: jetzt.add(const Duration(minutes: 50)),
      status: 'active',
    );
  }

  /// Ein Event, das NOCH NICHT läuft (Start in 30 Minuten).
  DatingHourEvent kommendesEvent() {
    final jetzt = DateTime.now();
    final start = jetzt.add(const Duration(minutes: 30));
    return DatingHourEvent(
      id: 'event-1',
      eventDate: jetzt,
      dayOfWeek: jetzt.weekday % 7,
      startHour: start.hour,
      startMinute: start.minute,
      endHour: start.add(const Duration(hours: 1)).hour,
      endMinute: start.add(const Duration(hours: 1)).minute,
      startsAt: start,
      endsAt: start.add(const Duration(hours: 1)),
      status: 'scheduled',
    );
  }

  /// Pumpt eine feste Zahl von Frames.
  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Scrollt zu einem Text (die Seite baut nur die sichtbaren Kacheln).
  Future<void> scrolleZu(WidgetTester tester, String text) async {
    final ziel = find.text(text);
    if (ziel.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        ziel,
        300,
        scrollable: find.byType(Scrollable).first,
        maxScrolls: 40,
      );
    }
    await tester.ensureVisible(ziel);
    await pumpFrames(tester);
  }

  /// Baut den Bildschirm mit dem Fake.
  Future<_FakeDatingHourService> zeigeScreen(
    WidgetTester tester, {
    required _FakeDatingHourService service,
    bool autoJoin = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: AppRoutes.datingHourEvent,
      routes: [
        GoRoute(
          path: AppRoutes.datingHourEvent,
          builder: (context, state) => const DatingHourEventScreen(),
        ),
        GoRoute(
          path: AppRoutes.swipeModeSelection,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Modi'))),
        ),
        GoRoute(
          path: AppRoutes.datingHourPreferences,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Präferenzen'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(_FakeLocalStorage()),
          datingHourServiceProvider.overrideWithValue(service),
          settingsProvider.overrideWith(
            (ref) => _Einstellungen(ref, autoJoin: autoJoin),
          ),
        ],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await pumpFrames(tester);
    return service;
  }

  group('Der Verlassen-Knopf', () {
    testWidgets('ist da, solange man am laufenden Event teilnimmt', (
      tester,
    ) async {
      await zeigeScreen(
        tester,
        service: _FakeDatingHourService(
          event: laufendesEvent(),
          teilnahme: true,
        ),
      );

      expect(tester.takeException(), isNull);
      await scrolleZu(tester, 'Dating Hour verlassen');
      expect(
        find.text('Dating Hour verlassen'),
        findsOneWidget,
        reason:
            'NUTZERBEFUND (19.12.2026): "Es gibt keinen Button die Dating '
            'Hour wieder zu verlassen." Während des laufenden Events muss '
            'es einen geben - vorher fehlte er hier ganz.',
      );
    });

    testWidgets('ist auch vor dem Event-Start da', (tester) async {
      await zeigeScreen(
        tester,
        service: _FakeDatingHourService(
          event: kommendesEvent(),
          teilnahme: true,
        ),
      );

      expect(tester.takeException(), isNull);
      await scrolleZu(tester, 'Dating Hour verlassen');
      expect(find.text('Dating Hour verlassen'), findsOneWidget);
    });

    testWidgets('ohne Teilnahme gibt es ihn nicht', (tester) async {
      await zeigeScreen(
        tester,
        service: _FakeDatingHourService(event: laufendesEvent()),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Dating Hour verlassen'), findsNothing);
    });

    testWidgets('hat einen Tooltip für Screenreader und Zeiger', (
      tester,
    ) async {
      await zeigeScreen(
        tester,
        service: _FakeDatingHourService(
          event: laufendesEvent(),
          teilnahme: true,
        ),
      );

      expect(
        find.byTooltip(L10n.tWithoutContext('dh.event.leaveTooltip')),
        findsOneWidget,
        reason:
            'Der Knopf muss auch ohne Kontext verständlich sein - der '
            'Tooltip erklärt, was passiert.',
      );
    });
  });

  group('Die Rückfrage', () {
    testWidgets('kommt, bevor man rausfliegt', (tester) async {
      final service = await zeigeScreen(
        tester,
        service: _FakeDatingHourService(
          event: laufendesEvent(),
          teilnahme: true,
        ),
      );

      await scrolleZu(tester, 'Dating Hour verlassen');
      await tester.tap(find.text('Dating Hour verlassen'));
      await pumpFrames(tester);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Dating Hour verlassen?'), findsOneWidget);
      expect(
        find.text('Möchtest du die Dating Hour wirklich verlassen?'),
        findsOneWidget,
        reason:
            'Die Rückfrage muss genau das fragen - ein versehentliches '
            'Rausfliegen darf es nicht geben.',
      );
      expect(
        service.verlassen,
        isEmpty,
        reason: 'Noch ist nichts passiert - gefragt wird nur.',
      );
    });

    testWidgets('"Nein, ich bleibe" lässt einen drin', (tester) async {
      final service = await zeigeScreen(
        tester,
        service: _FakeDatingHourService(
          event: laufendesEvent(),
          teilnahme: true,
        ),
      );

      await scrolleZu(tester, 'Dating Hour verlassen');
      await tester.tap(find.text('Dating Hour verlassen'));
      await pumpFrames(tester);
      await tester.tap(find.text('Nein, ich bleibe'));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        service.verlassen,
        isEmpty,
        reason: '"Nein" darf nicht verlassen - der Nutzer will bleiben.',
      );
      expect(
        find.text('Dating Hour verlassen'),
        findsOneWidget,
        reason: 'Der Knopf ist noch da - man ist noch dabei.',
      );
      expect(
        find.text(L10n.tWithoutContext('dh.event.searchingPartner')),
        findsOneWidget,
        reason: 'Die Partnersuche läuft weiter - man ist noch dabei.',
      );
    });
  });

  group('Das Verlassen', () {
    testWidgets('"Ja, verlassen" verlässt sauber', (tester) async {
      final service = await zeigeScreen(
        tester,
        service: _FakeDatingHourService(
          event: laufendesEvent(),
          teilnahme: true,
        ),
      );

      await scrolleZu(tester, 'Dating Hour verlassen');
      await tester.tap(find.text('Dating Hour verlassen'));
      await pumpFrames(tester);
      await tester.tap(find.text('Ja, verlassen'));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      // Der Server weiß Bescheid (beim echten Dienst: leave_dating_hour).
      expect(service.verlassen, contains('event-1'));
      expect(service.teilnahme, isFalse);
      // Der Nutzer bekommt die Bestätigung.
      expect(find.text('Du hast das Event verlassen.'), findsOneWidget);
      // Der Stand ist wie vor "Ich bin dabei": der Knopf ist weg ...
      expect(find.text('Dating Hour verlassen'), findsNothing);
      // ... die Partnersuche ist nicht mehr sichtbar ...
      expect(
        find.text(L10n.tWithoutContext('dh.event.searchingPartner')),
        findsNothing,
        reason:
            'Nach dem Verlassen darf nicht mehr gesucht werden - man ist '
            'nicht mehr Teilnehmer.',
      );
      // ... und der Beitritt steht wieder bereit.
      expect(
        find.text('Jetzt beitreten & chatten'),
        findsOneWidget,
        reason: 'Der Zustand ist wie vor "Ich bin dabei".',
      );
    });

    testWidgets('nach dem Verlassen läuft keine Suche mehr', (tester) async {
      final service = await zeigeScreen(
        tester,
        service: _FakeDatingHourService(
          event: laufendesEvent(),
          teilnahme: true,
        ),
      );

      await scrolleZu(tester, 'Dating Hour verlassen');
      await tester.tap(find.text('Dating Hour verlassen'));
      await pumpFrames(tester);
      await tester.tap(find.text('Ja, verlassen'));
      await pumpFrames(tester);
      final suchAufrufe = service.sitzungsAufrufe;

      // Ein kompletter Nachlade-Zyklus des Bildschirms (30-Sekunden-
      // Timer): die Partnersuche darf NICHT mehr starten.
      await tester.pump(const Duration(seconds: 31));
      await pumpFrames(tester);

      expect(
        service.sitzungsAufrufe,
        suchAufrufe,
        reason:
            'Nach dem Verlassen wird die Session nicht mehr gesucht - '
            'keine laufende Suche, kein halber Zustand.',
      );
    });

    testWidgets('verlässt auch vor dem Event-Start', (tester) async {
      final service = await zeigeScreen(
        tester,
        service: _FakeDatingHourService(
          event: kommendesEvent(),
          teilnahme: true,
        ),
      );

      await scrolleZu(tester, 'Dating Hour verlassen');
      await tester.tap(find.text('Dating Hour verlassen'));
      await pumpFrames(tester);
      await tester.tap(find.text('Ja, verlassen'));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(service.verlassen, contains('event-1'));
      expect(find.text('Dating Hour verlassen'), findsNothing);
      // Der Stand ist wie vor "Ich bin dabei".
      expect(find.text('Ich bin dabei'), findsOneWidget);
    });

    testWidgets('der Auto-Beitritt holt nicht sofort zurück', (tester) async {
      final service = await zeigeScreen(
        tester,
        service: _FakeDatingHourService(
          event: laufendesEvent(),
          teilnahme: true,
        ),
        autoJoin: true,
      );

      await scrolleZu(tester, 'Dating Hour verlassen');
      await tester.tap(find.text('Dating Hour verlassen'));
      await pumpFrames(tester);
      await tester.tap(find.text('Ja, verlassen'));
      await pumpFrames(tester);

      // Der Nutzer hat sich GEGEN die Teilnahme entschieden - da darf
      // der Auto-Beitritt nicht sofort wieder eintreten.
      await tester.pump(const Duration(seconds: 31));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(service.teilnahme, isFalse);
      expect(
        service.beigetreten,
        isEmpty,
        reason:
            'Wer bewusst verlassen hat, wird nicht automatisch zurückgeholt.',
      );
    });
  });
}
