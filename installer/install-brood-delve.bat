@echo off
rem Brood Delve installer for the Steam version of Factorio (Windows).
rem Copies brood-delve_<version>.zip (next to this file) into the Factorio mods folder,
rem removes older brood-delve_*.zip and enables the mod in mod-list.json.
rem The work is done by the PowerShell block at the end of this file.
rem Test override: set BD_MODS_DIR=<folder> to install into another mods folder.
setlocal
set "BD_SELF=%~f0"
set "BD_HERE=%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$t = [IO.File]::ReadAllText($env:BD_SELF, [Text.Encoding]::UTF8); $m = '#' + '#BD-PS##'; $i = $t.IndexOf($m); if ($i -lt 0) { exit 9 }; & ([ScriptBlock]::Create($t.Substring($i + $m.Length)))"
set "BD_RC=%ERRORLEVEL%"
echo.
if not "%BD_NO_PAUSE%"=="1" pause
exit /b %BD_RC%

##BD-PS##
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
$FactorioAppId = '427520'
$ModName = 'brood-delve'

function Write-Ok([string]$s)   { Write-Host "  [OK] $s" -ForegroundColor Green }
function Write-Info([string]$s) { Write-Host "  $s" }
function Write-Warn([string]$s) { Write-Host "  [!] $s" -ForegroundColor Yellow }
function Stop-Install([string]$s) {
    Write-Host ''
    Write-Host "  ECHEC : $s" -ForegroundColor Red
    Write-Host '  Rien n''a été modifié après cette étape. Installation manuelle : copier le zip du mod dans %APPDATA%\Factorio\mods.'
    exit 1
}

