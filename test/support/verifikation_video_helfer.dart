// Die Ersatzteile für den Abschluss-Fluss der Video-Verifizierung.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/verification/parts/verificationvideoscreenstate.dart 75
// offene Zeilen - der ganze Abschluss-Fluss nach der Aufnahme
// (Frames, Selfie, Altersschätzung, Einreichen) war ungetestet. Er
// verteilt sich auf mehrere Testdateien; diese Datei ist der
// gemeinsame Ort für die Ersatzteile.
//
// DER WEG: Die Kamera-Attrappe (fake_camera.dart) wird um die
// Selfie-Aufnahme erweitert, der Verifikations-Dienst und der
// Alters-Dienst bekommen handgeschriebene Ersatzteile. So läuft der
// Fluss bis zum Ende durch, OHNE die ONNX-Modelle (82 MB, native
// Bibliothek - im Widget-Test hängt das den ganzen Lauf) und ohne
// einen echten Server.
//
// WAS HIER ZU FINDEN IST:
//   * der Verifikations-Dienst, der jeden Aufruf aufzeichnet,
//   * der Alters-Dienst, der Schätzungen liefert (oder wirft),
//   * die Kamera, die Selfies liefert (beim ersten Mal oder erst beim
//     zweiten Versuch),
//   * der Thumbnail-Ersatz (Frame-Entnahme aus dem Video),
//   * der Router mit Startseite, Verifikation und Abschlussseite,
//   * die Helfer zum Aufnehmen und Warten.
import 'dart:async';
import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/routing/app_routes.dart';
import 'package:thestia/screens/verification/verification_flow.dart';
import 'package:thestia/services/profile/location_verification_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/services/transit/age_estimation_service.dart';
import 'package:thestia/services/verification/verification_service.dart';

import 'fake_camera.dart';
import 'router_harness.dart';

/// Der Kanal der Video-Thumbnails (das Plugin gibt es im Test nicht).
const MethodChannel thumbnailKanal = MethodChannel(
  'plugins.justsoft.xyz/video_thumbnail',
);

/// Der Ersatz für die Frame-Entnahme aus dem Video.
///
/// DER GRUND: Ohne den Ersatz wartet der Aufruf im Test endlos (sein
/// Zeitlimit läuft in der Test-Uhr nicht). Und wer Fehler beim
/// Entnehmen stellen will, braucht einen Schalter dafür.
class ThumbnailErsatz {
  /// Wie oft wurden Frames angefordert?
  int anfragen = 0;

  /// Schlägt die Entnahme fehl (der Fehlerfall)?
  bool wirft = false;

  /// Die Bytes, die ein Frame liefert. Null: der Frame ist leer.
  Uint8List? bytes = Uint8List.fromList(const <int>[1, 2, 3, 4]);

  /// Hängt den Ersatz an den Kanal.
  void installieren() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(thumbnailKanal, (anfrage) async {
          anfragen++;
          if (wirft) {
            throw PlatformException(
              code: 'thumbnail',
              message: 'Das Bild aus dem Video kommt nicht',
            );
          }
          return bytes;
        });
  }
}

/// Die Kamera, die auch Selfies liefert.
///
/// DER GRUND: Der Fluss nach der Aufnahme holt ein Selfie über
/// takePicture() - die Basis-Attrappe kann das nicht (ihr Aufruf
/// wirft "nicht implementiert"). Genau das ist der Robustheitsfall:
/// scheitert die Aufnahme, baut der Screen die Kamera neu auf und
/// versucht EINMAL erneut.
class SelfieKamera extends FakeCameraPlatform {
  SelfieKamera({this.selfieFehler = 0});

  /// Wie viele der ERSTEN Selfie-Aufnahmen fehlschlagen?
  int selfieFehler;

  /// Wie oft wurde ein Selfie angefordert?
  int selfies = 0;

  /// Der Pfad des letzten Selfies - um zu prüfen, dass die App die
  /// Datei nach dem Lesen löscht (keine Biometrie-Reste im Cache).
  String? letzterSelfiePfad;

  final List<Directory> _ordner = <Directory>[];

