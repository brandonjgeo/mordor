# Mordor - Local Workspace, Document Parser, Token Telemetry & Web Search Module (PS 5.1)
# Paired with scripts\mordor-llm.ps1 for dynamic Palantir Foundry model discovery & completions.

try { Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue } catch { }
try { Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue } catch { }
try { Add-Type -AssemblyName System.Web -ErrorAction SilentlyContinue } catch { }

$script:UsagePath = Join-Path $DataDir 'usage.json'
$script:ProcessUsage = @{
    startedAt        = [DateTime]::UtcNow.ToString('o')
    promptTokens     = [long]0
    completionTokens = [long]0
    totalTokens      = [long]0
    calls            = [int]0
}

function Estimate-MordorTokens([string]$Text) {
    if ([string]::IsNullOrEmpty($Text)) { return 0 }
    return [int][Math]::Max(1, [Math]::Ceiling($Text.Length / 4.0))
}

function Load-UsageEntries {
    $raw = Read-MordorText $script:UsagePath
    if (-not [string]::IsNullOrWhiteSpace($raw)) {
        try {
            $parsed = ConvertFrom-MordorJson $raw
            if ($parsed -and $parsed.ContainsKey('entries')) { return @($parsed['entries']) }
        } catch { }
    }
    return @()
}

function Record-MordorTokenUsage([string]$ProfileId, [string]$Model, [int]$PromptTokens, [int]$CompletionTokens, [int]$TotalTokens, [string]$Source = 'reported') {
    if ($TotalTokens -le 0) { $TotalTokens = [Math]::Max(0, $PromptTokens + $CompletionTokens) }
    $script:ProcessUsage.promptTokens     += [long]$PromptTokens
    $script:ProcessUsage.completionTokens += [long]$CompletionTokens
    $script:ProcessUsage.totalTokens      += [long]$TotalTokens
    $script:ProcessUsage.calls            += 1

    $cutoff = [DateTime]::UtcNow.AddDays(-30)
    $kept = New-Object System.Collections.ArrayList
    foreach ($e in (Load-UsageEntries)) {
        if (-not $e) { continue }
        $dt = [DateTime]::MinValue
        if ([DateTime]::TryParse([string]$e['ts'], [ref]$dt)) {
            if ($dt.ToUniversalTime() -ge $cutoff) { [void]$kept.Add($e) }
        }
    }
    [void]$kept.Add(@{
        ts               = [DateTime]::UtcNow.ToString('o')
        profileId        = $ProfileId
        model            = $Model
        promptTokens     = $PromptTokens
        completionTokens = $CompletionTokens
        totalTokens      = $TotalTokens
        source           = $Source
    })
    while ($kept.Count -gt 2500) { $kept.RemoveAt(0) }
    Write-MordorText -Path $script:UsagePath -Content (ConvertTo-MordorJson @{ version = 1; entries = [object[]]$kept.ToArray() })
    return (Get-MordorUsageSummary -ProfileId $ProfileId)
}

function Get-MordorUsageSummary([string]$ProfileId = '') {
    $cutoff = [DateTime]::UtcNow.AddDays(-30)
    $rollTotal = [long]0; $rollPrompt = [long]0; $rollComp = [long]0; $rollCalls = [int]0; $profTotal = [long]0
    foreach ($e in (Load-UsageEntries)) {
        if (-not $e) { continue }
        $dt = [DateTime]::MinValue
        if ([DateTime]::TryParse([string]$e['ts'], [ref]$dt) -and ($dt.ToUniversalTime() -lt $cutoff)) { continue }
        $t = [long]$e['totalTokens']
        $rollTotal  += $t
        $rollPrompt += [long]$e['promptTokens']
        $rollComp   += [long]$e['completionTokens']
        $rollCalls  += 1
        if ($ProfileId -and ([string]$e['profileId'] -eq $ProfileId)) { $profTotal += $t }
    }
    return @{
        sessionTokens     = [long]$script:ProcessUsage.totalTokens
        processTokens     = [long]$script:ProcessUsage.totalTokens
        processPrompt     = [long]$script:ProcessUsage.promptTokens
        processCompletion = [long]$script:ProcessUsage.completionTokens
        processCalls      = [int]$script:ProcessUsage.calls
        rolling30dTokens  = $rollTotal
        rolling30dPrompt  = $rollPrompt
        rolling30dComp    = $rollComp
        rolling30dCalls   = $rollCalls
        profile30dTokens  = $profTotal
    }
}

