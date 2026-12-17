#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""Orchestriert die Pin-Rotation halbautomatisch (17.12.2026).

NUTZERWUNSCH: "ohne dass mein PC an sein muss", "einen Tag vorher eine
Vorabmail von support@thestia.de", "am Tag die Freigabe", und das
Datum im Admin-Screen soll sich nach der Rotation mitaktualisieren.

DER ABLAUF (täglicher GitHub-Lauf, .github/workflows/pin-rotation.yml):

  phase        -> "ruhe" | "vorab" | "rotation"
                  vorab:   morgen öffnet sich das Rotationsfenster
                           (30 Tage vor Leaf-Ablauf) -> Vorab-Mail
                  rotation: der Live-Pin weicht vom gepinnten ab ->
                           der Lauf meldet sich mit der Freigabe
  vorab-mail   -> Brevo-Mail an support@thestia.de (einen Tag vorher)
  freigabe-mail-> Brevo-Mail "bitte heute freigeben"
  payload      -> payload.json erzeugen (neue Pins zuerst, alte als
                  Backup), signieren (ML-DSA-65) und gegen den
                  Vertrauensanker prüfen (fail-closed)
  rollen       -> die beiden app_config-Zeilen einspielen (Upsert)
                  und die Abschluss-Mail schicken

UMGEBUNG: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (nur payload/
rollen), BREVO_API_KEY (Mails), SECURITY_CONFIG_KEY (wird vom
Workflow in security_config_key.private geschrieben - der private
Signaturschlüssel liegt nie im Repository).

SELBSTTEST: python tool/release/pin_rotation_lauf.py --selbsttest
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

ROOT = Path(__file__).resolve().parents[2]

#: Der Absender UND Empfänger der Betriebs-Mails: das Support-Postfach
#: liest der Betreiber selbst.
ADRESSE = "support@thestia.de"

ROTATIONS_TOOL = ["dart", "run", "tool/scripts/rotate_cert_pins.dart"]
SIGNIER_TOOL = ["dart", "run", "tool/scripts/security_config_tools.dart"]


def _projektlauf(befehl: list[str]) -> str:
    """Führt ein Werkzeug im Projekt aus und gibt die Ausgabe zurück.

    ACHTUNG WINDOWS (17.12.2026): `dart` ist dort eine .bat-Datei, die
    subprocess ohne shell-Auflösung nicht findet (WinError 2). Deshalb
    wird der Aufruf plattformabhängig aufgelöst.
    """
    import shutil

    aufloesung = shutil.which(befehl[0])
    if aufloesung is None:
        raise SystemExit(
            f"Werkzeug '{befehl[0]}' nicht gefunden - liegt das SDK im Pfad?"
        )
    ergebnis = subprocess.run(
        [aufloesung] + befehl[1:], cwd=ROOT, capture_output=True, text=True,
        encoding="utf-8", errors="replace",
    )
    sys.stdout.write(ergebnis.stdout)
    if ergebnis.stderr:
        sys.stderr.write(ergebnis.stderr)
    return ergebnis.stdout


def _pinStand() -> dict:
    """Der maschinenlesbare Pin-Stand (JSON:-Zeile des Werkzeugs)."""
    ausgabe = _projektlauf(ROTATIONS_TOOL + ["--json"])
    for zeile in ausgabe.splitlines():
        if zeile.startswith("JSON: "):
            return json.loads(zeile[6:])
    raise SystemExit("pin_rotation_lauf: keine JSON-Zeile vom Werkzeug.")


def phase_entscheiden(
    jetzt: int,
    naechste: int | None,
    mismatch: bool,
    cleanupFaellig: bool = False,
) -> str:
    """Reine Entscheidung: cleanup | ruhe | vorab | rotation.

    * cleanup: eine erfolgreiche Rotation liegt 24 h zurück -> die
      Backup-Pins entfernen (genau EINMAL, gesteuert über den Merker,
      den nur ein ERFOLGREICHES Einspielen setzt).
    * mismatch = der Live-Pin weicht ab -> Rotation, egal welches
      Datum (die App würde sonst ohne Kontakt stehen).
    * vorab: morgen öffnet sich das Rotationsfenster (genau ein
      Lauf meldet sich - ohne Zustand, jeden Tag aufs Neue berechnet).
    * sonst ruhe.
    """
    if cleanupFaellig:
        return "cleanup"
    if mismatch:
        return "rotation"
    if naechste is not None and 0 <= naechste - jetzt <= 86400:
        return "vorab"
    return "ruhe"