  // DIE EREIGNIS-KANÄLE: Die Basis-Attrappe liefert ihren EINEN Kanal
  // bei jedem Aufruf zurück - ein zweites Öffnen der Kamera (der
  // Neuaufbau nach einem Selfie-Fehler) würde an "Stream has already
  // been listened to" scheitern. Jeder Aufruf bekommt hier seinen
  // eigenen, offenen Kanal - genau wie das echte Plugin je Kamera.
  final List<StreamController<CameraErrorEvent>> _fehlerKanaele =
      <StreamController<CameraErrorEvent>>[];
  final List<StreamController<DeviceOrientationChangedEvent>> _drehKanaele =
      <StreamController<DeviceOrientationChangedEvent>>[];

  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) {
    final kanal = StreamController<CameraErrorEvent>();
    _fehlerKanaele.add(kanal);
    return kanal.stream;
  }

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() {
    final kanal = StreamController<DeviceOrientationChangedEvent>();
    _drehKanaele.add(kanal);
    return kanal.stream;
  }

  @override
  Future<XFile> takePicture(int cameraId) async {
    selfies++;
    if (selfies <= selfieFehler) {
      throw CameraException('Kamera', 'Die Selfie-Aufnahme fehlschlagen');
    }
    final ordner = await Directory.systemTemp.createTemp('selfie_test');
    _ordner.add(ordner);
    final datei = File('${ordner.path}/selfie.jpg');
    await datei.writeAsBytes(const <int>[1, 2, 3, 4]);
    letzterSelfiePfad = datei.path;
    return XFile(datei.path);
  }

  /// Räumt die Temp-Ordner auf (am Ende des Tests).
  void aufraeumen() {
    for (final ordner in _ordner) {
      try {
        if (ordner.existsSync()) {
          ordner.deleteSync(recursive: true);
        }
      } catch (e) {
        // Der Temp-Ordner wird ohnehin irgendwann vom System geräumt.
        debugPrint('Der Temp-Ordner blieb liegen: $e');
      }
    }
    _ordner.clear();
  }
}

/// Der Verifikations-Dienst, der jeden Aufruf aufzeichnet.
///
/// DER GRUND: Der echte Dienst sichert die Datei in Hive und spricht
/// den Server an. Für den Bildschirm zählt nur, DASS gespeichert und
/// eingereicht wird - und mit welchen Werten. Die Ersatzteile machen
/// das sichtbar (und lassen den Fehlerfall der Einreichung zu).
class VideoDienst extends VerificationService {
  /// Wie oft wurde das Video gesichert?
  int speicherAufrufe = 0;

  /// Der Pfad und die Challenge der letzten Sicherung.
  String? videoPfad;
  VerificationChallengeType? herausforderungstyp;
  String? herausforderung;

  /// Die Auto-Freigabe: Aufrufe, Werte und Ergebnis.
  int autoAufrufe = 0;
  double? autoAlter;
  int? autoGesichter;
  double? autoAbweichung;
  bool autoErgibt = true;

  /// Die manuelle Einreichung: Aufrufe, Werte und Ergebnis.
  int submitAufrufe = 0;
  double? submitAlter;
  int? submitGesichter;
  bool submitErgibt = true;

  /// Der Fehler, den die Einreichung meldet (der Diagnose-Text).
  String? einreichungsFehler;

  /// Die Kategorie für den Bildschirm (25.12.2026: kein Roh-Text mehr).
  VerifySubmitGrundArt? einreichungsGrund;

  @override
  Future<VerificationVideo> saveVerificationVideo({
    required String filePath,
    required VerificationChallengeType challengeType,
    required String challengeData,
    Position? location,
  }) async {
    speicherAufrufe++;
    videoPfad = filePath;
    herausforderungstyp = challengeType;
    herausforderung = challengeData;
    return VerificationVideo(
      filePath: filePath,
      recordedAt: DateTime.now(),
      durationSeconds: VerificationService.maxDurationSeconds,
    );
  }

  @override
  Future<bool> autoVerification({
    required double estimatedAge,
    required int faceCount,
    required double deviation,
    String? integrityToken,
    String? integrityNonce,
  }) async {
    autoAufrufe++;
    autoAlter = estimatedAge;
    autoGesichter = faceCount;
    autoAbweichung = deviation;
    return autoErgibt;
  }

  /// Wie oft wurde die serverseitige Play-Integrity-Nonce angefordert
  /// (SECURITY-AUDIT 08.12.2026, H-4)?
  int nonceAnfragen = 0;

  /// Die Nonce, die die Anfrage liefert (null = keine).
  String? nonceErgibt;

  @override
  Future<String?> requestIntegrityNonce() async {
    nonceAnfragen++;
    return nonceErgibt;
  }

