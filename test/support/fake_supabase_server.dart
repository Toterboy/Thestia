// Ein winziger Ersatz für den Supabase-Server - für die Tests.
//
// WOFÜR: Zwei Bildschirme schreiben über PostgREST und lesen zur
// Kontrolle wieder zurück: der Profil-Editor ("Lokal gespeichert.
// Server-Sync fehlgeschlagen") und der Admin-Bereich (die Listen
// kommen aus SECURITY DEFINER-RPCs). Ohne Server läuft der
// Schreibvorgang ins Leere - der Test kännte dann nur noch prüfen
// "nichts ist passiert".
//
// Mit diesem Fake kann ein Test beide Fülle stellen:
//   * der Server antwortet (200) - die App meldet Erfolg,
//   * der Server schweigt (500)     - die App meldet den Fehlschlag.
//
// DER FAKE HÄLT DEN ZUSTAND: Ein Schreibvorgang wird gemerkt und bei
// der nächsten Lese-Anfrage zurückgespiegelt. Genau so arbeitet der
// echte Server mit seiner Verifikation ("per Zurücklesen bestätigen")
// - sonst würde jede Verifikation scheitern und die App würde
// grundlos einen Sync-Fehler melden.
//
// KEIN NETZ, KEINE ZEIT: Alles läuft im RAM, es gibt keine Wartezeit
// und keine offenen Timer.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

/// Der Fake-Server.
///
/// Er wird dem Supabase-Client bei [supabase.Supabase.initialize] als
/// `httpClient` übergeben - danach läuft JEDE Anfrage der App hier
/// hinein, statt ins Netz.
class FakeSupabaseServer extends http.BaseClient {
  FakeSupabaseServer({this.userId = 'test-user'});

  /// Die ID des Kontos, das angemeldet ist.
  final String userId;

  /// Wenn true, antwortet der Server mit einem Fehler (500).
  ///
  /// Damit lässt sich der Fall "der Server schweigt" stellen.
  bool antwortetMitFehler = false;

  /// Wenn true, scheitert JEDE Anfrage wie bei fehlendem Netz
  /// (SocketException) - die App sieht "kein Internet".
  ///
  /// DER GRUND (20.12.2026, Datenexport): Der Export muss auch ohne
  /// Netz funktionieren - die Geräte-Daten gehen raus, die
  /// Server-Daten fehlen mit Grund. Ein "500" stellt diesen Fall
  /// nicht dar: das ist ein Fehler des Servers, nicht des Geräts.
  bool wirftNetzfehler = false;

  /// Die Antworten der RPCs: Name der Funktion -> Antwort.
  ///
  /// Ohne Eintrag antwortet eine RPC mit `null`.
  final Map<String, Object?> rpcAntworten = <String, Object?>{};

  /// Die RPC-Aufrufe (Name + Körper) in der Reihenfolge.
  ///
  /// DAMIT KANN EIN TEST PRÜFEN, WAS AN DEN SERVER GESCHICKT WURDE -
  /// beim automatischen Funke zum Beispiel, dass die RPC die Adresse der
  /// ANDEREN Person bekommt (nicht die eigene) und ob "behalten" oder
  /// "Person entfernen" gewählt wurde.
  final List<Map<String, dynamic>> rpcAufrufe = <Map<String, dynamic>>[];

  /// Die RPCs, die mit einem Fehler (500) antworten.
  ///
  /// WARUM (15.11.2026): Bei einem kompletten Serverausfall schließt
  /// der Admin-Bereich sofort (fail-closed - der Server-Check schlägt
  /// fehl). Damit lässt sich der Listen-Fehler nicht stellen: man
  /// braucht einen Server, der den Admin-Check beantwortet, aber bei
  /// EINER bestimmten Liste schweigt.
  final Set<String> rpcFehler = <String>{};

  /// Eigene Fehlerantworten für bestimmte Pfade.
  ///
  /// DER GRUND: Die App übersetzt Server-Fehler in verständliche
  /// Texte ("Email oder Passwort ist falsch" statt "Invalid login
  /// credentials"). Um das zu prüfen, muss der Server GENAU diese
  /// Meldung liefern - mit dem allgemeinen 500-Schalter geht das nicht.
  ///
  /// Der Schlüssel ist ein Teil des Pfades (z. B. '/auth/v1/token').
  final Map<String, ({int status, String body})> fehlerAntworten =
      <String, ({int status, String body})>{};

