// Die Pfade der App an einem Ort (v0.11.0 aus dem Router herausgezogen).
//
// WARUM EINE EIGENE DATEI (28.11.2026): Der Router wächst mit jeder
// Route - und stiess dabei an die Grenze von 1000 Zeilen
// (test/technical/code_datei_groessen_test.dart). Die Pfade sind eigene
// Sache: sie stehen jetzt hier, die Routen (die Bildschirme) im Router.
//
// DIE UMLAUT-NOTIZ: Der Dateiname bleibt ASCII (app_routes.dart) - die
// Kommentare und die Texte darin haben echte Umlaute.
/// Zentrale Routen der App.
class AppRoutes {
  AppRoutes._();

  static const String welcome = '/welcome';
  static const String loading = '/loading';
  // Kurzer Willkommensscreen nach E-Mail-Bestätigung (v0.9.1, einmalig).
  static const String signupWelcome = '/welcome-new';

  /// Selektive Datenlöschung (das Konto bleibt).
  static const String deleteData = '/delete-data';

  /// Elternfreigabe anfordern (16 und 17 Jahre).
  static const String guardianConsent = '/guardian-consent';

  /// Entscheidung über den Elternzugriff mit 18.
  static const String guardianTransition = '/guardian-transition';

  /// Die Elterneinstellungen (PIN-geschützt) - eigener Screen.
  static const String guardianSettings = '/guardian-settings';
  static const String onboarding = '/onboarding';
  static const String login = '/login';
  static const String forgotPassword = '/forgot-password';
  // Passwort-Reset (Ziel des Recovery-Deep-Links thestia://reset-password)
  static const String resetPassword = '/reset-password';
  // Entsperrungsantrag für gesperrte E-Mail-Adressen (öffentlich)
  static const String unbanRequest = '/unban-request';
  static const String home = '/';
  static const String findYourMatch = '/find-your-match';
  // Das Stöbern nach Interessens-Kategorien (v0.11.0).
  static const String findYourMatchCategory = '/find-your-match/kategorie';
  static const String interessen = '/interessen';
  static const String quiz = '/quiz/:matchId';
  // Spice Questions (Eisbrecher-Fragen, Feature A)
  static const String spiceQuestions = '/spice/:matchId';
  static const String chatDetail = '/chat/:matchId';
  static const String profile = '/profile';
  static const String profileEdit = '/profile/edit';
  static const String profileDetail = '/profile/:userId';
  static const String settings = '/settings';

  /// Der Sanctuary (der stille Raum für Reflexion, v0.11.0).
  ///
  /// DER WEG: Der Screen läuft vollständig auf dem Gerät - kein Server,
  /// kein Konto. Er ist trotzdem eine Route (nicht ein Dialog), weil
  /// er zu viel Inhalt hat (Banner, Reflexionsfeld, Modelle, Katalog).
  static const String sanctuary = '/sanctuary';

  /// Der KI-Reflexions-Chat des Sanctuary (NUTZERWUNSCH 18.12.2026:
  /// "Außerdem soll der KI-Chat ein eigenes Fenster/Screen sein.").
  ///
  /// DER WEG: Der Chat liegt als Unterroute UNTER dem Sanctuary
  /// (wie '/settings/public-profile' unter den Einstellungen) - er
  /// wird vom Sanctuary-Bildschirm gestapelt und ist wie dieser ein
  /// Vollbild ohne Reiterleiste.
  static const String kiChat = '/sanctuary/ki-chat';

  /// Die vorgeschlagenen Modelle auf einem EIGENEN Screen
  /// (NUTZERWUNSCH 20.12.2026): "Die vorgeschlagenen Modelle bekommen
  /// einen EIGENEN Screen (zusammengefasster, ruhiger) - von 'Deine
  /// Modelle' bzw. dem Sanctuary aus erreichbar."
  static const String sanctuaryVorschlaege = '/sanctuary/vorschlaege';

