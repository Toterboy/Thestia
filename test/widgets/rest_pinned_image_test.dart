// Das Bild über den GEPINNTEN Client (PinnedNetworkImage).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/widgets/common/pinned_network_image.dart offene Zeilen - und
// zwar die glücklichen Wege: Der Abruf über die gepinnte Verbindung,
// der Bildwechsel bei einer neuen URL und der Fall "die Bytes sind
// kein Bild". Getestet war bisher nur, dass Fehler NICHT abstürzen.
//
// DER GRUND: Dieses Widget ist die Antwort auf einen Sicherheitsbefund
// (Audit 16.11.2026): `Image.network` hängt am System-Trust-Store und
// umgeht damit das Pinning. Lädt dieses Widget die Bytes nicht korrekt
// (oder zeigt bei kaputten Bytes einen leeren Kasten ohne Rückfall),
// fehlt genau der Schutz, für den es gebaut wurde.
//
// DER WEG: Der Abruf läuft über `dart:io` - und dessen `HttpClient`
// geht durch `HttpOverrides`. Der Test schiebt dort einen Ersatz ein,
// der die Antworten liefert (200 mit Bild, 200 mit Müll, kein 200,
// Ausnahme). So wird DIESE Lade-Strecke wirklich ausgeführt, inklusive
// IOClient und dem gezielten Aufbau des Clients über CertPinning.
//
// WAS HIER GEPRÜFT WIRD:
//   * eine HTTPS-URL lädt die Bytes und zeigt das Bild,
//   * eine Nicht-HTTPS-URL wird abgewiesen (und gemeldet),
//   * eine Ausnahme beim Abruf endet im Rückfall, nicht im Absturz,
//   * eine neue URL lädt neu (alte Bytes werden nicht weitergezeigt),
//   * Bytes, die kein Bild sind, zeigen den Rückfall des Widgets,
//   * während des Abrufs steht der Platzhalter.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:thestia/widgets/common/pinned_network_image.dart';

/// Ein 1x1-Pixel-PNG (transparent) - echte Bilddaten zum Dekodieren.
final Uint8List _png = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
  0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
  0x89, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9c, 0x63, 0xf8, 0xcf, 0xc0, 0xf0,
  0x1f, 0x00, 0x05, 0x00, 0x01, 0xff, 0x89, 0x99,
  0x3d, 0x1d, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
  0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
]);

/// Die Antwort, die der Ersatz-Client liefern soll.
class _Antwort {
  _Antwort({Uint8List? bytes, this.status = 200, this.fehler, this.sperre})
    : bytes = bytes ?? Uint8List(0);

  final Uint8List bytes;
  final int status;

  /// Wenn gesetzt: der Abruf wirft (kein Netz, keine Verbindung).
  final Object? fehler;

  /// Wenn gesetzt: die Antwort kommt erst, wenn die Sperre offen ist.
  final Completer<void>? sperre;

  /// Die aufgerufenen Adressen (zur Kontrolle).
  static final List<Uri> abgerufen = <Uri>[];
}

class _FakeHeaders implements HttpHeaders {
  _FakeHeaders(this._werte);
  final Map<String, List<String>> _werte;

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _werte.forEach(action);
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _werte[name] = <String>['$value'];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    // Der Ersatz dient den Feldern, die IOClient wirklich anspricht.
    // Alles andere ist ein stiller No-Operation - sonst wirft der
    // generierte Weiterleiter bei jedem Setter.
    return null;
  }
}

class _FakeAntwort implements HttpClientResponse {
  _FakeAntwort(this._bytes, this._status);

  final Uint8List _bytes;
  final int _status;

  @override
  int get statusCode => _status;

  @override
  int get contentLength => _bytes.length;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => 'Test';

  @override
  List<RedirectInfo> get redirects => const <RedirectInfo>[];