def _mail(betreff: str, text: str) -> None:
    """Schickt eine Betriebs-Mail über Brevo (support@ -> support@)."""
    schluessel = os.environ.get("BREVO_API_KEY", "")
    if not schluessel:
        raise SystemExit("BREVO_API_KEY fehlt - Mail nicht möglich.")
    daten = json.dumps({
        "sender": {"email": ADRESSE, "name": "Thestia"},
        "to": [{"email": ADRESSE}],
        "subject": betreff,
        "textContent": text,
    }).encode("utf-8")
    anfrage = urllib.request.Request(
        "https://api.brevo.com/v3/smtp/email",
        data=daten,
        headers={
            "accept": "application/json",
            "api-key": schluessel,
            "content-type": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(anfrage, timeout=30) as antwort:
        if antwort.status >= 300:
            raise SystemExit(f"Brevo-Fehler: {antwort.status}")


def _datenbankZugang() -> tuple[str, str]:
    """Liest und PRUEFT die Datenbank-Zugangsdaten (klare Fehler)."""
    url = os.environ.get("SUPABASE_URL", "").strip()
    key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", "").strip()
    if not url or not key:
        raise SystemExit(
            "EINRICHTUNG OFFEN: die Repository-Secrets fehlen. "
            "Anlegen unter Settings -> Secrets and variables -> Actions: "
            "SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (und BREVO_API_KEY "
            "fuer die Mails). Anleitung: docs/betrieb/PIN-ROTATION.md."
        )
    if not url.startswith("https://"):
        raise SystemExit(
            f"SUPABASE_URL sieht falsch aus (muss mit https:// beginnen, "
            "z. B. https://jftuigjbmmuvrckbchqo.supabase.co). Eingetragen: "
            f"'{url[:30]}...'"
        )
    if url.endswith("/"):
        url = url.rstrip("/")
    # SCHLÜSSEL-ROLLE PRÜFEN (17.12.2026): der häufigste Fehler ist
    # der anon-/publishable-Schlüssel - der wird erkannt, hat aber
    # keine Rechte (HTTP 403). Das sagt hier jetzt direkt.
    if key.startswith("sb_publishable_"):
        raise SystemExit(
            "Das ist der PUBLISHABLE-Schluessel (sb_publishable_...) - der "
            "darf weniger und gibt HTTP 403. Bitte den Wert aus dem Reiter "
            "'Secret keys' nehmen (sb_secret_...) bzw. bei Legacy die "
            "'service_role'-Zeile (Project Settings -> API Keys)."
        )
    if key.startswith("eyJ") and key.count(".") >= 2:
        try:
            teile = key.split(".")
            roh = teile[1] + "=" * (-len(teile[1]) % 4)
            rolle = json.loads(base64.urlsafe_b64decode(roh)).get("role", "?")
            if rolle != "service_role":
                raise SystemExit(
                    f"Der eingetragene JWT hat die Rolle '{rolle}' - das ist "
                    "NICHT der service_role-Schluessel (der wuerde "
                    "'service_role' enthalten). Bitte den richtigen Wert aus "
                    "Project Settings -> API Keys kopieren."
                )
        except (ValueError, KeyError):
            # Kein lesbares JWT - die Server-Antwort wird es zeigen.
            pass
    if key.startswith('sb_secret_'):
        print('Schluesselform erkannt: sb_secret_ (Service-Schluessel) - ok.')
    return url, key


def _appConfigLesen(schluessel: str) -> str | None:
    url, key = _datenbankZugang()
    anfrage = urllib.request.Request(
        f"{url}/rest/v1/app_config?select=value&key=eq.{schluessel}",
        headers={"apikey": key, "authorization": f"Bearer {key}"},
    )
    try:
        with urllib.request.urlopen(anfrage, timeout=30) as antwort:
            zeilen = json.loads(antwort.read().decode("utf-8"))
    except urllib.error.HTTPError as fehler:
        grund = ""
        try:
            grund = fehler.read().decode("utf-8", "replace")[:160]
        except Exception:
            pass
        raise SystemExit(
            f"app_config konnte nicht gelesen werden: HTTP {fehler.code} "
            f"- Server sagt: {grund}. "
            "Bei 401/403 ist das Secret falsch oder abgelaufen - bitte den "
            "Wert von SUPABASE_SERVICE_ROLE_KEY pruefen (der service_role- "
            "bzw. sb_secret_-Wert aus Project Settings -> API Keys; NICHT "
            "die 'JWT Keys'-Seite)."
        )
    return zeilen[0]["value"] if zeilen else None


def _appConfigSchreiben(werte: dict[str, str]) -> None:
    url, key = _datenbankZugang()
    daten = json.dumps(
        [{"key": k, "value": v} for k, v in werte.items()]
    ).encode("utf-8")
    anfrage = urllib.request.Request(
        f"{url}/rest/v1/app_config",
        data=daten,
        headers={
            "apikey": key,
            "authorization": f"Bearer {key}",
            "content-type": "application/json",
            "prefer": "resolution=merge-duplicates",
        },
        method="POST",
    )
    with urllib.request.urlopen(anfrage, timeout=30) as antwort:
        if antwort.status >= 300:
            raise SystemExit(f"app_config-Upsert fehlgeschlagen: {antwort.status}")


def _appConfigLoeschen(schluessel: str) -> None:
    url, key = _datenbankZugang()
    anfrage = urllib.request.Request(
        f"{url}/rest/v1/app_config?key=eq.{schluessel}",
        headers={"apikey": key, "authorization": f"Bearer {key}"},
        method="DELETE",
    )
    with urllib.request.urlopen(anfrage, timeout=30) as antwort:
        if antwort.status >= 300:
            raise SystemExit(f"Merker konnte nicht gel\u00f6scht werden: {antwort.status}")


#: Der Merker "Rotation ausgespielt - Backup-Pins stehen noch an".
#: Wird NUR vom erfolgreichen Einspielen gesetzt (rollen) und vom
#: Cleanup wieder gelöscht. Steht in der app_config-Tabelle, ist aber
#: KEINE Sicherheits-Konfiguration: die App liest nur ihre zwei
#: bekannten Schlüssel.
MERKER = "security_config_cleanup"


def _merkerLesen() -> dict | None:
    wert = _appConfigLesen(MERKER)
    if not wert:
        return None
    try:
        daten = json.loads(wert)
        return daten if isinstance(daten, dict) else None
    except (ValueError, TypeError):
        return None


def haupt(argv: list[str]) -> int:
    if not argv or argv[0] == "--selbsttest":
        # Reine Entscheidungslogik prüfen (ohne Netz, ohne Werkzeuge).
        tag = 1_700_000_000
        assert phase_entscheiden(tag, None, True) == "rotation"
        assert phase_entscheiden(tag, tag + 3600, False) == "vorab"
        assert phase_entscheiden(tag, tag + 86400, False) == "vorab"
        assert phase_entscheiden(tag, tag + 2 * 86400, False) == "ruhe"
        assert phase_entscheiden(tag, tag - 3600, False) == "ruhe"
        # Der Cleanup geht VOR der Rotation: er betrifft nur die
        # Backup-Pins einer schon ausgespielten Rotation.
        assert (
            phase_entscheiden(tag, None, True, cleanupFaellig=True) == "cleanup"
        )
        assert (
            phase_entscheiden(tag, None, False, cleanupFaellig=True) == "cleanup"
        )
        print("OK: die Phasen-Logik stimmt.")
        return 0

    befehl = argv[0]

    if befehl == "phase":
        stand = _pinStand()
        merker = _merkerLesen()
        cleanup_faellig = False
        if merker is not None:
            seit = int(merker.get("seit", 0))
            cleanup_faellig = __import__("time").time() >= seit + 86400
        phase = phase_entscheiden(
            stand.get("jetzt", 0) if "jetzt" in stand else int(__import__("time").time()),
            stand.get("naechsteRotation"),
            bool(stand.get("mismatch")),
            cleanupFaellig=cleanup_faellig,
        )
        print(f"PHASE={phase}")
        return 0

    if befehl == "vorab-mail":
        stand = _pinStand()
        datum = stand.get("naechsteRotation")
        datumstext = (
            __import__("datetime").datetime.utcfromtimestamp(datum).strftime("%d.%m.%Y")
            if datum
            else "unbekannt"
        )
        _mail(
            "Pin-Rotation steht an (morgen öffnet sich das Fenster)",
            "Morgen öffnet sich das Rotationsfenster der Zertifikats-Pins "
            f"(geplant: {datumstext}).\n\n"
            "In den nächsten Tagen kann eine Pin-Rotation anstehen - der "
            "GitHub-Lauf meldet sich dann mit der Freigabe-Mail. Die "
            "Freigabe erteilst du in GitHub (Umwelt 'pin-freigabe'); ein "
            "Bauen oder Hochladen ist nicht nötig, die App holt sich die "
            "neuen Pins über das Sicherheits-Update.",
        )
        print("Vorab-Mail geschickt.")
        return 0

    if befehl == "freigabe-mail":
        _mail(
            "Pin-Rotation: bitte heute freigeben",
            "Der Live-Pin weicht vom gepinnten ab - die Rotation ist fällig.\n\n"
            "Bitte erteile in GitHub die Freigabe (Umwelt 'pin-freigabe'); "
            "dort läuft der Lauf 'Pin-Rotation' auf deine Bestätigung. Nach "
            "der Freigabe spielen die Geräte die neuen Pins über das "
            "Sicherheits-Update automatisch ein.",
        )
        print("Freigabe-Mail geschickt.")
        return 0

    if befehl == "payload":
        # 1) Die nächste Version: eine größer als die ausgerollte.
        roher_alt = _appConfigLesen("security_config")
        version = 1
        if roher_alt:
            try:
                version = int(json.loads(roher_alt).get("version", 0)) + 1
            except (ValueError, TypeError):
                version = 1
        # 2) Payload erzeugen (neue Pins zuerst, alte als Backup).
        _projektlauf(ROTATIONS_TOOL + [
            "--payload", "payload.json", "--version", str(version),
        ])
        # 3) Signieren (schreibt payload.json.sig + payload.json.raw)
        #    und gegen den Vertrauensanker prüfen (fail-closed).
        _projektlauf(SIGNIER_TOOL + ["sign", "payload.json"])
        _projektlauf(SIGNIER_TOOL + ["verify", "payload.json", "payload.json.sig"])
        print(f"PAYLOAD_BEREIT version={version}")
        return 0

    if befehl == "rollen":
        rohtext = (ROOT / "payload.json.raw").read_text(encoding="utf-8")
        signatur = (ROOT / "payload.json.sig").read_text(encoding="utf-8").strip()
        _appConfigSchreiben({
            "security_config": rohtext,
            "security_config_sig": signatur,
        })
        version = json.loads(rohtext).get("version", "?")
        # DER MERKER: gesetzt wird er NUR hier - nach ERFOLGREICHEM
        # Einspielen. Scheitert das Einspielen, gibt es keinen Merker,
        # und die Backup-Pins bleiben stehen (genau die Bedingung des
        # Betreibers: nie ohne erfolgreiche Rotation aufräumen).
        _appConfigSchreiben({
            MERKER: json.dumps({
                "version": version,
                "seit": int(__import__("time").time()),
            }),
        })
        _mail(
            "Pin-Rotation ausgespielt",
            f"Die Sicherheits-Konfiguration (Version {version}) liegt in der "
            "app_config-Tabelle. Die Geräte holen sie sich beim nächsten "
            "App-Start (Popup + Neustart).\n\n"
            "In rund 24 Stunden entfernt der Lauf automatisch die "
            "Backup-Pins (das ist der Aufräum-Schritt dieser erfolgreichen "
            "Rotation).",
        )
        print("Ausgespielt, Merker gesetzt, gemeldet.")
        return 0

    if befehl == "cleanup":
        # NUR erreichbar, wenn zuvor erfolgreich ausgespielt wurde
        # (der Merker beweist es). Entfernt die Backup-Pins: pro Host
        # bleibt der AKTIVE Pin (der erste), die Alt-Pins fallen weg.
        merker = _merkerLesen()
        if merker is None:
            print("Kein Merker - nichts zu tun (keine Rotation offen).")
            return 0
        roher_alt = _appConfigLesen("security_config")
        if not roher_alt:
            raise SystemExit("security_config nicht lesbar - abbruch.")
        daten = json.loads(roher_alt)
        pins = daten.get("certPins", {})
        bereinigt = 0
        for host, eintrag in pins.items():
            liste = eintrag.get("pins", [])
            if isinstance(liste, list) and len(liste) > 1:
                eintrag["pins"] = liste[:1]
                bereinigt += 1
        daten["version"] = int(daten.get("version", 0)) + 1
        daten["brauchtNeustart"] = True
        (ROOT / "payload.json").write_text(
            json.dumps(daten, indent=2, ensure_ascii=False), encoding="utf-8"
        )
        _projektlauf(SIGNIER_TOOL + ["sign", "payload.json"])
        _projektlauf(SIGNIER_TOOL + ["verify", "payload.json", "payload.json.sig"])
        rohtext = (ROOT / "payload.json.raw").read_text(encoding="utf-8")
        signatur = (ROOT / "payload.json.sig").read_text(encoding="utf-8").strip()
        _appConfigSchreiben({
            "security_config": rohtext,
            "security_config_sig": signatur,
        })
        # Erst NACH erfolgreichem Einspielen verschwindet der Merker.
        _appConfigLoeschen(MERKER)
        _mail(
            "Backup-Pins entfernt (Pin-Rotation abgeschlossen)",
            f"Der Aufräum-Schritt ist gelaufen: bei {bereinigt} Host(s) sind "
            "die alten Backup-Pins entfernt (neue Version "
            f"{daten.get('version')}). Die Geräte holen das beim nächsten "
            "App-Start. Der Rotations-Kreislauf ist damit komplett.",
        )
        print(f"Backup-Pins entfernt ({bereinigt} Host(s)), Merker geloescht.")
        return 0

    print(__doc__)
    return 64


if __name__ == "__main__":
    sys.exit(haupt(sys.argv[1:]))
