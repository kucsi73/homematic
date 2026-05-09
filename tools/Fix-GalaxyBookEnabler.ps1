#Requires -RunAsAdministrator
#Requires -Version 7.0

<#
.SYNOPSIS
    GalaxyBookEnabler SSSE diagnosztikai és javító script.
.DESCRIPTION
    Ellenőrzi a Samsung System Support Service (SSSE) állapotát,
    Windows Defender kizárásokat, és segít a telepítési problémák megoldásában.
.NOTES
    Futtasd rendszergazdaként PowerShell 7-ben (pwsh).
#>

param(
    [switch]$FixDefender,
    [switch]$DiagnosticsOnly
)

$ErrorActionPreference = "Continue"
$GalaxyBookPath = "C:\GalaxyBook"
$ServiceName = "GBeSupportService"

function Write-Header($text) {
    Write-Host "`n========================================" -ForegroundColor Cyan
    Write-Host " $text" -ForegroundColor Cyan
    Write-Host "========================================" -ForegroundColor Cyan
}

function Write-Ok($text) { Write-Host "  [OK] $text" -ForegroundColor Green }
function Write-Warn($text) { Write-Host "  [!!] $text" -ForegroundColor Yellow }
function Write-Fail($text) { Write-Host "  [XX] $text" -ForegroundColor Red }

# --- 1. Rendszer info ---
Write-Header "1. Rendszer információ"

$os = Get-CimInstance Win32_OperatingSystem
$build = [System.Environment]::OSVersion.Version
Write-Host "  OS: $($os.Caption) (Build $($build.Build))"
Write-Host "  PowerShell: $($PSVersionTable.PSVersion)"

if ($build.Build -lt 22000) {
    Write-Fail "Windows 10 detektálva — az SSSE csak Windows 11-en működik!"
} else {
    Write-Ok "Windows 11 detektálva"
}

# --- 2. Windows Defender ellenőrzés ---
Write-Header "2. Windows Defender kizárások"

$exclusions = (Get-MpPreference).ExclusionPath
$galaxyExcluded = $exclusions -contains $GalaxyBookPath
$downloadsPath = "$env:USERPROFILE\Downloads\Install-GalaxyBookEnabler"

if ($galaxyExcluded) {
    Write-Ok "$GalaxyBookPath már ki van zárva a Defenderből"
} else {
    Write-Fail "$GalaxyBookPath NINCS kizárva a Defenderből"
    if ($FixDefender -or -not $DiagnosticsOnly) {
        Write-Host "  -> Kizárás hozzáadása..." -ForegroundColor Yellow
        Add-MpExclusion -Path $GalaxyBookPath
        Add-MpExclusion -Path $downloadsPath
        Write-Ok "Kizárások hozzáadva: $GalaxyBookPath, $downloadsPath"
    } else {
        Write-Warn "Futtasd a scriptet -FixDefender kapcsolóval a javításhoz"
    }
}

# Defender Protection History — blokkolt fájlok keresése
Write-Header "2b. Defender Protection History (utolsó 7 nap)"
try {
    $threats = Get-MpThreatDetection | Where-Object {
        $_.InitialDetectionTime -gt (Get-Date).AddDays(-7)
    } | Select-Object -First 10

    if ($threats) {
        foreach ($t in $threats) {
            $resources = ($t.Resources | Where-Object { $_ -like "*GalaxyBook*" -or $_ -like "*Samsung*" })
            if ($resources) {
                Write-Fail "Blokkolt fájl: $resources ($(($t.InitialDetectionTime).ToString('yyyy-MM-dd HH:mm')))"
            }
        }
        if (-not ($threats.Resources | Where-Object { $_ -like "*GalaxyBook*" -or $_ -like "*Samsung*" })) {
            Write-Ok "Nem találtam GalaxyBook-hoz kapcsolódó blokkolt fájlt"
        }
    } else {
        Write-Ok "Nincs detektált fenyegetés az elmúlt 7 napban"
    }
} catch {
    Write-Warn "Nem sikerült lekérdezni a Protection History-t: $_"
}

# --- 3. C:\GalaxyBook mappa ---
Write-Header "3. C:\GalaxyBook mappa vizsgálata"

