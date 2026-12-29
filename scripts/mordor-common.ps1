# Mordor - Shared Runtime, Security (DPAPI), and Installer Utilities
# Compatible with Windows PowerShell 5.1 (Zero external dependencies)

$script:MordorVersion = '1.3.0'
$script:MordorDefaultPort = 7788

# Ensure built-in Windows PowerShell 5.1 modules resolve cleanly even if launched from PS7
function Repair-MordorModulePath {
    $sysMod = Join-Path $PSHome 'Modules'
    $parts = @($env:PSModulePath -split ';' | Where-Object { $_ -and ($_ -notmatch 'powershell[\\/]7') })
    if ($parts -notcontains $sysMod) {
        $parts = @($sysMod) + $parts
    }
    $env:PSModulePath = ($parts -join ';')
}
Repair-MordorModulePath

try { [void][Reflection.Assembly]::LoadWithPartialName('System.Security') } catch { }
try { [void][Reflection.Assembly]::LoadWithPartialName('System.Web.Extensions') } catch { }
try { [void][Reflection.Assembly]::LoadWithPartialName('System.Net.Http') } catch { }
if (-not ('System.Security.Cryptography.ProtectedData' -as [type])) {
    Add-Type -AssemblyName System.Security -ErrorAction SilentlyContinue
}
if (-not ('System.Web.Script.Serialization.JavaScriptSerializer' -as [type])) {
    Add-Type -AssemblyName System.Web.Extensions -ErrorAction SilentlyContinue
}
if (-not ('System.Net.Http.HttpClient' -as [type])) {
    Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue
}

# Enable TLS 1.2 + TLS 1.3 (where OS supports 12288) and high-concurrency connection pooling
$ProgressPreference = 'SilentlyContinue'
try {
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12 -bor 12288
} catch {
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
}
try {
    if ([System.Net.ServicePointManager]::DefaultConnectionLimit -lt 64) {
        [System.Net.ServicePointManager]::DefaultConnectionLimit = 64
    }
    [System.Net.ServicePointManager]::Expect100Continue = $false
    [System.Net.ServicePointManager]::UseNagleAlgorithm = $false
} catch { }

function Get-MordorInstallDir {
    return (Join-Path $env:LOCALAPPDATA 'Mordor')
}

function Get-MordorDataDir {
    $dir = Join-Path (Get-MordorInstallDir) 'data'
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return $dir
}

function Get-MordorUtf8NoBom {
    return (New-Object System.Text.UTF8Encoding($false))
}

function Read-MordorText([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    return [System.IO.File]::ReadAllText($Path, (Get-MordorUtf8NoBom))
}

function Write-MordorText([string]$Path, [string]$Content) {
    if ([string]::IsNullOrWhiteSpace($Path)) {
        throw 'Write-MordorText requires a non-empty Path.'
    }
    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $parent = Split-Path -Path $fullPath -Parent
    if ($parent -and (-not (Test-Path -LiteralPath $parent))) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $tmp = $fullPath + '.tmp.' + [Guid]::NewGuid().ToString('N').Substring(0, 8)
    [System.IO.File]::WriteAllText($tmp, $Content, (Get-MordorUtf8NoBom))
    try {
        if (Test-Path -LiteralPath $fullPath) {
            [System.IO.File]::Replace($tmp, $fullPath, [NullString]::Value)
        } else {
            [System.IO.File]::Move($tmp, $fullPath)
        }
    } catch {
        if (Test-Path -LiteralPath $tmp) {
            Copy-Item -LiteralPath $tmp -Destination $fullPath -Force
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        } else {
            throw
        }
    }
}

function Get-MordorSerializer {
    if (-not $script:MordorJsonSer) {
        $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
        $ser.MaxJsonLength = 33554432
        $ser.RecursionLimit = 128
        $script:MordorJsonSer = $ser
    }
    return $script:MordorJsonSer
}

function ConvertTo-MordorHashtable($Obj) {
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Collections.IDictionary]) {
        $ht = @{}
        foreach ($k in $Obj.Keys) {
            $ht[[string]$k] = ConvertTo-MordorHashtable $Obj[$k]
        }
        return $ht
    }
    if (($Obj -is [System.Collections.IEnumerable]) -and -not ($Obj -is [string])) {
        $list = New-Object System.Collections.ArrayList
        foreach ($item in $Obj) {
            [void]$list.Add((ConvertTo-MordorHashtable $item))
        }
        return ,[object[]]$list.ToArray()
    }
    return $Obj
}