  @override
  Future<bool> submitVerification({
    double? estimatedAge,
    int? faceCount,
  }) async {
    submitAufrufe++;
    submitAlter = estimatedAge;
    submitGesichter = faceCount;
    return submitErgibt;
  }

  @override
  String? get lastSubmitError => einreichungsFehler;

  @override
  VerifySubmitGrundArt? get lastSubmitGrund => einreichungsGrund;
}

/// Der Alters-Dienst als Ersatz.
///
/// DER GRUND: Der echte Dienst lädt ONNX-Modelle (82 MB) und ruft
/// eine native Bibliothek auf - im Widget-Test kommt davon nichts
/// zurück und der Lauf hängt. Die Ersatzteile liefern Schätzungen
/// (oder werfen) und zeigen, ob der Modell-Speicher wieder
/// freigegeben wurde (sonst blieben 82 MB belegt).
class Altersdienst implements AgeEstimationService {
  /// Lädt das Modell (false = keine KI verfügbar)?
  bool modellGeladen = true;

  /// Wirft das Laden des Modells (der Notfall-Pfad)?
  bool ladenWirft = false;

  /// Die Schätzung, die JEDE Anfrage bekommt.
  AgeEstimation? schaetzung;

  /// Wirft jede Schätzung (der Notfall-Pfad)?
  bool schaetzungWirft = false;

  /// Wie oft wurde das Modell geladen?
  int ladeAufrufe = 0;

  /// Wie oft wurde geschätzt?
  int schaetzAnfragen = 0;

  /// Wie oft wurde der Modell-Speicher freigegeben?
  int freigaben = 0;

  @override
  Future<bool> ensureLoaded() async {
    ladeAufrufe++;
    if (ladenWirft) {
      throw StateError('Das Altersmodell laedt nicht');
    }
    return modellGeladen;
  }

  @override
  Future<AgeEstimation?> estimateAge(Uint8List bytes) async {
    schaetzAnfragen++;
    if (schaetzungWirft) {
      throw StateError('Die Altersschaetzung bricht ab');
    }
    return schaetzung;
  }

  @override
  void release() {
    freigaben++;
  }

  @override
  bool get isAvailable => modellGeladen;

  @override
  bool get hasFaceDetector => false;

  // Die privaten Felder der Schnittstelle kann ein Ersatzteil außerhalb
  // der Bibliothek nicht bedienen - die Weiterleitung an noSuchMethod
  // fängt sie ab (der Standard-Mock-Weg). Benutzt der Bildschirm je
  // eines davon, fällt es sofort als Fehler auf.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Das Profil als Ersatz - mit vorgegebenem Alter.
///
/// DER GRUND: Die Auto-Triage vergleicht die KI-Schätzung mit dem
/// Alter aus dem Profil (birthDate). Ohne vorgegebenes Profil wäre
/// das Alter null und der Vergleich immer "manuell".
class ProfilErsatz extends TestProfil {
  ProfilErsatz(UserProfile profil) {
    state = profil;
  }
}

/// Der Standort als Ersatz (das Plugin gibt es im Test nicht).
class StandortErsatz extends LocationVerificationService {
  StandortErsatz({this.position});

  /// Die Position, die der Dienst liefert.
  final Position? position;

  /// Wie oft wurde der Standort geholt?
  int standortAnfragen = 0;

  /// Wie oft wurde der Standort gespeichert?
  int speicherAnrufe = 0;

  @override
  Future<bool> hasLocationPermission() async => true;

  @override
  Future<Position?> getCurrentLocation() async {
    standortAnfragen++;
    return position ??
        Position(
          latitude: 52.520008,
          longitude: 13.404954,
          timestamp: DateTime(2026, 12, 1),
          accuracy: 10,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        );
  }

  @override
  Future<void> saveVerificationLocation(Position position) async {
    speicherAnrufe++;
  }
}

/// Die Startseite (das Ziel des Zurück-Knopfs ohne Verlauf).
class Startseite extends StatelessWidget {
  const Startseite({super.key});

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: Text('STARTSEITE')));
}

/// Die Seite vor der Verifikation (das Ziel des Zurück-Knopfs mit
/// Verlauf).
class Vorherseite extends StatelessWidget {
  const Vorherseite({super.key});

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: Text('VORHERSEITE')));
}

