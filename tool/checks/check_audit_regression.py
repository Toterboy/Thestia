#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Audit-Regression: die Kriterien der Audit-Teile 1 bis 4 als Prüfungen.

WOFÜR DAS DA IST (12.12.2026):

  Die vier Audit-Durchgänge (Backend/Auth, Frontend/Workflows,
  Datenbank/Uploads/Infra, Querschnitt/Dating-spezifisch) endeten in
  einem Berg Einzelbefunde, die behoben wurden. Die ERFINDUNGEN der
  Audits lebten bisher nur in den Berichten - wer später eine Funktion
  neu schreibt, konnte dieselben Lücken unbemerkt zurückholen. Genau
  das ist mehrfach passiert:

    * Migration 227/229 verloren die Pseudonym- und Nähe-Prüfung,
      die 215 eingeführt hatte (248 musste sie zurückholen).
    * Migration 248 verlor die Nutzungszeit-Bremse aus 227/229
      (252 musste sie zurückholen).
    * Migration 245 verlor die VOLATILE-Festlegung aus 221
      (253 musste sie zurückholen) und hätte notify-moderation fast
      ohne verify_jwt=false deployed (der Trigger ruft OHNE JWT auf).

  Dieser Prüfer schreibt die Kriterien aller vier Teile als KATALOG
  fest. Jede Prüfung ist ein konkretes Merkmal im Code - fällt es weg,
  wird die CI rot, bevor es live geht.

DER STIL (wie im Repo üblich):

  * Zuerst die NEGATIVSELBSTTESTE: die Muster müssen synthetische
    Schlechtfälle erkennen. Ein Prüfer, der nicht anschlägt, wenn man
    ihm das Beweisstück aus der Hand nimmt, ist eine grüne Null.
  * Dann der Katalog, nach Audit-Teilen getrennt.
  * Am Ende: eine Zeile Gesamtergebnis, Exit-Code 0/1.

AUFRUF::

    python tool/checks/check_audit_regression.py
