// Die Datenschutz-Kachel: der Standort-Heil-Knopf (0.11.0).
//
// ANLASS: Die Abdeckungsmessung zeigte für
// lib/widgets/settings/privacy_section.dart die größte Lücke (40 offene
// Zeilen) - es war der ganze Fluss "_standortSpeichern" samt seinen
// Fehlerpfaden und die Anzeige darum herum. Genau die Fehlerpfade sind
// es aber, die der Nutzer zu sehen bekommt: "Entfernung wird nicht
// angezeigt obwohl Feature an" war ein Betreiberbefund.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Hinweis zum fehlenden Standort zeigt den Heil-Knopf,
//   * ohne Zustimmung zur Offenlegung wird nichts gespeichert,
//   * ohne Position zeigt der Knopf einen verständlichen Fehler,
//   * ein verdächtiger Standort wird nicht gespeichert,
//   * ein GPS-Fehler landet im selben verständlichen Fehler,
//   * während der Anfrage lädt der Knopf sichtbar,
//   * der Erfolg meldet sich mit einer Meldung,
//   * das Ausschalten der Entfernung räumt den Fehler weg.
//
// DER SERVER IST ERSETZT: Supabase läuft über einen MockClient (wie in
// test/settings/unified_push_service_test.dart), der Ort-Dienst über
// einen Fake. Der echte Pfad ist die Geräteprüfung (4.12/4.13).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
// Das Plattform-Interface wird von permission_handler exportiert, aber
// als eigener Paketname importiert - so lässt sich die Instanz ersetzen.
// ignore: depend_on_referenced_packages
import 'package:permission_handler_platform_interface/permission_handler_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Das Supabase-Paket hat ein eigenes "LocalStorage" - das der App
// gewinnt hier (der Name wäre sonst zweideutig).
import 'package:supabase_flutter/supabase_flutter.dart' hide LocalStorage;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/providers/settings/standort_anzeige_provider.dart';
import 'package:thestia/services/profile/location_verification_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/widgets/settings/privacy_section.dart';

import '../support/plugin_mocks.dart';

/// Der Speicher im RAM.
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

/// Der Keystore ohne Plugin.
class _Keystore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

/// Die Berechtigungen im Test: die Standort-Berechtigung ist abgelehnt
/// (dann geht der Fluss über die Offenlegung), die Anfrage bewilligt.
class _Berechtigungen extends PermissionHandlerPlatform {
  @override
  Future<PermissionStatus> checkPermissionStatus(Permission permission) async =>
      PermissionStatus.denied;

  @override
  Future<Map<Permission, PermissionStatus>> requestPermissions(
    List<Permission> permissions,
  ) async => {for (final p in permissions) p: PermissionStatus.granted};
}

/// Der Ort-Dienst im Test.
class _OrtDienst extends LocationVerificationService {
  _OrtDienst({
    this.position,
    this.verdaechtig = false,
    this.wirft = false,
    this.sperre,
  });

  /// Die Position, die der Dienst meldet (null = kein Standort).
  final Position? position;

  /// Ist der Standort "verdächtig"?
  final bool verdaechtig;

  /// Soll der GPS-Aufruf scheitern?
  final bool wirft;

  /// Wenn gesetzt: der Aufruf wartet darauf (für den Ladebalken).
  final Completer<void>? sperre;

  @override
  Future<Position?> getCurrentLocation() async {
    final w = sperre;
    if (w != null) await w.future;
    if (wirft) throw Exception('GPS kaputt');
    return position;
  }

  @override
  Future<bool> isLocationSuspicious(
    Position newPosition, {
    double thresholdMeters = 100,
  }) async => verdaechtig;
}