function Get-SteamRoots {
    $roots = @()
    foreach ($k in @(
        @{ Path = 'HKCU:\Software\Valve\Steam'; Name = 'SteamPath' },
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam'; Name = 'InstallPath' },
        @{ Path = 'HKLM:\SOFTWARE\Valve\Steam'; Name = 'InstallPath' })) {
        try {
            $v = (Get-ItemProperty -Path $k.Path -Name $k.Name -ErrorAction Stop).($k.Name)
            if ($v) { $roots += ($v -replace '/', '\') }
        } catch { }
    }
    $roots | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -Unique
}

function Get-SteamLibraries([string[]]$roots) {
    $libs = @()
    foreach ($r in $roots) {
        $libs += $r
        $vdf = Join-Path $r 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf) {
            foreach ($m in [regex]::Matches([IO.File]::ReadAllText($vdf), '"path"\s+"([^"]+)"')) {
                $libs += ($m.Groups[1].Value -replace '\\\\', '\')
            }
        }
    }
    $libs | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -Unique
}

function Find-SteamFactorio {
    $roots = @(Get-SteamRoots)
    if ($roots.Count -eq 0) { return $null }
    foreach ($lib in (Get-SteamLibraries $roots)) {
        $manifest = Join-Path $lib "steamapps\appmanifest_$FactorioAppId.acf"
        $dir = Join-Path $lib 'steamapps\common\Factorio'
        if (-not (Test-Path -LiteralPath $manifest)) { continue }
        $acf = [IO.File]::ReadAllText($manifest)
        $m = [regex]::Match($acf, '"installdir"\s+"([^"]+)"')
        if ($m.Success) { $dir = Join-Path $lib ("steamapps\common\" + $m.Groups[1].Value) }
        if (Test-Path -LiteralPath (Join-Path $dir 'bin\x64\factorio.exe')) { return $dir }
    }
    return $null
}

function Get-ModsDir([string]$factorioDir) {
    if ($env:BD_MODS_DIR) { return $env:BD_MODS_DIR }
    # config-path.cfg can tell Factorio to keep its data next to the game instead of %APPDATA%.
    $cfg = Join-Path $factorioDir 'config-path.cfg'
    if ((Test-Path -LiteralPath $cfg) -and ([IO.File]::ReadAllText($cfg) -match '(?m)^\s*use-system-read-write-data-directories\s*=\s*false')) {
        return (Join-Path $factorioDir 'mods')
    }
    return (Join-Path $env:APPDATA 'Factorio\mods')
}

function Write-JsonNoBom([string]$path, [string]$text) {
    [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding($false)))
}

function Enable-Mod([string]$modsDir) {
    $listPath = Join-Path $modsDir 'mod-list.json'
    if (-not (Test-Path -LiteralPath $listPath)) {
        $doc = [pscustomobject]@{ mods = @(
            [pscustomobject]@{ name = 'base'; enabled = $true },
            [pscustomobject]@{ name = $ModName; enabled = $true }) }
        Write-JsonNoBom $listPath ($doc | ConvertTo-Json -Depth 5)
        return 'created'
    }
    $raw = [IO.File]::ReadAllText($listPath)
    try { $doc = $raw | ConvertFrom-Json } catch { throw "mod-list.json illisible ($($_.Exception.Message))" }
    if ($null -eq $doc.mods) { throw 'mod-list.json sans liste "mods"' }
    $mods = @($doc.mods)
    $entry = $mods | Where-Object { $_.name -eq $ModName } | Select-Object -First 1
    if ($entry -and $entry.enabled -eq $true) { return 'already' }
    Copy-Item -LiteralPath $listPath -Destination "$listPath.bak" -Force
    if ($entry) { $entry.enabled = $true } else { $mods += [pscustomobject]@{ name = $ModName; enabled = $true } }
    $doc.mods = $mods
    Write-JsonNoBom $listPath ($doc | ConvertTo-Json -Depth 5)
    return 'enabled'
}

Write-Host ''
Write-Host '  Brood Delve - installation (Factorio Steam)' -ForegroundColor Cyan
Write-Host ''

$here = $env:BD_HERE
$zips = @(Get-ChildItem -LiteralPath $here -Filter "${ModName}_*.zip" -File)
if ($zips.Count -ne 1) { Stop-Install "il faut exactement un fichier ${ModName}_<version>.zip à côté de ce .bat (trouvés : $($zips.Count)). Extraire tout le zip de l'installeur avant de lancer le .bat." }
$zip = $zips[0]
Write-Ok "Mod à installer : $($zip.Name)"

$factorio = Find-SteamFactorio
if (-not $factorio) { Stop-Install 'Factorio (Steam) introuvable : ni Steam dans le registre, ni Factorio dans les bibliothèques Steam (libraryfolders.vdf). Cet installeur ne gère que la version Steam.' }
Write-Ok "Factorio Steam : $factorio"

$baseInfo = Join-Path $factorio 'data\base\info.json'
if (Test-Path -LiteralPath $baseInfo) {
    $ver = ([IO.File]::ReadAllText($baseInfo) | ConvertFrom-Json).version
    if ($ver -and ([version]$ver -lt [version]'2.1.0')) { Write-Warn "Factorio $ver détecté : Brood Delve demande Factorio 2.1 ou plus. Mettez le jeu à jour dans Steam." }
}

if (Get-Process -Name 'factorio' -ErrorAction SilentlyContinue) {
    Stop-Install 'Factorio est en cours d''exécution. Quittez le jeu puis relancez ce .bat (le jeu réécrit mod-list.json en quittant).'
}

$modsDir = Get-ModsDir $factorio
try { New-Item -ItemType Directory -Path $modsDir -Force | Out-Null } catch { Stop-Install "impossible de créer le dossier mods $modsDir ($($_.Exception.Message))" }
Write-Ok "Dossier mods : $modsDir"

$target = Join-Path $modsDir $zip.Name
try {
    if ($zip.FullName -ne $target) { Copy-Item -LiteralPath $zip.FullName -Destination $target -Force }
    $len = (Get-Item -LiteralPath $target).Length
    if ($len -ne $zip.Length) { throw "taille copiée $len au lieu de $($zip.Length)" }
} catch { Stop-Install "copie de $($zip.Name) impossible ($($_.Exception.Message))" }
Write-Ok "Copié : $($zip.Name)"

foreach ($old in @(Get-ChildItem -LiteralPath $modsDir -Filter "${ModName}_*.zip" -File | Where-Object { $_.Name -ne $zip.Name })) {
    try { Remove-Item -LiteralPath $old.FullName -Force; Write-Ok "Ancienne version retirée : $($old.Name)" }
    catch { Write-Warn "impossible de retirer $($old.Name) : supprimez-le à la main ($($_.Exception.Message))" }
}
foreach ($d in @(Get-ChildItem -LiteralPath $modsDir -Directory | Where-Object { $_.Name -eq $ModName -or $_.Name -like "${ModName}_*" })) {
    Write-Warn "Un dossier $($d.Name) existe aussi dans mods (version de développement ?). Factorio refusera deux copies du mod : déplacez-le hors du dossier mods."
}

try {
    switch (Enable-Mod $modsDir) {
        'created' { Write-Ok 'mod-list.json créé, mod activé' }
        'already' { Write-Ok 'Mod déjà activé dans mod-list.json' }
        'enabled' { Write-Ok 'Mod activé dans mod-list.json (sauvegarde : mod-list.json.bak)' }
    }
} catch {
    Write-Warn "Activation automatique impossible ($($_.Exception.Message)). Activez Brood Delve dans Factorio : Menu > Mods."
}

Write-Host ''
Write-Host '  Installation terminée. Lancez Factorio depuis Steam.' -ForegroundColor Green
exit 0
