// Gemeinsame Helfer für die Live-Nachweise.
//
// WOFÜR: Zwei Tests sprechen mit dem echten Server (echte Konten,
// echte Schlüssel, echte Krypto). Beide brauchen dieselben vier
// Dinge: die .env lesen, eine Sitzung für ein Konto, einen
// RPC-Aufruf und das PreKey-Bundle des Partners.
//
// DIE REGEL: Die Live-Tests sind die EINZIGEN Tests, die das
// Produktivsystem anrühren. Deshalb steht hier auch die Regel, wie
// sie ihre Testdaten wieder loswerden:
//
//     tool/db/cleanup_transit_testdata.sql
//
// Die Tests räumen selbst ab, was sie ablegen können (die
// Relay-Zeile über relay_ack). Die Likes und der Match bleiben
// stehen, weil die App keine Funktion hat, sie zu löschen - das
// Skript nimmt sie danach weg.
//
// WICHTIG: Der PreKey-Endpunkt gibt das Bundle eines Partners nur
// heraus, wenn zwischen beiden eine BEZIEHUNG besteht (Match oder
// Transit-Signal). Ohne sie antwortet er mit 404 "nicht verfügbar".
// Die Tests bauen die Beziehung deshalb vorher auf.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart';

/// Die zwei Testkonten (echte Konten auf dem Projekt).
///
/// WICHTIG: Das sind die Konten des Betreibers. Der Live-Test legt
/// dort Likes und einen Match an und räumt sie danach über
/// tool/db/cleanup_transit_testdata.sql wieder weg. Die Konten selbst
/// werden NICHT verändert.
///
/// DIE UUIDs SIND BETRIEBSGEHEIMNIS und stehen nicht im Repository
/// (Grundregel: docs/betrieb/ADMIN-UUID.md, lokal). Sie kommen aus der
/// .env bzw. der Umgebung: LIVE_KONTO_A und LIVE_KONTO_B.
final String kontoA = _kontoAusEnv('LIVE_KONTO_A');
final String kontoB = _kontoAusEnv('LIVE_KONTO_B');

/// Die UUID eines Testkontos: zuerst aus der Prozess-Umgebung (CI),
/// sonst aus der .env. Leer, wenn nirgends hinterlegt.
String _kontoAusEnv(String name) {
  final ausProzess = Platform.environment[name];
  if (ausProzess != null && ausProzess.trim().isNotEmpty) {
    return ausProzess.trim();
  }
  return (envLesen()[name] ?? '').trim();
}

/// Liest die .env im Projektverzeichnis - und darüber die
/// .env.secrets (die Admin-Geheimnisse, 25.12.2026).
///
/// WARUM ZWEI DATEIEN: Die .env liest auch die APP (dotenv im
/// Entwickler-Betrieb). Admin-Geheimnisse liegen deshalb in
/// .env.secrets - die lesen NUR Tests und Werkzeuge, die App lädt
/// diese Datei nie.
Map<String, String> envLesen() {
  final werte = <String, String>{};
  for (final name in ['.env', '.env.secrets']) {
    final datei = File(name);
    if (!datei.existsSync()) continue;
    for (final zeile in datei.readAsLinesSync()) {
      if (zeile.contains('=') && !zeile.trimLeft().startsWith('#')) {
        final teile = zeile.split('=');
        werte[teile.first.trim()] = teile.sublist(1).join('=').trim();
      }
    }
  }
  return werte;
}

/// Sind alle Schlüssel da? Ohne sie überspringen die Live-Tests
/// (der CI hat keine Schlüssel).
///
/// **ACHTUNG, LEERER WERT:** Ein Schlüssel, der in der .env zwar
/// NOTIERT, aber leer ist, gilt als **nicht vorhanden** (BEFUND
/// 13.11.2026: die .env hatte nach der Wiederherstellung die Zeile
/// `SUPABASE_SECRET_KEY_NEW =` - leer. Die Live-Tests liefen trotzdem
/// und scheiterten mit 401, statt sich überzuppringen).
bool hatSchluessel(Map<String, String> env) {
  bool hat(String schluessel) => (env[schluessel] ?? '').trim().isNotEmpty;
  return hat('SUPABASE_URL') &&
      hat('SUPABASE_PUBLISHABLE_KEY') &&
      (hat('SUPABASE_SECRET_KEY_NEW') ||
          hat('SUPABASE_SECRET_KEY') ||
          hat('SUPABASE_SERVICE_ROLE_KEY'));
}