function ConvertFrom-MordorJson([string]$Json) {
    if ([string]::IsNullOrWhiteSpace($Json)) { return $null }
    return (ConvertTo-MordorHashtable ((Get-MordorSerializer).DeserializeObject($Json)))
}

function ConvertTo-MordorJson($InputObject) {
    if ($null -eq $InputObject) { return 'null' }
    return (ConvertTo-Json -InputObject $InputObject -Depth 24 -Compress)
}

# Windows DPAPI CurrentUser secret protection (token never rests in plaintext)
function Get-MordorEntropy {
    return [System.Text.Encoding]::UTF8.GetBytes('Mordor::PalantirFoundry::DPAPI::v1')
}

function Protect-MordorSecret([string]$PlainText) {
    if ([string]::IsNullOrEmpty($PlainText)) { return '' }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($PlainText)
    try {
        $cipher = [System.Security.Cryptography.ProtectedData]::Protect(
            $bytes,
            (Get-MordorEntropy),
            [System.Security.Cryptography.DataProtectionScope]::CurrentUser
        )
        return ('dpapi:v1:' + [Convert]::ToBase64String($cipher))
    } finally {
        [Array]::Clear($bytes, 0, $bytes.Length)
    }
}

function Unprotect-MordorSecret([string]$Sealed) {
    if ([string]::IsNullOrEmpty($Sealed)) { return '' }
    if (-not $Sealed.StartsWith('dpapi:v1:')) { return '' }
    $b64 = $Sealed.Substring(9)
    $cipher = [Convert]::FromBase64String($b64)
    $plainBytes = [System.Security.Cryptography.ProtectedData]::Unprotect(
        $cipher,
        (Get-MordorEntropy),
        [System.Security.Cryptography.DataProtectionScope]::CurrentUser
    )
    try {
        return [System.Text.Encoding]::UTF8.GetString($plainBytes)
    } finally {
        [Array]::Clear($plainBytes, 0, $plainBytes.Length)
    }
}

function Get-MordorTokenHint([string]$PlainToken) {
    if ([string]::IsNullOrWhiteSpace($PlainToken)) { return '' }
    $t = $PlainToken.Trim()
    if ($t.Length -le 10) { return '********' }
    return ($t.Substring(0, 4) + '****' + $t.Substring($t.Length - 4))
}

# Normalize user-supplied Palantir Foundry URL to https://host(:port)
function Resolve-MordorBaseUrl([string]$RawUrl) {
    if ([string]::IsNullOrWhiteSpace($RawUrl)) {
        throw 'Palantir instance URL is required.'
    }
    $trimmed = $RawUrl.Trim()
    if ($trimmed -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') {
        $trimmed = 'https://' + $trimmed
    }
    $uri = $null
    if (-not [System.Uri]::TryCreate($trimmed, [System.UriKind]::Absolute, [ref]$uri)) {
        throw "Invalid Palantir instance URL: $RawUrl"
    }
    $scheme = $uri.Scheme.ToLowerInvariant()
    $hostName = $uri.Host.ToLowerInvariant()
    $isLocal = ($hostName -eq 'localhost' -or $hostName -eq '127.0.0.1')
    if ($scheme -ne 'https' -and (-not ($scheme -eq 'http' -and $isLocal))) {
        throw 'Palantir instance URL must use HTTPS (HTTP is only allowed for localhost testing).'
    }
    if ($hostName.StartsWith('169.254.') -or $hostName -eq '0.0.0.0') {
        throw "Disallowed target host: $hostName"
    }
    $authority = $uri.GetLeftPart([System.UriPartial]::Authority)
    # Preserve optional reverse-proxy subpath ONLY if user explicitly configured one other than /api or /workspace
    $path = $uri.AbsolutePath.TrimEnd('/')
    if ($path -match '^/(api(/v[12].*)?|workspace(/.*)?|multipass(/.*)?)$') {
        $path = ''
    }
    return ($authority + $path)
}

