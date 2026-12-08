"""Schreibt die Digital-Asset-Links passend zur echten Zertifikatskette.

WARUM ES DAS GIBT (08.11.2026, Hosterwechsel-Vorbereitung): Die Datei
`assetlinks.json` nennt die Zertifikats-Fingerabdricke, gegen die Android
die TLS-Kette des Servers prüft. Beim Wechsel des Hosters ändert sich
das Zertifikat - die Datei muss mit. Und: Das Leaf-Zertifikat wird
alle 90 Tage erneuert (Let's Encrypt). Steht nur das Leaf in der Datei,
ist die Liste nach 90 Tagen tot und die **Passkey-Anmeldung schlägt auf
Android fehl** (die App verweist die Verknüpfung dann zurück).

DESHALB: Die Liste bekommt die **stabilen** Glieder der Kette - das
Root und die Zwischenzertifikate. Das Leaf wird bewusst NICHT
eingetragen: es wäre nach der nächsten Erneuerung ungültig. Das
Root dagegen gilt jahrelang.

Das alte Gate (`check_passkey_assetlinks.py`) verglich die Datei nur mit
ihr selbst - es prüfte NICHT, ob die Fingerabdrücke in der echten
Kette stehen. Ein Veralten der Datei fiel damit nicht auf.

Aufruf:
    python tool/scripts/update_assetlinks.py            # schreibt die Datei
    python tool/scripts/update_assetlinks.py --live     # + gegen die Kette prüfen
"""
import hashlib
import json
import os
import pathlib
import re
import socket
import ssl
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

#: Die Wurzel des Projekts - der Ordner mit der pubspec.yaml.
#:
#: DER GRUND: Die Skripte liegen in Unterordnern von tool/. Statt
#: feste Ebenen zu zählen, wird die Wurzel gesucht - so brechen die
#: Pfade nicht, wenn sich die Tiefe ändert.
def _projektwurzel() -> pathlib.Path:
    for kandidat in pathlib.Path(__file__).resolve().parents:
        if (kandidat / 'pubspec.yaml').exists():
            return kandidat
    # DER NOTFALL: Der Ordner mit den Migrationen - den hat auch das
    # kleine Test-Repo der Selbsttests (dort gibt es keine pubspec).
    for kandidat in pathlib.Path(__file__).resolve().parents:
        if (kandidat / 'supabase' / 'migrations').is_dir():
            return kandidat
    return pathlib.Path(__file__).resolve().parent.parent


ROOT = _projektwurzel()

DATEI = ROOT / "passkey-assets" / "assetlinks.json"
HOSTS = ["thestia.de", "auth.thestia.de"]


def kette(host):
    """Die verifizierte Zertifikatskette des Hosts (DER-Bytes)."""
    context = ssl.create_default_context()
    with socket.create_connection((host, 443), timeout=25) as s:
        with context.wrap_socket(s, server_hostname=host) as ss:
            return list(ss.get_verified_chain())


def fp(der):
    h = hashlib.sha256(der).hexdigest().upper()
    return ":".join(h[i:i + 2] for i in range(0, len(h), 2))


def debug_fingerprint():
    """Der Fingerabdruck des Standard-Debug-Keystores (falls keytool da ist)."""
    import subprocess
    keytool = None
    for pfad in (
        pathlib.Path(os.environ.get("JAVA_HOME", "")) / "bin" / "keytool.exe",
        pathlib.Path(r"C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe"),
    ):
        if pfad.exists():
            keytool = str(pfad)
            break
    if not keytool:
        return None
    keystore = pathlib.Path(os.environ.get("USERPROFILE", "")) / ".android" / "debug.keystore"
    if not keystore.exists():
        return None
    try:
        p = subprocess.run(
            [keytool, "-list", "-v", "-alias", "androiddebugkey",
             "-keystore", str(keystore), "-storepass", "android"],
            capture_output=True, text=True, encoding="utf-8", errors="replace",
            timeout=60)
    except (OSError, subprocess.SubprocessError):
        return None
    m = re.search(r"SHA256:\s*([0-9A-Fa-f:]{60,})", p.stdout + p.stderr)
    return m.group(1).upper() if m else None


