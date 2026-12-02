// Die lokale Altersschätzung - der echte Lauf mit den ONNX-Modellen.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/transit/age_estimation_service.dart die Zeilen des
// Gesichtszweigs offen (Zeilen 324-330 und 437-440) sowie den Provider
// (Zeile 677). Getestet waren bisher nur die reinen Hilfsfunktionen
// (Median, NMS, Parse) - nie der Weg "Bild rein, Alter raus".
//
// DER GRUND: Genau hier entscheidet sich die 2-Jahre-Regel: Findet der
// Detektor das Gesicht, wird die Box zum Ausschnitt benutzt - findet er
// keins, landet jede Meldung in der manuellen Prüfung. Beides zu
// wissen, ist der Unterschied zwischen "die Automatik arbeitet" und
// "die Automatik fällt still aus".
//
// DER WEG: Die Modelle liegen als Assets im Bundle; der Test lädt sie
// WIRKLICH ([AgeEstimationService.ensureLoaded] über [estimateAge]) und
// schätzt an einem prozedural gezeichneten Testfoto
// (test/nachschuss_dienste_gesicht.png - genau ein Gesicht, kein
// Fremd-Foto im Repository).
//
// WAS HIER GEPRÜFT WIRD:
//   * der Provider liefert die Singleton-Instanz des Dienstes,
//   * das Foto wird gelesen, das Gesicht gefunden (mindestens ein
//     Treffer des Detektors) und ein Alter zwischen 0 und 120 Jahren
//     mit gültiger Konfidenz geschätzt,
//   * die Modelle sind danach als geladen und mit Detektor gemeldet,
//   * Bild-Bytes, die kein Bild sind, liefern KEINE Schätzung (der
//     Aufrufer reiht den Fall in die manuelle Prüfung ein).
//
// NICHT ABDECKBAR HIER: die Manipulations-Fälle (Zeilen 243/247/268/272
// falscher Hash, 254/258/284/288 Ladefehler, 232 OrtEnv-Init) - die
// Assets liegen unverändert im Bundle und `rootBundle` ist in package:
// flutter nur lesbar; der generische Detector-Fallback (Zeilen
// 446-464) hängt an einem anderen Modell-Layout als dem gebündelten;
// der Ausnahme-Zweig der Inferenz (Zeile 389) braucht einen Modell-
// Fehlschlag, den die gebündelten Dateien hier nicht werfen.
//
// DER CI-WEG (02.12.2026): Das Altersmodell (81 MB) ist BEWUSST nicht
// im Repository (.gitignore, Betreiber-Entscheidung 9f843fa), und die
// native onnxruntime-Bibliothek lädt die CI nur nach, wenn der
// Download klappt (continue-on-error). In der CI ist `ensureLoaded()`
// also false - Lauf 642 wurde genau daran rot, weil dieser Test den
// Wächter vergessen hatte, den test/transit/age_estimation_
// inferenz_test.dart längst besitzt. Die Inferenz-Tests überspringen
// deshalb mit sichtbarer Meldung, wenn die Modelle nicht laden; auf
// der Betreiber-Maschine mit gebündeltem Modell laufen sie voll.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/services/transit/age_estimation_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Lädt die Modelle - oder meldet, dass es diese Umgebung nicht kann.
  ///
  /// In der CI fehlt das Altersmodell (bewusst nicht im Repository,
  /// .gitignore-Zeile 178) und manchmal die native Bibliothek -
  /// dann werden die Inferenz-Behauptungen übersprungen, nicht
  /// abgedeckt. Auf der Betreiber-Maschine lädt der Dienst echt.
  Future<bool> ladeModelle() async {
    final geladen = await AgeEstimationService.instance.ensureLoaded();
    if (!geladen) {
      // ignore: avoid_print
      print(
        'SKIP Inferenz: Altersmodell (bewusst nicht im Repository) oder '
        'native onnxruntime fehlt in dieser Umgebung.',
      );
    }
    return geladen;
  }

  group('Der Provider', () {
    test('liefert die Singleton-Instanz des Dienstes', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final dienst = container.read(ageEstimationServiceProvider);

      expect(
        dienst,
        same(AgeEstimationService.instance),
        reason:
            'Die App greift über den Provider auf den Dienst zu - dort '
            'muss dieselbe Instanz herauskommen, sonst würden zwei '
            'Modell-Ladungen nebeneinanderliegen.',
      );
    });
  });

  group('Die Schätzung an einem echten Foto', () {
    test('das Foto liefert genau ein Gesicht und ein Alter', () async {
      final datei = File('test/nachschuss_dienste_gesicht.png');
      expect(
        datei.existsSync(),
        isTrue,
        reason: 'Das Testfoto muss im Ordner test/ liegen.',
      );
      final bytes = Uint8List.fromList(datei.readAsBytesSync());

      if (!await ladeModelle()) return;

      final ergebnis = await AgeEstimationService.instance.estimateAge(bytes);

      expect(
        ergebnis,
        isNotNull,
        reason:
            'Aus einem Gesichtsfoto muss eine Schätzung kommen - sonst '
            'würde jede Meldung ohne Befund in die manuelle Prüfung '
            'fallen.',
      );
      expect(
        ergebnis!.faceCount,
        greaterThanOrEqualTo(1),
        reason:
            'Der Detektor muss das Gesicht finden - ohne Treffer stünde '
            'faceCount = -1 (unbekannt) bzw. 0 und jede Meldung ginge '
            'ohne Befund an den Menschen (gemeldet: '
            '${ergebnis.faceCount}).',
      );
      expect(
        ergebnis.estimatedAge,
        inInclusiveRange(0.0, 120.0),
        reason:
            'Ein Alter außerhalb der Lebensspanne wäre ein Modellfehler - '
            'der Wert muss verwertbar sein.',
      );
      expect(
        ergebnis.confidence,
        inInclusiveRange(0.0, 1.0),
        reason: 'Die Konfidenz liegt immer zwischen 0 und 1.',
      );
      expect(
        AgeEstimationService.instance.isAvailable,
        isTrue,
        reason: 'Nach dem Lauf ist das Altersmodell geladen.',
      );
      expect(
        AgeEstimationService.instance.hasFaceDetector,
        isTrue,
        reason:
            'Der Gesichtsdetektor ist optional, aber im Bundle vorhanden - '
            'ohne ihn gäbe es nur faceCount = -1.',
      );
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('die 2-Jahre-Regel folgt dem gemeldeten Treffer', () async {
      final datei = File('test/nachschuss_dienste_gesicht.png');
      final bytes = Uint8List.fromList(datei.readAsBytesSync());
      if (!await ladeModelle()) return;
      final ergebnis = await AgeEstimationService.instance.estimateAge(bytes);
      expect(ergebnis, isNotNull);

      // DER ZUSAMMENHANG: Der angegebene Wert stammt aus derselben
      // Schätzung wie das gemessene Alter - die Abweichung ist damit
      // kleiner als 2 Jahre. Für die Entscheidung zählt deshalb allein,
      // wie viele Gesichter der Detektor gemeldet hat.
      final noetig = AgeEstimationService.needsManualReview(
        estimatedAge: ergebnis!.estimatedAge,
        statedAge: ergebnis.estimatedAge.round(),
        faceCount: ergebnis.faceCount,
      );

      expect(
        noetig,
        ergebnis.faceCount != 1,
        reason:
            'Bei genau einem Gesicht und passendem Alter greift die '
            'Automatik - jede andere Trefferzahl schickt den Fall in die '
            'manuelle Prüfung (hier: ${ergebnis.faceCount} Treffer).',
      );
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('Bytes, die kein Bild sind, liefern keine Schätzung', () async {
      final ergebnis = await AgeEstimationService.instance.estimateAge(
        Uint8List.fromList(<int>[1, 2, 3, 4, 5]),
      );

      expect(
        ergebnis,
        isNull,
        reason:
            'Ein unlesbares Bild darf nicht zu einem Zahlengerät werden - '
            'der Aufrufer reiht den Fall in die manuelle Prüfung ein.',
      );
    }, timeout: const Timeout(Duration(minutes: 3)));

    test(
      'ein abgeschnittenes Bild-Signaturel liefert ebenfalls nichts',
      () async {
        // DER HALBE ANFANG: Die PNG-Kopfzeile ist da, die Daten fehlen -
        // der Dekodierer darf nicht auf eine leere Fläche schließen und
        // daraus ein Alter erzeugen.
        final ergebnis = await AgeEstimationService.instance.estimateAge(
          Uint8List.fromList(<int>[
            0x89,
            0x50,
            0x4E,
            0x47,
            0x0D,
            0x0A,
            0x1A,
            0x0A,
            0x00,
            0x00,
            0x00,
            0x0D,
            0x49,
            0x48,
            0x44,
            0x52,
          ]),
        );

        expect(
          ergebnis,
          isNull,
          reason:
              'Ein abgebrochenes Bild führt zu keiner Schätzung - im '
              'Zweifel entscheidet der Mensch.',
        );
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  });
}
