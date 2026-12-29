# Mordor - Relay Supervisor & Desktop App Window Launcher
# Ensures this user's Mordor relay is healthy on 127.0.0.1, then opens the Edge --app shell

param(
    [switch]$RelayOnly,
    [int]$Port = 0
)

$ErrorActionPreference = 'Stop'
$commonPath = Join-Path $PSScriptRoot 'mordor-common.ps1'
if (-not (Test-Path -LiteralPath $commonPath)) {
    throw "Cannot find mordor-common.ps1 next to launcher ($commonPath)."
}
. $commonPath

if ($Port -le 0) { $Port = Get-MordorPort }
$rootDir = Split-Path -Path $PSScriptRoot -Parent
$appDir  = Join-Path $rootDir 'app'
$dataDir = Get-MordorDataDir
$relayScript = Join-Path $PSScriptRoot 'mordor-relay.ps1'

$health = Test-MordorRelay -Port $Port
if (-not $health) {
    $psExe = Join-Path $PSHome 'powershell.exe'
    $argList = @(
        '-NoLogo',
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle', 'Hidden',
        '-ExecutionPolicy', 'Bypass',
        '-File', ('"' + $relayScript + '"'),
        '-Port', $Port,
        '-AppDir', ('"' + $appDir + '"'),
        '-DataDir', ('"' + $dataDir + '"')
    ) -join ' '

    Start-Process -WindowStyle Hidden -FilePath $psExe -ArgumentList $argList | Out-Null

    $deadline = [DateTime]::UtcNow.AddSeconds(10)
    while ([DateTime]::UtcNow -lt $deadline) {
        Start-Sleep -Milliseconds 250
        $health = Test-MordorRelay -Port $Port
        if ($health) { break }
    }
    if (-not $health) {
        throw "Mordor local relay failed to respond on http://127.0.0.1:$Port within 10 seconds."
    }
}

if ($RelayOnly) {
    Write-Output "Mordor relay online at http://127.0.0.1:$Port (PID $($health['pid']))."
    exit 0
}

$url = "http://127.0.0.1:$Port"

# Prefer Microsoft Edge --app mode for a clean standalone desktop app window (like WebView2)
$edgeCandidates = @(
    (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
    (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe')
)
$edgeExe = $null
foreach ($cand in $edgeCandidates) {
    if ($cand -and (Test-Path -LiteralPath $cand)) {
        $edgeExe = $cand
        break
    }
}

if ($edgeExe) {
    $winProfile = Join-Path $dataDir 'window-profile'
    if (-not (Test-Path -LiteralPath $winProfile)) {
        New-Item -ItemType Directory -Path $winProfile -Force | Out-Null
    }
    $edgeArgs = @(
        ("--app=$url"),
        ('--user-data-dir="' + $winProfile + '"'),
        '--window-size=1360,860',
        '--no-first-run',
        '--no-default-browser-check'
    ) -join ' '
    Start-Process -FilePath $edgeExe -ArgumentList $edgeArgs | Out-Null
} else {
    Start-Process $url | Out-Null
}