/// Die Abschlussseite als Platzhalter.
///
/// DER GRUND: Der echte Abschluss-Screen zeigt Ergebnis, Grund und
/// Abweichung - hier stehen sie als Klartext, damit ein Test sie
/// prüfen kann (was der Nutzer am Ende sieht).
class Abschlussseite extends ConsumerWidget {
  const Abschlussseite({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ergebnis = ref.watch(verificationResultProvider);
    final grund = ref.watch(verificationPendingReasonProvider);
    final abweichung = ref.watch(verificationDeviationProvider);
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('ABSCHLUSS'),
            Text('ERGEBNIS: $ergebnis'),
            Text('GRUND: $grund'),
            Text('ABWEICHUNG: $abweichung'),
          ],
        ),
      ),
    );
  }
}

/// Baut den Router mit allen Seiten der Verifikation.
///
/// [mitVerlauf] legt die Verifikation als UNTERSEITE ab - dann kann
/// der Zurück-Knopf auf die vorherige Seite (und nicht nur zur
/// Startseite).
GoRouter baueRouter({String start = '/verifikation', bool mitVerlauf = false}) {
  return GoRouter(
    initialLocation: start,
    routes: [
      GoRoute(path: '/', builder: (context, state) => const Startseite()),
      GoRoute(
        path: '/start',
        builder: (context, state) => const Vorherseite(),
        routes: [
          GoRoute(
            path: 'verifikation',
            builder: (context, state) => const VerificationVideoScreen(),
          ),
        ],
      ),
      GoRoute(
        path: '/verifikation',
        builder: (context, state) => const VerificationVideoScreen(),
      ),
      GoRoute(
        path: AppRoutes.verificationComplete,
        builder: (context, state) => const Abschlussseite(),
      ),
    ],
  );
}

/// Zeigt den Verifikations-Bildschirm.
///
/// [mitVerlauf] sorgt dafür, dass der Zurück-Knopf einen Verlauf vor
/// findet (siehe [baueRouter]).
Future<void> zeigeVerifikation(
  WidgetTester tester, {
  required List<Override> overrides,
  bool mitVerlauf = false,
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final router = baueRouter(
    start: mitVerlauf ? '/start/verifikation' : '/verifikation',
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Bestätigt die Kamera-Offenlegung und wartet auf die Kamera.
Future<void> kameraFreigeben(WidgetTester tester) async {
  await tester.tap(
    find.widgetWithText(
      FilledButton,
      L10n.tWithoutContext('verify.cameraDisclosureAccept'),
    ),
  );
  await tester.pump();
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await tester.pump(const Duration(milliseconds: 150));
  }
}

/// Tippt auf die Aufnahme (der große runde Knopf).
Future<void> tippeAufnahme(WidgetTester tester) async {
  final symbol = find.byIcon(Icons.videocam);
  expect(symbol, findsOneWidget);
  await tester.tap(symbol);
  await tester.pump();
}

/// Tippt auf den Stopp (derselbe Knopf, jetzt rot).
Future<void> tippeStopp(WidgetTester tester) async {
  final symbol = find.byIcon(Icons.stop);
  expect(symbol, findsOneWidget);
  await tester.tap(symbol);
  await tester.pump();
}

/// Lässt die Auswertung nach dem Stopp laufen.
///
/// DER GRUND: Der Fluss liest Dateien (Selfie, Frames) - echte
/// Ein-/Ausgabe, die nur außerhalb der Test-Uhr weiterkommt. Jede
/// Runde gibt dem Echtzeit-Teil ein wenig Luft und lässt die Test-Uhr
/// die Timer des Flusses auslösen.
Future<void> warteAufAuswertung(
  WidgetTester tester, {
  int schleifen = 24,
}) async {
  for (var i = 0; i < schleifen; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    });
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Zeigt eine Liste von Overrides für den Bildschirm an.
///
/// [dienst], [alter], [standort] und [speicher] sind die
/// Ersatzteile des Tests - sie gehören ihm, damit er ihre Zähler
/// auswerten kann.
List<Override> verifikationOverrides({
  required VideoDienst dienst,
  required Altersdienst alter,
  required StandortErsatz standort,
  required TestSpeicher speicher,
  required TestKeystore keystore,
  required UserProfile profil,
}) => <Override>[
  localStorageProvider.overrideWithValue(speicher),
  secureProfileStoreProvider.overrideWithValue(keystore),
  verificationServiceProvider.overrideWithValue(dienst),
  locationVerificationServiceProvider.overrideWithValue(standort),
  ageEstimationServiceProvider.overrideWithValue(alter),
  profileProvider.overrideWith((ref) => ProfilErsatz(profil)),
];
