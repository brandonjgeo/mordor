# Mordor - Standalone User-Space Installer & Updater (No Admin Required)
# Preserves %LOCALAPPDATA%\Mordor\data (DPAPI tokens, profiles, settings, chat history)

param(
    [switch]$NoLaunch,
    [switch]$NoDesktopShortcut
)

$ErrorActionPreference = 'Stop'
$srcRoot = Split-Path -Path $PSScriptRoot -Parent
$commonPath = Join-Path $PSScriptRoot 'mordor-common.ps1'
if (-not (Test-Path -LiteralPath $commonPath)) {
    throw "Bundle incomplete: mordor-common.ps1 missing ($commonPath)."
}
. $commonPath

Write-Host ''
Write-Host '  ============================================================' -ForegroundColor Cyan
Write-Host "    M O R D O R   v$script:MordorVersion  -  Palantir API Wrapper" -ForegroundColor Cyan
Write-Host '    Standalone User-Space Installer (No Admin Required)' -ForegroundColor DarkGray
Write-Host '  ============================================================' -ForegroundColor Cyan
Write-Host ''

$destRoot    = Get-MordorInstallDir
$destApp     = Join-Path $destRoot 'app'
$destScripts = Join-Path $destRoot 'scripts'
$dataDir     = Get-MordorDataDir

Write-Host '  [1/5] Stopping any running Mordor relay before updating...' -ForegroundColor Gray
Stop-MordorRelay

Write-Host "  [2/5] Copying program files to $destRoot ..." -ForegroundColor Gray
New-Item -ItemType Directory -Path $destApp -Force | Out-Null
New-Item -ItemType Directory -Path $destScripts -Force | Out-Null

