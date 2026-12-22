// Der Rundlauf der Daten: exportieren -> zerstören -> importieren
// (Datenschutz -> "Deine Daten").
//
// ANLASS (20.12.2026, NUTZERWUNSCH): "Überprüfe bitte noch die
// Funktionstüchtigkeit von der Backupeinspielung." Geprüft wird der
// Rundlauf in sich: eine Export-Datei mit ALLEN Feldern, ein zerstörter
// Zustand (leeres Profil) und danach ein FELDGENAUER Vergleich - kein
// Feld darf verloren gehen.
//
// BEFUND (20.12.2026, genau dieser Rundlauf): Der Import stellte nur
// Profil, einen Teil der Einstellungen und die Präferenzen wieder her.
// Verloren gingen die Stimmung, die Chat-Verläufe ('chats' - die
// Export-Datei schreibt sogar "werden beim Import wiederhergestellt"),
// die QR-Kontakte und die Hälfte der Einstellungen (Theme,
// Sichtbarkeits-Schalter, Nachrichten-Prüfung, Ruhemodus, ...). Dazu
// exportierte die Stimmung IMMER null (autoDispose-Provider mit
// asynchronem Laden - siehe MoodNotifier.laden). Repariert in
// lib/screens/privacy/parts/datenexport.dart; diese Tests sind der
// Beweis.
//
// WAS HIER GEPRÜFT WIRD:
//   * Rundlauf: Profil (ALLE Felder, Fotos als Pfade), Einstellungen
//     (ALLE Felder), Präferenzen, Stimmung, Chats und QR-Kontakte ->
//     exportieren -> leeres Profil -> importieren -> feldgleich,
//   * Fotos kommen nur als Pfade mit (die Bilddateien selbst nie),
//   * Chats NUR bei lokalem Verlauf: aus -> keine chats im Export,
//     an -> chats im Export und beim Import wiederhergestellt,
//   * der Chat-Dienst selbst: importieren -> exportieren (Rundlauf der
//     Nachrichten und QR-Kontakte, auch ohne verschlüsselte Box).
//
// Der Gegenbeweis ("kein Feld verloren") wird als MAP-GLEICHHEIT
// geführt: toJson() vorher gegen toJson() nachher. Eine Map-Gleichheit
// schlägt bei JEDEM abweichenden Feld fehl - "kein Fehler" würde auch
// bei Verlusten grün bleiben.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/gender.dart';
import 'package:thestia/models/profile/habitude_level.dart';
import 'package:thestia/models/profile/user_mood.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/profile/mood_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/providers/settings/settings_provider.dart';
import 'package:thestia/providers/settings/user_preferences_provider.dart';
import 'package:thestia/screens/privacy/privacy_screen.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/server/mood_service.dart';
import 'package:thestia/services/storage/datei_speicher.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/utils/common/constants.dart';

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

/// Der sichere Profilspeicher im RAM.
class _Keystore extends SecureProfileStore {
  String? _inhalt;

  @override
  Future<String?> read() async => _inhalt;

  @override
  Future<void> write(String value) async {
    _inhalt = value;
  }

  @override
  Future<void> delete() async {
    _inhalt = null;
  }
}

/// Der Speicherweg als Attrappe: fängt die Export-Datei ab.
class _FakeDateiSpeicher extends DateiSpeicher {
  final List<String> dateien = <String>[];

  @override
  Future<DateiSpeicherErgebnis> sichern({
    required String dateiname,
    required String inhalt,
    required String dialogName,
    String mimeType = 'application/json',
  }) async {
    dateien.add(inhalt);
    return DateiSpeicherErgebnis.gespeichert(name: dateiname);
  }
}

/// Der Chat-Dienst als Attrappe: zeichnet Export und Import auf.
///
/// DER GRUND: Die Verläufe selbst liegen in verschlüsselten Hive-Boxen.
/// Für den Rundlauf zählt, dass die Datei die Nachrichten MITNIMMT und
/// der Import sie WIRKLICH an den Dienst übergibt (im richtigen
/// Format). Der Rundlauf des Dienstes selbst ist unten eigens getestet.
class _FakeChatDienst extends ChatService {
  /// Der Verlauf, den der Export liefern soll ({matchId: [nachrichten]}).
  Map<String, dynamic> verlauf = <String, dynamic>{};