/// Die Position, die der Test meldet.
Position _position() => Position(
  latitude: 53.5511,
  longitude: 9.9937,
  timestamp: DateTime(2026, 12, 7),
  accuracy: 5,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

/// Baut ein JWT für die Test-Session (RLS: das Schreiben der eigenen
/// Koordinaten braucht einen eingeloggten Nutzer).
String _jwt() {
  String teil(Map<String, dynamic> inhalt) =>
      base64Url.encode(utf8.encode(jsonEncode(inhalt))).replaceAll('=', '');
  final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return '${teil({'alg': 'HS256', 'typ': 'JWT'})}'
      '.${teil({'sub': 'nutzer-1', 'exp': jetzt + 3600, 'iat': jetzt})}'
      '.c2ln';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    // PFAD UND KEYSTORE: sonst ruft der Test auf dem CI-Runner die
    // echten Plugins (dort gibt es weder XDG noch libsecret).
    await mockPfadProvider();
    mockKeystore();
    // SUPABASE IST EIN SINGLETON: genau einmal pro Testprozess, mit
    // einem MockClient als "Server".
    await Supabase.initialize(
      url: 'https://test.supabase.co',
      publishableKey: 'test-key',
      httpClient: MockClient((anfrage) async {
        const header = {'content-type': 'application/json'};
        // WICHTIG: Das `request` muss mitgegeben werden - der
        // PostgREST-Client liest daraus die Methode (sonst knallt er
        // mit einer Null-Assertion).
        http.Response antwort(Object body, int status) => http.Response(
          jsonEncode(body),
          status,
          headers: header,
          request: anfrage,
        );
        // GET /auth/v1/user: die Session-Anfrage beim Einloggen.
        if (anfrage.method == 'GET' &&
            anfrage.url.path.endsWith('/auth/v1/user')) {
          return antwort(<String, dynamic>{
            'id': 'nutzer-1',
            'aud': 'authenticated',
            'email': 'lena@thestia.de',
            'created_at': '2026-01-01T00:00:00Z',
          }, 200);
        }
        // Alles andere (unter anderem der Speicher-Upsert): Erfolg.
        return antwort(<dynamic>[], 200);
      }),
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
      postgrestOptions: const PostgrestClientOptions(retryEnabled: false),
    );
    await Supabase.instance.client.auth.setSession(
      'refresh-token',
      accessToken: _jwt(),
    );
  });

  setUp(() {
    PermissionHandlerPlatform.instance = _Berechtigungen();
  });

  /// Baut die Datenschutz-Kachel mit dem Ort-Dienst.
  ///
  /// Der Server kennt die Koordinatenzeile (noch) nicht - dann erscheint
  /// der Heil-Knopf. Mit [offenlegung] wird die Zustimmung zur
  /// Offenlegung vorab erteilt (sonst fragt der Fluss nach).
  Future<ProviderContainer> zeigeKachel(
    WidgetTester tester, {
    required _OrtDienst ortDienst,
    bool offenlegung = true,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(_Speicher()),
        secureProfileStoreProvider.overrideWithValue(_Keystore()),
        locationVerificationServiceProvider.overrideWithValue(ortDienst),
        standortAufServerProvider.overrideWith((ref) async => false),
        profileProvider.overrideWith((ref) {
          final notifier = ProfileNotifier(
            ref.watch(localStorageProvider),
            ref.watch(secureProfileStoreProvider),
          );
          notifier.setProfile(
            UserProfile(
              id: 'ich',
              name: 'Lena',
              bio: '',
              birthDate: DateTime(DateTime.now().year - 30, 5, 4),
            ),
          );
          return notifier;
        }),
      ],
    );
    addTearDown(container.dispose);

    final notifier = container.read(settingsProvider.notifier);
    await notifier.setShowDistance(true);
    if (offenlegung) await notifier.setLocationDisclosureAccepted(true);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: const Scaffold(
            body: SingleChildScrollView(child: PrivacySectionCard()),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    return container;
  }

  /// Scrollt zum Heil-Knopf und tippt darauf.
  Future<void> tippeHeilen(WidgetTester tester) async {
    final knopf = find.byIcon(Icons.my_location);
    await tester.scrollUntilVisible(
      knopf,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  group('Der Standort-Heil-Knopf', () {
    testWidgets('der Hinweis zum fehlenden Standort zeigt den Knopf', (
      tester,
    ) async {
      await zeigeKachel(tester, ortDienst: _OrtDienst());

      expect(
        find.text(L10n.tWithoutContext('settings.distanceNoLocation')),
        findsOneWidget,
        reason:
            'Ohne Koordinatenzeile auf dem Server läuft die Entfernung '
            'ins Leere - der Hinweis muss das sagen, statt still '
            'nichts anzuzeigen.',
      );
      expect(
        find.byIcon(Icons.my_location),
        findsOneWidget,
        reason: 'Der Knopf heilt den Zustand - er muss sichtbar sein.',
      );
    });

    testWidgets('ohne Zustimmung zur Offenlegung wird nichts gespeichert', (
      tester,
    ) async {
      await zeigeKachel(tester, ortDienst: _OrtDienst(), offenlegung: false);

      // Der Knopf öffnet zuerst die Offenlegung - der Nutzer lehnt ab.
      await tippeHeilen(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text(L10n.tWithoutContext('common.cancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.text(L10n.tWithoutContext('settings.distanceLocationFailed')),
        findsNothing,
        reason:
            'Eine abgelehnte Offenlegung ist kein Fehler - der Fluss '
            'bricht still ab und der Knopf bleibt benutzbar.',
      );
      expect(find.byIcon(Icons.my_location), findsOneWidget);
    });

    testWidgets('ohne Position zeigt der Knopf einen verständlichen Fehler', (
      tester,
    ) async {
      await zeigeKachel(tester, ortDienst: _OrtDienst());

      await tippeHeilen(tester);

      expect(
        find.text(L10n.tWithoutContext('settings.distanceLocationFailed')),
        findsOneWidget,
        reason:
            'Wer keinen Standort bekommt, muss es erfahren - ein '
            'stilles Nichts wäre ärgerlicher als eine Meldung.',
      );
    });

    testWidgets('ein verdächtiger Standort wird nicht gespeichert', (
      tester,
    ) async {
      await zeigeKachel(
        tester,
        ortDienst: _OrtDienst(position: _position(), verdaechtig: true),
      );

      await tippeHeilen(tester);

      expect(
        find.text(L10n.tWithoutContext('settings.distanceLocationFailed')),
        findsOneWidget,
        reason:
            'Ein verdächtiger Standort (Spoofing) wird nicht '
            'übernommen - und der Nutzer erfährt es.',
      );
    });

    testWidgets('ein GPS-Fehler landet im selben verständlichen Fehler', (
      tester,
    ) async {
      await zeigeKachel(tester, ortDienst: _OrtDienst(wirft: true));

      await tippeHeilen(tester);

      expect(
        find.text(L10n.tWithoutContext('settings.distanceLocationFailed')),
        findsOneWidget,
        reason:
            'Auch ein Absturz des GPS-Dienstes endet in der Meldung - '
            'nicht in einem rohen Fehler oder einem stillen Nichts.',
      );
    });

    testWidgets('während der Anfrage lädt der Knopf sichtbar', (tester) async {
      final sperre = Completer<void>();
      await zeigeKachel(tester, ortDienst: _OrtDienst(sperre: sperre));

      await tippeHeilen(tester);

      expect(
        find.byType(CircularProgressIndicator),
        findsOneWidget,
        reason:
            'Ohne Rückmeldung wirkt ein Tipp wie ein kaputter Knopf - '
            'der Ladebalken sagt, dass etwas läuft.',
      );

      sperre.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byType(CircularProgressIndicator),
        findsNothing,
        reason: 'Nach der Anfrage verschwindet der Ladebalken wieder.',
      );
    });

    testWidgets('der Erfolg meldet sich mit einer Meldung', (tester) async {
      await zeigeKachel(tester, ortDienst: _OrtDienst(position: _position()));

      await tippeHeilen(tester);
      // Die Meldung hat einen Timer - der muss verstreichen, sonst
      // steht er am Testende offen.
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();

      expect(
        find.text(L10n.tWithoutContext('settings.distanceLocationSaved')),
        findsOneWidget,
        reason:
            'Gespeichert ist gespeichert - die Bestätigung schließt '
            'den Vorgang ab.',
      );
    });

    testWidgets('das Ausschalten der Entfernung räumt den Fehler weg', (
      tester,
    ) async {
      await zeigeKachel(tester, ortDienst: _OrtDienst());
      await tippeHeilen(tester);
      expect(
        find.text(L10n.tWithoutContext('settings.distanceLocationFailed')),
        findsOneWidget,
      );

      // Der Schalter "Entfernung anzeigen" kommt aus und nimmt den
      // Fehlerhinweis mit.
      final schalter = find.widgetWithText(
        SwitchListTile,
        L10n.tWithoutContext('settings.showDistance'),
      );
      await tester.scrollUntilVisible(
        schalter,
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(schalter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.text(L10n.tWithoutContext('settings.distanceLocationFailed')),
        findsNothing,
        reason:
            'Mit ausgeschalteter Entfernung ist der Fehler gegenstandslos '
            '- stehen bleiben würde er nur verwirren.',
      );
    });
  });
}
