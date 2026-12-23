#!/usr/bin/env pwsh
<#
.SYNOPSIS
  Fuehrt genau die Gates aus, die GitHub Actions ausfuehrt - lokal.

.DESCRIPTION
  WARUM DIESES SKRIPT ES GIBT (04.11.2026):

  Die CI ist drei Laeufe lang (#265, #266, #268) an EINER Zeile rot
  gewesen, obwohl lokal alles gruen war:

      test/web_pages_test.dart:186  unnecessary_brace_in_string_interps

  Der Grund ist ein Unterschied zwischen zwei Aufrufen:

      lokal:  flutter analyze                 -> "No issues found"
      CI:     flutter analyze --fatal-infos   -> Hinweis = Fehler

  Der Hinweis ist ein "info", kein "error". Lokal sieht man ihn in der
  Ausgabe, aber der Exit-Code bleibt 0 - man haelt sich fuer gruen.
  In der CI ist derselbe Hinweis ein Fehler, und der Schritt bricht ab.
  Danach wird der Schritt "Tests" gar nicht mehr ausgefuehrt - ein
  zweiter Fehler dahinter bleibt damit unsichtbar.

  Das Skript nimmt deshalb die Schritte aus .github/workflows/ci.yml
  UND die Flags der CI:

      * analyze:  --fatal-infos   (CI-Flag, nicht das bequemere Default)
      * Tests:    mit .env aus .env.example  (so baut die CI es auf)
      * Pruefer:  python3 -> python  (Windows ohne python3-Alias)

  Es aendert NICHTS am Repository. Es ruft nur die vorhandenen Gates
  auf und sammelt das Ergebnis.

  WENN SICH DIE CI AENDERT, muss dieses Skript mitwachsen. Sonst
  laeuft es zwar gruen durch, prueft aber nicht mehr das, was die CI
  prueft - die schlimmste Sorte von gruen.

.PARAMETER Schnell
  Ueberspringt "flutter test" (dauert lokal rund zwei Minuten). Der
  Analyzer laeuft trotzdem mit --fatal-infos - genau der Schritt, der
  dreimal das Problem war.

.PARAMETER Nur
  Nur die angegebenen Gruppen ausfuehren, z. B. -Nur static-checks.
  Zulaessig: analyze-and-test, dependency-audit, static-checks,
  website. Ohne Angabe laufen alle vier.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\tool\check_local_ci.ps1 -Schnell

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\tool\check_local_ci.ps1 -Nur static-checks,website
#>
[CmdletBinding()]
param(
    [switch]$Schnell,
    [string[]]$Nur = @()
)

$ErrorActionPreference = 'Continue'
# Die Wurzel des Projekts - der Ordner mit der pubspec.yaml.
#
# DER WEG: Das Skript liegt jetzt in tool/prüfer/. Statt feste Ebenen
# zu zählen, wird die Wurzel gesucht - so bricht der Spiegel nicht,
# wenn sich die Tiefe ändert.
$root = $PSScriptRoot
while ($root -and -not (Test-Path (Join-Path $root 'pubspec.yaml'))) {
    $root = Split-Path -Parent $root
}
if (-not $root) { $root = Split-Path -Parent $PSScriptRoot }
Push-Location $root

# Die Gruppenliste normalisieren.
#
# Aufruf per "powershell -File" liefert "-Nur a,b" als EINEN String
# ("a,b") - ohne diese Zerlegung würde die Gruppe "a" nie gefunden
# und das Skript prüfte gar nichts (und meldete grün). Genau die
# Sorte von grün, die nichts prüft.
$Gruppen = @()
foreach ($roh in $Nur) {
    foreach ($teil in ($roh -split ',')) {
        $t = $teil.Trim()
        if ($t) { $Gruppen += $t }
    }
}

$fehler = New-Object System.Collections.Generic.List[string]
$ergebnisse = New-Object System.Collections.Generic.List[string]

# Die CI ruft "python3" auf. Windows hat oft kein python3-Alias,
# deshalb wird hier auf "python" zurückgefallen.
$py = 'python'
if (Get-Command python3 -ErrorAction SilentlyContinue) { $py = 'python3' }

function Soll {
    param([string]$Gruppe)
    if ($Gruppen.Count -eq 0) { return $true }
    return $Gruppen -contains $Gruppe
}

function Gate {
    <# Ruft einen Befehl auf und wertet seinen Exit-Code aus. #>
    param(
        [string]$Name,
        [string[]]$Argumente
    )
    Write-Host ''
    Write-Host ('-' * 72) -ForegroundColor DarkGray
    Write-Host "  $Name" -ForegroundColor Cyan
    Write-Host ('-' * 72) -ForegroundColor DarkGray
    # Der Aufruf kann auch aus genau einem Wort bestehen. Dann darf der
    # Bereich 1..0 nicht gebildet werden - er liefe rückwärts und
    # wäre ein leerer Array, mit dem "& $cmd @()" zwar harmlos, aber
    # in älteren PowerShell-Versionen eine Fehlerquelle ist.
    $rest = @()
    if ($Argumente.Count -gt 1) { $rest = @($Argumente[1..($Argumente.Count - 1)]) }
    $out = & $Argumente[0] @rest 2>&1 | Out-String
    $code = $LASTEXITCODE
    $text = $out.TrimEnd()
    if ($text) { Write-Host $text -ForegroundColor DarkGray }
    if ($code -eq 0) {
        Write-Host '  -> OK' -ForegroundColor Green
        $ergebnisse.Add("OK    $Name") | Out-Null
    } else {
        Write-Host "  -> FEHLER (Exit $code)" -ForegroundColor Red
        $fehler.Add($Name) | Out-Null
        $ergebnisse.Add("FEHL  $Name") | Out-Null
    }
}

function Gates {
    <# Ruft mehrere Gates nacheinander auf - stoppt bei der ersten
       Abweichung innerhalb einer Gruppe, macht aber mit der naechsten
       Gruppe weiter. #>
    param(
        [string]$Gruppe,
        [array]$Liste
    )
    foreach ($g in $Liste) {
        $voll = "${Gruppe}: " + $g.Name
        Gate -Name $voll -Argumente $g.Argumente
        if ($fehler.Count -gt 0 -and $fehler[-1] -eq $voll) {
            Write-Host "  (Rest der Gruppe '$Gruppe' uebersprungen)" -ForegroundColor Yellow
            break
        }
    }
}

function G {
    param([string]$Name, [string[]]$Argumente)
    return @{ Name = $Name; Argumente = $Argumente }
}

Write-Host ''
Write-Host '  Lokale CI-Gates (Spiegel von .github/workflows/ci.yml)' -ForegroundColor White
Write-Host "  Repository: $root" -ForegroundColor DarkGray

# ---------------------------------------------------------------------
# 0) Die gepinnten Prüf-Abhängigkeiten (CI: setup-python + pip install
#    -r tool/requirements.txt). Fehlen sie, brechen die Prüfer mit
#    ImportError ab - nicht mit einem Befund.
# ---------------------------------------------------------------------
$fehlend = @()
foreach ($paket in @('sqlglot', 'pglast', 'PIL')) {
    & $py -c "import $paket" 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { $fehlend += $paket }
}
if ($fehlend.Count -gt 0) {
    Write-Host ''
    Write-Host "  FEHLENDE Pruef-Abhaengigkeiten: $($fehlend -join ', ')" -ForegroundColor Red
    Write-Host '  -> pip install -r tool/requirements.txt' -ForegroundColor Yellow
    $fehler.Add('Pruef-Abhaengigkeiten') | Out-Null
    $ergebnisse.Add('FEHL  Pruef-Abhaengigkeiten') | Out-Null
} else {
    Write-Host "  Pruef-Abhaengigkeiten: vollstaendig ($py)" -ForegroundColor DarkGray
}

# ---------------------------------------------------------------------
# analyze-and-test
# ---------------------------------------------------------------------
if (Soll 'analyze-and-test') {
    Gate -Name 'analyze-and-test: flutter analyze --fatal-infos' `
        -Argumente @('flutter', 'analyze', '--fatal-infos')

    # Die Formatierung wird seit dem 06.11.2026 mitgeprüft. Ohne
    # diesen Schritt läuft der Code still auseinander - niemand
    # merkt es, bis jemand anderes formatiert.
    #
    # third_party/ ist NICHT dabei: das sind fremde Forks, die bei
    # einem Upstream-Update unverändert bleiben müssen.
    Gate -Name 'analyze-and-test: dart format (Dart 3.12)' `
        -Argumente @('dart', 'format', '--output=none',
                     '--set-exit-if-changed', 'lib', 'test', 'tool')

    # DER SELBSTTEST DES ROTATIONS-WERKZEUGS (wie in der CI): das
    # Werkzeug hatte einmal eine eigene SHA-256 mit einem Fehler in der
    # Nachrichtenplanung - der Testvektor „abc“ fängt genau das ab.
    Gate -Name 'analyze-and-test: Selbsttest des Pin-Werkzeugs' `
        -Argumente @('dart', 'run', 'tool/scripts/rotate_cert_pins.dart',
                     '--selftest')

    if (-not $Schnell) {
        # DIE LIVE-TESTS ÜBERSPRINGEN - OHNE DIE .env ANZUFASSEN.
        #
        # BEFUND (13.11.2026): Dieser Spiegel hat früher die .env des
        # Entwicklers durch die .env.example ersetzt (damit die Live-Tests
        # nicht gegen das Produktivsystem laufen) und sie danach **nicht**
        # zurückgespielt - die echten Werte waren damit weg und mussten
        # aus dem Release-Build und der Supabase-API wiederhergestellt
        # werden.
        #
        # Jetzt wird nichts überschrieben: nur die Live-Tests werden
        # über die Umgebungsvariable THESTIA_SKIP_LIVE_TESTS abgeschaltet
        # (test/support/live_test_support.dart). Die .env bleibt, wie sie
        # ist - und die Tests laufen damit gegen den echten Stand.
        $env:THESTIA_SKIP_LIVE_TESTS = '1'
        try {
            # MIT COVERAGE (13.11.2026): Die CI misst die Abdeckung - der
            # Spiegel muss dasselbe tun, sonst wäre die Zahl lokal nicht
            # nachvollziehbar.
            Gate -Name 'analyze-and-test: flutter test (mit Coverage)' `
                -Argumente @('flutter', 'test', '--reporter', 'compact', '--coverage')
            Gate -Name 'analyze-and-test: Coverage (Mindestwert)' `
                -Argumente @($py, 'tool/checks/check_coverage.py')
        } finally {
            Remove-Item Env:\THESTIA_SKIP_LIVE_TESTS -ErrorAction SilentlyContinue
        }
    } else {
        Write-Host ''
        Write-Host '  (flutter test uebersprungen -Schnell)' -ForegroundColor Yellow
    }
}

# ---------------------------------------------------------------------
# dependency-audit
# ---------------------------------------------------------------------
if (Soll 'dependency-audit') {
    Gates 'dependency-audit' @(
        (G 'Pin-Audit (--lock)' @($py, 'tool/checks/check_dependency_pins.py', '--lock'))
        (G 'Security-Invarianten' @($py, 'tool/checks/check_security_invariants.py'))
        (G 'Sicherheits-Config-Anker' @($py, 'tool/checks/check_sicherheits_config.py'))
        (G 'Namespace-Migration' @($py, 'tool/checks/check_namespace_migration.py'))
    )
}

# ---------------------------------------------------------------------
# static-checks (Reihenfolge wie in der CI)
# ---------------------------------------------------------------------
if (Soll 'static-checks') {
    Gates 'static-checks' @(
        (G 'SQL-Parser' @($py, 'tool/checks/check_migrations_sql.py'))
        (G 'SQL-Sicherheit' @($py, 'tool/checks/check_migration_safety.py'))
        (G 'Selbtests der Pruefer' @($py, 'tool/checks/check_migrations_sql_selftest.py'))
        (G 'Selbtests der Pruefer (Pfade)' @($py, 'tool/checks/check_migrations_sql_paths_selftest.py'))
        (G 'Selbtests der Pruefer (Namespace)' @($py, 'tool/checks/check_namespace_migration_selftest.py'))
        (G 'Selbtests der Pruefer (Push-Reife)' @($py, 'tool/checks/check_push_readiness_selftest.py'))
        (G 'Selbtests der Pruefer (Push-Duplikate)' @($py, 'tool/checks/check_push_duplicates_selftest.py'))
        (G 'Selbtests der Pruefer (.gitignore)' @($py, 'tool/checks/check_gitignore_selftest.py'))
        (G 'Selbtests der Pruefer (CI-Spiegel)' @($py, 'tool/checks/check_local_ci_sync_selftest.py'))
        (G 'Web-Theme wiederholbar' @($py, 'tool/checks/check_web_theme_idempotenz.py'))
        (G 'Audit-Regression (Teil 1-4)' @($py, 'tool/checks/check_audit_regression.py'))
        (G 'Uebrige statische Pruefer' @($py, 'tool/checks/check_security_invariants.py'))
        (G 'Uebrige statische Pruefer (Pins)' @($py, 'tool/checks/check_dependency_pins.py'))
        (G 'Uebrige statische Pruefer (Push-Reife)' @($py, 'tool/checks/check_push_readiness.py'))
        (G 'Uebrige statische Pruefer (Push-Duplikate)' @($py, 'tool/checks/check_push_duplicates.py'))
        (G 'Uebrige statische Pruefer (SDK-Sicherheit)' @($py, 'tool/checks/check_sdk_security.py'))
        (G 'Uebrige statische Pruefer (app_config lesbar)' @($py, 'tool/checks/check_app_config_readable.py'))
        (G 'Uebrige statische Pruefer (Passkey)' @($py, 'tool/checks/check_passkey_assetlinks.py'))
        (G 'Uebrige statische Pruefer (Gedankenstriche)' @($py, 'tool/checks/check_dashes.py'))
        (G 'Uebrige statische Pruefer (Texte)' @($py, 'tool/checks/check_texts.py'))
        (G 'Uebrige statische Pruefer (Logo-Farben)' @($py, 'tool/checks/check_logo_konsistenz.py'))
        (G 'Uebrige statische Pruefer (Schluessel)' @($py, 'tool/checks/check_keys.py'))
        (G 'Uebrige statische Pruefer (CI-Spiegel)' @($py, 'tool/checks/check_local_ci_sync.py'))
        (G 'Uebrige statische Pruefer (Edge-Syntax)' @($py, 'tool/checks/check_edge_syntax.py'))
        (G 'Uebrige statische Pruefer (Funktions-Rueckgaben)' @($py, 'tool/checks/check_function_returns.py'))
        (G 'Publish-Ordner vorbereit' @($py, 'tool/checks/check_publish_folder.py'))
        (G 'Nutzungsbedingungen belegt' @($py, 'tool/checks/check_terms_claims.py'))
        (G 'Website-Seiten pruefen' @($py, 'tool/checks/check_web_pages.py'))
        (G 'Website-Pruefer Selbsttest' @($py, 'tool/checks/check_web_pages_selftest.py'))
        (G 'Keine leeren catch-Bloecke' @($py, 'tool/checks/check_no_empty_catches.py'))
        # Umlaute in nutzersichtbaren Texten (16.11.2026).
        (G 'Umlaute in Nutzertexten' @($py, 'tool/checks/check_umlauts.py'))
        (G 'Umlaut-Pruefer Selbsttest' @($py, 'tool/checks/check_umlauts_selftest.py'))
        (G 'mounted nach await' @($py, 'tool/checks/check_async_setstate.py'))
        (G 'Provider nur nach dem Frame' @($py, 'tool/checks/check_provider_in_lifecycle.py'))
        (G 'Pflicht-Adressen live (hart)' @($py, 'tool/checks/check_websites_live.py', '--pflicht-nur'))
        (G 'Mojibake' @($py, 'tool/checks/check_mojibake.py', '--skip-known'))
        (G '.gitignore auf Luecken' @($py, 'tool/checks/check_gitignore.py'))
        (G 'PNG-Dateien auf Korruption' @($py, 'tool/checks/check_png_integrity.py'))
        (G 'Store-Screenshots auf Realismus' @($py, 'tool/checks/check_store_screenshots.py'))
        (G 'Workflow-Datei ist gueltiges YAML' @($py, 'tool/checks/check_workflows.py'))
        (G 'Screenshot-Schriftgroesse einheitlich' @($py, 'tool/checks/check_screenshot_consistency.py'))
        (G 'Store-Listen vollstaendig und eigenstaendig' @($py, 'tool/checks/check_store_listing_languages.py'))
        (G 'Store-Text fuer den aktuellen Build' @($py, 'tool/checks/check_store_changelog.py'))
        (G 'Keystore-Passwoerter nicht im Projektverzeichnis' @($py, 'tool/checks/check_keystore_secrets.py'))
        (G 'Release-Checker Selbsttest' @($py, 'tool/checks/check_release_artifacts_selftest.py'))
        (G 'Release-Konsistenz Selbsttest' @($py, 'tool/checks/check_release_consistency_selftest.py'))
        # AUDIT 16.11.2026: Die Zertifikat-Pins werden gegen die
        # Live-Zertifikate geprüft (der gepinnte Leaf war am
        # 24.10.2026 veraltet - ohne diesen Schritt fällt das nicht
        # auf). Ebenso die SHA-Pins der GitHub-Actions (ein Tag ist
        # veränderlich).
        (G 'Zertifikat-Pins pruefen' @($py, 'tool/checks/check_cert_pins.py'))
        (G 'GitHub-Actions auf SHAs gepinnt' @($py, 'tool/scripts/pin_github_actions.py', '--check'))
        # BEFUND (11.11.2026): Die Release-Notes hatten einen eigenen
        # Prüfsummen-Block, der beim Build nicht mitgepflegt wurde -
        # auf GitHub standen dadurch falsche Summen. Dieses Gate
        # vergleicht die Summen in ALLEN Release-Dokumenten mit den
        # Dateien.
        (G 'Release-Pruefsummen stimmen' @($py, 'tool/checks/check_release_checksums.py'))
        # BEFUND (20.11.2026): "Die Funken beim Interessen-Screen
        # können nicht geladen werden." Drei Funktionen waren STABLE und
        # schrieben dabei in die Datenbank - PostgREST fährt STABLE-
        # Aufrufe in einer READ-ONLY-Transaktion aus, der Aufruf brach
        # mit HTTP 405 ab. Das Gate sieht jede neue STABLE-Funktion, die
        # schreibt - BEVOR sie live geht.
        (G 'STABLE-Funktionen schreiben nicht' @($py, 'tool/checks/check_stable_functions.py'))
        (G 'STABLE-Pruefer Selbsttest' @($py, 'tool/checks/check_stable_functions_selftest.py'))
        # BEFUND (22.11.2026, Fuzzing): Kein Cast auf einen fremden
        # JSON-Wert - sonst kann der Server (oder die Gegenseite) die
        # App zum Absturz bringen.
        (G 'Keine unsicheren Casts' @($py, 'tool/checks/check_keine_unsicheren_casts.py'))
        # Der Impressum-Text in der App muss zur Webfassung passen (der
        # Link auf thestia.de/impressum öffnete die App selbst).
        (G 'Impressum-Text aktuell' @($py, 'tool/web/make_imprint_app.py', '--check'))
        # DER SELBSTTEST DES PIN-ROTATIONS-LAUFS (18.12.2026): die
        # Phasen-Logik entscheidet, ob und wann die Pin-Rotation ansteht
        # (in der CI im Schritt mit den übrigen statischen Prüfern).
        # Der Selbsttest prüft sie ohne Netz und ohne Werkzeuge.
        (G 'Selbsttest des Pin-Rotations-Laufs' @($py, 'tool/release/pin_rotation_lauf.py', '--selbsttest'))
        (G 'Uebrige statische Pruefer (Konto-UUIDs)' @($py, 'tool/checks/check_konto_uuids.py'))
        (G 'Selbsttest der Konto-UUID-Pruefung' @($py, 'tool/checks/check_konto_uuids.py', '--selbsttest'))
        (G 'Uebrige statische Pruefer (JNI-Proguard-Halt)' @($py, 'tool/checks/check_proguard_jni.py'))
    )
}

# ---------------------------------------------------------------------
# website
# ---------------------------------------------------------------------
if (Soll 'website') {
    Gates 'website' @(
        (G 'Passkey-Assets pruefen' @($py, 'tool/checks/check_passkey_assetlinks.py'))
        (G 'Web-Payload und Cache pruefen' @($py, 'tool/checks/check_web_payload.py'))
    )
}

Pop-Location

Write-Host ''
Write-Host ('=' * 72) -ForegroundColor DarkGray
Write-Host '  Ergebnis' -ForegroundColor White
Write-Host ('=' * 72) -ForegroundColor DarkGray
foreach ($z in $ergebnisse) {
    if ($z.StartsWith('OK')) { Write-Host "  $z" -ForegroundColor Green }
    else { Write-Host "  $z" -ForegroundColor Red }
}
Write-Host ''
if ($fehler.Count -eq 0) {
    Write-Host '  ALLE GATES GRUEN - die CI wird ebenfalls gruen sein.' -ForegroundColor Green
    exit 0
} else {
    Write-Host "  $($fehler.Count) GATE(S) ROT:" -ForegroundColor Red
    foreach ($f in $fehler) { Write-Host "    - $f" -ForegroundColor Red }
    exit 1
}