function Get-MordorPort {
    if ($env:MORDOR_PORT -and ($env:MORDOR_PORT -match '^\d+$')) {
        $p = [int]$env:MORDOR_PORT
        if ($p -ge 1024 -and $p -le 65535) { return $p }
    }
    $settingsFile = Join-Path (Get-MordorDataDir) 'settings.json'
    if (Test-Path -LiteralPath $settingsFile) {
        try {
            $cfg = ConvertFrom-MordorJson (Read-MordorText $settingsFile)
            if ($cfg -and $cfg.ContainsKey('port')) {
                $p = [int]$cfg['port']
                if ($p -ge 1024 -and $p -le 65535) { return $p }
            }
        } catch { }
    }
    return $script:MordorDefaultPort
}

# Verify that OUR Mordor relay for THIS Windows user is answering on 127.0.0.1
function Test-MordorRelay([int]$Port = 0) {
    if ($Port -le 0) { $Port = Get-MordorPort }
    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.UseProxy = $false
    $client = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromMilliseconds(1200)
    try {
        $resp = $client.GetAsync("http://127.0.0.1:$Port/api/health").GetAwaiter().GetResult()
        if (-not $resp.IsSuccessStatusCode) { return $null }
        $body = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $obj = ConvertFrom-MordorJson $body
        if ($obj -and $obj['service'] -eq 'mordor-relay' -and $obj['user'] -ieq $env:USERNAME) {
            return $obj
        }
        return $null
    } catch {
        return $null
    } finally {
        $client.Dispose()
        $handler.Dispose()
    }
}

function Stop-MordorRelay([int]$Port = 0) {
    if ($Port -le 0) { $Port = Get-MordorPort }
    # First request graceful loopback shutdown if relay is answering
    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.UseProxy = $false
    $client = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromMilliseconds(1500)
    try {
        $msg = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Post, "http://127.0.0.1:$Port/api/shutdown")
        $msg.Headers.Add('X-Mordor-Client', '1')
        $msg.Headers.Add('Origin', "http://127.0.0.1:$Port")
        [void]$client.SendAsync($msg).GetAwaiter().GetResult()
        Start-Sleep -Milliseconds 300
    } catch { } finally {
        $client.Dispose()
        $handler.Dispose()
    }

    # Also stop any stray PowerShell/wscript process running mordor-relay.ps1
    try {
        $procs = Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='wscript.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -and ($_.CommandLine -match 'mordor-relay\.ps1|mordor-host\.vbs') }
        foreach ($p in $procs) {
            if ($p.ProcessId -ne $PID) {
                try { Stop-Process -Id $p.ProcessId -Force -Confirm:$false -ErrorAction SilentlyContinue } catch { }
            }
        }
    } catch { }
}