  /// Die QR-Kontakte, die der Export liefern soll.
  List<Map<String, String>> qrKontakte = <Map<String, String>>[];

  int exportAufrufe = 0;

  /// Die übergebenen Import-Verläufe ({matchId: [Message]}).
  final List<Map<String, List<Message>>> importe =
      <Map<String, List<Message>>>[];

  /// Die übergebenen Import-Kontakte.
  final List<List<Map<String, String>>> qrImporte =
      <List<Map<String, String>>>[];

  @override
  Future<Map<String, dynamic>> exportHistory() async {
    exportAufrufe++;
    return verlauf;
  }

  @override
  List<Map<String, String>> exportQrContacts() => qrKontakte;

  @override
  Future<int> importHistory(Map<String, List<Message>> data) async {
    importe.add(data);
    return data.values.fold<int>(0, (summe, liste) => summe + liste.length);
  }

  @override
  Future<int> importQrContacts(List<Map<String, String>> kontakte) async {
    qrImporte.add(kontakte);
    return kontakte.length;
  }
}

/// Der Stimmungs-Dienst als Attrappe: liefert eine feste Stimmung und
/// merkt sich, was gesetzt wurde.
class _FakeMoodService extends MoodService {
  _FakeMoodService(this.geladen);

  /// Was [getTodayMood] liefert.
  final Mood? geladen;

  /// Was über [setMood] geschrieben wurde (die Rundlauf-Prüfung).
  final List<Mood> gesetzt = <Mood>[];

  @override
  Future<Mood?> getTodayMood() async => geladen;