/// Dürfen die Live-Tests überhaupt laufen?
///
/// VIER Bedingungen:
///   1. Die .env muss die Schlüssel enthalten (die CI hat keine).
///   2. Die Testkonten müssen hinterlegt sein (LIVE_KONTO_A/LIVE_KONTO_B).
///   3. `THESTIA_LIVE_TESTS=1` schaltet sie BEWUSST ein.
///   4. `THESTIA_SKIP_LIVE_TESTS=1` schaltet sie ab (Not-Aus).
///
/// **WARUM BEWUSST EIN (25.12.2026):** Die Live-Tests teilen sich die
/// beiden Testkonten. Laufen mehrere Live-Dateien PARALLEL (so im
/// vollen lokalen Lauf), dann legt der Zwei-Faktor-Test kurz einen
/// Faktor auf Konto A an - und die gleichzeitig laufenden Live-Tests
/// bekommen "401 Ungültiger Token", weil ihre Sitzungen nicht mehr
/// gelten (Befund 25.12.2026 im PreKey-Lauf). Das Live-Test-Design
/// verlangt deshalb Serialität (`-j 1`). Der bewusste Schalter macht
/// das unbeabsichtigte Parallel-Rennen unmöglich: ohne
/// THESTIA_LIVE_TESTS=1 wird gesprungen.
///
/// Für den Live-Lauf:
/// `THESTIA_LIVE_TESTS=1 flutter test test/chat/live_* -j 1`
/// (genau so macht es der CI-Lauf live-tests.yml).
///
/// **WARUM (13.11.2026):** Der lokale CI-Spiegel
/// (tool/checks/check_local_ci.ps1) hat früher die .env des Entwicklers
/// durch die .env.example ersetzt - damit die Live-Tests nicht gegen
/// das Produktivsystem laufen - und sie danach **nicht** zurückgespielt.
/// Die echten Werte waren damit weg (sie mussten aus dem Release-Build
/// und der Supabase-API wiederhergestellt werden).
///
/// Jetzt wird nichts mehr überschrieben: der Spiegel setzt nur diese
/// Umgebungsvariable, und die Live-Tests springen sich selbst über.
/// Die .env des Entwicklers bleibt unangetastet.
bool liveTestsLaufen(Map<String, String> env) =>
    hatSchluessel(env) &&
    kontoA.isNotEmpty &&
    kontoB.isNotEmpty &&
    Platform.environment['THESTIA_LIVE_TESTS'] == '1' &&
    Platform.environment['THESTIA_SKIP_LIVE_TESTS'] != '1';

/// Begründung im Sprung-Vermerk der Live-Tests (in allen Live-Dateien
/// gleich - wer sie ändert, ändert sie hier zentral).
const String liveSkipGrund =
    'Live-Tests laufen nur bewusst: THESTIA_LIVE_TESTS=1 setzen und '
    'mit -j 1 starten (die Testkonten teilen sich und duerfen sich '
    'nicht ins Gehege kommen). Ohne .env und ohne LIVE_KONTO_A/'
    'LIVE_KONTO_B gibt es zudem keinen Server und keine Schluessel.';

/// Der Schlüssel, mit dem die App den Server anspricht.
String? publishableKey(Map<String, String> env) =>
    env['SUPABASE_PUBLISHABLE_KEY'];

/// Der Schlüssel für die Admin-Operationen (Session-Erzeugung).
String? adminKey(Map<String, String> env) =>
    env['SUPABASE_SECRET_KEY_NEW'] ??
    env['SUPABASE_SECRET_KEY'] ??
    env['SUPABASE_SERVICE_ROLE_KEY'];

