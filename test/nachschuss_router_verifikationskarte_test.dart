// Die Verifikations-Karte im eigenen Profil.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/profile/parts/verificationstatuscard.dart 14 offene
// Zeilen - der komplette Merker "Einreichung läuft" war ungetestet.
//
// DER GRUND: Die Karte entscheidet, was der Nutzer sieht: "Prüfung
// läuft" (Konto bleibt nutzbar) oder der Einstieg in den Video-Flow.
// Zwei Fehlerbilder sitzen hier: der Chip bleibt ewig stehen, obwohl
// kein Video mehr da ist - oder der Einstieg fehlt, obwohl keiner
// verifiziert ist.
//
// WAS HIER GEPRÜFT WIRD:
//   * mit gesetztem Merker und vorhandenem Video steht der Chip da,
//   * ein Merker OHNE Video wird aufgeräumt (der Chip erscheint nie),
//   * ein Merker mit gelöschter Datei wird ebenfalls aufgeräumt,
//   * der Einstieg führt zur Verifikationsseite.
//
// NICHT DABEI: Die Prüfung "das Profil ist schon verifiziert, der
// Merker ist überflüssig" - dieser Zweig liegt VOR dem FutureBuilder
// und wird nie mit dem Merker aufgerufen (toter Zweig).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/routing/app_routes.dart';
import 'package:thestia/screens/profile/profile_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/services/verification/verification_service.dart';

import 'support/fake_supabase_server.dart';
import 'support/plugin_mocks.dart';

/// Der Speicher im RAM (hier liegt der Merker der Einreichung).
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

/// Der Verifikations-Dienst als Ersatz - der Test sagt, ob ein Video
/// da ist und ob die Datei existiert.
class _Dienst extends VerificationService {
  _Dienst({this.video});

  /// Das Video, das der Dienst meldet (null = keines mehr).
  final VerificationVideo? video;

  /// Wie oft der Dienst initialisiert wurde.
  int initAufrufe = 0;

  @override
  Future<void> initialize() async {
    initAufrufe++;
  }

  @override
  VerificationVideo? getVerificationVideo() => video;
}

void main() {
  late _Speicher speicher;
  late _Dienst dienst;
  late Directory tempOrdner;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    // DER CLIENT: Der Profil-Bildschirm holt sich Avatare und Stimmung
    // über Supabase - ohne den Aufbau schlägt er fehl.
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: FakeSupabaseServer(userId: 'ich'),
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
    tempOrdner = await Directory.systemTemp.createTemp('thesia_veristatus');
    // DIE DATEIEN: Der Testkörper darf keine echte Datei-Verwaltung
    // machen (FakeAsync) - sie stehen deshalb ab jetzt bereit.
    final vorhanden = File(
      '${tempOrdner.path}${Platform.pathSeparator}video.mp4',
    );
    await vorhanden.writeAsBytes(const <int>[1, 2, 3]);
  });

  tearDownAll(() async {
    if (tempOrdner.existsSync()) {
      await tempOrdner.delete(recursive: true);
    }
  });

  setUp(() {
    mockKeystore();
    speicher = _Speicher();
    dienst = _Dienst();
  });

  /// Zeigt den Profil-Bildschirm und liefert den Router.
  Future<GoRouter> zeige(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: AppRoutes.profile,
      routes: [
        GoRoute(
          path: AppRoutes.profile,
          builder: (context, state) => const ProfileScreen(),
        ),
        GoRoute(
          path: AppRoutes.verificationInfo,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Verifikationsseite'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(speicher),
          secureProfileStoreProvider.overrideWithValue(_Keystore()),
          verificationServiceProvider.overrideWithValue(dienst),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(speicher, _Keystore());
            notifier.setProfile(
              const UserProfile(
                id: 'ich',
                name: 'Lena',
                bio: '',
                isVerified: false,
              ),
            );
            return notifier;
          }),
        ],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      // DER ECHTZEIT-TEIL: Der Merker-Prüflauf liest die Videodatei
      // (echte Datei-Verwaltung) - die kommt nur mit echter Luft an.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 150));
    }
    return router;
  }

  group('Der Merker der Einreichung', () {
    testWidgets('mit Video und Datei steht der Chip da', (tester) async {
      final datei = File(
        '${tempOrdner.path}${Platform.pathSeparator}video.mp4',
      );
      // Die Datei liegt ab setUpAll bereit - im Testkörper wird nicht
      // geschrieben (FakeAsync).
      await speicher.saveBool(verificationSubmittedKey, true);
      dienst = _Dienst(
        video: VerificationVideo(
          filePath: datei.path,
          recordedAt: DateTime.now(),
          durationSeconds: VerificationService.maxDurationSeconds,
        ),
      );

      await zeige(tester);

      expect(tester.takeException(), isNull);
      expect(dienst.initAufrufe, greaterThan(0));
      expect(
        find.text(L10n.tWithoutContext('verify.pendingChip')),
        findsOneWidget,
        reason:
            'Der Nutzer muss sehen, dass sein Video in der Prüfung ist - '
            'sonst sendet er vielleicht ein zweites.',
      );
      expect(
        find.text(L10n.tWithoutContext('verify.cta')),
        findsNothing,
        reason: 'Solange geprüft wird, gibt es keinen Einstieg.',
      );
    });

    testWidgets('ein Merker ohne Video wird aufgeräumt', (tester) async {
      await speicher.saveBool(verificationSubmittedKey, true);
      dienst = _Dienst(video: null);

      await zeige(tester);

      expect(tester.takeException(), isNull);
      expect(
        await speicher.getBool(verificationSubmittedKey),
        isNull,
        reason:
            'Ein Merker ohne Video hält den Chip ewig versteckt und '
            'verbirgt den Einstieg - aufgeräumt werden muss er.',
      );
      expect(
        find.text(L10n.tWithoutContext('verify.pendingChip')),
        findsNothing,
      );
      expect(
        find.text(L10n.tWithoutContext('verify.cta')),
        findsOneWidget,
        reason: 'Ohne Video ist der Einstieg der richtige Weg.',
      );
    });

    testWidgets('ein Merker mit gelöschter Datei wird aufgeräumt', (
      tester,
    ) async {
      await speicher.saveBool(verificationSubmittedKey, true);
      dienst = _Dienst(
        video: VerificationVideo(
          filePath: '${tempOrdner.path}${Platform.pathSeparator}weg.mp4',
          recordedAt: DateTime.now(),
          durationSeconds: VerificationService.maxDurationSeconds,
        ),
      );

      await zeige(tester);

      expect(tester.takeException(), isNull);
      expect(
        await speicher.getBool(verificationSubmittedKey),
        isNull,
        reason:
            'Ohne lokale Datei gibt es serverseitig nichts zu prüfen - '
            'der Merker muss weg, sonst bleibt der Chip für immer.',
      );
      expect(find.text(L10n.tWithoutContext('verify.cta')), findsOneWidget);
    });
  });

  group('Der Einstieg in die Verifikation', () {
    testWidgets('der Knopf öffnet die Verifikationsseite', (tester) async {
      await zeige(tester);

      final karte = find.widgetWithText(
        ListTile,
        L10n.tWithoutContext('verify.cta'),
      );
      expect(
        karte,
        findsOneWidget,
        reason:
            'Wer noch nicht verifiziert ist, braucht einen Einstieg in '
            'den Video-Flow.',
      );

      await tester.tap(karte);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }

      expect(tester.takeException(), isNull);
      expect(
        find.text('Verifikationsseite'),
        findsOneWidget,
        reason: 'Der Tipp muss die Verifikationsseite öffnen.',
      );
    });
  });
}
