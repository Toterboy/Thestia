# tool/scripts/abhol_logcat.ps1
#
# HOLT DEN ABSTURZ-LOG VOM HANDY - für den Fall, dass die App beim
# Laden des KI-Modells abstürzt und der PC-Nachbau sauber war
# (20.12.2026: genau das war der Fall, siehe Bericht).
#
# WAS DAS SKRIPT MACHT:
#   1. Sucht adb.exe (Android Debug Bridge) auf diesem PC.
#   2. Stellt fest, ob ein Handy per USB angeschlossen und für
#      USB-Debugging freigegeben ist.
#   3. Leert den Log-Puffer des Handys.
#   4. Lauscht dann MITLIEFEND am Logcat und hört automatisch auf,
#      sobald eine Crash-Zeile erscheint (z. B. "Fatal signal",
#      "SIGSEGV", "ggml_assert", "F DEBUG", "AndroidRuntime",
#      "LlamaJNI") oder der Speicher voll läuft ("Out of memory").
#   5. Sichert alles in Dateien - auch dann, wenn das Handy vorher
#      getrennt wurde: die bis dahin empfangenen Zeilen sind bereits
#      in der Rohdatei und werden ausgewertet.
#
# SO BENUTZEN (gut mit Screenreader folgbar):
#   a) Handy per USB-Kabel an den PC anschließen.
#   b) Auf dem Handy "USB-Debugging" einschalten. Die Freigabe
#      erscheint beim ersten Anschluss als Dialog auf dem Handy -
#      dort "Erlauben" wählen. (Hinweis: die Doku-Datei
#      tool/scripts/USB-Debugging ist derzeit noch leer.)
#   c) Im Ordner tool\scripts diesen Befehl ausführen:
#        powershell -ExecutionPolicy Bypass -File .\abhol_logcat.ps1
#   d) Den Bildschirm-Anweisungen folgen. Das Skript meldet sich,
#      wenn es bereit ist: DANN den Ladeversuch in der App starten.
#      Das Skript erkennt den Absturz von selbst. Es reicht aber
#      auch, im Skript-Fenster eine beliebige Taste zu drücken,
#      sobald die App abgestürzt ist.
#
# ERGEBNIS: drei Dateien auf dem Desktop im Ordner
#   "thecia_absturz_log" (änderbar mit -AusgabeOrdner):
#   - logcat_crash_*.txt  nur die Crash-Zeilen mit Umfeld (BITTE
#                         diese Datei zurückschicken)
#   - logcat_roh_*.txt    der komplette Log (für Fachleute)
#   - logcat_dump_*.txt   Puffer-Auszug zum Schluss (falls das
#                         Handy noch verbunden war)
#
# ÄNDERUNGEN:
#   20.12.2026 - erste Fassung. Grund: der Absturz beim Laden des
#   LFM3-VL-2B-Modells ist am PC mit demselben llama.cpp b13501
#   NICHT nachstellbar - die Logs vom Gerät sind der einzige Beweis.
#
# HINWEIS ZUR DATUMSZEICHEN: Die Datei ist UTF-8 mit BOM gespeichert,
# damit Windows PowerShell 5.1 die Umlaute im Quelltext korrekt liest.

[CmdletBinding()]
param(
    # Pfad zur adb.exe - wenn leer, wird automatisch gesucht.
    [string]$AdbPfad = '',

    # Ordner für die Ergebnis-Dateien.
    [string]$AusgabeOrdner = '',

    # Wie lange maximal auf den Absturz gewartet wird (Sekunden).
    [int]$WarteSekunden = 600,

    # Nach wie vielen Sekunden ohne neuen Eintrag das Skript nach
    # einem erkannten Absturz endgültig sichert.
    [int]$NachlaufSekunden = 10
)

# 'Continue' ist Absicht: adb meldet Nebensächlichkeiten auf der
# Fehlerausgabe (z. B. "daemon not running") - das soll den Ablauf
# nicht abbrechen. Wo es zählt, wird das Ergebnis geprüft.
$ErrorActionPreference = 'Continue'