  /// Die Antworten der Edge Functions: Name -> Antwort.
  ///
  /// Ohne Eintrag antwortet eine Function mit `{}`.
  final Map<String, Object?> funktionsAntworten = <String, Object?>{};

  /// Die Passkeys des Kontos (die Verwaltung im Einstellungs-Screen).
  ///
  /// DER GRUND: Der Client erwartet ein reines JSON-Array. Der Test
  /// stellt damit genau die Liste, die er prüfen will.
  final List<Map<String, dynamic>> passkeys = <Map<String, dynamic>>[];

  /// Die ID der Challenge bei der Passkey-Registrierung.
  String passkeyChallengeId = 'challenge-1';

  /// Die Passkey-Registrierungs-Anfragen (Pfad + Körper) in der
  /// Reihenfolge.
  ///
  /// DAMIT KANN EIN TEST PRÜFEN, WAS AN DEN SERVER GESCHICKT WURDE -
  /// bei der Verifikation zum Beispiel, dass die Challenge-ID der
  /// Challenge-Antwort ist (und nicht eine beliebige).
  final List<Map<String, dynamic>> passkeyAnfragen = <Map<String, dynamic>>[];

  /// Die Options der Passkey-Registrierung (W3C-Format,
  /// `PublicKeyCredentialCreationOptionsJSON`).
  ///
  /// Der Test kann sie überschreiben - z. B. um excludeCredentials mit
  /// Füllzeichen in den IDs zu liefern (die App muss sie bereinigen).
  Map<String, dynamic> passkeyOptions = <String, dynamic>{
    'challenge': 'Y2hhbGxlbmdl',
    'rp': <String, dynamic>{'name': 'Thestia', 'id': 'auth.thestia.de'},
    'user': <String, dynamic>{
      'id': 'dXNlci1pZA',
      'name': 'ich@example.com',
      'displayName': 'Ich',
    },
    'pubKeyCredParams': <dynamic>[
      <String, dynamic>{'type': 'public-key', 'alg': -7},
    ],
    'timeout': 60000,
    'attestation': 'none',
  };

  /// Die Aufrufe der Edge Functions (Name + Body) in der Reihenfolge.
  ///
  /// DAMIT ist sichtbar, WAS an den Server geschickt wurde - bei der
  /// Bild-Meldung zum Beispiel, dass die Reporter-ID pseudonymisiert
  /// ist (kein Klartext-UUID) und das Bild erst beim Absenden rausgeht.
  final List<Map<String, dynamic>> funktionsAufrufe = <Map<String, dynamic>>[];

  /// Die geschriebenen Zeilen je Tabelle.
  final Map<String, Map<String, dynamic>> zeilen =
      <String, Map<String, dynamic>>{};

  /// Die Schreibvorgänge in der Reihenfolge - zum Nachprüfen.
  final List<Map<String, dynamic>> schreibvorgaenge = <Map<String, dynamic>>[];

  /// Wie viele Anfragen sind angekommen?
  int anfragen = 0;

  /// Wie viele der ERSTEN Anfragen fehlschlagen?
  ///
  /// DER GRUND: Viele Wege der App fragen den Server mit mehreren
  /// Spaltenlisten (eine fehlende Spalte kippt die ganze Abfrage). Der
  /// Test muss diesen Fall stellen können: der Server kennt die erste
  /// Liste nicht, die zweite schon.
  int fehlerBeiDenErstenN = 0;

  /// Die Pfade der angefragten URLs (in der Reihenfolge).
  ///
  /// DAMIT KANN EIN TEST PRÜFEN, WELCHE Funktion aufgerufen wurde -
  /// der Zähler allein sagt das nicht.
  final List<String> pfade = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    anfragen++;
    final url = request.url;
    final pfad = url.path;
    pfade.add(pfad);

    // KEIN NETZ: Die Anfrage kommt nie an - so wie bei einem Flugzeug-
    // modus (siehe [wirftNetzfehler]).
    if (wirftNetzfehler) {
      throw const SocketException('Kein Netz im Test.');
    }

    if (antwortetMitFehler) {
      return _antwort(
        request,
        500,
        jsonEncode(<String, dynamic>{'message': 'Serverfehler'}),
      );
    }

    // DIE ERSTEN ANFRAGEN SCHLAGEN FEHL: Der Test stellt damit einen
    // Server dar, der eine Spalte (oder eine RPC-Signatur) noch nicht
    // kennt - die App muss auf eine ältere Fassung zurückfallen.
    if (fehlerBeiDenErstenN > 0) {
      fehlerBeiDenErstenN--;
      return _antwort(
        request,
        400,
        jsonEncode(<String, dynamic>{'message': 'Spalte existiert nicht'}),
      );
    }