function New-MordorIconBitmap([int]$Size) {
    # Exact power-of-two supersampling pyramid (8x for <=64px, 4x for <=256px, 2x for 512px)
    # Eliminates GDI+ low-res stair-stepping and single-pass bicubic aliasing on taskbar icons
    $factor = 2
    if ($Size -le 64) { $factor = 8 }
    elseif ($Size -le 256) { $factor = 4 }
    $hiSize = $Size * $factor

    $hi = New-Object System.Drawing.Bitmap($hiSize, $hiSize, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($hi)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.Clear([System.Drawing.Color]::Transparent)

        # Subtle optical compensation at small taskbar sizes (16-48px) so strokes stay solid and crisp
        $padUnits = 4.0
        $glyphScale = 1.0
        $ringStrokeUnits = 13.0
        $chevExpand = 0.0
        if ($Size -le 20) {
            $padUnits = 2.0; $glyphScale = 1.09; $ringStrokeUnits = 15.8; $chevExpand = 0.8
        } elseif ($Size -le 24) {
            $padUnits = 2.5; $glyphScale = 1.07; $ringStrokeUnits = 15.2; $chevExpand = 0.8
        } elseif ($Size -le 32) {
            $padUnits = 3.0; $glyphScale = 1.05; $ringStrokeUnits = 14.5; $chevExpand = 0.7
        } elseif ($Size -le 48) {
            $padUnits = 3.5; $glyphScale = 1.03; $ringStrokeUnits = 13.8; $chevExpand = 0.4
        }

        $s = [double]$hiSize / 224.0
        $pad = [single]($padUnits * $s)
        $box = [single]($hiSize - ($pad * 2.0))
        $radius = [single](50.0 * $s)
        $d = $radius * 2.0

        $path = New-Object System.Drawing.Drawing2D.GraphicsPath
        $path.AddArc($pad, $pad, $d, $d, 180, 90)
        $path.AddArc($pad + $box - $d, $pad, $d, $d, 270, 90)
        $path.AddArc($pad + $box - $d, $pad + $box - $d, $d, $d, 0, 90)
        $path.AddArc($pad, $pad + $box - $d, $d, $d, 90, 90)
        $path.CloseFigure()

        $bgRect = New-Object System.Drawing.RectangleF($pad, $pad, $box, $box)
        $bgBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
            $bgRect,
            [System.Drawing.Color]::FromArgb(255, 22, 25, 32),
            [System.Drawing.Color]::FromArgb(255, 11, 13, 17),
            90.0
        )
        $g.FillPath($bgBrush, $path)

        # Proportional inset border so anti-aliased edge stays sharp on both dark and light taskbars
        $borderW = [single]([Math]::Max(2.0 * $s, 1.0))
        $inPad = [single]($pad + ($borderW * 0.5))
        $inBox = [single]($hiSize - ($inPad * 2.0))
        $inRad = [single][Math]::Max(1.0, $radius - ($borderW * 0.5))
        $inD = $inRad * 2.0
        $borderPath = New-Object System.Drawing.Drawing2D.GraphicsPath
        $borderPath.AddArc($inPad, $inPad, $inD, $inD, 180, 90)
        $borderPath.AddArc($inPad + $inBox - $inD, $inPad, $inD, $inD, 270, 90)
        $borderPath.AddArc($inPad + $inBox - $inD, $inPad + $inBox - $inD, $inD, $inD, 0, 90)
        $borderPath.AddArc($inPad, $inPad + $inBox - $inD, $inD, $inD, 90, 90)
        $borderPath.CloseFigure()
        $borderPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(44, 255, 255, 255), $borderW)
        $g.DrawPath($borderPen, $borderPath)

        # Ring with outward-facing chevrons (scaled from app\logo.svg)
        $gs = $s * $glyphScale
        $cx = [double]$hiSize / 2.0
        $cy = [double]$hiSize / 2.0
        $rx = [single](34.9 * $gs)
        $ry = [single](36.0 * $gs)
        $ringW = [single]($ringStrokeUnits * $gs)
        $ringPen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, $ringW)
        $g.DrawEllipse($ringPen, [single]($cx - $rx), [single]($cy - $ry), [single]($rx * 2.0), [single]($ry * 2.0))

        $whiteBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
        $x0 = -67.8 - $chevExpand
        $x1 = -49.5 - ($chevExpand * 0.6)
        $x2 = -37.8 + ($chevExpand * 0.7)
        $x3 = -53.5 + $chevExpand
        $rawPts = @(
            @($x0,   0.0),
            @($x1, -44.3),
            @($x2, -38.0),
            @($x3,   0.0),
            @($x2,  38.0),
            @($x1,  44.3)
        )
        $leftPoly = New-Object 'System.Drawing.PointF[]' 6
        $rightPoly = New-Object 'System.Drawing.PointF[]' 6
        for ($i = 0; $i -lt 6; $i++) {
            $px = [double]$rawPts[$i][0]
            $py = [double]$rawPts[$i][1]
            $leftPoly[$i]  = New-Object System.Drawing.PointF([single]($cx + ($px - 4.0) * $gs), [single]($cy + $py * $gs))
            $rightPoly[$i] = New-Object System.Drawing.PointF([single]($cx + ((-$px) + 4.0) * $gs), [single]($cy + $py * $gs))
        }
        $g.FillPolygon($whiteBrush, $leftPoly)
        $g.FillPolygon($whiteBrush, $rightPoly)

        $whiteBrush.Dispose()
        $ringPen.Dispose()
        $borderPen.Dispose()
        $borderPath.Dispose()
        $bgBrush.Dispose()
        $path.Dispose()
    } finally {
        $g.Dispose()
    }

    # Exact 2:1 progressive pyramid downsampling with TileFlipXY to prevent edge ringing
    $curr = $hi
    while ($curr.Width -gt $Size) {
        $nextSz = [int]($curr.Width / 2)
        $next = New-Object System.Drawing.Bitmap($nextSz, $nextSz, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $dg = [System.Drawing.Graphics]::FromImage($next)
        $ia = New-Object System.Drawing.Imaging.ImageAttributes
        try {
            $ia.SetWrapMode([System.Drawing.Drawing2D.WrapMode]::TileFlipXY)
            $dg.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
            $dg.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
            $dg.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $dg.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
            $dg.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
            $destRect = New-Object System.Drawing.Rectangle(0, 0, $nextSz, $nextSz)
            $dg.DrawImage($curr, $destRect, 0, 0, $curr.Width, $curr.Height, [System.Drawing.GraphicsUnit]::Pixel, $ia)
        } finally {
            $ia.Dispose()
            $dg.Dispose()
        }
        $curr.Dispose()
        $curr = $next
    }
    return $curr
}