/// Eine echte Sitzung für ein Konto (über den Admin-Magic-Link).
///
/// WARUM DER WIEDERHOLUNSLAUF: `flutter test` startet die Testdateien
/// parallel. Jede Live-Test-Datei erzeugt für DIESELBEN beiden Konten
/// einen Magic-Link - und ein zweiter Link für dieselbe Adresse
/// entwertet den ersten. Ohne Wiederholung schlug deshalb ab und zu
/// einer der beiden Live-Tests mit "Keine Sitzung für A/B" fehl
/// (gemessen am 08.11.2026). Der Link wird deshalb bei einem
/// fehlgeschlagenen verify neu erzeugt.
Future<String?> sitzung(
  Map<String, String> env,
  String kontoId,
  http.Client client,
) async {
  // OHNE SCHLÜSSEL HÖFLICH AUFGEBEN (25.12.2026): ohne die Werte der
  // .env gibt es keine Sitzung. Ein Ausrufezeichen-Absturz wäre hier
  // eine schlechte Nachricht - der Hauptlauf der CI traf genau das,
  // als ein neuer Live-Test ohne Überspring-Schutz startete.
  final url = env['SUPABASE_URL'];
  final publicKey = publishableKey(env);
  final secret = adminKey(env);
  if (url == null || url.isEmpty || publicKey == null || secret == null) {
    return null;
  }
  final kopf = {'apikey': secret, 'Authorization': 'Bearer $secret'};

  final liste = await client.get(
    Uri.parse('$url/auth/v1/admin/users?per_page=50'),
    headers: kopf,
  );
  if (liste.statusCode != 200) return null;
  final roh = jsonDecode(liste.body);
  final alle = roh is List
      ? roh.cast<Map<String, dynamic>>()
      : ((roh as Map)['users'] as List).cast<Map<String, dynamic>>();
  final nutzer = alle.firstWhere(
    (u) => u['id'] == kontoId,
    orElse: () => <String, dynamic>{},
  );
  final email = nutzer['email'] as String?;
  if (email == null) return null;

  for (var versuch = 0; versuch < 3; versuch++) {
    if (versuch > 0) {
      // Kurze Pause: der Server drosselt geballte Link-Erzeugungen,
      // und ein zweiter Link entwertet den ersten (siehe oben).
      await Future<void>.delayed(Duration(seconds: 2 * versuch));
    }
    final link = await client.post(
      Uri.parse('$url/auth/v1/admin/generate_link'),
      headers: kopf,
      body: jsonEncode({'type': 'magiclink', 'email': email}),
    );
    if (link.statusCode != 200) continue;
    final hash = (jsonDecode(link.body) as Map)['hashed_token'] as String?;
    if (hash == null) continue;

    final verify = await client.post(
      Uri.parse('$url/auth/v1/verify'),
      headers: {'apikey': publicKey},
      body: jsonEncode({'type': 'magiclink', 'token_hash': hash}),
    );
    if (verify.statusCode != 200) continue;
    final token = (jsonDecode(verify.body) as Map)['access_token'] as String?;
    if (token != null) return token;
  }
  return null;
}

/// Räumt ALLE Zwei-Faktor-Reste eines Kontos über den Verwaltungsweg ab.
///
/// WARUM (23.12.2026): bricht ein Aufstieg zwischen Anlegen und
/// Bestätigen ab, bleibt der Faktor liegen - und GoTrue verlangt dann
/// für jedes NEUE Anlegen die zweite Stufe ("AAL2 required to enroll").
/// Das Konto wäre für den Test dauerhaft verschlossen (Henne-Ei).
/// Der Verwaltungsweg räumt solche Reste weg; der Nutzer-Faktor
/// lebt auf einem SEPARATEN Konto und wird hier nie berührt.
Future<void> faktorAufraeumen(
  Map<String, String> env,
  http.Client client,
  String kontoId,
) async {
  final secret = adminKey(env);
  if (secret == null) return;
  final kopf = {'apikey': secret, 'Authorization': 'Bearer $secret'};
  final antwort = await client.get(
    Uri.parse('${env['SUPABASE_URL']}/auth/v1/admin/users/$kontoId'),
    headers: kopf,
  );
  if (antwort.statusCode != 200) return;
  final nutzer = jsonDecode(antwort.body) as Map<String, dynamic>;
  for (final f in (nutzer['factors'] as List? ?? const [])) {
    final id = (f as Map)['id'];
    await client.delete(
      Uri.parse(
        '${env['SUPABASE_URL']}/auth/v1/admin/users/$kontoId/factors/$id',
      ),
      headers: kopf,
    );
  }
}