"""

import pathlib
import re
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")


# =============================================================================
# Grundlagen
# =============================================================================

def _projektwurzel() -> pathlib.Path:
    """Die Wurzel des Projekts - dort liegt die pubspec.yaml."""
    for kandidat in pathlib.Path(__file__).resolve().parents:
        if (kandidat / "pubspec.yaml").exists():
            return kandidat
    for kandidat in pathlib.Path(__file__).resolve().parents:
        if (kandidat / "supabase" / "migrations").is_dir():
            return kandidat
    return pathlib.Path(__file__).resolve().parent.parent


ROOT = _projektwurzel()
MIG = ROOT / "supabase" / "migrations"
FUNK = ROOT / "supabase" / "functions"

FEHLER: list[str] = []


def check(bedingung: bool, beschreibung: str, detail: str = "") -> None:
    """Eine Prüfung. Nur Fehlschläge werden gemeldet."""
    if not bedingung:
        FEHLER.append(beschreibung + (f" [{detail}]" if detail else ""))


def lese(pfad: pathlib.Path) -> str:
    """Liest eine Datei als UTF-8 (fehlende Dateien werden zu '').

    Für Dart und TypeScript werden kommentarganze Zeilen entfernt:
    ein Verweis wie "später HtmlElementView nutzen" im DOKUMENTATIONS-
    KommentAR ist keine Nutzung - der erste Prüflauf meldete genau das
    als XSS-Fehlalarm. Strings bleiben unangetastet.
    """
    try:
        text = pfad.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""
    if pfad.suffix in (".dart", ".ts"):
        text = re.sub(r"^\s*///?.*$", "", text, flags=re.M)
    return text


def ohne_kommentare(text: str) -> str:
    """Entfernt SQL-Kommentare - Muster sollen nicht in Kommentaren fündig
    werden (ein Kommentar 'hier war mal ein Rate-Limit' ist kein Rate-Limit).

    REIHENFOLGE (BEFUND 20.12.2026): zuerst die ZEILEN-Kommentare, dann
    die Blockkommentare. Vorher war es umgekehrt - ein "/*" in einem
    Zeilenkommentar (Migration 244: Pfadmuster "<uid>/photos/*") hat
    dann einen Blockkommentar aufgemacht und alles bis zum nächsten
    "*/" verschluckt (Migration 259 liefert in der Cron-Zeile "*/5"
    genau so ein Ende). Dabei verschwand eine echte REVOKE-Anweisung aus
    dem geprüften Text - der Wächter meldete einen Verstoss, den es
    nicht gab."""
    text = re.sub(r"--[^\n]*", " ", text)
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    return text


def migrations_texte() -> list[tuple[str, str]]:
    """Alle Migrationen in Anwendungsreihenfolge (Dateiname sortiert)."""
    return [
        (p.name, lese(p))
        for p in sorted(MIG.glob("*.sql"))
    ]


_MIGRATIONEN = migrations_texte()


def neueste_definition(name: str) -> tuple[str, str]:
    """(Kopf, Körper) der zuletzt definierten SQL-Funktion `name`.

    Der KOPF ist der Text zwischen Funktionsnamen und AS $$ - dort
    steht die Volatilität (STABLE/VOLATILE). Der KÖRPER ist der Text
    zwischen den Dollar-Zeichen. Spätere ALTER-Funktionen auf
    Volatilität werden mit ausgewertet (der Körper bleibt der des
    CREATE OR REPLACE).

    DOLLAR-QUOTING (live als Fehlalarm gefangen): der Körper kann als
    $$ ... $$ ODER als $tag$ ... $tag$ zitiert sein (profile_distance_km
    nutzt $function$). Ohne diese Erkennung blieb der Körper leer und
    die Prüfungen griffen in eine alte Definition.
    """
    muster = re.compile(
        r"create\s+or\s+replace\s+function\s+public\." + re.escape(name) + r"\s*\(",
        re.I,
    )
    kopf, koerper = "", ""
    for _rel, text in _MIGRATIONEN:
        sauber = ohne_kommentare(text)
        for treffer in muster.finditer(sauber):
            rest = sauber[treffer.end():]
            anfang = re.search(r"\bAS\s+(\$\w*\$)", rest, re.I)
            if not anfang:
                continue
            schluessel = anfang.group(1)
            koerper_teil = rest[anfang.end():]
            ende = koerper_teil.find(schluessel)
            kopf = rest[:anfang.start()]
            koerper = koerper_teil if ende < 0 else koerper_teil[:ende]
    # ALTER FUNCTION ... VOLATILE/STABLE: die letzte Festlegung gewinnt.
    alter = re.compile(
        r"alter\s+function\s+public\." + re.escape(name) + r"\s*\([^)]*\)\s+"
        r"(volatil|stable|immutable)",
        re.I,
    )
    for _rel, text in _MIGRATIONEN:
        sauber = ohne_kommentare(text)
        for treffer in alter.finditer(sauber):
            kopf += "\nvolatility:" + treffer.group(1)
    return kopf, koerper


def deklariert(kopf: str, wort: str) -> bool:
    """Stellt der Kopf die Funktion als `wort` (STABLE/VOLATILE) dar?
    Die LEZTE Festlegung zählt (CREATE oder ALTER)."""
    funde = re.findall(r"volatility:(\w+)", kopf, re.I)
    letzte = funde[-1] if funde else ""
    if letzte:
        return letzte.lower() == wort.lower()
    return re.search(r"\b" + wort + r"\b", kopf, re.I) is not None


def hat(text: str, *muster: str) -> bool:
    """Enthält der Text (ohne Kommentare) alle Muster?"""
    sauber = ohne_kommentare(text)
    return all(
        re.search(m, sauber, re.I | re.S) is not None for m in muster
    )


def frei_von(text: str, *muster: str) -> bool:
    """Enthält der Text (ohne Kommentare) KEINES der Muster?"""
    sauber = ohne_kommentare(text)
    return all(
        re.search(m, sauber, re.I | re.S) is None for m in muster
    )


# =============================================================================
# Negative Selbstteste
# =============================================================================

def selbsttest() -> None:
    """BEWEIS, dass die Muster anschlagen, wenn man das Merkmal nimmt.

    Jeder Fall füttert die Helfer mit einem synthetischen Schlechtbeispiel
    und verlangt die Erkennung. Schlägt einer nicht an, ist der Prüfer
    selbst defekt - dann darf er nicht grün melden.
    """
    probleme: list[str] = []

    # 1) Funktionsauswertung: verlorene Bremse wird gesehen.
    kopf, koerper = "", "BEGIN RAISE EXCEPTION 'x'; END;"
    if hat(koerper, "guardian_usage_time_allows"):
        probleme.append("hat() findet Nicht-Vorhandenes")
    if not hat(koerper + " IF NOT public.guardian_usage_time_allows(u)",
               "guardian_usage_time_allows"):
        probleme.append("hat() findet die Bremse nicht")

    # 2) Kommentare zählen nicht als Merkmal.
    mit_kommentar = "-- hier war mal verification_granted\nBEGIN END;"
    if hat(mit_kommentar, "verification_granted"):
        probleme.append("Kommentar wird als Merkmal gewertet")

    # 3) Volatilität: STABLE nach ALTER ... VOLATILE ist aufgelöst.
    kopf = "RETURNS double precision LANGUAGE plpgsql STABLE\nvolatility:volatile"
    if deklariert(kopf, "STABLE"):
        probleme.append("ALTER ... VOLATILE wird nicht ausgewertet")
    kopf2 = "RETURNS double precision LANGUAGE plpgsql STABLE"
    if not deklariert(kopf2, "STABLE"):
        probleme.append("STABLE-Deklaration wird nicht erkannt")

    # 4) UUID-Präfix-Oracle: der alte find_user_by_code-Musterfall.
    orakel = "where upper(left(regexp_replace(p.user_id::text, '-', '', 'g'), 8))"
    if frei_von(orakel, r"regexp_replace\(p\.user_id"):
        probleme.append("UUID-Präfix-Oracle wird nicht erkannt")

    # 5) Push-Metadaten: rohe Absender-UUID im Versand.
    versand = "data: { kind: kind, from_user_id: fromUserId },"
    if frei_von(versand, r"from_user_id:\s*from"):
        probleme.append("rohe Absender-UUID im Versand wird nicht erkannt")

    # 6) verify_jwt-Allowlist: ein Zusatzfund muss auffallen.
    erlaubt = {"confirm", "captcha-page"}
    neu = {"confirm", "captcha-page", "heimliche-funktion"}
    if neu <= erlaubt:
        probleme.append("Allowlist-Differenz wird nicht erkannt")

    # 7) Schreiber-Erkennung für STABLE-Funktionen.
    if frei_von("SELECT public.consume_rate_limit('x', 1, 1)", r"consume_rate_limit"):
        probleme.append("consume_rate_limit wird nicht als Schreiber erkannt")

    # 8) Kommentare in Dart sind keine Nutzung (live als Fehlalarm
    #    gesehen: "später HtmlElementView nutzen" im Dokukommentar).
    if not frei_von("/// später HtmlElementView nutzen", r"HtmlElementView\s*\("):
        probleme.append("Wortnennung im Kommentar wird als Konstruktion gewertet")

    # 9) Eine Wortnennung in einem String ist keine Konstruktion.
    if not frei_von("Fehler: 'bitte später HtmlElementView nutzen'",
                    r"HtmlElementView\s*\("):
        probleme.append("Wortnennung im String wird als Konstruktion gewertet")
    if frei_von("final v = HtmlElementView(viewType: 'x');", r"HtmlElementView\s*\("):
        probleme.append("echte HtmlElementView-Konstruktion wird nicht erkannt")

    # 10) Dollar-Quoting: $function$-Körper müssen ankommen (live als
    #     Fehlalarm gesehen: die Budget-Prüfung griff in eine alte
    #     Definition, weil die Extraktion $$-only war).
    probe = (
        "CREATE OR REPLACE FUNCTION public.probe_funktion(p_x uuid)\n"
        "RETURNS double precision\nLANGUAGE plpgsql STABLE\nAS $function$\n"
        "BEGIN\n  PERFORM public.consume_rate_limit('k', 10, 3600);\n"
        "  RETURN 1;\nEND;\n$function$;"
    )
    _MIGRATIONEN.append(("probe.sql", probe))
    try:
        _kopf, koerper = neueste_definition("probe_funktion")
    finally:
        _MIGRATIONEN.pop()
    if not hat(koerper, r"10,\s*3600"):
        probleme.append("$function$-Körper wird nicht extrahiert")

    if probleme:
        print("SELBSTTEST FEHLGESCHLAGEN:")
        for p in probleme:
            print(f"  X {p}")
        print()
        print("Der Audit-Prüfer ist selbst defekt - er darf nicht prüfen.")
        sys.exit(1)

    print("Selbsttest: alle Negativproben werden erkannt.")
    print()


# =============================================================================
# Teil 1: Backend, API-Routen, Authentifizierung und Autorisierung
# =============================================================================

def teil1() -> None:
    print("Teil 1: Backend / Auth / Autorisierung")

    # --- Rate-Limits auf den Missbrauchspfaden (Brute-Force, Spam,
    #     Massen-Scraping). Jede Funktion ohne consume_rate_limit wäre
    #     ein ungebremster Hebel (Fund aus Teil 1).
    for name in ("like_user", "create_match_if_mutual", "respond_to_like",
                 "find_user_by_code", "register_chat_image_hash",
                 "register_received_chat_image_hash",
                 "register_profile_photo_hash"):
        _kopf, koerper = neueste_definition(name)
        check(hat(koerper, r"consume_rate_limit"),
              f"Teil 1: {name} hat kein Rate-Limit",
              "Brute-Force/Spam unbegrenzt")

    # submit_report begrenzt Meldungen (5/h lt. Migration 156).
    _k, meldung = neueste_definition("submit_report")
    check(hat(meldung, r"consume_rate_limit"),
          "Teil 1: submit_report hat kein Rate-Limit")

    # Edge Functions: Drosselung für die teuren/kostenpflichtigen Pfade.
    check(hat(lese(FUNK / "report-image" / "index.ts"), r"consume_rate_limit"),
          "Teil 1: report-image hat kein persistentes Rate-Limit")
    check(hat(lese(FUNK / "notify-user" / "index.ts"), r"isRateLimited"),
          "Teil 1: notify-user hat kein Rate-Limit")

    # --- Autorisierung: jede Admin-Funktion prüft den Admin-Status.
    #     (Zwei Prüfstile im Repo: is_current_user_admin() ODER ein
    #     eigenes SELECT is_admin ... fail-closed - beides zählt.)
    bereits_geprueft: set[str] = set()
    for _rel, text in _MIGRATIONEN:
        sauber = ohne_kommentare(text)
        for treffer in re.finditer(
            r"create\s+or\s+replace\s+function\s+public\.(admin_\w+)\s*\(",
            sauber, re.I,
        ):
            name = treffer.group(1)
            if name in bereits_geprueft:
                continue
            bereits_geprueft.add(name)
            _kopf, koerper = neueste_definition(name)
            check(hat(koerper, r"is_current_user_admin|\bis_admin\b"),
                  f"Teil 1: {name} ohne Admin-Prüfung",
                  "Admin-Routen sind dann für alle offen")

    # --- IDOR: sensible Tabellen brauchen eine Eigentümer- oder
    #     Admin-Policy (auth.uid() oder is_current_user_admin).
    alle_sql = "\n".join(t for _r, t in _MIGRATIONEN)
    for tabelle in ("profile_locations", "fcm_tokens", "qr_share_codes",
                    "user_reports", "photo_moderation", "auth_devices"):
        check(
            re.search(
                r"POLICY[^\n]*\n[\s\S]{0,400}?ON\s+public\." + tabelle +
                r"[\s\S]{0,400}?(auth\.uid\(\)|is_current_user_admin)",
                alle_sql, re.I,
            )
            or re.search(
                r"ON\s+public\." + tabelle + r"[^\n]*\n[\s\S]{0,400}?"
                r"(auth\.uid\(\)|is_current_user_admin)",
                alle_sql, re.I,
            ),
            f"Teil 1: {tabelle} ohne Eigentümer-/Admin-Policy",
            "Fremde könnten lesen oder schreiben (IDOR)",
        )

    # --- Schutz vor Fehler-Informationslecks: keine Stack-Traces in
    #     Antworten der Edge Functions.
    for ts in FUNK.glob("*/index.ts"):
        text = lese(ts)
        check(frei_von(text, r"e\.stack", r"fehler\.stack", r"\.stackTrace"),
              f"Teil 1: {ts.parent.name} gibt Stack-Traces in Antworten aus")

    # --- Injection: PostgREST-Interpolation (.or()) nur mit
    #     vorheriger UUID-/Format-Prüfung (Fund: notify-user).
    notify = lese(FUNK / "notify-user" / "index.ts")
    check(hat(notify, r"UUID_REGEX"),
          "Teil 1: notify-user interpoliert ohne UUID-Prüfung",
          "SQL-Filter wären umlenkbar")

    # --- SSRF: UnifiedPush-Endpunkte nur HTTPS + keine privaten Netze.
    check(hat(notify, r"isSafeUpEndpoint", r"isPrivateIPv4"),
          "Teil 1: notify-user prüft UP-Endpunkte nicht auf SSRF")

    # --- Session-Logout: "alle anderen abmelden" invalidisiert die
    #     Server-Sitzungen.
    check(hat(lese(ROOT / "lib/services/server/device_session_service.dart"),
              r"SignOutScope\.others"),
          "Teil 1: logoutEverywhereExceptCurrent invalidisiert Sitzungen nicht")

    # --- Passwort-/Token-Behandlung: keine Tokens im Klartext-Speicher.
    for dart in (ROOT / "lib").rglob("*.dart"):
        text = lese(dart)
        check(frei_von(text, r"saveString\(\s*['\"][^'\"]*token"),
              f"Teil 1: {dart.name} schreibt Tokens in den Klartext-Speicher",
              "Zugangstokens gehören in den Keystore-Speicher")

    # --- E-Mail-Links nur HTTPS (Token-Raub im Netz).
    for ts in ("send-confirmation-email", "confirm", "guardian-consent",
               "notify-new-login"):
        text = lese(FUNK / ts / "index.ts")
        check(frei_von(text, r"href=\\?\"http://", r"'http://thestia"),
              f"Teil 1: {ts} verlinkt unsicher (http://)")

    # --- Bot-Schutz: der Release-Build bricht ohne Captcha-Sitekey ab.
    check(hat(lese(ROOT / "tool/release/build_release.ps1"),
              r"CAPTCHA_SITEKEY fehlt"),
          "Teil 1: Release-Build baut ohne Bot-Schutz ab")

    print(f"  {len(FEHLER)} Befund(e) nach Teil 1")


# =============================================================================
# Teil 2: Frontend, Kern-Workflows, Bedienbarkeit
# =============================================================================

def teil2() -> None:
    print("Teil 2: Frontend / Workflows")

    # --- XSS: kein HTML-Rendering von Nutzertext, kein innerHTML.
    #     HtmlElementView zählt nur als KONSTRUKTION (mit Klammer) -
    #     die bloße Wortnennung in einem Fehlertext ist kein Rendering.
    for dart in (ROOT / "lib").rglob("*.dart"):
        text = lese(dart)
        check(frei_von(text, r"innerHTML", r"HtmlElementView\s*\(",
                       r"import 'package:html/"),
              f"Teil 2: {dart.name} rendert HTML (XSS-Risiko)")

    # --- Block-/Ende-Fluss: lokal aufräumen, gezielt trennen (H4).
    check(hat(lese(ROOT / "lib/screens/interests/interessen_screen.dart"),
              r"raeumeMatchAuf"),
          "Teil 2: Block-Pfad räumt nicht lokal auf",
          "Ex-Partner erreichen den Blockierten weiter über P2P")
    matchtab = lese(ROOT / "lib/screens/interests/parts/matchestabstate.dart")
    check(hat(matchtab, r"raeumeMatchAuf"),
          "Teil 2: Ende/Ausblenden räumt nicht lokal auf")
    check(hat(lese(ROOT / "lib/providers/chat/chat_provider.dart"),
              r"dissolveMatchesWith"),
          "Teil 2: ChatNotifier kann Matches nicht pro Person auflösen")

    # --- Outbox-Leck (H3): Flush nur zum passenden Peer.
    p2p = lese(ROOT / "lib/services/chat/p2p_chat_service.dart")
    check(len(re.findall(r"_outboxPeerId != verbunden", p2p)) >= 2,
          "Teil 2: Outbox-/Control-Flush ohne Peer-Abgleich",
          "Nachrichten liefen in den falschen Chat")

    # --- Auto-Accept nur mit Beziehung (H4).
    check(hat(lese(ROOT / "lib/services/chat/parts/webrtc_signaling.dart"),
              r"peerErlaubt"),
          "Teil 2: Signaling nimmt Angebote ohne Beziehung an")
    check(hat(p2p, r"peerErlaubt"),
          "Teil 2: p2pChatServiceProvider setzt die Beziehungs-Prüfung nicht")

    # --- Wiederherstellung: beide Block-Richtungen (M7).
    check(hat(lese(ROOT / "lib/services/chat/global_relay_inbox.dart"),
              r"blocker\.eq\.\$peer"),
          "Teil 2: P2P-Wiederherstellung prüft Blocks nur einseitig")

    # --- Race-Schutz Likes: paarweise Serialisierung.
    for name in ("like_user", "create_match_if_mutual"):
        _kopf, koerper = neueste_definition(name)
        check(hat(koerper, r"pg_advisory_xact_lock"),
              f"Teil 2: {name} ohne paarweise Serialisierung",
              "Doppelte Likes/Messages bei schnellem Klicken")

    # --- Eingaben: Längenbegrenzungen auf Nutzerfreitext.
    _k, meldung = neueste_definition("submit_report")
    check(hat(meldung, r"2000"),
          "Teil 2: submit_report begrenzt die Beschreibung nicht")
    check(hat(lese(FUNK / "notify-moderation" / "index.ts"), r"\.slice\("),
          "Teil 2: notify-moderation begrenzt den Freitext nicht")
    _k, ping = neueste_definition("send_soft_ping")
    check(hat(ping, r"140"),
          "Teil 2: send_soft_ping begrenzt die eigene Zeile nicht")

    # --- Lade- und Fehlerzustände in den Listen des Safety Centers (L-12).
    for name in ("blocked_users_screen", "my_reports_screen"):
        text = lese(ROOT / f"lib/screens/safety/{name}.dart")
        check(hat(text, r"'common\.error'", r"'common\.retry'",
                  r"reportServiceProvider"),
              f"Teil 2: {name} zeigt keine Fehlerzustände (oder nicht "
              "über den getesteten Service)")

    # --- Keine Roh-Distanzen in der Anzeige (L-3).
    check(hat(lese(ROOT / "lib/utils/common/formatters.dart"),
              r"DistanceBucket\.labelForKm"),
          "Teil 2: Formatters.distance zeigt Rohwerte statt Stufen")

    # --- Push-Unterdrückung vergleicht die Kurzform (L-4).
    check(hat(lese(ROOT / "lib/providers/chat/chat_provider.dart"),
              r"shortIdHash"),
          "Teil 2: Push-Unterdrückung rechnet die Kurzform nicht nach")

    print(f"  {len(FEHLER)} Befund(e) nach Teil 2")


# =============================================================================
# Teil 3: Datenbank, Uploads, Infrastruktur, Konfiguration
# =============================================================================

def teil3() -> None:
    print("Teil 3: DB / Uploads / Konfiguration")

    # --- Uploads: Magic-Byte-Prüfung auf den Rohtext-Pfaden.
    check(hat(lese(FUNK / "report-image" / "index.ts"), r"pruefeAufBild"),
          "Teil 3: report-image prüft den Dateityp nicht (Magic Bytes)")
    check((FUNK / "storage-upload" / "index.ts").exists(),
          "Teil 3: storage-upload (Magic-Byte-Guard) fehlt")

    # --- Verschlüsselung der Profilbilder vor dem Upload.
    check(hat(lese(ROOT / "lib/services/server/supabase_storage_service.dart"),
              r"encrypt|Verschl"),
          "Teil 3: Speicher-Service verschlüsselt Bilder nicht")

    # --- Löschkaskaden: keine verwaisten Datensätze nach Konto-Löschung.
    alle_sql = "\n".join(t for _r, t in _MIGRATIONEN)
    for tabelle in ("fcm_tokens", "qr_share_codes"):
        check(
            re.search(
                r"CREATE TABLE IF NOT EXISTS public\." + tabelle +
                r"[\s\S]{0,600}?ON DELETE CASCADE",
                alle_sql, re.I,
            ),
            f"Teil 3: {tabelle} ohne ON DELETE CASCADE",
            "verwaiste Zeilen nach Kontolöschung",
        )
    check((FUNK / "delete-user-data" / "index.ts").exists()
          or (FUNK / "delete-account" / "index.ts").exists(),
          "Teil 3: keine Edge Function zur Konto-/Datenlöschung (DSGVO)")

    # --- Secrets: keine Dienst-Schlüssel im Quelltext.
    for pfad in list((ROOT / "lib").rglob("*.dart")) + \
            list(FUNK.glob("*/index.ts")):
        text = lese(pfad)
        check(frei_von(text, r"xkeysib-[0-9a-f]{8}", r"sb_secret_[A-Za-z0-9]{6}",
                       r"['\"]hf_[A-Za-z0-9]{20}"),
              f"Teil 3: {pfad.name} enthält einen harten Dienst-Schlüssel")

    # --- verify_jwt-Allowlist: alles, was OHNE JWT erreichbar ist, muss
    #     auf der Liste stehen und begründet sein. Eine neue Function ohne
    #     Eintrag erbt verify_jwt = true (gut) - aber eine mit false ohne
    #     Eintrag hier wäre eine still geöffnete Tür.
    erlaubt_ohne_jwt = {
        "send-confirmation-email",  # GoTrue-Hook, eigenes Secret
        "confirm",                  # öffentliche Landing-Page
        "captcha-page",             # öffentliches Widget (Host-Prüfung)
        "notify-user",              # DB-Trigger mit internem Secret
        "notify-moderation",        # DB-Trigger mit internem Secret
        "notify-new-login",         # DB-Trigger mit internem Secret (Migration 170/236)
        "storage-cleanup",          # DB-Cron mit internem Secret (Migration 259)
        "cancel-registration",      # öffentlicher Abbruch-Link
        "mail-ingest",              # Mail-Worker mit eigenem Secret
        "guardian-consent",         # Eltern-Portal mit Token
        "guardian-digest", "security-digest",          # Eltern-Digest mit Token
        "request-unban",            # öffentliche Entsperr-Anfrage
    }
    config = lese(ROOT / "supabase" / "config.toml")
    gefunden = set()
    for treffer in re.finditer(
        r"\[functions\.([a-z\-]+)\]\s*\n\s*verify_jwt = (true|false)", config
    ):
        if treffer.group(2) == "false":
            gefunden.add(treffer.group(1))
    check(gefunden == erlaubt_ohne_jwt,
          "Teil 3: verify_jwt-Allowlist weicht ab",
          f"ohne JWT erreichbar: {sorted(gefunden)}, "
          f"erlaubt: {sorted(erlaubt_ohne_jwt)}")

    # --- F-Droid-Build ohne proprietäre Dienste (C3).
    check(hat(lese(ROOT / "tool/release/build_release.ps1"), r"FDROID"),
          "Teil 3: F-Droid-Build ohne eigene Kennzeichnung")

    # --- Gelöschtes bleibt gelöscht (H11: tote Function mit Secret).
    check(not (FUNK / "check-location").exists(),
          "Teil 3: check-location ist wieder da (tote Function)")

    print(f"  {len(FEHLER)} Befund(e) nach Teil 3")


# =============================================================================
# Teil 4: Querschnitt und Dating-spezifische Risiken
# =============================================================================

def teil4() -> None:
    print("Teil 4: Querschnitt / Dating-spezifisch")

    # --- Distanz-Privacy: serverseitig gebuckelt, keine Rohwerte (H9).
    kopf, distanz = neueste_definition("profile_distance_km")
    check(hat(distanz, r"distance_bucket_km\("),
          "Teil 4: profile_distance_km gibt Rohwerte aus (keine Stufen)")
    check(frei_von(distanz, r"/ 5\.0\)\s*\* 5"),
          "Teil 4: profile_distance_km rundet wieder auf 5-km-Rohwerte")
    check(not deklariert(kopf, "STABLE"),
          "Teil 4: profile_distance_km ist wieder STABLE",
          "consume_rate_limit schreibt - PostgREST bricht mit 405 ab (221)")
    check(hat(distanz, r"10,\s*3600"),
          "Teil 4: Paar-Budget der Distanz-Abfragen ist nicht mehr 10/h")

    # --- Triangulation: Schreib-Bremse auf dem Standortpfad (C1).
    alle_sql = "\n".join(t for _r, t in _MIGRATIONEN)
    _kopf, guard = neueste_definition("guard_profile_location_snap")
    check(hat(guard, r"loc_update:", r"location_implausible"),
          "Teil 4: Standort-Guard ohne Rate-Limit/Plausibilität (C1)",
          "Trilateration über unbegrenzte Positionen")

    # --- Transit: Nähe braucht gegenseitige BLE-Sichtung, keine UUIDs (H10).
    _kopf, kandidaten = neueste_definition("list_transit_candidates")
    check(hat(kandidaten, r"transit_pseudonym\("),
          "Teil 4: Transit-Kandidaten tragen wieder die echte UUID")
    check(hat(kandidaten, r"=\s*any\(coalesce\(s\.tokens"),
          "Teil 4: Transit-Kandidaten ohne gegenseitigen BLE-Beweis")
    check(frei_von(kandidaten, r"'id',\s*s\.user_id"),
          "Teil 4: Transit gibt die UUID wieder aus")
    _kopf, ping = neueste_definition("send_soft_ping")
    check(hat(ping, r"transit_pseudonym\(", r"=\s*ANY\(coalesce\(s\.tokens"),
          "Teil 4: send_soft_ping ohne Pseudonym-Auflösung/BLE-Beweis")
    check(hat(ping, r"guardian_usage_time_allows"),
          "Teil 4: send_soft_ping ohne elterliche Nutzungszeit-Bremse")

    # --- Verifikations-Wall auf dem Like-Pfad (H7).
    for name in ("like_user", "create_match_if_mutual", "respond_to_like"):
        _kopf, koerper = neueste_definition(name)
        check(hat(koerper, r"verification_granted"),
              f"Teil 4: {name} ohne Verifikations-Gate",
              "Fake-Konten liken per QR beliebige Opfer")

    # --- Jugendschutz: Alters-Kompatibilität auf den Kontaktpfaden.
    for name in ("like_user", "create_match_if_mutual", "respond_to_like",
                 "send_soft_ping"):
        _kopf, koerper = neueste_definition(name)
        check(hat(koerper, r"(assert_age_compatible|age_compatible)"),
              f"Teil 4: {name} ohne Alters-Prüfung")
    _kopf, nearby = neueste_definition("get_nearby_profiles")
    check(hat(nearby, r"show_distance", r">= 18"),
          "Teil 4: get_nearby_profiles gibt Distanzen für Minderjährige aus")

    # --- Push-Privacy: keine rohen Absender-UUIDs auf dem Transport (L-4).
    notify = lese(FUNK / "notify-user" / "index.ts")
    check(frei_von(notify, r"data:\s*\{\s*kind: kind,\s*from_user_id"),
          "Teil 4: notify-user schickt die Absender-UUID an Google")
    check(hat(notify, r"from_hash"),
          "Teil 4: notify-user kennt die Kurzform der Absender-ID nicht")
    up = lese(ROOT / "lib/services/server/unified_push_service.dart")
    check(hat(up, r"_erlaubteTexte", r"from_hash"),
          "Teil 4: UnifiedPush zeigt fremde Texte oder rohe UUIDs")
    check(frei_von(up, r"map\['from_user_id'\]"),
          "Teil 4: UnifiedPush liest wieder die rohe Absender-ID")

    # --- Push-Spam: Client-Nachrichten nur mit echter Beziehung (M3).
    check(frei_von(notify, r"return !!like"),
          "Teil 4: Push-Beziehungsprüfung akzeptiert wieder eigene Likes")
    _kopf, trigger = neueste_definition("notify_push_trigger")
    check(hat(trigger, r"likepush:"),
          "Teil 4: Like-Pushes werden nicht dedupliziert")

    # --- Moderation: Meldungen melden sich (H5/H6).
    _kopf, report_trigger = neueste_definition("notify_user_report_trigger")
    check(hat(report_trigger, r"notify-moderation"),
          "Teil 4: user_reports feuert keine Betreiber-Mail")
    _kopf, pm_trigger = neueste_definition("force_photo_moderation_user_id")
    check(hat(pm_trigger, r"auth\.uid\(\) IS NOT NULL"),
          "Teil 4: photo_moderation-Trigger ist nicht rollenbewusst (H5)")
    check(hat(alle_sql, r"REVOKE SELECT \(reporter_id"),
          "Teil 4: Report-Spalten sind für Gemeldete lesbar (M9)")

    # --- Framing-Schutz: Bild-Herkunft nur mit Beziehung (C2).
    for name in ("register_chat_image_hash", "register_received_chat_image_hash"):
        _kopf, koerper = neueste_definition(name)
        check(hat(koerper, r"chat_pair_has_history"),
              f"Teil 4: {name} ohne Beziehungsnachweis (Framing-Lücke)")
    _kopf, report_img = neueste_definition("register_profile_photo_hash")
    check(hat(report_img, r"profile_photo_reuse"),
          "Teil 4: Foto-Wiedererkennung ohne Wiederverwendungs-Protokoll (M11)")

    # --- QR: rotierender Code statt UUID (L1).
    _kopf, finde = neueste_definition("find_user_by_code")
    check(hat(finde, r"qr_share_codes"),
          "Teil 4: find_user_by_code löst keine QR-Codes auf")
    check(frei_von(finde, r"regexp_replace\(p\.user_id"),
          "Teil 4: find_user_by_code zeigt wieder UUID-Präfixe (Oracle)")
    check(hat(lese(ROOT / "lib/widgets/common/qr_profile.dart"),
              r"thestia://code/"),
          "Teil 4: QR-Code zeigt nicht den Kurzcode")

    # --- FCM-Tokens je Gerät: Widerruf muss Push beenden (M5).
    check(hat(lese(ROOT / "lib/services/server/device_session_service.dart"),
              r"removeOtherFcmTokens"),
          "Teil 4: Geräte-Widerruf löscht Push-Tokens nicht")
    check(hat(lese(ROOT / "lib/providers/auth/parts/authserversync.dart"),
              r"registerFcmToken"),
          "Teil 4: FCM-Token wird nicht gerätescharf registriert")

    # --- Observability: verschluckte Fehler bleiben sichtbar (M15).
    check(hat(lese(ROOT / "lib/utils/common/best_effort.dart"),
              r"CrashJournal\.capture"),
          "Teil 4: bestEffort meldet nicht ins CrashJournal")

    # --- Aktive Foto-Moderation bleibt verdrahtet (H8-Korrektur).
    check(hat(lese(ROOT / "lib/screens/profile/parts/profileditbilder.dart"),
              r"ImageSafetyService"),
          "Teil 4: On-Device-NSFW-Prüfung ist aus dem Upload-Pfad gefallen")

    print(f"  {len(FEHLER)} Befund(e) nach Teil 4")


# =============================================================================
# Ablauf
# =============================================================================

def main() -> None:
    print("=" * 70)
    print("AUDIT-REGRESSION: die Kriterien der Audit-Teile 1 bis 4")
    print("=" * 70)
    print()

    selbsttest()

    teil1()
    teil2()
    teil3()
    teil4()

    print()
    if FEHLER:
        print(f"FEHLER: {len(FEHLER)} Audit-Kriterium/Kriterien verletzt:")
        for f in FEHLER:
            print(f"  X {f}")
        print()
        print("Jedes Kriterium entspricht einem behobenen Audit-Befund.")
        print("Wer es zurückholt, holt den Befund zurück - bitte den")
        print("Schutz an der betreffenden Stelle wiederherstellen.")
        sys.exit(1)

    print("OK: alle Audit-Kriterien der Teile 1 bis 4 sind eingehalten.")
    sys.exit(0)


if __name__ == "__main__":
    main()