# Encode a 32-bit ARGB Bitmap as a standard ICO 32-bit BGRA DIB (XOR + 1-bit AND mask)
function ConvertTo-MordorIcoDibBytes([System.Drawing.Bitmap]$Bitmap) {
    $w = $Bitmap.Width
    $h = $Bitmap.Height
    $rect = New-Object System.Drawing.Rectangle(0, 0, $w, $h)
    $bmpData = $Bitmap.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try {
        $srcStride = $bmpData.Stride
        $raw = New-Object 'byte[]' ($srcStride * $h)
        [System.Runtime.InteropServices.Marshal]::Copy($bmpData.Scan0, $raw, 0, $raw.Length)
    } finally {
        $Bitmap.UnlockBits($bmpData)
    }

    $xorStride = $w * 4
    $andStride = [int]([Math]::Ceiling($w / 32.0)) * 4
    $xorSize = $xorStride * $h
    $andSize = $andStride * $h

    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    try {
        # BITMAPINFOHEADER (40 bytes)
        $bw.Write([uint32]40)
        $bw.Write([int32]$w)
        $bw.Write([int32]($h * 2))
        $bw.Write([uint16]1)
        $bw.Write([uint16]32)
        $bw.Write([uint32]0)
        $bw.Write([uint32]($xorSize + $andSize))
        $bw.Write([int32]0)
        $bw.Write([int32]0)
        $bw.Write([uint32]0)
        $bw.Write([uint32]0)

        # Bottom-up 32-bit BGRA XOR mask
        $xorBytes = New-Object 'byte[]' $xorSize
        for ($y = 0; $y -lt $h; $y++) {
            $srcRow = ($h - 1 - $y) * $srcStride
            $dstRow = $y * $xorStride
            [Array]::Copy($raw, $srcRow, $xorBytes, $dstRow, $xorStride)
        }
        $bw.Write($xorBytes)

        # Bottom-up 1-bit AND mask (1 = fully transparent pixel)
        $andBytes = New-Object 'byte[]' $andSize
        for ($y = 0; $y -lt $h; $y++) {
            $srcRow = ($h - 1 - $y) * $srcStride
            $dstRow = $y * $andStride
            for ($x = 0; $x -lt $w; $x++) {
                $alpha = $raw[$srcRow + ($x * 4) + 3]
                if ($alpha -eq 0) {
                    $byteIdx = $dstRow + [int][Math]::Floor($x / 8.0)
                    $bitMask = [byte](128 -shr ($x % 8))
                    $andBytes[$byteIdx] = [byte]($andBytes[$byteIdx] -bor $bitMask)
                }
            }
        }
        $bw.Write($andBytes)
        $bw.Flush()
        return $ms.ToArray()
    } finally {
        $bw.Dispose()
        $ms.Dispose()
    }
}