# Only copy if source and destination are different directories
$sameFolder = ([System.IO.Path]::GetFullPath($srcRoot).TrimEnd('\') -ieq [System.IO.Path]::GetFullPath($destRoot).TrimEnd('\'))
if (-not $sameFolder) {
    Copy-Item -Path (Join-Path $srcRoot 'app\*') -Destination $destApp -Recurse -Force
    Copy-Item -Path (Join-Path $srcRoot 'scripts\*') -Destination $destScripts -Recurse -Force
    foreach ($rootFile in @('Install Mordor.bat', 'Start Mordor.bat', 'Uninstall Mordor.bat', 'INSTALL GUIDE.txt', 'README.md')) {
        $fSrc = Join-Path $srcRoot $rootFile
        if (Test-Path -LiteralPath $fSrc) {
            Copy-Item -LiteralPath $fSrc -Destination (Join-Path $destRoot $rootFile) -Force
        }
    }
}

# Strip Mark-of-the-Web (Zone.Identifier) if extracted from a downloaded .zip
try {
    Get-ChildItem -LiteralPath $destRoot -Recurse -File -ErrorAction SilentlyContinue |
        Unblock-File -ErrorAction SilentlyContinue
} catch { }

Write-Host '  [3/5] Generating application icon & shortcuts...' -ForegroundColor Gray
$dataIcoFile = Join-Path $dataDir 'mordor.ico'
$icoFile = Join-Path $destRoot 'mordor.ico'
$hasIco = New-MordorIcon -OutPath $dataIcoFile
if ($hasIco -and (Test-Path -LiteralPath $dataIcoFile)) {
    Copy-Item -LiteralPath $dataIcoFile -Destination $icoFile -Force
}

# Clear stale Edge --app favicon cache so the updated high-DPI taskbar icon loads immediately
$edgeDefaultDir = Join-Path (Join-Path $dataDir 'window-profile') 'Default'
foreach ($favCache in @('Favicons', 'Favicons-journal')) {
    $favPath = Join-Path $edgeDefaultDir $favCache
    if (Test-Path -LiteralPath $favPath) {
        Remove-Item -LiteralPath $favPath -Force -ErrorAction SilentlyContinue
    }
}

# Use a content-hashed .ico copy for Windows shortcuts so Explorer never serves a stale cached icon
$shortcutIcoFile = $icoFile
if ($hasIco -and (Test-Path -LiteralPath $icoFile)) {
    try {
        $icoHash = (Get-FileHash -LiteralPath $icoFile -Algorithm SHA256).Hash.Substring(0, 8).ToLowerInvariant()
        $hashedIco = Join-Path $destRoot ("mordor-$icoHash.ico")
        Get-ChildItem -LiteralPath $destRoot -Filter 'mordor-*.ico' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -ine $hashedIco } |
            Remove-Item -Force -ErrorAction SilentlyContinue
        Copy-Item -LiteralPath $icoFile -Destination $hashedIco -Force
        $shortcutIcoFile = $hashedIco
    } catch {
        $shortcutIcoFile = $icoFile
    }
}

$psExe = Join-Path $PSHome 'powershell.exe'
$launchPs1 = Join-Path $destScripts 'launch-mordor.ps1'
$uninstBat = Join-Path $destRoot 'Uninstall Mordor.bat'

$wsh = New-Object -ComObject WScript.Shell

function Set-MordorShortcut([string]$LnkPath, [string]$TargetExe, [string]$Arguments, [string]$WorkDir, [string]$Desc) {
    $parent = Split-Path -Path $LnkPath -Parent
    if ($parent -and (-not (Test-Path -LiteralPath $parent))) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $sc = $wsh.CreateShortcut($LnkPath)
    $sc.TargetPath = $TargetExe
    $sc.Arguments = $Arguments
    $sc.WorkingDirectory = $WorkDir
    $sc.WindowStyle = 7  # Minimized console flash while launching hidden PS
    $sc.Description = $Desc
    if ($hasIco -and (Test-Path -LiteralPath $shortcutIcoFile)) {
        $sc.IconLocation = "$shortcutIcoFile,0"
    }
    $sc.Save()
}

$launchArgs = '-NoLogo -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $launchPs1 + '"'

# Start Menu shortcuts
$startMenuDir = Join-Path ([Environment]::GetFolderPath('Programs')) 'Mordor'
Set-MordorShortcut -LnkPath (Join-Path $startMenuDir 'Mordor.lnk') `
    -TargetExe $psExe -Arguments $launchArgs -WorkDir $destRoot `
    -Desc 'Mordor - Palantir Foundry API Wrapper'

if (Test-Path -LiteralPath $uninstBat) {
    Set-MordorShortcut -LnkPath (Join-Path $startMenuDir 'Uninstall Mordor.lnk') `
        -TargetExe $env:ComSpec -Arguments ('/c "' + $uninstBat + '"') -WorkDir $destRoot `
        -Desc 'Uninstall Mordor'
}

# Desktop shortcut (uses Environment::GetFolderPath so OneDrive-redirected Desktop works)
if (-not $NoDesktopShortcut) {
    $desktopDir = [Environment]::GetFolderPath('Desktop')
    if ($desktopDir -and (Test-Path -LiteralPath $desktopDir)) {
        Set-MordorShortcut -LnkPath (Join-Path $desktopDir 'Mordor.lnk') `
            -TargetExe $psExe -Arguments $launchArgs -WorkDir $destRoot `
            -Desc 'Mordor - Palantir Foundry API Wrapper'
    }
}

# Notify Windows Explorer to refresh shortcut icons immediately
try {
    if (-not ('MordorShellNotify' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MordorShellNotify {
    [DllImport("shell32.dll")]
    public static extern void SHChangeNotify(int wEventId, int uFlags, IntPtr dwItem1, IntPtr dwItem2);
}
'@ -ErrorAction Stop
    }
    [MordorShellNotify]::SHChangeNotify(0x08000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)
} catch { }

Write-Host '  [4/5] Starting local 127.0.0.1 relay & verifying health...' -ForegroundColor Gray
& $psExe -NoLogo -NoProfile -ExecutionPolicy Bypass -File $launchPs1 -RelayOnly | Out-Null
$port = Get-MordorPort
$health = Test-MordorRelay -Port $port
if (-not $health) {
    throw "Relay health check did not succeed on http://127.0.0.1:$port."
}

Write-Host "  [5/5] Verified Mordor relay on http://127.0.0.1:$port (PID $($health['pid']))." -ForegroundColor Green
Write-Host ''
Write-Host '  Installation complete!' -ForegroundColor Green
Write-Host "    Program Dir : $destRoot" -ForegroundColor Gray
Write-Host "    User Data   : $dataDir (DPAPI-sealed tokens preserved across updates)" -ForegroundColor Gray
Write-Host "    Local URL   : http://127.0.0.1:$port" -ForegroundColor Gray
Write-Host ''

if (-not $NoLaunch) {
    Write-Host '  Opening Mordor...' -ForegroundColor Cyan
    & $psExe -NoLogo -NoProfile -ExecutionPolicy Bypass -File $launchPs1
}