  @override
  Future<void> setMood(Mood mood) async {
    gesetzt.add(mood);
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();
    // Hive in einen Temp-Ordner: der Chat-Dienst speichert seinen
    // Verlauf in verschlüsselten Boxen (siehe plugin_mocks.mockHive).
    await mockHive();
    // Der Client: die Kacheln sind nur antippbar, wenn er da ist, und
    // der Stimmungs-Dienst hängt an ihm.
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    mockKeystore();
    mockZeitzone();
  });

  /// Ein Profil mit WIRKLICH allen Feldern belegt.
  ///
  /// Jedes Feld bekommt einen erkennbaren Wert - geht eines verloren,
  /// fällt die Map-Gleichheit am Ende auf.
  UserProfile vollprofil() {
    // Der GEBURTSTAG liegt auf heute: dann bleibt birthdayToday auch
    // nach dem Neuladen (das Feld wird beim Laden neu berechnet) true.
    final heute = DateTime.now();
    return UserProfile(
      id: 'alter-account',
      name: 'Lena',
      birthDate: DateTime(heute.year, heute.month, heute.day),
      bio: 'Bergsteigen und Bücher',
      interests: const <String>['Reisen', 'Kochen'],
      photos: const <String>['/bilder/eins.jpg', '/bilder/zwei.jpg'],
      state: 'Bayern',
      country: 'Österreich',
      distanceKm: 12.5,
      gender: 'female',
      genderPreference: 'male',
      personalityResult: 'Abenteurerin',
      personalityType: 'ENFP',
      videoUrl: '/videos/vorstellung.mp4',
      audioUrl: '/audio/hallo.mp3',
      favoriteSong: 'Sonnenstrahl',
      favoriteBand: 'Die Wellen',
      locationLat: 48.13,
      locationLng: 11.58,
      isVerified: true,
      verificationState: VerificationState.underReview,
      isLocationSuspicious: true,
      mood: 'happy',
      introText: 'Hallo du',
      introAudioPath: '/audio/intro.m4a',
      smoking: HabitudeLevel.never,
      alcohol: HabitudeLevel.occasionally,
      drugs: HabitudeLevel.daily,
      musicLiked: const <String>['pop', 'jazz'],
      musicDisliked: const <String>['schlager'],
      birthdayStyle: 'rose',
      birthdayToday: true,
      createdAt: DateTime(2026, 1, 2),
    );
  }

  /// Einstellungen abseits der Vorgabewerte (möglichst viele Felder).
  Map<String, dynamic> einstellungenMap() => <String, dynamic>{
    'blindModeEnabled': true,
    'revealPhotosAfterMatch': false,
    'profileVisibility': 'matches_only',
    'useDarkMode': true,
    'maxDistanceKm': 77,
    'ageRangeMin': 21,
    'ageRangeMax': 45,
    'notificationsEnabled': false,
    'notifyMatches': false,
    'notifyLikes': false,
    'notifyMessages': true,
    'notifyDatingHour': false,
    'datingHourIntroSeen': true,
    'datingHourAutoJoin': true,
    'blurChatImages': false,
    'micDisclosureAccepted': true,
    'cameraDisclosureAccepted': true,
    'locationDisclosureAccepted': true,
    'themeName': 'rose',
    'paused': true,
    'habitsDealbreaker': true,
    'contextIcebreakerEnabled': false,
    'kiExtrasEnabled': false,
    'chatBackground': 'sterne',
    'chatBackgroundPath': '/bg/eigene.png',
    'chatBackgroundSeen': true,
    'ruhemodusBis': '2027-01-01T00:00:00.000',
    'showDistance': true,
    'transitShowName': false,
    'transitShowNameSet': true,
    'showMusicLiked': false,
    'showMusicDisliked': false,
    'showFavoriteSong': false,
    'showFavoriteBand': false,
    'showHabitsSmoking': false,
    'showHabitsAlcohol': false,
    'showHabitsDrugs': false,
    'showIntro': false,
    'nachrichtPruefModus': 'warnen',
    'nachrichtPruefSchwelle': 300,
    'nachrichtPruefAusnahmen': <String, String>{'p-1': 'nie prüfen'},
    'tastaturBelegung': 'qwertz',
    'tastaturStil': 'gross',
    'tastaturFarbe': 3,
    'tastaturHoehe': 2,
    'onboardingCompleted': true,
    'onboardingDone': true,
    'introSeen': true,
    'communityGuidelinesAccepted': true,
    'signupWelcomeSeen': true,
    'datingSafetyEducationCompleted': true,
  };

  /// Baut den Datenschutz-Screen mit Ersatz-Diensten und liefert alles,
  /// was der Test prüft.
  Future<
    ({
      ProviderContainer container,
      _FakeDateiSpeicher dateien,
      _FakeChatDienst chat,
      _FakeMoodService stimmung,
    })
  >
  zeigeScreen(
    WidgetTester tester, {
    required _Speicher speicher,
    required _Keystore sicher,
    _FakeChatDienst? chat,
    _FakeMoodService? stimmung,
    bool verlaufAn = true,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final dateien = _FakeDateiSpeicher();
    final chatDienst = chat ?? _FakeChatDienst();
    final stimmungsDienst = stimmung ?? _FakeMoodService(Mood.happy);
    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(speicher),
        secureProfileStoreProvider.overrideWithValue(sicher),
        dateiSpeicherProvider.overrideWithValue(dateien),
        chatServiceProvider.overrideWithValue(chatDienst),
        moodServiceProvider.overrideWithValue(stimmungsDienst),
        chatHistoryLocalEnabledProvider.overrideWith((ref) async => verlaufAn),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PrivacyScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return (
      container: container,
      dateien: dateien,
      chat: chatDienst,
      stimmung: stimmungsDienst,
    );
  }

  /// Scrollt bis zum Ziel (die Liste baut nur, was im Bild ist).
  Future<void> scrolleZu(WidgetTester tester, Finder ziel) async {
    for (var i = 0; i < 60 && ziel.evaluate().isEmpty; i++) {
      await tester.timedDrag(
        find.byType(Scrollable).first,
        const Offset(0, -300),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Pumpt eine feste Zahl von Frames (Dialoge brauchen etwas).
  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Räumt eine sichtbare Meldung weg (sonst bleibt ein Timer übrig).
  Future<void> meldungWeg(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
  }

  /// Tippt "Daten in Dateien speichern" und liefert die Export-Datei
  /// (der Speicherweg bekommt den echten Inhalt - daher aus der
  /// Attrappe, nicht über den Bildschirm).
  Future<String> exportInhalt(
    WidgetTester tester,
    _FakeDateiSpeicher dateien,
  ) async {
    final knopf = find.text(L10n.tWithoutContext('privacy.exportSave'));
    await scrolleZu(tester, knopf);
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
    // SCHUTZFRAGE: "Ohne Passwort" - der Rundlauf prüft die Daten,
    // nicht den Behälter (die Verschlüsselung hat eigene Fälle).
    final ohne = find.text(L10n.tWithoutContext('privacy.exportPlainBtn'));
    expect(
      ohne,
      findsOneWidget,
      reason: 'Vor dem Schreiben fragt der Export nach dem Schutz.',
    );
    await tester.tap(ohne);
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
    await meldungWeg(tester);
    expect(dateien.dateien, hasLength(1), reason: 'Der Export muss anfallen.');
    return dateien.dateien.single;
  }

  /// Tippt "Daten importieren" und spielt [inhalt] ein.
  Future<void> importInhalt(WidgetTester tester, String inhalt) async {
    final knopf = find.text(L10n.tWithoutContext('privacy.import'));
    await scrolleZu(tester, knopf);
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    await pumpFrames(tester);
    await tester.enterText(find.byType(TextField), inhalt);
    await tester.pump();
    await tester.tap(find.text(L10n.tWithoutContext('privacy.importApply')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // Der Import startet Timer (Server-Abgleich der Präferenzen).
    await tester.pump(const Duration(seconds: 2));
  }

  group('Der Daten-Rundlauf', () {
    testWidgets('der Rundlauf verliert KEIN Feld', (tester) async {
      // AUFBAU: ein voll belegter Zustand.
      final profil = vollprofil();
      final startSpeicher = _Speicher();
      await startSpeicher.saveString(
        AppConstants.prefsSettingsKey,
        jsonEncode(einstellungenMap()),
      );
      final startSicher = _Keystore();
      await startSicher.write(jsonEncode(profil.toJson()));

      final nachricht = Message(
        id: 'n-1',
        senderId: 'ich',
        receiverId: 'partner-1',
        text: 'Hallo zurück',
        timestamp: DateTime(2026, 12, 1, 10, 30),
      );
      final chat = _FakeChatDienst()
        ..verlauf = <String, dynamic>{
          'm-1': <Map<String, dynamic>>[nachricht.toJson()],
        }
        ..qrKontakte = <Map<String, String>>[
          <String, String>{
            'matchId': 'm-1',
            'partnerId': 'p-1',
            'name': 'Mira',
          },
        ];
      final start = await zeigeScreen(
        tester,
        speicher: startSpeicher,
        sicher: startSicher,
        chat: chat,
        stimmung: _FakeMoodService(Mood.happy),
      );
      await start.container.read(profileProvider.notifier).ladeFertig;
      final standEinstellungen = await start.container
          .read(settingsProvider.notifier)
          .whenLoaded();
      // Die Präferenzen wie ein Nutzer belegen (die Setter schreiben
      // synchron in den Zustand - kein Speicher-Lade-Rennen).
      final praefNoti = start.container.read(userPreferencesProvider.notifier);
      await praefNoti.setGenderPreferences(const <String>['female', 'divers']);
      await praefNoti.setDistanceFilterMode(DistanceFilterMode.state);
      await praefNoti.setMaxDistanceKm(42);
      await praefNoti.setPreferredState('Bayern');
      await praefNoti.setRelationshipType(RelationshipType.friends);
      final startProfil = start.container.read(profileProvider);
      final startPraeferenzen = start.container.read(userPreferencesProvider);

      // EXPORTIEREN.
      final datei = await exportInhalt(tester, start.dateien);
      final roh = jsonDecode(datei) as Map<String, dynamic>;

      // Die Datei selbst: nichts darf schon hier fehlen.
      expect(
        roh['profile'],
        startProfil.toJson(),
        reason: 'Der Export muss das Profil vollständig mitnehmen.',
      );
      expect(
        roh['settings'],
        standEinstellungen.toJson(),
        reason: 'Der Export muss ALLE Einstellungen mitnehmen.',
      );
      expect(
        roh['preferences'],
        startPraeferenzen.toJson(),
        reason: 'Der Export muss die Präferenzen vollständig mitnehmen.',
      );
      expect(roh['mood'], 'happy', reason: 'Die Stimmung gehört in die Datei.');
      expect(
        roh['chats'],
        isNotNull,
        reason: 'Lokaler Verlauf an -> Chats mit.',
      );
      expect(roh['qrContacts'], isNotNull);

      // ZERSTÖREN: eine frische Installation ohne jeden Inhalt.
      final ziel = await zeigeScreen(
        tester,
        speicher: _Speicher(),
        sicher: _Keystore(),
        stimmung: _FakeMoodService(null),
      );
      await ziel.container.read(profileProvider.notifier).ladeFertig;
      expect(
        ziel.container.read(profileProvider).name,
        isEmpty,
        reason: 'Vorher muss der Zustand wirklich leer sein.',
      );

      // EINSPIELEN.
      await importInhalt(tester, datei);
      expect(
        find.text(L10n.tWithoutContext('privacy.importDone')),
        findsOneWidget,
        reason: 'Der Erfolg muss gemeldet werden.',
      );
      await meldungWeg(tester);

      // DER FELDGENAUE VERGLEICH: Map-Gleichheit - jedes Feld zählt.
      expect(
        ziel.container.read(profileProvider).toJson(),
        startProfil.toJson(),
        reason:
            'KEIN Profil-Feld darf verloren gehen (inkl. Fotos-Pfade, '
            'Mood, Geburtsdatum, Gewohnheiten, Musik).',
      );
      expect(
        ziel.container.read(settingsProvider).toJson(),
        standEinstellungen.toJson(),
        reason:
            'KEIN Einstellungs-Feld darf verloren gehen - vor dem Fix '
            'fehlten Theme, Sichtbarkeits-Schalter, Nachrichten-Prüfung, '
            'Ruhemodus und mehr.',
      );
      expect(
        ziel.container.read(userPreferencesProvider).toJson(),
        startPraeferenzen.toJson(),
        reason: 'Keine Präferenz darf verloren gehen.',
      );
      // Die Stimmung: sie muss als RICHTIGER Wert am Dienst ankommen.
      expect(
        ziel.stimmung.gesetzt,
        <Mood>[Mood.happy],
        reason:
            'Die Stimmung aus der Datei muss wirklich gesetzt werden - '
            'vorher ging sie immer verloren.',
      );
      // Die Chats: als echte Nachrichten beim Dienst.
      expect(ziel.chat.importe, hasLength(1));
      expect(
        ziel.chat.importe.single['m-1']!.single.toJson(),
        nachricht.toJson(),
        reason: 'Die Nachrichten müssen unverändert zurückkommen.',
      );
      expect(ziel.chat.qrImporte, hasLength(1));
      expect(ziel.chat.qrImporte.single.single['matchId'], 'm-1');
      expect(ziel.chat.qrImporte.single.single['name'], 'Mira');
    });

    testWidgets('Fotos kommen nur als Pfade mit', (tester) async {
      final profil = vollprofil();
      final startSicher = _Keystore();
      await startSicher.write(jsonEncode(profil.toJson()));
      final start = await zeigeScreen(
        tester,
        speicher: _Speicher(),
        sicher: startSicher,
        stimmung: _FakeMoodService(null),
      );
      await start.container.read(profileProvider.notifier).ladeFertig;

      final datei = await exportInhalt(tester, start.dateien);

      // DER BEWEIS: die Datei trägt die Pfade - und KEINE Bilddaten.
      expect(datei, contains('/bilder/eins.jpg'));
      expect(datei, contains('/bilder/zwei.jpg'));
      expect(
        datei.contains('base64'),
        isFalse,
        reason: 'Die Bilddateien selbst dürfen nie in die Export-Datei.',
      );

      final ziel = await zeigeScreen(
        tester,
        speicher: _Speicher(),
        sicher: _Keystore(),
        stimmung: _FakeMoodService(null),
      );
      await ziel.container.read(profileProvider.notifier).ladeFertig;
      await importInhalt(tester, datei);
      await meldungWeg(tester);

      expect(
        ziel.container.read(profileProvider).photos,
        profil.photos,
        reason: 'Die Fotopfade müssen als Pfade zurückkommen.',
      );
    });

    testWidgets('Chats sind NUR bei lokalem Verlauf im Export', (tester) async {
      // AUS: der Nutzer hat den lokalen Verlauf abgeschaltet.
      final aus = await zeigeScreen(
        tester,
        speicher: _Speicher(),
        sicher: _Keystore(),
        chat: _FakeChatDienst()
          ..verlauf = <String, dynamic>{
            'm-1': <Map<String, dynamic>>[
              Message(
                id: 'n-1',
                senderId: 'ich',
                receiverId: 'p-1',
                text: 'privat',
                timestamp: DateTime(2026),
              ).toJson(),
            ],
          },
        verlaufAn: false,
      );
      final dateiAus = await exportInhalt(tester, aus.dateien);
      final rohAus = jsonDecode(dateiAus) as Map<String, dynamic>;
      expect(
        rohAus.containsKey('chats'),
        isFalse,
        reason:
            'Ohne lokalen Verlauf gibt es keine gespeicherten Nachrichten '
            '- und dann dürfen auch keine in die Datei.',
      );
      expect(rohAus.containsKey('qrContacts'), isFalse);
      expect(aus.chat.exportAufrufe, 0);

      // AN: dann gehören sie dazu (siehe der große Rundlauf oben).
      final an = await zeigeScreen(
        tester,
        speicher: _Speicher(),
        sicher: _Keystore(),
        chat: _FakeChatDienst()
          ..verlauf = <String, dynamic>{
            'm-1': <Map<String, dynamic>>[
              Message(
                id: 'n-1',
                senderId: 'ich',
                receiverId: 'p-1',
                text: 'hallo',
                timestamp: DateTime(2026),
              ).toJson(),
            ],
          },
        verlaufAn: true,
      );
      final dateiAn = await exportInhalt(tester, an.dateien);
      final rohAn = jsonDecode(dateiAn) as Map<String, dynamic>;
      expect(rohAn['chats'], isNotNull);
      expect(an.chat.exportAufrufe, 1);
    });

    test(
      'der Chat-Dienst selbst: importieren und wieder exportieren',
      () async {
        // DER GEGENSEITIGE BEWEIS: was der Import an den Dienst übergibt,
        // muss beim Export wieder herauskommen - auch OHNE verschlüsselte
        // Box (fail-open im Speicher, wie der ganze Chat).
        final dienst = ChatService();
        final nachricht = Message(
          id: 'n-7',
          senderId: 'partner-2',
          receiverId: 'ich',
          text: 'Ein Test',
          timestamp: DateTime(2026, 12, 2, 8, 15),
          viewed: true,
        );
        final importiert = await dienst.importHistory(<String, List<Message>>{
          'm-7': <Message>[nachricht],
        });
        expect(importiert, 1);
        final export = await dienst.exportHistory();
        expect(
          (export['m-7'] as List<dynamic>).single,
          nachricht.toJson(),
          reason: 'Die Nachricht muss zeichengleich zurückkommen.',
        );

        // DER PERSISTENZ-BEWEIS: ein zweiter Dienst (wie nach einem
        // Neustart) sieht den importierten Verlauf in der Box.
        final zweiter = ChatService()..setHistoryPersistence(true);
        final wieder = await zweiter.exportHistory();
        expect(
          (wieder['m-7'] as List<dynamic>).single,
          nachricht.toJson(),
          reason:
              'Der importierte Verlauf muss in der verschlüsselten Box '
              'liegen - sonst ist er nach dem Neustart weg.',
        );

        final kontakte = await dienst.importQrContacts(<Map<String, String>>[
          <String, String>{'matchId': 'm-7', 'partnerId': 'p-7', 'name': 'Kim'},
        ]);
        expect(kontakte, 1);
        expect(dienst.exportQrContacts(), <Map<String, String>>[
          <String, String>{'matchId': 'm-7', 'partnerId': 'p-7', 'name': 'Kim'},
        ], reason: 'Der QR-Kontakt muss mit seiner ORIGINAL-Match-ID zurück.');
      },
    );
  });
}