    // DIE EIGENEN FEHLERANTWORTEN: Der Test bestimmt genau, welche
    // Meldung der Server liefert (die App übersetzt sie in einen
    // verständlichen Text).
    for (final eintrag in fehlerAntworten.entries) {
      if (!pfad.contains(eintrag.key)) continue;
      return _antwort(request, eintrag.value.status, eintrag.value.body);
    }

    // Das eingeloggte Konto ("wer bin ich").
    if (pfad.endsWith('/auth/v1/user')) {
      return _antwort(request, 200, jsonEncode(_benutzer()));
    }

    // Die Passkeys des Kontos (die Verwaltung im Einstellungs-Screen).
    //
    // DER GRUND: Die Liste liefert der Client als reines JSON-Array.
    // Ohne diese Antwort würde die Karte den Fehler zeigen - und der
    // Weg "Passkey umbenennen" bzw. "löschen" wäre ungetestet.
    if (pfad.endsWith('/auth/v1/passkeys')) {
      return _antwort(request, 200, jsonEncode(passkeys));
    }

    // Die Passkey-Registrierung: Challenge holen, danach verifizieren.
    //
    // DER GRUND (01.12.2026): Die Challenge-Antwort ist das, was der
    // Server bei "passkeys/registration/options" liefert - ohne sie
    // wäre der CAPTCHA-Weg der Registrierung (und der Paket-Weg ohne
    // Token) nicht zu testen. Die Verifikation erwartet der Client als
    // Passkey-Objekt (id, friendly_name, created_at).
    if (pfad.endsWith('/auth/v1/passkeys/registration/options')) {
      passkeyAnfragen.add(<String, dynamic>{
        'pfad': pfad,
        ...await _leseBody(request),
      });
      return _antwort(
        request,
        200,
        jsonEncode(<String, dynamic>{
          'challenge_id': passkeyChallengeId,
          'options': passkeyOptions,
          // Der Client (GoTrue) liest das Ablaufdatum der Challenge -
          // ohne die Zahl wirft sein Parser.
          'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
        }),
      );
    }
    if (pfad.endsWith('/auth/v1/passkeys/registration/verify')) {
      passkeyAnfragen.add(<String, dynamic>{
        'pfad': pfad,
        ...await _leseBody(request),
      });
      return _antwort(
        request,
        200,
        jsonEncode(<String, dynamic>{
          'id': 'passkey-1',
          'friendly_name': 'Pixel 8',
          'created_at': '2026-01-01T00:00:00Z',
          'last_used_at': null,
        }),
      );
    }

    // Die Session (Anmeldung, Token-Aktualisierung).
    //
    // DER GRUND (15.11.2026): Die Edge Functions gehen über den
    // Auth-Weg - vor dem Senden holt der Client das Access-Token
    // (`getSession()`). Fehlt eine gültige Session, wartet er auf
    // eine Token-Aktualisierung - und ohne Antwort darauf bleibt der
    // Aufruf stehen (der Test lief in den Zehn-Minuten-Timeout).
    //
    // Die Antwort trägt deshalb ein JWT mit Ablaufdatum - der Client
    // rechnet mit `expires_in`, nicht mit dem JWT selbst.
    if (pfad.contains('/auth/v1/token')) {
      return _antwort(
        request,
        200,
        jsonEncode(<String, dynamic>{
          'access_token': _jwt(userId),
          'token_type': 'bearer',
          'expires_in': 3600,
          'refresh_token': 'refresh-token-im-test',
          'user': _benutzer(),
        }),
      );
    }

    // RPCs (PostgREST): die Admin-Listen und der Admin-Check.
    if (pfad.contains('/rest/v1/rpc/')) {
      const marker = '/rest/v1/rpc/';
      final name = pfad.substring(pfad.indexOf(marker) + marker.length);
      // DER AUFZEICHNER: Der Körper wird gemerkt - so sieht ein Test,
      // was an den Server geschickt wurde.
      final koerper = await _leseBody(request);
      rpcAufrufe.add(<String, dynamic>{'funktion': name, ...koerper});
      // Nur diese eine RPC schweigt (siehe [rpcFehler]).
      if (rpcFehler.contains(name)) {
        return _antwort(
          request,
          500,
          jsonEncode(<String, dynamic>{'message': 'Serverfehler'}),
        );
      }
      return _antwort(request, 200, jsonEncode(rpcAntworten[name]));
    }