  @override
  HttpHeaders get headers => _FakeHeaders(<String, List<String>>{});

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable(<List<int>>[_bytes]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    // Siehe _FakeHeaders: unbekannte Mitglieder sind ein No-Operation.
    return null;
  }
}

class _FakeAnfrage implements HttpClientRequest {
  _FakeAnfrage(this._antwort);
  final _Antwort _antwort;

  @override
  HttpHeaders get headers => _FakeHeaders(<String, List<String>>{});

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }

  @override
  Future<HttpClientResponse> close() async {
    // DIE SPERRE: Der Test kann die Antwort hängen lassen - so ist der
    // Zustand "wird noch geladen" sichtbar.
    await _antwort.sperre?.future;
    final fehler = _antwort.fehler;
    if (fehler != null) throw fehler;
    return _FakeAntwort(_antwort.bytes, _antwort.status);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    // Siehe _FakeHeaders: unbekannte Mitglieder sind ein No-Operation.
    return null;
  }
}

/// Eine Verbindungsstörung (wirft schon beim Öffnen).
class _VerbindungsFehler implements Exception {
  @override
  String toString() => 'Die Verbindung kam nicht zustande.';
}

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this._antwort);
  final _Antwort _antwort;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    _Antwort.abgerufen.add(url);
    final fehler = _antwort.fehler;
    // DER FEHLER VOR DEM ABRUF: Die Verbindung kommt gar nicht zustande.
    if (fehler is _VerbindungsFehler) throw fehler;
    return _FakeAnfrage(_antwort);
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  void close({bool force = false}) {
    // Der Test-Client hält keine Verbindungen offen.
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    // Siehe _FakeHeaders: unbekannte Mitglieder sind ein No-Operation.
    return null;
  }
}

class _FakeOverrides extends HttpOverrides {
  _FakeHttpClient? client;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return client ??= _FakeHttpClient(_Antwort());
  }
}