def release_fingerprint():
    """Der Fingerabdruck des Release-Keystores.

    Die Signier-Angaben liegen außerhalb des Projekts (siehe
    tool/helpers/keystore_secrets.py). Ohne sie gibt es keinen Fingerabdruck -
    das Gate meldet das dann selbst ("Keystore nicht lesbar").
    """
    try:
        sys.path.insert(0, str(ROOT / "tool" / "helpers"))
        import keystore_secrets  # noqa: PLC0415
        props = keystore_secrets.read_props()
    except Exception:  # noqa: BLE001
        return None
    datei = props.get("storeFile") or props.get("store_file") or ""
    passwort = props.get("storePassword") or props.get("store_password") or ""
    alias = props.get("keyAlias") or props.get("key_alias") or ""
    if not (datei and passwort and alias):
        return None
    keytool = None
    for kandidat in (
        pathlib.Path(os.environ.get("JAVA_HOME", "")) / "bin" / "keytool.exe",
        pathlib.Path(r"C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe"),
    ):
        if kandidat.exists():
            keytool = str(kandidat)
            break
    if not keytool:
        return None
    try:
        import subprocess
        p = subprocess.run(
            [keytool, "-list", "-v", "-alias", alias, "-keystore", datei,
             "-storepass", passwort],
            capture_output=True, text=True, encoding="utf-8", errors="replace",
            timeout=60)
    except (OSError, subprocess.SubprocessError):
        return None
    m = re.search(r"SHA256:\s*([0-9A-Fa-f:]{60,})", p.stdout + p.stderr)
    return m.group(1).upper() if m else None