# ---------------------------------------------------------------
# 0) Wo liegen die Ergebnisse?
# ---------------------------------------------------------------
if ([string]::IsNullOrWhiteSpace($AusgabeOrdner)) {
    $AusgabeOrdner = Join-Path ([Environment]::GetFolderPath('Desktop')) 'thecia_absturz_log'
}
New-Item -ItemType Directory -Force -Path $AusgabeOrdner | Out-Null
$stempel = Get-Date -Format 'yyyyMMdd_HHmmss'
$rohDatei   = Join-Path $AusgabeOrdner "logcat_roh_$stempel.txt"
$crashDatei = Join-Path $AusgabeOrdner "logcat_crash_$stempel.txt"
$dumpDatei  = Join-Path $AusgabeOrdner "logcat_dump_$stempel.txt"

function Schreibe([string]$text) { Write-Host $text }
Schreibe ''
Schreibe '=== Thestia Absturz-Log einlesen ==='
Schreibe "Ergebnis-Ordner: $AusgabeOrdner"
Schreibe ''

# ---------------------------------------------------------------
# 1) adb finden
# ---------------------------------------------------------------
$kandidaten = @()
if (-not [string]::IsNullOrWhiteSpace($AdbPfad)) { $kandidaten += $AdbPfad }
if ($env:ANDROID_HOME)     { $kandidaten += (Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe') }
if ($env:ANDROID_SDK_ROOT) { $kandidaten += (Join-Path $env:ANDROID_SDK_ROOT 'platform-tools\adb.exe') }
$kandidaten += (Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe')
$kandidaten += 'C:\Android\Sdk\platform-tools\adb.exe'
$ausPfad = Get-Command adb.exe -ErrorAction SilentlyContinue
if ($ausPfad) { $kandidaten += $ausPfad.Source }

$adb = $null
foreach ($k in $kandidaten) {
    if ($k -and (Test-Path $k)) { $adb = $k; break }
}
if (-not $adb) {
    Schreibe 'FEHLER: adb.exe wurde nicht gefunden.'
    Schreibe 'Bitte Android Studio bzw. die Android-SDK-Plattform-Tools installieren'
    Schreibe 'oder den Pfad mitgeben: .\abhol_logcat.ps1 -AdbPfad "C:\...\adb.exe"'
    exit 1
}
Schreibe "adb gefunden: $adb"

# ---------------------------------------------------------------
# 2) Gerät suchen
# ---------------------------------------------------------------
Schreibe ''
Schreibe 'Suche nach einem angeschlossenen Handy ...'
$deviceId = $null
$frist = (Get-Date).AddSeconds(60)
while ((Get-Date) -lt $frist) {
    $zeilen = & $adb devices 2>$null | Select-Object -Skip 1
    foreach ($z in $zeilen) {
        if ($z -match '^(\S+)\s+device\s*$') { $deviceId = $Matches[1]; break }
        if ($z -match '^(\S+)\s+unauthorized') {
            Schreibe 'Das Handy ist angeschlossen, aber nicht freigegeben.'
            Schreibe 'Bitte auf dem Handy die Sicherheitsabfrage'
            Schreibe '"USB-Debugging erlauben" bestätigen.'
        }
        if ($z -match '^(\S+)\s+offline') {
            Schreibe 'Das Handy meldet sich als "offline".'
            Schreibe 'Kabel neu einstecken und das Skript neu starten.'
        }
    }
    if ($deviceId) { break }
    Start-Sleep -Seconds 2
}
if (-not $deviceId) {
    Schreibe 'FEHLER: Kein freigegebenes Handy gefunden.'
    Schreibe 'Prüfen Sie: USB-Kabel steckt, Bildschirm des Handys ist'
    Schreibe 'entsperrt, USB-Debugging ist eingeschaltet, und die'
    Schreibe 'Freigabe wurde auf dem Handy bestätigt.'
    exit 1
}
Schreibe "Handy gefunden: $deviceId"

$modell  = (& $adb -s $deviceId shell getprop ro.product.model 2>$null)
$android = (& $adb -s $deviceId shell getprop ro.build.version.release 2>$null)
Schreibe "Gerät: $modell (Android $android)"
Schreibe ''

# ---------------------------------------------------------------
# 3) Log-Puffer leeren
# ---------------------------------------------------------------
& $adb -s $deviceId logcat -c 2>$null | Out-Null
Schreibe 'Der Log-Puffer des Handys wurde geleert.'

# ---------------------------------------------------------------
# 4) Mitlesen - und auf den Absturz warten
# ---------------------------------------------------------------
Schreibe ''
Schreibe '========================================================='
Schreibe 'JETZT SIND SIE DRAN:'
Schreibe 'Starten Sie jetzt den Ladeversuch in der App (Modell laden),'
Schreibe 'bis die App abstürzt.'
Schreibe ''
Schreibe 'Das Skript hört mit und sichert den Absturz automatisch.'
Schreibe 'Zum vorzeitigen Sichern genügt eine beliebige Taste im Fenster.'
Schreibe '========================================================='
Schreibe ''

# Der Logcat-Prozess schreibt fortlaufend in die Rohdatei - dadurch
# sind die Zeilen auch dann gerettet, wenn das Handy später weg ist.
$adbProzess = Start-Process -FilePath $adb `
    -ArgumentList @('-s', $deviceId, 'logcat', '-v', 'threadtime') `
    -RedirectStandardOutput $rohDatei `
    -RedirectStandardError (Join-Path $AusgabeOrdner "logcat_fehler_$stempel.txt") `
    -NoNewWindow -PassThru

# Muster, die einen Absturz anzeigen - gefunden wird sofort gesichert.
$muster = 'Fatal signal|F DEBUG|>>> .* <<<|SIGSEGV|SIGABRT|SIGBUS|SIGILL|SIGFPE|ggml|GGML_ASSERT|ggml_assert|LlamaJNI|AndroidRuntime|lowmemorykiller|lmkd|am_kill|Out of memory|Killed process'

$crashGesehen = $false
$crashZeit = Get-Date
$letzteBytes = 0
$frist = (Get-Date).AddSeconds($WarteSekunden)
$letzteLogZeit = Get-Date

while ((Get-Date) -lt $frist) {
    Start-Sleep -Milliseconds 800

    # Taste gedrückt? -> jetzt sichern.
    $stoppPerTaste = $false
    try {
        if ([Console]::KeyAvailable) { [Console]::ReadKey($true) | Out-Null; $stoppPerTaste = $true }
    } catch { }

    # Neue Zeilen der Rohdatei prüfen (nur der Zuwachs).
    $neuGefunden = $false
    try {
        $stream = [System.IO.File]::Open($rohDatei, 'Open', 'Read', 'ReadWrite')
        try {
            if ($stream.Length -gt $letzteBytes) {
                $stream.Position = $letzteBytes
                $anzahl = [int]($stream.Length - $letzteBytes)
                $puffer = New-Object byte[] $anzahl
                [void]$stream.Read($puffer, 0, $anzahl)
                $text = [System.Text.Encoding]::UTF8.GetString($puffer)
                if ($text -match $muster) { $neuGefunden = $true }
                $letzteBytes = $stream.Length
                $letzteLogZeit = Get-Date
            }
        } finally { $stream.Close() }
    } catch { }

    if ($neuGefunden -and -not $crashGesehen) {
        $crashGesehen = $true
        $crashZeit = Get-Date
        Schreibe 'ABSTURZ ERKANNT - sichere noch einige Sekunden mit ...'
    }

    if ($stoppPerTaste) {
        Schreibe 'Taste gedrückt - sichere jetzt.'
        break
    }

    # Nach einem erkannten Absturz: noch $NachlaufSekunden mitlesen,
    # damit auch der komplette Tombstone-Block ankommt. Spätestens
    # 30 Sekunden nach der Erkennung wird gesichert - auch wenn das
    # Handy weiter fleißig schreibt.
    if ($crashGesehen) {
        $ruhe   = ((Get-Date) - $letzteLogZeit).TotalSeconds -gt $NachlaufSekunden
        $sperre = ((Get-Date) - $crashZeit).TotalSeconds -gt 30
        if ($ruhe -or $sperre) { break }
    }

    # Logcat-Prozess tot (Kabel gezogen)? Das Gesammelte reicht aus.
    if ($adbProzess.HasExited) {
        Schreibe 'Die Verbindung zum Handy ist abgebrochen -'
        Schreibe 'sichere die bisherigen Zeilen.'
        break
    }
}

# ---------------------------------------------------------------
# 5) Sichern
# ---------------------------------------------------------------
if (-not $adbProzess.HasExited) {
    try { Stop-Process -Id $adbProzess.Id -Force -ErrorAction SilentlyContinue } catch { }
    Start-Sleep -Seconds 1
}

# Zusatz-Dump: der ganze Puffer, falls das Handy noch da ist.
$dumpOk = $false
try {
    & $adb -s $deviceId logcat -d -v threadtime 2>$null | Out-File -FilePath $dumpDatei -Encoding utf8
    if ((Test-Path $dumpDatei) -and ((Get-Item $dumpDatei).Length -gt 0)) { $dumpOk = $true }
} catch { }

# Kopfzeilen für die Crash-Datei + gefilterte Zeilen mit Umfeld.
$rohZeilen = @()
if (Test-Path $rohDatei) { $rohZeilen = Get-Content $rohDatei -Encoding utf8 }
$trefferZeilen = @()
for ($i = 0; $i -lt $rohZeilen.Count; $i++) {
    if ($rohZeilen[$i] -match $muster) {
        $von = [Math]::Max(0, $i - 3)
        $bis = [Math]::Min($rohZeilen.Count - 1, $i + 3)
        for ($j = $von; $j -le $bis; $j++) {
            if ($trefferZeilen -notcontains $j) { $trefferZeilen += $j }
        }
    }
}

$kopf = @(
    '=== Thestia Absturz-Log ==='
    "Erstellt : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    "Gerät    : $modell (Android $android)"
    "Seriennr : $deviceId"
    "Rohdatei : $rohDatei"
    ''
    '--- Crash-Zeilen mit Umfeld (3 Zeilen davor/danach) ---'
    ''
)
if ($trefferZeilen.Count -eq 0) {
    $kopf += 'KEINE Crash-Zeile im Log gefunden.'
    $kopf += 'Mögliche Gründe: der Absturz ist noch nicht geschehen,'
    $kopf += 'oder die App wurde vom System wegen Speichermangel beendet'
    $kopf += '(dann steht "am_kill" oder "lowmemorykiller" in der Rohdatei).'
    $kopf += 'Bitte die Rohdatei mit zurückschicken.'
} else {
    foreach ($j in ($trefferZeilen | Sort-Object)) { $kopf += $rohZeilen[$j] }
}
$kopf | Out-File -FilePath $crashDatei -Encoding utf8

# ---------------------------------------------------------------
# 6) Zusammenfassung
# ---------------------------------------------------------------
Schreibe ''
Schreibe '=== FERTIG - drei Datei(en) gesichert ==='
Schreibe "1) Crash-Zeilen (BITTE zurückschicken): $crashDatei"
Schreibe "2) Kompletter Log (für Fachleute):       $rohDatei"
if ($dumpOk) {
    Schreibe "3) Puffer-Auszug am Schluss:              $dumpDatei"
} else {
    Schreibe '3) Puffer-Auszug: nicht möglich (Handy war nicht mehr erreichbar).'
    Schreibe '   Das ist kein Problem - die Rohdatei enthält den Log bis zum Trennen.'
}
Schreibe ''
if ($crashGesehen) {
    Schreibe 'Der Absturz wurde erkannt und steht in der Crash-Datei.'
} else {
    Schreibe 'Hinweis: Es wurde keine bekannte Crash-Zeile erkannt.'
    Schreibe 'Bitte die Crash-Datei trotzdem schicken -'
    Schreibe 'auch "nichts gefunden" ist ein Befund.'
}
Schreibe ''
exit 0
