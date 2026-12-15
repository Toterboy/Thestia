"""Prüft den Vertrauensanker für Sicherheits-Updates.

Was geprüft wird:
  * der öffentliche Schlüssel in
    lib/utils/security/sicherheits_config_trust.dart ist gesetzt
    (der Platzhalter lässt das Feature INAKTIV - das soll auffallen),
  * er ist sauberes Base64 und hat die Größe eines ML-DSA-65-
    Öffentlichen (1952 Byte, FIPS 204) - ein Tippfehler beim
    Eintragen würde sonst ALLE Sicherheits-Updates still ablehnen.

Aufruf: python tool/checks/check_sicherheits_config.py
"""
import base64
import pathlib
import re
import sys

# Die Größe eines ML-DSA-65-Öffentlichen Schlüssels (FIPS 204).
ML_DSA_65_PK_BYTES = 1952


def _projektwurzel() -> pathlib.Path:
    for kandidat in pathlib.Path(__file__).resolve().parents:
        if (kandidat / 'pubspec.yaml').exists():
            return kandidat
    return pathlib.Path(__file__).resolve().parent.parent


def main() -> int:
    wurzel = _projektwurzel()
    pfad = (
        wurzel / 'lib' / 'utils' / 'security' / 'sicherheits_config_trust.dart'
    )
    if not pfad.exists():
        print('FEHLT: lib/utils/security/sicherheits_config_trust.dart')
        return 1
    text = pfad.read_text(encoding='utf-8')
    treffer = re.search(
        r"kSicherheitsConfigOeffentlich\s*=\s*'(.*?)'",
        text,
        flags=re.S,
    )
    if treffer is None:
        print('FEHLT: kSicherheitsConfigOeffentlich nicht gefunden.')
        return 1
    wert = treffer.group(1).strip()
    if not wert:
        print('PLATZHALTER: der Vertrauensanker ist leer - Sicherheits-')
        print('Updates sind damit INAKTIV (fail-closed). Einrichtung:')
        print('  dart run tool/scripts/security_config_tools.dart keys')
        print('und den öffentlichen Schlüssel eintragen.')
        return 1
    if not re.fullmatch(r'[A-Za-z0-9+/]+=*', wert):
        print('FEHLER: der Schlüssel ist kein sauberes Base64.')
        return 1
    try:
        roh = base64.b64decode(wert)
    except Exception as e:
        print(f'FEHLER: Base64 nicht lesbar: {e}')
        return 1
    if len(roh) != ML_DSA_65_PK_BYTES:
        print(
            f'FEHLER: {len(roh)} Byte statt {ML_DSA_65_PK_BYTES} - '
            'das ist kein ML-DSA-65-Öffentlicher Schlüssel.',
        )
        return 1
    print('OK: Vertrauensanker ist gesetzt und hat die richtige Größe.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
