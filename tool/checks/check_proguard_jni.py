#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""Prüft: Die JNI-Schutzregeln gegen die Verkleinerung (R8) sind da.

WARUM (20.12.2026, GERÄTE-LOG Nothing Phone (2)): Der stille
Absturz beim Laden eines KI-Modells war weder ein Modell- noch ein
Speicher-Problem. Die Verkleinerung (R8) des Release-Builds verkürzte
die Lambda-Klasse des Fortschritts-Rückrufs samt ihrer Methode
"invoke" - die JNI-Brücke suchte sie beim Namen, fand sie nicht,
ließ NoSuchMethodError anhängen - und ART räumte die App beim
nächsten JNI-Aufruf ab ("No pending exception expected: java.lang.
NoSuchMethodError: no non-static method "Lc12;.invoke(...)""). Beide
Modelle, nur im Release, nie am PC.

ZWEI DIKTE HALTEN DAS FERN - und genau die prüft dieser Prüfpunkt:
  1. Keep-Regeln, die die beim Namen gesuchten Klassen und Methoden
     erhalten (consumer-rules.pro des Plugins, das sie per
     consumerProguardFiles MITreisen lässt, UND proguard-rules.pro
     der App als zweite Halt),
  2. die härtere JNI-Grenze in jni_wrapper.cpp: nach jedem JNI-Aufruf
     wird geprüft (ExceptionCheck), Rückrufe laufen über das
     Interface (kotlin/jvm/functions/Function1) und Fehler werden zur
     sichtbaren Meldung statt zum Absturz.

Verschwinden die Regeln oder die Härtung, stirbt der nächste
Release-Build wieder still - deshalb gibt es diesen Prüfpunkt.

Aufruf:  python tool/checks/check_proguard_jni.py
"""

from __future__ import annotations

import sys
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8", errors="replace")


# Die Wurzel des Projekts - der Ordner mit der pubspec.yaml.
def _projektwurzel() -> Path:
    for kandidat in Path(__file__).resolve().parents:
        if (kandidat / "pubspec.yaml").exists():
            return kandidat
    return Path(__file__).resolve().parent.parent


ROOT = _projektwurzel()

#: Die beiden ProGuard-Dateien: die Regeln des Plugins reisen mit
#: (consumerProguardFiles), die der App hält sie ein zweites Mal.
PROGUARD_DATEIEN = [
    ROOT / "third_party" / "llama_flutter_android" / "android" / "consumer-rules.pro",
    ROOT / "android" / "app" / "proguard-rules.pro",
]

#: Die Keep-Regeln, die in JEEDER der beiden Dateien stehen müssen.
#: (Jeweils ein gut lesbares Stück der Zeile - die Begründungen daneben
#: dürfen sich ändern, die Regel selbst nicht.)
KRITISCHE_REGELN = [
    (
        "kotlin.jvm.functions",
        "die Kotlin-Funktions-Typen (Function1.invoke sucht die "
        "JNI-Brücke beim Namen)",
    ),
    (
        "com.write4me.llama_flutter_android",
        "die Klassen des Plugins (die JNI-Exporte suchen sie beim Namen)",
    ),
    (
        "-keepclasseswithmembernames",
        "Klassen mit nativen Methoden behalten Namen und Member",
    ),
]

#: Die JNI-Härtung in der Brücke (Zeichenketten, keine Regeln).
JNI_BRUECKE = (
    ROOT
    / "third_party"
    / "llama_flutter_android"
    / "android"
    / "src"
    / "main"
    / "cpp"
    / "jni_wrapper.cpp"
)
HAERTUNG = [
    ("ExceptionCheck", "nach JNI-Aufrufen wird auf Ausnahmen geprüft"),
    (
        "kotlin/jvm/functions/Function1",
        "Rückrufe laufen über das Interface, nicht über die Klasse",
    ),
    ("rufeRueckrufAuf", "der sichere Rückruf-Weg"),
    ("wirfJavaFehler", "Fehler werden sichtbar geworfen, nie still tot"),
]

findings: list[str] = []

# --- 1) Die Keep-Regeln in beiden ProGuard-Dateien --------------------
print("== JNI-Schutzregeln gegen die Verkleinerung (R8) ==")
for pfad in PROGUARD_DATEIEN:
    if not pfad.exists():
        findings.append(f"Datei fehlt: {pfad.relative_to(ROOT)}")
        continue
    text = pfad.read_text(encoding="utf-8")
    # Die Regeln selbst werden ohne Leerraum verglichen - Zeilenumbrüche
    # und Einrückung dürfen sich ändern.
    kompakt = " ".join(text.split())
    for muster, grund in KRITISCHE_REGELN:
        if muster not in kompakt:
            findings.append(
                f"{pfad.relative_to(ROOT)}: Regel fehlt ({muster}) - {grund}"
            )

# --- 2) Die Regeln des Plugins reisen mit ----------------------------
gradle = (
    ROOT / "third_party" / "llama_flutter_android" / "android" / "build.gradle.kts"
)
if not gradle.exists():
    findings.append(f"Datei fehlt: {gradle.relative_to(ROOT)}")
else:
    text = gradle.read_text(encoding="utf-8")
    if 'consumerProguardFiles("consumer-rules.pro")' not in text:
        findings.append(
            f"{gradle.relative_to(ROOT)}: consumerProguardFiles fehlt - ohne "
            "die Verdrahtung reisen die Regeln des Plugins NICHT mit und "
            "jede App baut sie still heraus."
        )

# --- 3) Die Härtung der JNI-Grenze ----------------------------------
if not JNI_BRUECKE.exists():
    findings.append(f"Datei fehlt: {JNI_BRUECKE.relative_to(ROOT)}")
else:
    text = JNI_BRUECKE.read_text(encoding="utf-8")
    for muster, grund in HAERTUNG:
        if muster not in text:
            findings.append(
                f"{JNI_BRUECKE.relative_to(ROOT)}: Härtung fehlt "
                f"({muster}) - {grund}"
            )

print(f"  {len(PROGUARD_DATEIEN)} ProGuard-Datei(en) geprüft")
print(f"  {len(KRITISCHE_REGELN)} kritische Regel(n) je Datei")
print(f"  {len(HAERTUNG)} Zeichen der JNI-Härtung")

if findings:
    print()
    for f in findings:
        print(f"  {f}")
    print()
    print(f"FEHLER: {len(findings)} Stelle(n) ohne JNI-Schutz.")
    print("Ohne diese Regeln/Härtungen stirbt der Release-Build beim")
    print("Modell-Laden wieder still (siehe Datei-Kopf).")
    sys.exit(1)

print("OK: Keep-Regeln und JNI-Härtung stehen vollständig.")