/// Eine Sitzung auf der ZWEITEN Stufe (AAL2) samt kurzlebigem Faktor.
class Aal2Sitzung {
  const Aal2Sitzung(this.token, this.factorId);

  final String token;
  final String factorId;
}

/// Wie [sitzung], nur dass die zweite Stufe mitgeprüft wird.
///
/// [basis] spart die erste Anmeldung ein, wenn der Aufrufer schon eine
/// Sitzung hat (weniger Magic-Links = weniger Wettlauf mit den
/// parallelen Live-Test-Dateien).
///
/// WARUM (23.12.2026): seit der Server-Härtung (Migration 232/237)
/// verlangen sensible Funktionen wie `relay_store` die zweite Stufe,
/// sobald das Konto einen zweiten Faktor besitzt - sonst 403
/// ("auth_strength_insufficient"). Der Test schaltet sich deshalb wie
/// ein echter Nutzer hoch: er legt einen EIGENEN kurzlebigen
/// TOTP-Faktor an, bestätigt ihn mit selbst erzeugtem Code und ist
/// damit auf der zweiten Stufe. Am Ende räumt [faktorEntfernen] genau
/// diesen Faktor wieder ab; der Faktor des Nutzers bleibt unberührt.
/// Es entsteht kein neues Geheimnis (kein Eintrag in der .env, kein
/// neues CI-Secret).
Future<Aal2Sitzung?> sitzungAal2(
  Map<String, String> env,
  String kontoId,
  http.Client client, {
  String? basis,
}) async {
  // WIEDERHOLUNGEN MIT ABSTAND: die Live-Test-Dateien teilen sich
  // dieselben Konten - ein zweiter Magic-Link entwertet den ersten,
  // und der Server drosselt geballte Anfragen. Deshalb: bis zu drei
  // Versuche, dazwischen PAUSEN statt Hämmern.
  //
  // SELBSTHEILUNG: vor dem Anlegen werden Faktor-Reste abgeräumt
  // (sonst verschliesst ein abgebrochener Lauf das Konto dauerhaft -
  // Henne-Ei, erlebt am 23.12.2026).
  if (publishableKey(env) == null || adminKey(env) == null) return null;
  await faktorAufraeumen(env, client, kontoId);
  for (var versuch = 0; versuch < 3; versuch++) {
    if (versuch > 0) {
      await Future<void>.delayed(Duration(seconds: 4 * versuch));
    }
    final sitzung = await _aal2Versuch(env, kontoId, client, basis);
    if (sitzung != null) return sitzung;
  }
  return null;
}

