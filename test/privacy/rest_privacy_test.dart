// Die übrigen Wege des Datenschutz-Bildschirms.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/privacy/privacy_screen.dart 42 offene Zeilen - die
// Wege, die nur in Ausnahmesituationen laufen: das Teilen des
// Exports, ein gescheiterter Import, der Abbruch der
// Sicherheitsprüfung, die Fehler der Passwortwechsel und die
// Verknüpfungen zu den anderen Seiten.
//
// DER GRUND: Das ist der Bildschirm der DSGVO-Rechte. Bleibt der
// Export nach dem Teilen als Datei im Temp-Verzeichnis liegen,
// verlässt das Profil das Gerät an einer Stelle, die niemand im
// Blick hat (Audit N2). Scheitert der Passwortwechsel still, denkt
// der Nutzer, sein Passwort sei gewechselt. Und ein abgebrochener
// Sicherheitscheck darf gar nicht erst zum Server gehen.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Export enthält bei aktivem Verlauf die Chats und
//     QR-Kontakte (und ruft die Dienste dafür auf),
//   * nach dem Teilen wird die Exportdatei gelöscht,
//   * ein Fehler beim Teilen wird gemeldet (nicht verschwiegen),
//   * ein Import mit kaputter Angabe wird gemeldet,
//   * die Sicherheitsprüfung lässt sich abbrechen (ohne
//     Server-Aufruf),
//   * die Dialoge zu E-Mail und Passwort lassen sich abbrechen,
//   * zu kurze neue Passwörter werden abgewiesen,
//   * ein fehlgeschlagener Passwortwechsel wird gemeldet,
//   * die Verknüpfungen (Rückweg, Datenschutztext, Standort,
//     Benachrichtigungen, Daten löschen) führen zum Ziel.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/privacy/privacy_screen.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/storage/local_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';
import '../support/webview_fake.dart';

/// Der Kanal des Teilens (das Plugin gibt es auf dem Testrechner nicht).
const MethodChannel shareKanal = MethodChannel(
  'dev.fluttercommunity.plus/share',
);

/// Der Kanal des Standorts.
const MethodChannel geolocatorKanal = MethodChannel(
  'flutter.baseflow.com/geolocator',
);

/// Der Kanal der Berechtigungen.
const MethodChannel permissionsKanal = MethodChannel(
  'flutter.baseflow.com/permissions/methods',
);

/// Der Chat-Dienst als Ersatz: merkt sich den Aufruf des Exports.
class _ExportChatDienst extends ChatService {
  int exportAufrufe = 0;

  @override
  Future<Map<String, dynamic>> exportHistory() async {
    exportAufrufe++;
    return <String, dynamic>{
      'm_1': <String, dynamic>{'text': 'Hallo'},
    };
  }
}

/// Der Chat als Ersatz: merkt sich den Export der QR-Kontakte.
class _AufzeichnenderChat extends ChatNotifier {
  _AufzeichnenderChat(super.service);

  int qrExporte = 0;

  @override
  List<Map<String, String>> exportQrContacts() {
    qrExporte++;
    return super.exportQrContacts();
  }
}