    // Tabellen: lesen und schreiben.
    if (pfad.contains('/rest/v1/')) {
      const marker = '/rest/v1/';
      final tabelle = pfad.substring(pfad.indexOf(marker) + marker.length);
      if (request.method == 'GET') {
        return _antwort(request, 200, jsonEncode(_gelesen(tabelle, url)));
      }
      final body = await _leseBody(request);
      schreibvorgaenge.add(<String, dynamic>{'tabelle': tabelle, ...body});
      zeilen[tabelle] = <String, dynamic>{...?zeilen[tabelle], ...body};
      return _antwort(request, 200, '');
    }

    // Der Speicher (die Profilbilder).
    //
    // DER GRUND: Ein Download liefert ein echtes, winziges PNG. Ohne
    // Bild-Daten (leerer Body) würde `Image.memory` beim Anzeigen
    // abstürzen ("Unable to decode image data") - der Test scheitert
    // dann an einem Fehler, den der Bildschirm gar nicht verursacht hat.
    if (pfad.contains('/storage/v1/')) {
      if (request.method == 'GET') {
        return _antwortBytes(request, 200, _kleinesPng, 'image/png');
      }
      // DER UPLOAD: Das Storage-Client erwartet eine JSON-Antwort mit dem
      // Schlüssel ("Key") - ohne sie castet es den leeren Body auf null
      // und der Upload scheitert mit "type 'Null' is not a subtype of
      // type 'Map'".
      if (pfad.contains('/object/sign/') && request.method == 'POST') {
        return _antwort(
          request,
          200,
          jsonEncode(<String, dynamic>{
            'signedURL':
                'https://example.supabase.co/storage/v1/object/sign/'
                'avatars/ich/avatar.jpg?token=test',
          }),
        );
      }
      if (request.method == 'POST' || request.method == 'PUT') {
        const marker = '/storage/v1/object/';
        final key = pfad.contains(marker)
            ? pfad.substring(pfad.indexOf(marker) + marker.length)
            : pfad;
        return _antwort(
          request,
          200,
          jsonEncode(<String, dynamic>{
            'Key': key,
            'Id': key,
            'name': key.split('/').last,
          }),
        );
      }
      // Das Löschen (der Speicher-Aufräum) - der Server meldet Erfolg
      // (das Client erwartet eine Liste, keinen leeren Body).
      return _antwort(request, 200, '[]');
    }

    // Edge Functions (Sperren, Verifizierung, ...).
    if (pfad.contains('/functions/v1/')) {
      const marker = '/functions/v1/';
      final name = pfad.substring(pfad.indexOf(marker) + marker.length);
      final body = await _leseBody(request);
      // DER AUFRUF WIRD AUFGEZEICHNET: Damit sieht ein Test, WAS an den
      // Server gegangen ist (bei der Bild-Meldung zum Beispiel, dass die
      // Reporter-ID pseudonymisiert ist).
      funktionsAufrufe.add(<String, dynamic>{'funktion': name, ...body});
      final antwort = funktionsAntworten[name];
      return _antwort(request, 200, jsonEncode(antwort ?? <String, dynamic>{}));
    }