# ---- Native Document Attachment Extractor (.docx, .xlsx, .pptx, .pdf, text/code) ----

function Convert-XmlToCleanText([string]$XmlContent, [string]$RowTag = 'w:p') {
    if ([string]::IsNullOrWhiteSpace($XmlContent)) { return '' }
    $withBreaks = [regex]::Replace($XmlContent, "</$RowTag>", "`n", 'IgnoreCase')
    $withTabs   = [regex]::Replace($withBreaks, '</(w:tc|c|a:p)>', "`t", 'IgnoreCase')
    $stripped   = [regex]::Replace($withTabs, '<[^>]+>', '')
    $decoded    = [System.Net.WebUtility]::HtmlDecode($stripped)
    $lines = @($decoded -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    return ($lines -join "`n")
}

function Extract-PdfBytesText([byte[]]$Bytes) {
    $sb = New-Object System.Text.StringBuilder
    $latin = [System.Text.Encoding]::GetEncoding('ISO-8859-1')
    $raw = $latin.GetString($Bytes)
    foreach ($m in [regex]::Matches($raw, 'stream\r?\n([\s\S]*?)\r?\nendstream')) {
        $chunk = $m.Groups[1].Value
        $decoded = $chunk
        try {
            $cBytes = $latin.GetBytes($chunk)
            if ($cBytes.Length -gt 2) {
                $ms = New-Object System.IO.MemoryStream($cBytes, 2, ($cBytes.Length - 2))
                $ds = New-Object System.IO.Compression.DeflateStream($ms, [System.IO.Compression.CompressionMode]::Decompress)
                $sr = New-Object System.IO.StreamReader($ds, $latin)
                $decomp = $sr.ReadToEnd()
                $sr.Dispose(); $ds.Dispose(); $ms.Dispose()
                if ($decomp) { $decoded = $decomp }
            }
        } catch { }
        foreach ($tm in [regex]::Matches($decoded, '\(([^()\\]*(?:\\.[^()\\]*)*)\)\s*Tj')) {
            $val = $tm.Groups[1].Value -replace '\\([()\\])', '$1' -replace '\\n', "`n" -replace '\\r', ' '
            if ($val.Trim()) { [void]$sb.Append($val + ' ') }
        }
        foreach ($arrM in [regex]::Matches($decoded, '\[([\s\S]*?)\]\s*TJ')) {
            foreach ($sub in [regex]::Matches($arrM.Groups[1].Value, '\(([^()\\]*(?:\\.[^()\\]*)*)\)')) {
                [void]$sb.Append(($sub.Groups[1].Value -replace '\\([()\\])', '$1'))
            }
            [void]$sb.Append(' ')
        }
        if ($sb.Length -gt 80000) { break }
    }
    $res = ($sb.ToString() -replace '\s+', ' ').Trim()
    if ($res.Length -lt 20) {
        $fallback = ([regex]::Matches($raw, '[A-Za-z0-9 ,.;:/_\-\(\)\[\]]{12,}') | Select-Object -First 400 | ForEach-Object { $_.Value }) -join "`n"
        if ($fallback) { return $fallback }
    }
    return $res
}

function Extract-MordorDocumentBytes([string]$FileName, [byte[]]$Bytes) {
    $ext = ([System.IO.Path]::GetExtension($FileName)).ToLowerInvariant()
    $text = ''
    if ($ext -in @('.docx', '.pptx', '.xlsx')) {
        $ms = New-Object System.IO.MemoryStream(,$Bytes)
        try {
            $zip = New-Object System.IO.Compression.ZipArchive($ms, [System.IO.Compression.ZipArchiveMode]::Read)
            $parts = New-Object System.Collections.ArrayList
            if ($ext -eq '.docx') {
                $entry = $zip.GetEntry('word/document.xml')
                if ($entry) {
                    $sr = New-Object System.IO.StreamReader($entry.Open(), [System.Text.Encoding]::UTF8)
                    $text = Convert-XmlToCleanText -XmlContent ($sr.ReadToEnd()) -RowTag 'w:p'
                    $sr.Dispose()
                }
            } elseif ($ext -eq '.pptx') {
                $slides = @($zip.Entries | Where-Object { $_.FullName -match '^ppt/slides/slide(\d+)\.xml$' } | Sort-Object { [int]([regex]::Match($_.FullName, 'slide(\d+)').Groups[1].Value) })
                foreach ($s in $slides) {
                    $sr = New-Object System.IO.StreamReader($s.Open(), [System.Text.Encoding]::UTF8)
                    $st = Convert-XmlToCleanText -XmlContent ($sr.ReadToEnd()) -RowTag 'a:p'
                    $sr.Dispose()
                    if ($st) { [void]$parts.Add("=== $($s.Name) ===`n$st") }
                }
                $text = $parts -join "`n`n"
            } elseif ($ext -eq '.xlsx') {
                $shared = @()
                $ssEntry = $zip.GetEntry('xl/sharedStrings.xml')
                if ($ssEntry) {
                    $sr = New-Object System.IO.StreamReader($ssEntry.Open(), [System.Text.Encoding]::UTF8)
                    $ssXml = $sr.ReadToEnd(); $sr.Dispose()
                    $shared = @([regex]::Matches($ssXml, '<si>([\s\S]*?)</si>') | ForEach-Object {
                        [System.Net.WebUtility]::HtmlDecode(([regex]::Replace($_.Groups[1].Value, '<[^>]+>', '')))
                    })
                }
                $sheets = @($zip.Entries | Where-Object { $_.FullName -match '^xl/worksheets/sheet(\d+)\.xml$' } | Sort-Object { [int]([regex]::Match($_.FullName, 'sheet(\d+)').Groups[1].Value) })
                foreach ($sh in $sheets) {
                    $sr = New-Object System.IO.StreamReader($sh.Open(), [System.Text.Encoding]::UTF8)
                    $shXml = $sr.ReadToEnd(); $sr.Dispose()
                    $rowsOut = New-Object System.Collections.ArrayList
                    foreach ($rm in [regex]::Matches($shXml, '<row[^>]*>([\s\S]*?)</row>')) {
                        $cells = New-Object System.Collections.ArrayList
                        foreach ($cm in [regex]::Matches($rm.Groups[1].Value, '<c([^>]*)>([\s\S]*?)</c>')) {
                            $attrs = $cm.Groups[1].Value; $inner = $cm.Groups[2].Value
                            $vm = [regex]::Match($inner, '<v>([\s\S]*?)</v>')
                            $val = $(if ($vm.Success) { $vm.Groups[1].Value } else { [regex]::Replace($inner, '<[^>]+>', '') })
                            if ($attrs -match 't="s"' -and ($val -match '^\d+$') -and ([int]$val -lt $shared.Count)) { $val = $shared[[int]$val] }
                            [void]$cells.Add([System.Net.WebUtility]::HtmlDecode($val.Trim()))
                        }
                        if ($cells.Count -gt 0) { [void]$rowsOut.Add(($cells -join "`t")) }
                        if ($rowsOut.Count -ge 400) { [void]$rowsOut.Add('... [sheet truncated at 400 rows]'); break }
                    }
                    [void]$parts.Add("=== $($sh.Name) ===`n$($rowsOut -join "`n")")
                }
                $text = $parts -join "`n`n"
            }
            $zip.Dispose()
        } finally { $ms.Dispose() }
    } elseif ($ext -eq '.pdf') {
        $text = Extract-PdfBytesText $Bytes
    } else {
        $text = [System.Text.Encoding]::UTF8.GetString($Bytes)
    }

    $truncated = $false
    if ($text.Length -gt 120000) {
        $text = $text.Substring(0, 120000) + "`n... [truncated at 120,000 characters]"
        $truncated = $true
    }
    $est = Estimate-MordorTokens $text
    return @{
        ok         = $true
        name       = $FileName
        ext        = $ext
        sizeBytes  = $Bytes.Length
        byteLength = $Bytes.Length
        chars      = $text.Length
        estTokens  = $est
        tokenEst   = $est
        truncated  = $truncated
        text       = $text
    }
}

# ---- Workspace Folder Picker (IFileOpenDialog via scripts\pick-folder.ps1) ----

function Invoke-MordorFolderPicker([string]$InitialPath = '') {
    $psExe = Join-Path $PSHome 'powershell.exe'
    if (-not (Test-Path -LiteralPath $psExe)) { $psExe = 'powershell.exe' }
    $pickerScript = Join-Path $PSScriptRoot 'pick-folder.ps1'
    if (-not (Test-Path -LiteralPath $pickerScript -PathType Leaf)) {
        throw "Folder picker script missing: $pickerScript"
    }

    $argList = '-NoLogo -NoProfile -ExecutionPolicy Bypass -Sta -WindowStyle Hidden -File "' + $pickerScript + '"'
    if ($InitialPath -and (Test-Path -LiteralPath $InitialPath -PathType Container)) {
        $argList += ' -InitialPath "' + ($InitialPath -replace '"', '\"') + '"'
    }

    $pinfo = New-Object System.Diagnostics.ProcessStartInfo
    $pinfo.FileName = $psExe
    $pinfo.Arguments = $argList
    $pinfo.UseShellExecute = $false
    $pinfo.CreateNoWindow = $true
    $pinfo.RedirectStandardOutput = $true
    $pinfo.RedirectStandardError = $true
    $pinfo.StandardOutputEncoding = [System.Text.Encoding]::UTF8

    $proc = [System.Diagnostics.Process]::Start($pinfo)
    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    if (-not $proc.WaitForExit(180000)) {
        try { $proc.Kill() } catch { }
        return ''
    }
    $out = $stdoutTask.GetAwaiter().GetResult()
    $err = $stderrTask.GetAwaiter().GetResult()
    if ($proc.ExitCode -ne 0 -and -not [string]::IsNullOrWhiteSpace($err)) {
        throw "Folder picker failed: $($err.Trim())"
    }
    if ($null -eq $out) { return '' }
    return $out.Trim()
}

function Resolve-WorkspaceSafePath([string]$RootFolder, [string]$RelativePath) {
    if ([string]::IsNullOrWhiteSpace($RootFolder) -or (-not (Test-Path -LiteralPath $RootFolder -PathType Container))) {
        throw 'No active workspace folder configured. Click Folder in the toolbar to select one.'
    }
    $rootFull = [System.IO.Path]::GetFullPath($RootFolder).TrimEnd('\')
    $rel = $(if ([string]::IsNullOrWhiteSpace($RelativePath)) { '.' } else { $RelativePath.Trim() })
    $combined = $(if ([System.IO.Path]::IsPathRooted($rel)) { [System.IO.Path]::GetFullPath($rel) } else { [System.IO.Path]::GetFullPath((Join-Path $rootFull $rel)) })
    if (($combined -ine $rootFull) -and (-not $combined.StartsWith($rootFull + '\', [System.StringComparison]::OrdinalIgnoreCase))) {
        throw "Access denied: path escapes active workspace folder ($rootFull)."
    }
    return @{ root = $rootFull; full = $combined }
}

function Invoke-MordorWorkspaceOp([string]$Op = '', $Body = $null, $Settings = $null) {
    $rootFolder = ''
    if ($Settings -and $Settings['workspaceFolder']) { $rootFolder = ([string]$Settings['workspaceFolder']).Trim() }
    if (-not $rootFolder -and $Body -and $Body['workspaceFolder']) { $rootFolder = ([string]$Body['workspaceFolder']).Trim() }

    $opName = $(if ($Op) { $Op } elseif ($Body -and $Body['op']) { [string]$Body['op'] } else { 'list' }).ToLowerInvariant()
    $rel = ''
    if ($Body) {
        if ($Body['path']) { $rel = [string]$Body['path'] }
        elseif ($Body['subpath']) { $rel = [string]$Body['subpath'] }
    }
    $resPath = Resolve-WorkspaceSafePath -RootFolder $rootFolder -RelativePath $rel
    $full = $resPath.full; $root = $resPath.root

    if ($opName -eq 'list') {
        if (-not (Test-Path -LiteralPath $full -PathType Container)) { throw "Directory not found: $rel" }
        $items = @(Get-ChildItem -LiteralPath $full -Force -ErrorAction SilentlyContinue | Select-Object -First 250 | ForEach-Object {
            $relItem = $_.FullName.Substring($root.Length).TrimStart('\')
            @{ name = $_.Name; path = $relItem; isDir = $_.PSIsContainer; size = $(if ($_.PSIsContainer) { 0 } else { $_.Length }); modified = $_.LastWriteTimeUtc.ToString('o') }
        })
        return @{ ok = $true; op = 'list'; root = $root; path = $rel; count = $items.Count; items = [object[]]$items }
    }
    if ($opName -eq 'read') {
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "File not found: $rel" }
        $ext = [System.IO.Path]::GetExtension($full).ToLowerInvariant()
        if ($ext -in @('.docx', '.xlsx', '.pptx', '.pdf')) {
            $parsed = Parse-MordorDocumentBytes -FileName ([System.IO.Path]::GetFileName($full)) -Bytes ([System.IO.File]::ReadAllBytes($full))
            return @{ ok = $true; op = 'read'; path = $rel; kind = $parsed.kind; content = $parsed.text; text = $parsed.text; truncated = $parsed.truncated; tokenEst = $parsed.tokenEst }
        }
        $txt = [System.IO.File]::ReadAllText($full, [System.Text.Encoding]::UTF8)
        $trunc = $false
        if ($txt.Length -gt 80000) { $txt = $txt.Substring(0, 80000); $trunc = $true }
        return @{ ok = $true; op = 'read'; path = $rel; kind = 'text'; content = $txt; text = $txt; truncated = $trunc; tokenEst = (Estimate-MordorTokens $txt) }
    }
    if ($opName -eq 'search') {
        $q = ([string]$Body['query']).Trim()
        if (-not $q) { throw 'Search query is required.' }
        $hits = New-Object System.Collections.ArrayList
        $files = @(Get-ChildItem -LiteralPath $full -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 400)
        foreach ($f in $files) {
            if ($hits.Count -ge 60) { break }
            $relF = $f.FullName.Substring($root.Length).TrimStart('\')
            if ($f.Name.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                [void]$hits.Add(@{ path = $relF; line = 0; snippet = "[filename match] $($f.Name)" })
            }
            if ($f.Length -le 512000) {
                $ext = $f.Extension.ToLowerInvariant()
                if ($ext -notin @('.png','.jpg','.jpeg','.gif','.ico','.zip','.exe','.dll','.pdf','.docx','.xlsx','.pptx')) {
                    try {
                        $lnNo = 0
                        foreach ($ln in [System.IO.File]::ReadLines($f.FullName)) {
                            $lnNo++
                            if ($ln.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                                $sn = $ln.Trim()
                                if ($sn.Length -gt 180) { $sn = $sn.Substring(0, 180) + '...' }
                                [void]$hits.Add(@{ path = $relF; line = $lnNo; snippet = $sn })
                                if ($hits.Count -ge 60) { break }
                            }
                        }
                    } catch { }
                }
            }
        }
        return @{ ok = $true; op = 'search'; query = $q; count = $hits.Count; matches = [object[]]$hits.ToArray() }
    }
    if ($opName -eq 'write') {
        if ([string]::IsNullOrWhiteSpace($rel)) { throw 'Target relative path is required.' }
        $parent = Split-Path -Path $full -Parent
        if ($parent -and (-not (Test-Path -LiteralPath $parent))) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        $content = [string]$Body['content']
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($full, $content, $utf8)
        return @{ ok = $true; op = 'write'; path = $rel; bytes = $utf8.GetByteCount($content) }
    }
    throw "Unsupported workspace operation: $opName"
}
function Unwrap-DuckDuckGoUrl([string]$Href) {
    $u = [System.Net.WebUtility]::HtmlDecode($Href)
    if ($u -match 'uddg=([^&]+)') { $u = [Uri]::UnescapeDataString($Matches[1]) }
    if ($u.StartsWith('//')) { $u = 'https:' + $u }
    return $u
}

function Invoke-MordorWebSearch([string]$Query, [int]$MaxResults = 6, [string]$ProxyMode = 'system', [string]$CustomProxy = '') {
    if ([string]::IsNullOrWhiteSpace($Query)) { throw 'Search query is required.' }
    $MaxResults = [Math]::Max(1, [Math]::Min(12, $MaxResults))
    $client = Get-MordorHttpClient -ProxyMode $ProxyMode -CustomProxy $CustomProxy
    $results = New-Object System.Collections.ArrayList

    $endpoints = @(
        "https://html.duckduckgo.com/html/?q=$([Uri]::EscapeDataString($Query))",
        "https://lite.duckduckgo.com/lite/?q=$([Uri]::EscapeDataString($Query))"
    )
    foreach ($u in $endpoints) {
        if ($results.Count -gt 0) { break }
        try {
            $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, $u)
            $req.Headers.TryAddWithoutValidation('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0') | Out-Null
            $req.Headers.TryAddWithoutValidation('Accept-Language', 'en-US,en;q=0.9') | Out-Null
            $resp = $client.SendAsync($req).GetAwaiter().GetResult()
            $html = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            $resp.Dispose(); $req.Dispose()

            $links = [regex]::Matches($html, '<a[^>]*class="[^"]*(?:result__a|result-link)[^"]*"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>', 'IgnoreCase')
            $snips = [regex]::Matches($html, '<(?:a|div|td)[^>]*class="[^"]*(?:result__snippet|result-snippet)[^"]*"[^>]*>([\s\S]*?)</(?:a|div|td)>', 'IgnoreCase')
            for ($i = 0; $i -lt [Math]::Min($links.Count, $MaxResults); $i++) {
                $href = Unwrap-DuckDuckGoUrl $links[$i].Groups[1].Value
                $title = [System.Net.WebUtility]::HtmlDecode(([regex]::Replace($links[$i].Groups[2].Value, '<[^>]+>', ''))).Trim()
                $snip = ''
                if ($i -lt $snips.Count) {
                    $snip = [System.Net.WebUtility]::HtmlDecode(([regex]::Replace($snips[$i].Groups[1].Value, '<[^>]+>', ''))).Trim()
                }
                if ($title -and $href -match '^https?://') {
                    [void]$results.Add(@{ title = $title; url = $href; snippet = $snip })
                }
            }
        } catch { }
    }
    return @{ ok = $true; query = $Query; count = $results.Count; results = [object[]]$results.ToArray() }
}

function Invoke-MordorWebFetch([string]$Url, [string]$ProxyMode = 'system', [string]$CustomProxy = '') {
    if ($Url -notmatch '^https?://') { throw 'Web fetch supports http:// or https:// URLs only.' }
    $client = Get-MordorHttpClient -ProxyMode $ProxyMode -CustomProxy $CustomProxy
    $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, $Url)
    $req.Headers.TryAddWithoutValidation('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36') | Out-Null
    $resp = $client.SendAsync($req).GetAwaiter().GetResult()
    try {
        $code = [int]$resp.StatusCode
        $raw = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $clean = [regex]::Replace($raw, '<(script|style|noscript)[^>]*>[\s\S]*?</\1>', ' ', 'IgnoreCase')
        $clean = [System.Net.WebUtility]::HtmlDecode(([regex]::Replace($clean, '<[^>]+>', ' ')))
        $clean = ($clean -replace '\s+', ' ').Trim()
        if ($clean.Length -gt 24000) { $clean = $clean.Substring(0, 24000) + '... [truncated]' }
        return @{ ok = ($code -ge 200 -and $code -lt 400); status = $code; url = $Url; text = $clean; estTokens = (Estimate-MordorTokens $clean) }
    } finally { $resp.Dispose(); $req.Dispose() }
}

# ---- Shared Authorized Palantir Connection Resolver ----

function Resolve-ActivePalantirConnection([string]$ProfileId = '') {
    $store = Load-ProfilesStore
    $pidUse = $(if ($ProfileId) { $ProfileId } else { [string]$store.activeProfileId })
    $prof = $null
    foreach ($p in @($store.profiles)) {
        if ($p -and ([string]$p['id'] -eq $pidUse)) { $prof = $p; break }
    }
    if (-not $prof) { throw 'No active Palantir Foundry connection configured. Click the bottom-left connection card to add your URL and Bearer token.' }
    $token = Unprotect-MordorSecret ([string]$prof['tokenDpapi'])
    if ([string]::IsNullOrWhiteSpace($token)) { throw "Connection '$($prof['name'])' has no saved Bearer token." }
    $settings = Load-SettingsStore
    $proxyMode = $(if ($prof['proxyMode']) { [string]$prof['proxyMode'] } else { [string]$settings['defaultProxyMode'] })
    $customProxy = $(if ($prof['customProxy']) { [string]$prof['customProxy'] } else { [string]$settings['customProxy'] })
    $client = Get-MordorHttpClient -ProxyMode $proxyMode -CustomProxy $customProxy
    return @{ profile = $prof; token = $token; client = $client; baseUrl = ([string]$prof['baseUrl']).TrimEnd('/') }
}

function Send-AuthorizedJsonRequest($Client, [string]$Method, [string]$Url, [string]$Token, $PayloadObj = $null) {
    $req = New-Object System.Net.Http.HttpRequestMessage((New-Object System.Net.Http.HttpMethod($Method)), $Url)
    $req.Headers.TryAddWithoutValidation('Authorization', "Bearer $Token") | Out-Null
    $req.Headers.TryAddWithoutValidation('Accept', 'application/json') | Out-Null
    if ($null -ne $PayloadObj) {
        $json = ConvertTo-MordorJson $PayloadObj
        $req.Content = New-Object System.Net.Http.StringContent($json, [System.Text.Encoding]::UTF8, 'application/json')
    }
    $resp = $Client.SendAsync($req).GetAwaiter().GetResult()
    try {
        $code = [int]$resp.StatusCode
        $txt = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $data = $null
        try { $data = ConvertFrom-MordorJson $txt } catch { }
        return @{ status = $code; ok = ($code -ge 200 -and $code -lt 300); data = $data; raw = $txt }
    } finally { $resp.Dispose(); $req.Dispose() }
}