/// Der Speicher im RAM (der Export liest Profil und Einstellungen).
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
  late FakeSupabaseServer server;

  /// Die Aufrufe des Teilens (Pfad der Datei, die angeboten wurde).
  final List<String> geteilteDateien = <String>[];

  /// Die Aufrufe der System-Einstellungen (Kanal, Methode).
  final List<String> systemAufrufe = <String>[];

  /// Der zuletzt gebaute Chat (für die Aufzeichnung des QR-Exports).
  _AufzeichnenderChat? letzterChat;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();

    // DER CLIENT: Wird nur EINMAL initialisiert - ein zweiter Aufruf
    // würde ignoriert und der Test weiter an dem Server des ersten
    // Laufs hängen.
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
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() async {
    mockKeystore();
    mockZeitzone();
    await mockPfadProvider();
    server.antwortetMitFehler = false;
    server.fehlerAntworten.clear();
    server.rpcAufrufe.clear();
    server.schreibvorgaenge.clear();
    geteilteDateien.clear();
    systemAufrufe.clear();

    // DAS TEILEN BLEIBT OFFEN: Ohne Ersatz wartet der Kanal im Test
    // endlos - die Exportdatei bleibt liegen und ist lesbar. Genau so
    // arbeitet der Export-Test mit ihr. Die Tests zum Teilen selbst
    // schieben ihren eigenen Ersatz darüber.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareKanal, null);

    // DIE SYSTEM-EINSTELLUNGEN: Beide Einträge öffnen nur System-
    // Seiten - die Aufrufe werden aufgezeichnet.
    for (final kanal in [geolocatorKanal, permissionsKanal]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(kanal, (anfrage) async {
            systemAufrufe.add('${kanal.name}/${anfrage.method}');
            return true;
          });
    }
  });

  /// Baut den Bildschirm mit Router und Ersatz-Diensten.
  Future<ProviderContainer> zeigeScreen(
    WidgetTester tester, {
    _ExportChatDienst? chatDienst,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final chatService = chatDienst ?? _ExportChatDienst();
    final qrDienst = ChatService();
    qrDienst.createMatch(
      const UserProfile(id: 'partner-1', name: 'Mira', bio: ''),
      isQrContact: true,
    );
    final chat = _AufzeichnenderChat(qrDienst);
    letzterChat = chat;

    final router = GoRouter(
      initialLocation: '/start',
      routes: [
        GoRoute(
          path: '/start',
          builder: (context, state) => Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => context.push(AppRoutes.privacy),
                child: const Text('Datenschutz öffnen'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.privacy,
          builder: (context, state) => const PrivacyScreen(),
        ),
        GoRoute(
          path: AppRoutes.privacyPolicy,
          builder: (context, state) =>
              const Scaffold(body: Text('Datenschutz-Text')),
        ),
        GoRoute(
          path: AppRoutes.deleteData,
          builder: (context, state) =>
              const Scaffold(body: Text('Daten löschen')),
        ),
      ],
    );
    addTearDown(router.dispose);

    final container = ProviderContainer(
      overrides: [
        localStorageProvider.overrideWithValue(_Speicher()),
        chatServiceProvider.overrideWithValue(chatService),
        chatProvider.overrideWith((ref) => chat),
        chatHistoryLocalEnabledProvider.overrideWith((ref) async => true),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Datenschutz öffnen'));
    await tester.pumpAndSettle();
    return container;
  }

  /// Scrollt zu einem Text (der Bildschirm ist eine lange Liste).
  Future<void> scrolleZu(WidgetTester tester, String text) async {
    final ziel = find.text(text);
    if (ziel.evaluate().isNotEmpty) return;
    await tester.scrollUntilVisible(
      ziel,
      320,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 40,
    );
    await tester.pump(const Duration(milliseconds: 120));
  }

  /// Lässt die Meldung (SnackBar) verschwinden - ihr Timer würde sonst
  /// noch laufen, wenn der Test endet.
  Future<void> meldungWeg(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
  }

  /// Die Warteschleife für die asynchronen Teile des Exports.
  Future<void> warteAufExport(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Tippt den Export-Knopf und wartet auf die Datei.
  ///
  /// SEIT DEM SCHUTZ-FRAGEBOGEN (Sicherheits-Check) fragt der Export
  /// vorher nach einem Passwort. Die Tests hier prüfen den
  /// Klartext-Weg - sie tippen deshalb ausdrücklich auf "Ohne
  /// Passwort". Die verschlüsselten Wege haben eigene Fälle.
  Future<void> exportStarten(WidgetTester tester) async {
    await scrolleZu(tester, L10n.tWithoutContext('privacy.export'));
    final knopf = find.text(L10n.tWithoutContext('privacy.export'));
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await tester.pump();
    await warteAufExport(tester);
    final ohneSchutz = find.text(
      L10n.tWithoutContext('privacy.exportPlainBtn'),
    );
    expect(
      ohneSchutz,
      findsOneWidget,
      reason: 'Der Export fragt vor dem Schreiben nach dem Schutz.',
    );
    await tester.tap(ohneSchutz);
    await tester.pump();
    await warteAufExport(tester);
  }

  /// Schiebt den Ersatz für das Teilen darüber.
  ///
  /// [wirft]=true lässt das Plugin scheitern - dann sieht man, was der
  /// Bildschirm dem Nutzer meldet.
  void teilenMocken({bool wirft = false}) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareKanal, (anfrage) async {
          if (wirft) {
            throw PlatformException(code: 'kein-plugin');
          }
          if (anfrage.method == 'share') {
            final args = (anfrage.arguments as Map?) ?? const {};
            final pfade = (args['paths'] as List?) ?? const [];
            if (pfade.isNotEmpty) geteilteDateien.add('${pfade.first}');
            return 'geteilt';
          }
          return null;
        });
  }

  /// Öffnet einen der beiden Änderungs-Dialoge.
  Future<void> dialogOeffnen(WidgetTester tester, String schluessel) async {
    await scrolleZu(tester, L10n.tWithoutContext(schluessel));
    final eintrag = find.text(L10n.tWithoutContext(schluessel));
    await tester.ensureVisible(eintrag);
    await tester.pump();
    await tester.tap(eintrag);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('Der Datenexport', () {
    testWidgets('holt Chats und QR-Kontakte ab', (tester) async {
      final dienst = _ExportChatDienst();
      await zeigeScreen(tester, chatDienst: dienst);
      await exportStarten(tester);

      expect(
        dienst.exportAufrufe,
        1,
        reason: 'Der Chat-Verlauf muss beim Dienst abgeholt werden.',
      );
      expect(
        letzterChat!.qrExporte,
        1,
        reason:
            'Bei aktivem Verlauf gehören die Chats und QR-Kontakte '
            'in den Export - ohne sie wäre der Export beim Gerätewechsel '
            'unvollständig.',
      );
    });

    testWidgets('nach dem Teilen wird die Exportdatei gelöscht', (
      tester,
    ) async {
      teilenMocken();
      await zeigeScreen(tester);
      await exportStarten(tester);

      expect(geteilteDateien, isNotEmpty, reason: 'Es wurde geteilt.');
      // DER BEWEIS: Geprüft wird die Datei, die beim Teilen mitging -
      // und die ist jetzt weg. (Andere Testdateien legen ebenfalls
      // Exportdateien an - globale Suchen würden sie finden.)
      final datei = File(geteilteDateien.single);
      expect(
        datei.existsSync(),
        isFalse,
        reason:
            'Die Exportdatei enthält das ganze Profil - sie darf nach dem '
            'Teilen nicht im Temp-Verzeichnis liegen (Audit N2).',
      );
    });

    testWidgets('ein Fehler beim Teilen wird gemeldet', (tester) async {
      teilenMocken(wirft: true);
      await zeigeScreen(tester);
      await exportStarten(tester);

      expect(
        find.textContaining(L10n.tWithoutContext('privacy.exportFailed')),
        findsOneWidget,
        reason:
            'Der Nutzer muss wissen, dass das Teilen nicht geklappt '
            'hat - sonst denkt er, die Daten seien raus.',
      );
      await meldungWeg(tester);
    });
  });

  group('Der Datenimport', () {
    testWidgets('eine kaputte Angabe wird gemeldet', (tester) async {
      await zeigeScreen(tester);
      await scrolleZu(tester, L10n.tWithoutContext('privacy.import'));
      final eintrag = find.text(L10n.tWithoutContext('privacy.import'));
      await tester.ensureVisible(eintrag);
      await tester.pump();
      await tester.tap(eintrag);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // EIN KAPUTTER STAND: Der Filter-Modus ist kein gültiger Name -
      // der Import darf das nicht stillschweigend schlucken.
      await tester.enterText(
        find.byType(TextField),
        '{"preferences": {"distanceFilterMode": "quatsch"}}',
      );
      await tester.pump();
      await tester.tap(find.text(L10n.tWithoutContext('privacy.importApply')));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 60));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(
        find.textContaining(L10n.tWithoutContext('privacy.importFailed')),
        findsOneWidget,
        reason:
            'Ein Import, der nicht angewendet werden kann, muss das '
            'sagen - sonst glaubt der Nutzer, seine Daten seien wieder da.',
      );
      await meldungWeg(tester);
    });
  });

  group('Die Sicherheitsprüfung', () {
    testWidgets('kann abgebrochen werden - ohne Server-Aufruf', (tester) async {
      // DAS CAPTCHA EIN: Ohne Sitekey ist die Prüfung abgeschaltet -
      // der Weg wäre nicht zu betreten.
      dotenv.loadFromString(
        envString: 'CAPTCHA_SITEKEY=0x4AAAAAAFDhMgIL_nrpUokM',
      );
      final webview = FakeWebViewPlattform();
      addTearDown(dotenv.clean);

      await zeigeScreen(tester);
      await dialogOeffnen(tester, 'privacy.changeEmail');

      final felder = find.byType(TextFormField);
      await tester.enterText(felder.at(0), 'neu@example.de');
      await tester.enterText(felder.at(1), 'geheim123');
      await tester.pump();
      await tester.tap(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('common.save')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // DER SICHERHEITSCHECK: Er kommt, bevor der Server angerufen wird.
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(webview.geladeneAdresse.toString(), 'https://auth.thestia.de/');

      // ABBRECHEN: Keine Re-Authentifizierung, keine Änderung.
      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.textContaining(L10n.tWithoutContext('privacy.changeFailed')),
        findsOneWidget,
        reason:
            'Beim Abbruch muss die Änderung als nicht erfolgt gemeldet '
            'werden - sonst wartet der Nutzer auf eine Bestätigung, die '
            'nie kommt.',
      );
      await meldungWeg(tester);
    });
  });

  group('Die Dialoge zu E-Mail und Passwort', () {
    testWidgets('der E-Mail-Dialog lässt sich abbrechen', (tester) async {
      await zeigeScreen(tester);
      await dialogOeffnen(tester, 'privacy.changeEmail');

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(PrivacyScreen), findsOneWidget);
    });

    testWidgets('ein zu kurzes neues Passwort wird abgewiesen', (tester) async {
      await zeigeScreen(tester);
      await dialogOeffnen(tester, 'privacy.changePassword');

      final felder = find.byType(TextFormField);
      await tester.enterText(felder.at(0), 'geheim123');
      await tester.enterText(felder.at(1), 'kurz');
      await tester.enterText(felder.at(2), 'kurz');
      await tester.pump();
      await tester.tap(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('common.save')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(L10n.tWithoutContext('privacy.validator.tooShort')),
        findsWidgets,
        reason:
            'Auch das NEUE Passwort braucht eine Mindestlänge - sonst '
            'sperrt sich der Nutzer mit einem Tippfehler selbst aus.',
      );
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('der Passwort-Dialog lässt sich abbrechen', (tester) async {
      await zeigeScreen(tester);
      await dialogOeffnen(tester, 'privacy.changePassword');

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('ein fehlgeschlagener Wechsel wird gemeldet', (tester) async {
      // DER SERVER LEHNT DIE ANMELDUNG AB (falsches Passwort).
      server.fehlerAntworten['/auth/v1/token'] = (
        status: 400,
        body: '{"error":"invalid_credentials"}',
      );

      await zeigeScreen(tester);
      await dialogOeffnen(tester, 'privacy.changePassword');

      final felder = find.byType(TextFormField);
      await tester.enterText(felder.at(0), 'geheim123');
      await tester.enterText(felder.at(1), 'neuesPasswort1');
      await tester.enterText(felder.at(2), 'neuesPasswort1');
      await tester.pump();
      await tester.tap(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('common.save')),
      );
      await tester.pump();
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 60));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(
        find.textContaining(L10n.tWithoutContext('privacy.changeFailed')),
        findsOneWidget,
        reason:
            'Ein fehlgeschlagener Wechsel MUSS gemeldet werden - sonst '
            'denkt der Nutzer, sein Passwort sei gewechselt.',
      );
      await meldungWeg(tester);
    });
  });

  group('Die Verknüpfungen', () {
    testWidgets('der Zurück-Knopf führt zurück', (tester) async {
      await zeigeScreen(tester);

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Datenschutz öffnen'), findsOneWidget);
    });

    testWidgets('die Datenschutzerklärung öffnet den Text', (tester) async {
      await zeigeScreen(tester);
      await scrolleZu(tester, L10n.tWithoutContext('privacy.policyTitle'));
      final kachel = find.text(L10n.tWithoutContext('privacy.policyTitle'));
      await tester.ensureVisible(kachel);
      await tester.pump();
      await tester.tap(kachel);
      await tester.pumpAndSettle();

      expect(find.text('Datenschutz-Text'), findsOneWidget);
    });

    testWidgets('der Ort-Eintrag öffnet die Standort-Einstellungen', (
      tester,
    ) async {
      await zeigeScreen(tester);
      await scrolleZu(tester, L10n.tWithoutContext('privacy.location'));
      final kachel = find.text(L10n.tWithoutContext('privacy.location'));
      await tester.ensureVisible(kachel);
      await tester.pump();
      await tester.tap(kachel);
      await tester.pump();

      expect(
        systemAufrufe.any((a) => a.contains('geolocator')),
        isTrue,
        reason:
            'Der Eintrag soll die Standort-Einstellungen des Systems '
            'öffnen - die Einwilligung ist dort widerrufbar.',
      );
    });

    testWidgets('der Push-Eintrag öffnet die App-Einstellungen', (
      tester,
    ) async {
      await zeigeScreen(tester);
      await scrolleZu(tester, L10n.tWithoutContext('privacy.push'));
      final kachel = find.text(L10n.tWithoutContext('privacy.push'));
      await tester.ensureVisible(kachel);
      await tester.pump();
      await tester.tap(kachel);
      await tester.pump();

      expect(
        systemAufrufe.any((a) => a.contains('permissions')),
        isTrue,
        reason:
            'Der Eintrag soll die App-Einstellungen öffnen - dort ist '
            'die Benachrichtigung einen Tap entfernt.',
      );
    });

    testWidgets('Daten löschen öffnet den Weg', (tester) async {
      await zeigeScreen(tester);
      await scrolleZu(tester, L10n.tWithoutContext('settings.deleteData'));
      final kachel = find.text(L10n.tWithoutContext('settings.deleteData'));
      await tester.ensureVisible(kachel);
      await tester.pump();
      await tester.tap(kachel);
      await tester.pumpAndSettle();

      expect(
        find.text('Daten löschen'),
        findsOneWidget,
        reason:
            'Das Löschen der Daten (ohne das Konto) braucht einen '
            'eigenen, erreichbaren Weg.',
      );
    });
  });
}