Future<Aal2Sitzung?> _aal2Versuch(
  Map<String, String> env,
  String kontoId,
  http.Client client,
  String? basis,
) async {
  final token = basis ?? await sitzung(env, kontoId, client);
  if (token == null) return null;
  final url = env['SUPABASE_URL']!;
  final kopf = {
    'apikey': publishableKey(env)!,
    'Authorization': 'Bearer $token',
    'Content-Type': 'application/json',
  };

  // 1) Eigenen TOTP-Faktor anlegen.
  final angelegt = await client.post(
    Uri.parse('$url/auth/v1/factors'),
    headers: kopf,
    body: jsonEncode({
      'friendly_name': 'live-test-kurz',
      'factor_type': 'totp',
    }),
  );
  if (angelegt.statusCode != 200) return null;
  final daten = jsonDecode(angelegt.body) as Map<String, dynamic>;
  final factorId = daten['id'] as String;
  // GoTrue liefert das Geheimnis entweder flach oder unter "totp".
  final geheimnis =
      (daten['secret'] as String?) ??
      ((daten['totp'] as Map<String, dynamic>?)?['secret'] as String?);
  if (geheimnis == null || geheimnis.isEmpty) return null;

  // 2) Herausforderung anfordern und mit eigenem Code bestätigen.
  final ford = await client.post(
    Uri.parse('$url/auth/v1/factors/$factorId/challenge'),
    headers: kopf,
    body: jsonEncode(<String, dynamic>{}),
  );
  if (ford.statusCode != 200) return null;
  final challengeId = (jsonDecode(ford.body) as Map)['id'] as String?;
  final geprueft = await client.post(
    Uri.parse('$url/auth/v1/factors/$factorId/verify'),
    headers: kopf,
    body: jsonEncode({
      'code': totpCode(geheimnis),
      'challenge_id': ?challengeId,
    }),
  );
  if (geprueft.statusCode != 200) return null;
  final aal2 = (jsonDecode(geprueft.body) as Map)['access_token'] as String?;
  if (aal2 == null) return null;
  return Aal2Sitzung(aal2, factorId);
}

/// Räumt den kurzlebigen Faktor wieder ab (die Sitzung ist dafür auf
/// der zweiten Stufe - genau das verlangt der Server).
Future<void> faktorEntfernen(
  Map<String, String> env,
  http.Client client,
  Aal2Sitzung sitzung,
) async {
  if (publishableKey(env) == null) return;
  await client.delete(
    Uri.parse('${env['SUPABASE_URL']}/auth/v1/factors/${sitzung.factorId}'),
    headers: {
      'apikey': publishableKey(env)!,
      'Authorization': 'Bearer ${sitzung.token}',
    },
  );
}

/// Erzeugt den sechsstelligen TOTP-Code aus dem Basis-32-Geheimnis
/// (RFC 6238, 30-Sekunden-Schritt, HMAC-SHA1).
String totpCode(String geheimnisBasis32) {
  final schluessel = _basis32(geheimnisBasis32);
  final zaehler = DateTime.now().millisecondsSinceEpoch ~/ 1000 ~/ 30;
  final puffer = ByteData(8)..setUint64(0, zaehler);
  final mac = Hmac(sha1, schluessel).convert(puffer.buffer.asUint8List());
  final teile = mac.bytes;
  final versatz = teile[teile.length - 1] & 0x0f;
  final wert =
      ((teile[versatz] & 0x7f) << 24) |
      ((teile[versatz + 1] & 0xff) << 16) |
      ((teile[versatz + 2] & 0xff) << 8) |
      (teile[versatz + 3] & 0xff);
  return (wert % 1000000).toString().padLeft(6, '0');
}

/// Basis-32-Dekodierung (Alphabet A-Z/2-7, "=" als Füllung).
List<int> _basis32(String text) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  var bits = 0;
  var wert = 0;
  final aus = <int>[];
  for (final c in text.toUpperCase().replaceAll('=', '').split('')) {
    final stelle = alphabet.indexOf(c);
    if (stelle < 0) continue;
    wert = (wert << 5) | stelle;
    bits += 5;
    if (bits >= 8) {
      aus.add((wert >> (bits - 8)) & 0xff);
      bits -= 8;
    }
  }
  return aus;
}