# Generate a full-DPI Windows .ico (16/20/24/32/40/48/64/96/128 DIB + 256 PNG) plus exact taskbar & PWA PNGs
function New-MordorIcon([string]$OutPath) {
    try {
        try { [void][Reflection.Assembly]::LoadWithPartialName('System.Drawing') } catch { }
        if (-not ('System.Drawing.Bitmap' -as [type])) {
            Add-Type -AssemblyName System.Drawing -ErrorAction Stop
        }
        $parent = Split-Path -Path $OutPath -Parent
        if ($parent -and (-not (Test-Path -LiteralPath $parent))) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }

        $icoSizes = @(16, 20, 24, 32, 40, 48, 64, 96, 128, 256)
        $pngCacheSizes = @(16, 24, 32, 48, 64, 128, 192, 256, 512)
        $icoEntries = New-Object System.Collections.ArrayList

        foreach ($sz in $icoSizes) {
            $b = New-MordorIconBitmap -Size $sz
            try {
                if ($sz -ge 256) {
                    $ms = New-Object System.IO.MemoryStream
                    try {
                        $b.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
                        [void]$icoEntries.Add(@{ size = $sz; bytes = $ms.ToArray() })
                    } finally {
                        $ms.Dispose()
                    }
                } else {
                    $dibBytes = ConvertTo-MordorIcoDibBytes -Bitmap $b
                    [void]$icoEntries.Add(@{ size = $sz; bytes = $dibBytes })
                }

                if ($parent -and ($pngCacheSizes -contains $sz)) {
                    $pngPath = Join-Path $parent ("icon-$sz.png")
                    $b.Save($pngPath, [System.Drawing.Imaging.ImageFormat]::Png)
                }
            } finally {
                $b.Dispose()
            }
        }

        $icoStream = New-Object System.IO.MemoryStream
        $bw = New-Object System.IO.BinaryWriter($icoStream)
        try {
            $count = [uint16]$icoEntries.Count
            $bw.Write([uint16]0)
            $bw.Write([uint16]1)
            $bw.Write($count)

            $offset = [uint32](6 + (16 * $icoEntries.Count))
            foreach ($entry in $icoEntries) {
                $szByte = $(if ($entry.size -ge 256) { [byte]0 } else { [byte]$entry.size })
                $len = [uint32]$entry.bytes.Length
                $bw.Write($szByte)
                $bw.Write($szByte)
                $bw.Write([byte]0)
                $bw.Write([byte]0)
                $bw.Write([uint16]1)
                $bw.Write([uint16]32)
                $bw.Write($len)
                $bw.Write($offset)
                $offset += $len
            }
            foreach ($entry in $icoEntries) {
                $bw.Write([byte[]]$entry.bytes)
            }
            $bw.Flush()
            [System.IO.File]::WriteAllBytes($OutPath, $icoStream.ToArray())
        } finally {
            $bw.Dispose()
            $icoStream.Dispose()
        }

        if ($parent) {
            foreach ($pngSz in @(192, 512)) {
                $pb = New-MordorIconBitmap -Size $pngSz
                try {
                    $pngPath = Join-Path $parent ("icon-$pngSz.png")
                    $pb.Save($pngPath, [System.Drawing.Imaging.ImageFormat]::Png)
                } finally {
                    $pb.Dispose()
                }
            }
        }
        return $true
    } catch {
        return $false
    }
}