  /// "Deine Gespräche" - die gespeicherten KI-Gespräche auf einem
  /// EIGENEN Bildschirm (NUTZERWUNSCH 19.12.2026): "wenn ich jetzt
  /// mehrere hätte, dann würde damit ja der ganze Screen vollgemüllt
  /// werden. Es wäre gut, wenn da immer ein Datum dann dran steht und
  /// das nochmal unter einem extra Menü/Schrägstrich Screen halt ist."
  static const String sanctuaryGespraeche = '/sanctuary/gespraeche';
  static const String personalityTest = '/personality-test';
  static const String settingsPrivacyOnce = '/settings-privacy-once';
  // Sicherheits-Aufklärung nach der E-Mail-Bestätigung, vor dem Setup.
  static const String datingSafetyEducation = '/dating-safety-education';
  static const String swipeModeSelection = '/swipe-mode-selection';
  static const String randomChat = '/random-chat';
  // Transit Spark (v0.9.0)
  static const String transitRadar = '/transit/radar';
  static const String bugReport = '/bug-report';
  // QR-Code (Profil teilen + Scannen)
  static const String qrProfile = '/qr/profile';
  static const String qrScan = '/qr/scan';
  // "Connect to others": Kontaktdaten teilen (Telefon, Social Media)
  static const String qrContacts = '/qr/contacts';
  // Mood of the Day
  static const String moodPicker = '/mood/picker';
  // "Neu in dieser Version" (App-Update-Popup für Registrierte).
  static const String whatsNew = '/whats-new';
  // Datenschutz & Account (DSGVO)
  static const String privacy = '/privacy';

  /// Volltext der Datenschutzerklärung als eigene Route, damit der
  /// Privacy-Screen nicht 250 Zeilen Fließtext in einer ListView
  /// versteckt und der Text trotzdem vollständig erreichbar bleibt.
  static const String privacyPolicy = '/privacy/policy';

  /// Die Nutzungsbedingungen als Text IN der App (nicht nur als Link).
  static const String privacyTerms = '/privacy/terms';

  /// Transparenz & Schutz: Schutzmaßnahmen und Fristen - belegbar
  /// statt nur vorhanden (DSGVO-Nachrüstung 20.12.2026).
  static const String transparenz = '/privacy/transparenz';

  /// Das Impressum als Text IN der App (nicht nur als Link).
  ///
  /// BEFUND (20.11.2026): Der Link auf thestia.de/impressum öffnete
  /// die App selbst - thestia.de ist ein verifizierter App-Link.
  static const String imprint = '/privacy/imprint';
  static const String safetyCenter = '/safety-center';

  /// Die blockierten Nutzer als eigener Screen.
  ///
  /// NUTZERWUNSCH (22.11.2026): Das Safety Center soll nicht überladen
  /// werden, wenn es viele Blockierungen oder Meldungen gibt.
  static const String blockedUsers = '/safety-center/blocked-users';

  /// Die eigenen Meldungen als eigener Screen (siehe [blockedUsers]).
  static const String myReports = '/safety-center/my-reports';
  // Geräte & Sitzungen ("Wo bin ich eingeloggt?")
  static const String devices = '/devices';
  // Untermenüs der Einstellungen (02.12.2026): die öffentlichen
  // Profil-Schalter und die Tastatur bekommen eigene Screens - der
  // Haupt-Screen war überladen (Betreiber-Wunsch).
  static const String publicProfile = '/settings/public-profile';
  static const String keyboardSettings = '/settings/keyboard';
  // Dating Hour (Event-Modus)
  static const String datingHourEvent = '/dating-hour';
  static const String datingHourPreferences = '/dating-hour/preferences';
  static const String datingHourChat = '/dating-hour/chat/:sessionId';
  static const String datingHourRules = '/dating-hour/rules';
  static const String datingHourHowItWorks = '/dating-hour/how-it-works';
  // Verifizierung
  static const String verificationVideo = '/verification/video';
  static const String verificationComplete = '/verification/complete';
  static const String verificationInfo = '/verification/info';
  static const String emailVerification = '/email-verification';
  // Zwei-Faktor-Schutz (TOTP/Authenticator-App)
  static const String mfaSetup = '/mfa-setup';
  static const String mfaChallenge = '/mfa-challenge';
  // App-Entsperren (Biometrie/Geräte-Code, Nutzerwunsch 15.12.2026)
  static const String entsperren = '/entsperren';
  // Community-Regeln
  static const String communityGuidelines = '/community-guidelines';

  // Geschützter Admin-Bereich (nur über versteckten Zugang, nur für Admin-ID)
  static const String admin = '/admin';

  /// Baut die konkrete Chat-Detail-URL für ein Match (ersetzt den
  /// Platzhalter `:matchId` durch die tatsächliche ID). Verhindert
  /// fehleranfälliges manuelles Zusammensetzen der URL.
  static String chatDetailPath(String matchId) => '/chat/$matchId';

  /// Baut die Quiz-URL für ein Match.
  static String quizPath(int matchId) => '/quiz/$matchId';

  /// Baut die Spice-Questions-URL für ein Match.
  static String spiceQuestionsPath(int matchId) => '/spice/$matchId';

  /// Baut die konkrete Profil-Detail-URL für ein fremdes Profil.
  static String profileDetailPath(String userId) => '/profile/$userId';

  /// Baut die Dating Hour Chat URL.
  static String datingHourChatPath(String sessionId) =>
      '/dating-hour/chat/$sessionId';
}