/// Veröffentlicht ein FRISCHES PreKey-Bundle für das Konto.
///
/// WARUM (23.12.2026): die neuen Testpuppen haben die App nie benutzt -
/// und die App veröffentlicht das Bundle nach dem Login. Ohne Bundle
/// gibt der Server beim Abruf 404 ("Kein PreKey-Bundle") und kein
/// Partner kann eine Sitzung aufbauen. Der Test erzeugt deshalb wie
/// die App ein eigenes Schlüsselpaar und legt es über dieselbe
/// Kante ab (Edge-Function `prekeys`).
Future<bool> bundleVeroeffentlichen(
  Map<String, String> env,
  http.Client client,
  String token,
) async {
  if (publishableKey(env) == null || (env['SUPABASE_URL'] ?? '').isEmpty) {
    return false;
  }
  // WICHTIG: die Identität muss wie in der App über
  // generateIdentityKeyPair() entstehen - ein selbstgebauter
  // Schlüsselpaar-Bau erzeugt den falschen Typ, und die Signatur
  // des Signed Pre Keys verifiziert dann nicht mehr (gegengeprüft
  // am 24.12.2026: "Invalid signature on device key!").
  final identitaet = generateIdentityKeyPair();
  final basis = DateTime.now().millisecondsSinceEpoch % 100000;
  final signiert = generateSignedPreKey(identitaet, basis);
  final einmal = generatePreKeys(basis + 1, 1).first;
  final bundle = <String, dynamic>{
    'registrationId': basis,
    'identityKeyPublic': base64Encode(identitaet.getPublicKey().serialize()),
    'preKeyId': einmal.id,
    'preKeyPublic': base64Encode(einmal.getKeyPair().publicKey.serialize()),
    'signedPreKeyId': signiert.id,
    'signedPreKeyPublic': base64Encode(
      signiert.getKeyPair().publicKey.serialize(),
    ),
    'signedPreKeySignature': base64Encode(signiert.signature),
  };
  final antwort = await client.post(
    Uri.parse('${env['SUPABASE_URL']}/functions/v1/prekeys'),
    headers: {
      'apikey': publishableKey(env)!,
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    },
    body: jsonEncode(bundle),
  );
  return antwort.statusCode == 200 || antwort.statusCode == 204;
}

/// Ein Aufruf einer Datenbank-Funktion (so wie die App sie ruft).
Future<http.Response> rpc(
  Map<String, String> env,
  http.Client client,
  String name,
  Map<String, dynamic> params,
  String token,
) {
  return client.post(
    Uri.parse('${env['SUPABASE_URL']!}/rest/v1/rpc/$name'),
    headers: {
      'apikey': publishableKey(env)!,
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    },
    body: jsonEncode(params),
  );
}

/// Das PreKey-Bundle des Partners (so wie die App es holt).
Future<Map<String, dynamic>?> bundleHolen(
  Map<String, String> env,
  String peerId,
  String token,
  http.Client client,
) async {
  final antwort = await client.get(
    Uri.parse('${env['SUPABASE_URL']!}/functions/v1/prekeys/$peerId'),
    headers: {'apikey': publishableKey(env)!, 'Authorization': 'Bearer $token'},
  );
  if (antwort.statusCode != 200) return null;
  return jsonDecode(antwort.body) as Map<String, dynamic>;
}

/// Sorgt für die Beziehung zwischen den beiden Testkonten.
///
/// WARUM: Der PreKey-Endpunkt gibt das Bundle nur heraus, wenn eine
/// Beziehung besteht. Ohne sie wäre der Live-Nachweis nicht
/// möglich - und genau deshalb ist das auch ein Test: die Kette
/// "Like -> Match -> Bundle -> Nachricht" muss von Anfang bis Ende
/// funktionieren.
///
/// DER RÜCKGABE-WERT: true, wenn der zweite Like einen Match erzeugt
/// hat (der beidseitige Like), false, wenn nur der erste Like steht.
Future<bool> beziehungAufbauen(
  Map<String, String> env,
  http.Client client,
  String tokenA,
  String tokenB,
) async {
  final likeA = await rpc(env, client, 'create_match_if_mutual', {
    'p_liked_user_id': kontoB,
  }, tokenA);
  if (likeA.statusCode != 200) {
    throw StateError('Der erste Like scheiterte: ${likeA.body}');
  }

  final likeB = await rpc(env, client, 'create_match_if_mutual', {
    'p_liked_user_id': kontoA,
  }, tokenB);
  if (likeB.statusCode != 200) {
    throw StateError('Der zweite Like scheiterte: ${likeB.body}');
  }
  return (jsonDecode(likeB.body) as Map)['is_match'] == true;
}