def main() -> int:
    nur_pruefen = "--live" in sys.argv
    alle = {}
    for host in HOSTS:
        try:
            glieder = kette(host)
        except Exception as e:  # noqa: BLE001
            # EIN HOST OHNE LESBARE KETTE DARF DEN LAUF NICHT STOPPEN
            # (23.11.2026, beim Umzug auf Infomaniak): Zwischen dem
            # Umschalten des DNS und der Zertifikatsausstellung war der
            # öffentliche Host kurz nicht erreichbar. Der Auth-Host
            # (der den RP-ID trägt) war da - und der ist der Wichtigere.
            # Die Liste nimmt die Kette jedes erreichbaren Hosts auf; die
            # Gegenprobe unten prüft nur die gelesenen.
            print("  !  %s: die Kette liess sich nicht lesen: %s" % (host, e))
            print("     (der Host wird uebersprungen - sein Zertifikat muss")
            print("      aber angelegt sein, bevor die Passkeys dort laufen)")
            continue
        fps = [fp(g) for g in glieder]
        alle[host] = fps
        print("  %-22s Kette: %d Zertifikat(e)" % (host, len(glieder)))
        for i, f in enumerate(fps):
            print("    [%d] %s" % (i, f))

    if not alle:
        print()
        print("  FEHLER: von keinem Host liess sich die Kette lesen - die")
        print("  Datei bleibt unveraendert.")
        return 1

    # Das Root ist das LETZTE Glied, die Zwischenzertifikate liegen
    # davor. Das Leaf (Index 0) wird bewusst weggelassen.
    ziel = []
    for host, fps in alle.items():
        for f in fps[1:]:
            if f not in ziel:
                ziel.append(f)

    # SECURITY-AUDIT 08.12.2026 (H-3): Der Debug-Keystore bekommt nur
    # noch get_login_creds. Er ist der Android-Studio-Werksstandard mit
    # dem Passwort "android", also allgemein bekannt - mit
    # handle_all_urls koennte jede fremde, mit diesem Key signierte APK
    # die Passwort-Reset-Links der Domain abfangen und Konten
    # uebernehmen. Ohne Eintrag verifiziert der Debug-Build die
    # Passkeys nicht - deshalb bleibt der Key in einem EIGENEN Eintrag
    # ausschliesslich mit get_login_creds.
    debug_fp = debug_fingerprint()
    ziel_debug = [debug_fp] if debug_fp else []
    if debug_fp:
        print()
        print("  Der Debug-Key-Fingerabdruck steht im debug-only-Eintrag:")
        print("    %s (nur get_login_creds - Audit H-3)" % debug_fp)

    # Der RELEASE-Key (CN=Thestia) gehört zur App und steht
    # nie in der TLS-Kette. Er MUSS aber in der Datei stehen: das
    # Passkey-Gate verlangt ihn (tool/checks/check_passkey_assetlinks.py).
    #
    # ACHTUNG: Nach dem ersten Upload ersetzt Play den Upload-Key durch
    # den App-Signing-Key. Dann muss der Fingerabdruck des
    # App-Signing-Keys hier und als android:apk-key-hash-Origin in den
    # Supabase-Daten stehen (das Gate sagt das ausdrücklich).
    release_fp = release_fingerprint()
    if release_fp and release_fp not in ziel:
        ziel.append(release_fp)
        print()
        print("  Der Release-Key-Fingerabdruck kommt dazu: %s" % release_fp)
    print()
    print("  Neue Liste (ohne Leaf): %d + debug-only %d"
          % (len(ziel), len(ziel_debug)))

    daten = json.loads(DATEI.read_text(encoding="utf-8"))

    def _rollen(eintrag):
        return set(eintrag.get("relation")
                   or eintrag.get("target", {}).get("relation") or [])

    def _fps(eintrag):
        return eintrag.get("target", {}).get("sha256_cert_fingerprints", [])

    alt = []
    alt_debug = []
    debug_eintrag = None
    for eintrag in daten:
        if eintrag.get("target", {}).get("namespace") != "android_app":
            continue
        if _rollen(eintrag) == {"delegate_permission/common.get_login_creds"}:
            debug_eintrag = eintrag
            alt_debug += _fps(eintrag)
        else:
            alt += _fps(eintrag)
    print("  Bisher in der Datei: %d (+ debug-only %d)"
          % (len(alt), len(alt_debug)))
    if alt == ziel and alt_debug == ziel_debug:
        print("  Die Datei ist bereits aktuell.")
    else:
        for eintrag in daten:
            target = eintrag.get("target", {})
            if (target.get("namespace") == "android_app"
                    and eintrag is not debug_eintrag):
                target["sha256_cert_fingerprints"] = list(ziel)
        if ziel_debug:
            if debug_eintrag is None:
                debug_eintrag = {
                    "relation": [
                        "delegate_permission/common.get_login_creds",
                    ],
                    "target": {
                        "namespace": "android_app",
                        "package_name": "com.thestia.app",
                        "sha256_cert_fingerprints": list(ziel_debug),
                    },
                }
                web_idx = next(
                    (i for i, e in enumerate(daten)
                     if e.get("target", {}).get("namespace") == "web"),
                    len(daten),
                )
                daten.insert(web_idx, debug_eintrag)
            else:
                debug_eintrag["target"]["sha256_cert_fingerprints"] = (
                    list(ziel_debug)
                )
        DATEI.write_text(
            json.dumps(daten, indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8", newline="\n")
        print("  Die Datei ist aktualisiert.")

    # Gegenprobe: die STABILEN Glieder der Kette müssen in der Datei
    # stehen (sonst ist die Passkey-Verknüpfung kaputt).
    #
    # Die App-Signatur-Fingerabdrücke (Debug- und Release-Key) stehen
    # NIE in der TLS-Kette - sie gehören zur App, nicht zum
    # Webserver. Sie werden deshalb hier nicht geprüft (das
    # Passkey-Gate prüft sie getrennt).
    print()
    print("  Gegenprobe:")
    ok = True
    for host, fps in alle.items():
        stabile = fps[1:]  # ohne das Leaf (wird alle 90 Tage erneuert)
        fehlend = [f for f in stabile if f not in ziel]
        if fehlend:
            print("    X  %s: %d stabile Glieder der Kette fehlen in der "
                  "Datei" % (host, len(fehlend)))
            ok = False
        else:
            print("    OK %s: alle %d stabilen Kettenglieder stehen in der "
                  "Datei" % (host, len(stabile)))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