if (Test-Path $GalaxyBookPath) {
    $files = Get-ChildItem $GalaxyBookPath -Recurse
    Write-Ok "Mappa létezik — $($files.Count) fájl/mappa található"
    foreach ($f in $files) {
        $size = if ($f.PSIsContainer) { "[DIR]" } else { "$([math]::Round($f.Length/1KB, 1)) KB" }
        Write-Host "  $($f.FullName) ($size)"
    }
} else {
    Write-Fail "A $GalaxyBookPath mappa NEM létezik!"
    Write-Warn "Az SSSE telepítés nem futott le vagy a Defender törölte a fájlokat"
}

# --- 4. Szolgáltatás állapot ---
Write-Header "4. GBeSupportService szolgáltatás"

$svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
if ($svc) {
    Write-Host "  Állapot:      $($svc.Status)"
    Write-Host "  StartType:    $($svc.StartType)"
    Write-Host "  DisplayName:  $($svc.DisplayName)"

    if ($svc.Status -eq "Running") {
        Write-Ok "A szolgáltatás fut"
    } elseif ($svc.Status -eq "Stopped") {
        Write-Warn "A szolgáltatás leállt"
        if (-not $DiagnosticsOnly) {
            Write-Host "  -> Indítás..." -ForegroundColor Yellow
            try {
                Start-Service $ServiceName
                Write-Ok "Szolgáltatás elindítva"
            } catch {
                Write-Fail "Nem sikerült elindítani: $_"
            }
        }
    }

    if ($svc.StartType -ne "Automatic") {
        Write-Warn "StartType nem Automatic — javítás..."
        if (-not $DiagnosticsOnly) {
            Set-Service $ServiceName -StartupType Automatic
            Write-Ok "StartType beállítva: Automatic"
        }
    }
} else {
    Write-Fail "A $ServiceName szolgáltatás NEM létezik!"
    Write-Warn "Az SSSE nem lett telepítve — újratelepítés szükséges"
}

# --- 5. Scheduled Tasks ---
Write-Header "5. GalaxyBookEnabler ütemezett feladatok"

$tasks = Get-ScheduledTask | Where-Object { $_.TaskName -like "*GalaxyBook*" }
if ($tasks) {
    foreach ($task in $tasks) {
        $info = "$($task.TaskName) — Állapot: $($task.State)"
        if ($task.State -eq "Ready" -or $task.State -eq "Running") {
            Write-Ok $info
        } else {
            Write-Warn $info
        }
    }
} else {
    Write-Fail "Nincsenek GalaxyBookEnabler ütemezett feladatok"
}

# --- 6. Samsung driver ---
Write-Header "6. Samsung driverek"

$drivers = pnputil /enum-drivers 2>&1 | Out-String
if ($drivers -match "Samsung") {
    Write-Ok "Samsung driver(ek) telepítve"
    $drivers -split "`n" | Where-Object { $_ -match "Samsung" } | ForEach-Object { Write-Host "  $_" }
} else {
    Write-Warn "Nem találtam Samsung drivert"
}

# --- 7. Összefoglaló ---
Write-Header "ÖSSZEFOGLALÓ ÉS JAVASOLT LÉPÉSEK"

$issues = @()
if (-not $galaxyExcluded) { $issues += "Windows Defender kizárás hiányzik" }
if (-not (Test-Path $GalaxyBookPath)) { $issues += "C:\GalaxyBook mappa nem létezik" }
if (-not $svc) { $issues += "GBeSupportService szolgáltatás hiányzik" }
elseif ($svc.Status -ne "Running") { $issues += "GBeSupportService nem fut" }
if (-not $tasks) { $issues += "Ütemezett feladatok hiányoznak" }

if ($issues.Count -eq 0) {
    Write-Ok "Minden rendben! Ha még mindig hibát kapsz, próbáld újraindítani a gépet."
} else {
    Write-Host "`n  Talált problémák:" -ForegroundColor Red
    foreach ($issue in $issues) {
        Write-Host "  - $issue" -ForegroundColor Red
    }

    Write-Host "`n  Javasolt megoldás:" -ForegroundColor Yellow
    Write-Host "  1. Futtasd: Add-MpExclusion -Path 'C:\GalaxyBook'" -ForegroundColor White
    Write-Host "  2. Töltsd le a legújabb GalaxyBookEnabler-t GitHub-ról" -ForegroundColor White
    Write-Host "  3. Futtasd: pwsh -ExecutionPolicy Bypass -File .\Install-GalaxyBookEnabler.ps1" -ForegroundColor White
    Write-Host "  4. Válaszd a Core vagy Recommended profilt" -ForegroundColor White
    Write-Host "  5. Futtasd újra ezt a scriptet az ellenőrzéshez" -ForegroundColor White
}

Write-Host ""