    return _antwort(request, 200, '');
  }

  /// Die Antwort auf eine Lese-Anfrage.
  ///
  /// Gefragt wird nach bestimmten Spalten (`select=...`) - der Fake
  /// gibt genau die zurück, die geschrieben wurden. Das entspricht
  /// dem echten Server und ist wichtig: die App prüft ihren Schreibvorgang
  /// per Zurücklesen.
  ///
  /// WICHTIG (14.11.2026, gefunden von einem Test): PostgREST liefert
  /// bei einer Tabellen-Abfrage **immer ein Array** - auch bei genau
  /// einem Treffer. Der Fake gab vorher ein einzelnes Objekt zurück;
  /// die Verifikation des Profils ("per Zurücklesen bestätigen")
  /// scheiterte daran und das Speichern brach ab, bevor der Name
  /// übernommen wurde.
  dynamic _gelesen(String tabelle, Uri url) {
    final zeile = zeilen[tabelle] ?? <String, dynamic>{};
    final select = url.queryParameters['select'];
    if (select == null || select.isEmpty) {
      return <dynamic>[zeile];
    }
    final gewaehlt = <String, dynamic>{};
    for (final spalte in select.split(',')) {
      final name = spalte.trim();
      // DER STERN: "select=*" heißt "alle Spalten" - so liefert es
      // der echte Server auch. Ohne das bekam der Admin-Bereich (der
      // die Foto-Moderation mit "select=*, user:profiles(name)" holt)
      // eine leere Liste und die Warteschlange sah immer leer aus.
      if (name == '*') {
        gewaehlt.addAll(zeile);
        continue;
      }
      if (zeile.containsKey(name)) gewaehlt[name] = zeile[name];
    }
    return <dynamic>[gewaehlt];
  }

  /// Der JSON-Body einer Anfrage.
  Future<Map<String, dynamic>> _leseBody(http.BaseRequest request) async {
    if (request is! http.Request) return <String, dynamic>{};
    if (request.body.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(request.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // Kein JSON-Body - der Fake versteht nur Objekte.
      //
      // DIE SPUR: Der Leer-Check des Projekts (tool/
      // check_no_empty_catches.py) verlangt in jedem catch eine
      // sichtbare Handlung - ein leerer Block verschluckt jeden Fehler
      // spurlos. Hier ist die Meldung die Handlung: sie sagt, dass der
      // Body kein JSON war (das ist kein Fehler, sondern eine
      // Tatsache).
      debugPrint('[FakeSupabaseServer] kein JSON-Body empfangen.');
    }
    return <String, dynamic>{};
  }

  /// Das Konto, das der Server kennt.
  Map<String, dynamic> _benutzer() {
    return <String, dynamic>{
      'id': userId,
      'aud': 'authenticated',
      'role': 'authenticated',
      'email': '$userId@example.com',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      'email_confirmed_at': '2026-01-01T00:00:00Z',
      'phone': '',
      'confirmed_at': '2026-01-01T00:00:00Z',
      'last_sign_in_at': '2026-01-01T00:00:00Z',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'identities': <dynamic>[],
      'is_anonymous': false,
    };
  }

  http.StreamedResponse _antwort(
    http.BaseRequest request,
    int status,
    String body,
  ) {
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(body)),
      status,
      headers: <String, String>{
        'content-type': 'application/json; charset=utf-8',
      },
      request: request,
    );
  }

  /// Eine Antwort mit echten Bytes (Bilder).
  http.StreamedResponse _antwortBytes(
    http.BaseRequest request,
    int status,
    List<int> bytes,
    String contentType,
  ) {
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      status,
      headers: <String, String>{'content-type': contentType},
      request: request,
    );
  }
}

/// Ein 1x1-Pixel-Bild (transparent) - der Platzhalter für Downloads.
///
/// Es ist ein echtes PNG: ein Bild-Decoder kann es fehlerfrei lesen.
final List<int> _kleinesPng = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
  0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
  0x89, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9c, 0x63, 0xf8, 0xcf, 0xc0, 0xf0,
  0x1f, 0x00, 0x05, 0x00, 0x01, 0xff, 0x89, 0x99,
  0x3d, 0x1d, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
  0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
];

/// Meldet ein Konto an - ohne echten Server.
///
/// Der Client akzeptiert ein selbstgebautes JWT (die Signatur wird
/// lokal nicht geprüft) und fragt danach beim Server, wer angemeldet
/// ist. Genau diese Frage beantwortet der [FakeSupabaseServer].
Future<void> alsNutzerAnmelden(
  supabase.SupabaseClient client,
  String userId,
) async {
  await client.auth.setSession(
    'refresh-token-im-test',
    accessToken: _jwt(userId),
  );
}

/// Ein JWT, das der Client lokal akzeptiert.
///
/// Die Signatur wird NICHT geprüft (es gibt keinen Server, der sie
/// prüfen kännte) - wichtig ist nur, dass der Payload ein gültiges
/// Ablaufdatum hat.
String _jwt(String userId) {
  final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final kopf = _base64(
    jsonEncode(<String, dynamic>{'alg': 'HS256', 'typ': 'JWT'}),
  );
  final nutzlast = _base64(
    jsonEncode(<String, dynamic>{
      'sub': userId,
      'aud': 'authenticated',
      'role': 'authenticated',
      'iat': jetzt,
      'exp': jetzt + 3600,
    }),
  );
  final signatur = _base64('test');
  return '$kopf.$nutzlast.$signatur';
}

/// Base64 ohne Füllzeichen (so wie es JWTs tun).
String _base64(String text) {
  return base64Url.encode(utf8.encode(text)).replaceAll('=', '');
}
