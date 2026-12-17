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
    """Führt ein Werkzeug im Projekt aus und gibt die Ausgabe zurück."""
    ergebnis = subprocess.run(
        befehl, cwd=ROOT, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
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


def phase_entscheiden(jetzt: int, naechste: int | None, mismatch: bool) -> str:
    """Reine Entscheidung: ruhe | vorab | rotation.

    * mismatch = der Live-Pin weicht ab -> Rotation, egal welches
      Datum (die App würde sonst ohne Kontakt stehen).
    * vorab: morgen öffnet sich das Rotationsfenster (genau ein
      Lauf meldet sich - ohne Zustand, jeden Tag aufs Neue berechnet).
    * sonst ruhe.
    """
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


def _appConfigLesen(schluessel: str) -> str | None:
    url = os.environ.get("SUPABASE_URL", "")
    key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", "")
    if not url or not key:
        raise SystemExit("SUPABASE_URL/SUPABASE_SERVICE_ROLE_KEY fehlen.")
    anfrage = urllib.request.Request(
        f"{url}/rest/v1/app_config?select=value&key=eq.{schluessel}",
        headers={"apikey": key, "authorization": f"Bearer {key}"},
    )
    with urllib.request.urlopen(anfrage, timeout=30) as antwort:
        zeilen = json.loads(antwort.read().decode("utf-8"))
    return zeilen[0]["value"] if zeilen else None


def _appConfigSchreiben(werte: dict[str, str]) -> None:
    url = os.environ.get("SUPABASE_URL", "")
    key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", "")
    if not url or not key:
        raise SystemExit("SUPABASE_URL/SUPABASE_SERVICE_ROLE_KEY fehlen.")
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


def haupt(argv: list[str]) -> int:
    if not argv or argv[0] == "--selbsttest":
        # Reine Entscheidungslogik prüfen (ohne Netz, ohne Werkzeuge).
        tag = 1_700_000_000
        assert phase_entscheiden(tag, None, True) == "rotation"
        assert phase_entscheiden(tag, tag + 3600, False) == "vorab"
        assert phase_entscheiden(tag, tag + 86400, False) == "vorab"
        assert phase_entscheiden(tag, tag + 2 * 86400, False) == "ruhe"
        assert phase_entscheiden(tag, tag - 3600, False) == "ruhe"
        print("OK: die Phasen-Logik stimmt.")
        return 0

    befehl = argv[0]

    if befehl == "phase":
        stand = _pinStand()
        phase = phase_entscheiden(
            stand.get("jetzt", 0) if "jetzt" in stand else int(__import__("time").time()),
            stand.get("naechsteRotation"),
            bool(stand.get("mismatch")),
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
        _mail(
            "Pin-Rotation ausgespielt",
            f"Die Sicherheits-Konfiguration (Version {version}) liegt in der "
            "app_config-Tabelle. Die Geräte holen sie sich beim nächsten "
            "App-Start (Popup + Neustart).\n\n"
            "Nach rund 7 Tagen bitte das Backup-Pin entfernen (zweites "
            "Sicherheits-Update, siehe docs/betrieb/PIN-ROTATION.md).",
        )
        print("Ausgespielt und gemeldet.")
        return 0

    print(__doc__)
    return 64


if __name__ == "__main__":
    sys.exit(haupt(sys.argv[1:]))
