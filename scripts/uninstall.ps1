# Mordor - Clean User-Space Uninstaller
# Stops relay, removes shortcuts & program files; preserves data/ unless -WipeSettings

param(
    [switch]$WipeSettings
)

$ErrorActionPreference = 'Stop'
$commonPath = Join-Path $PSScriptRoot 'mordor-common.ps1'
if (Test-Path -LiteralPath $commonPath) {
    . $commonPath
    Stop-MordorRelay
}

$destRoot = Join-Path $env:LOCALAPPDATA 'Mordor'
$desktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Mordor.lnk'
$startMenuDir = Join-Path ([Environment]::GetFolderPath('Programs')) 'Mordor'

if (Test-Path -LiteralPath $desktopLnk) {
    Remove-Item -LiteralPath $desktopLnk -Force -ErrorAction SilentlyContinue
}
if (Test-Path -LiteralPath $startMenuDir) {
    Remove-Item -LiteralPath $startMenuDir -Recurse -Force -ErrorAction SilentlyContinue
}

if (Test-Path -LiteralPath $destRoot) {
    if ($WipeSettings) {
        Remove-Item -LiteralPath $destRoot -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host '  Removed Mordor program files AND all saved DPAPI profiles/chats.' -ForegroundColor Yellow
    } else {
        foreach ($sub in @('app', 'scripts', 'mordor.ico', 'Install Mordor.bat', 'Start Mordor.bat', 'Uninstall Mordor.bat', 'INSTALL GUIDE.txt', 'README.md')) {
            $itemPath = Join-Path $destRoot $sub
            if (Test-Path -LiteralPath $itemPath) {
                Remove-Item -LiteralPath $itemPath -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        $winProf = Join-Path (Join-Path $destRoot 'data') 'window-profile'
        if (Test-Path -LiteralPath $winProf) {
            Remove-Item -LiteralPath $winProf -Recurse -Force -ErrorAction SilentlyContinue
        }
        Write-Host "  Removed Mordor program files & shortcuts (preserved saved profiles in $destRoot\data)." -ForegroundColor Green
    }
}