void main() {
  late _FakeOverrides ersatz;
  late HttpOverrides? original;

  setUp(() {
    original = HttpOverrides.current;
    ersatz = _FakeOverrides();
    HttpOverrides.global = ersatz;
    _Antwort.abgerufen.clear();
  });

  tearDown(() {
    HttpOverrides.global = original;
  });

  /// Lässt die echte asynchrone Bildarbeit laufen (Dekodierung).
  Future<void> echteRunden(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      });
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Baut das Bild mit einer neuen Antwort und lässt es laden.
  Future<void> baueBild(
    WidgetTester tester, {
    required String url,
    required _Antwort antwort,
    Widget Function(BuildContext, Object, StackTrace?)? fehlerWidget,
    WidgetBuilder? platzhalter,
  }) async {
    ersatz.client = _FakeHttpClient(antwort);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PinnedNetworkImage(
              url: url,
              width: 40,
              height: 40,
              errorBuilder: fehlerWidget,
              placeholderBuilder: platzhalter,
            ),
          ),
        ),
      ),
    );
    await echteRunden(tester);
  }

  group('Der Abruf über die gepinnte Verbindung', () {
    testWidgets('eine HTTPS-URL liefert die Bytes und zeigt das Bild', (
      tester,
    ) async {
      await baueBild(
        tester,
        url: 'https://bilder.example.de/a.png',
        antwort: _Antwort(bytes: _png),
      );

      expect(tester.takeException(), isNull);
      final bild = tester.widget<Image>(find.byType(Image));
      // DER BEWEIS: Angezeigt werden die GELADENEN Bytes - nicht ein
      // Netzwerk-Bild und nicht der Platzhalter.
      expect(bild.image, isA<MemoryImage>());
      final memory = bild.image as MemoryImage;
      expect(memory.bytes, _png);
      expect(
        _Antwort.abgerufen,
        contains(Uri.parse('https://bilder.example.de/a.png')),
      );
    });

    testWidgets('eine Nicht-HTTPS-URL wird abgewiesen', (tester) async {
      var gemeldet = false;
      await baueBild(
        tester,
        url: 'http://bilder.example.de/a.png',
        antwort: _Antwort(bytes: _png),
        fehlerWidget: (context, fehler, stapel) {
          gemeldet = true;
          return const Text('kein Bild');
        },
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text('kein Bild'),
        findsOneWidget,
        reason:
            'Nur HTTPS darf geladen werden - sonst umgeht der Abruf '
            'das Pinning.',
      );
      expect(gemeldet, isTrue);
      expect(
        _Antwort.abgerufen,
        isEmpty,
        reason: 'Ohne HTTPS geht keine Anfrage raus.',
      );
    });

    testWidgets('ein Fehlerstatus liefert kein Bild', (tester) async {
      await baueBild(
        tester,
        url: 'https://bilder.example.de/a.png',
        antwort: _Antwort(bytes: _png, status: 404),
        fehlerWidget: (context, fehler, stapel) => const Text('kein Bild'),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text('kein Bild'),
        findsOneWidget,
        reason: 'Nur ein vollständiger Abruf (200) liefert ein Bild.',
      );
    });

    testWidgets('eine Ausnahme beim Abruf endet im Rückfall', (tester) async {
      await baueBild(
        tester,
        url: 'https://bilder.example.de/a.png',
        antwort: _Antwort(fehler: _VerbindungsFehler()),
        fehlerWidget: (context, fehler, stapel) => const Text('kein Bild'),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('kein Bild'), findsOneWidget);
    });

    testWidgets('eine neue URL lädt neu', (tester) async {
      await baueBild(
        tester,
        url: 'https://bilder.example.de/a.png',
        antwort: _Antwort(bytes: _png),
      );
      expect(find.byType(Image), findsOneWidget);

      // DIE NEUE URL: Der Zustand des alten Abrufs darf nicht stehen
      // bleiben - sonst zeigt das Bild weiter das alte Foto.
      await baueBild(
        tester,
        url: 'https://bilder.example.de/b.png',
        antwort: _Antwort(fehler: _VerbindungsFehler()),
        fehlerWidget: (context, fehler, stapel) => const Text('kein Bild'),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('kein Bild'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('Bytes, die kein Bild sind, zeigen den Rückfall', (
      tester,
    ) async {
      await baueBild(
        tester,
        url: 'https://bilder.example.de/a.png',
        antwort: _Antwort(bytes: Uint8List.fromList(<int>[1, 2, 3, 4])),
        fehlerWidget: (context, fehler, stapel) => const Text('kein Bild'),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.text('kein Bild'),
        findsOneWidget,
        reason:
            'Ein kaputter Download ist ein "kein Bild" - und wird dem '
            'Nutzer auch so gezeigt.',
      );
    });

    testWidgets('ohne Rückfall verschwindet der kaputte Platz still', (
      tester,
    ) async {
      await baueBild(
        tester,
        url: 'https://bilder.example.de/a.png',
        antwort: _Antwort(bytes: Uint8List.fromList(<int>[1, 2, 3, 4])),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(SizedBox), findsWidgets);
    });

    testWidgets('während des Abrufs steht der Platzhalter', (tester) async {
      // DIE SPERRE: Die Antwort des Servers kommt erst später - so ist
      // der Zustand "wird noch geladen" im Test wirklich sichtbar.
      final sperre = Completer<void>();
      ersatz.client = _FakeHttpClient(_Antwort(bytes: _png, sperre: sperre));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: PinnedNetworkImage(
                url: 'https://bilder.example.de/a.png',
                width: 40,
                height: 40,
                placeholderBuilder: (context) => const Text('lädt'),
              ),
            ),
          ),
        ),
      );
      // DER ERSTE FRAME: Der Abruf ist noch nicht fertig - der
      // Platzhalter steht.
      await tester.pump();
      expect(find.text('lädt'), findsOneWidget);

      sperre.complete();
      await echteRunden(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('lädt'), findsNothing);
      expect(find.byType(Image), findsOneWidget);
    });
  });
}
