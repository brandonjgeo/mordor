# Mordor - Local Loopback Relay & Palantir Foundry API Proxy
# Binds strictly to http://127.0.0.1:<Port>/
# Encrypts user API tokens at rest via Windows DPAPI (CurrentUser)

param(
    [int]$Port = 0,
    [string]$AppDir = '',
    [string]$DataDir = ''
)

$ErrorActionPreference = 'Stop'
$commonPath = Join-Path $PSScriptRoot 'mordor-common.ps1'
if (-not (Test-Path -LiteralPath $commonPath)) {
    throw "Required helper missing: $commonPath"
}
. $commonPath

if ($Port -le 0) { $Port = Get-MordorPort }
if ([string]::IsNullOrWhiteSpace($AppDir)) {
    $AppDir = Join-Path (Split-Path -Path $PSScriptRoot -Parent) 'app'
}
if ([string]::IsNullOrWhiteSpace($DataDir)) {
    $DataDir = Get-MordorDataDir
}
if (-not (Test-Path -LiteralPath $DataDir)) {
    New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
}

$ProfilesPath = Join-Path $DataDir 'profiles.json'
$SettingsPath = Join-Path $DataDir 'settings.json'
$ChatsPath    = Join-Path $DataDir 'chats.json'
$IconPath     = Join-Path $DataDir 'mordor.ico'
[void](New-MordorIcon -OutPath $IconPath)

$featuresPath = Join-Path $PSScriptRoot 'mordor-features.ps1'
if (-not (Test-Path -LiteralPath $featuresPath)) {
    throw "Required helper missing: $featuresPath"
}
. $featuresPath

$llmPath = Join-Path $PSScriptRoot 'mordor-llm.ps1'
if (-not (Test-Path -LiteralPath $llmPath)) {
    throw "Required helper missing: $llmPath"
}
. $llmPath

# Cached HttpClients keyed by proxy configuration
$script:HttpClients = @{}

function Get-MordorHttpClient([string]$ProxyMode = 'system', [string]$CustomProxy = '') {
    if ([string]::IsNullOrWhiteSpace($ProxyMode)) { $ProxyMode = 'system' }
    $mode = $ProxyMode.ToLowerInvariant()
    $key = "$mode|$CustomProxy"
    if ($script:HttpClients.ContainsKey($key)) {
        return $script:HttpClients[$key]
    }
    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
    $handler.AllowAutoRedirect = $false
    if ($mode -eq 'direct') {
        $handler.UseProxy = $false
    } elseif ($mode -eq 'custom' -and (-not [string]::IsNullOrWhiteSpace($CustomProxy))) {
        $proxyUri = $CustomProxy.Trim()
        if ($proxyUri -notmatch '^[a-zA-Z]+://') { $proxyUri = 'http://' + $proxyUri }
        $wp = New-Object System.Net.WebProxy($proxyUri, $true)
        $wp.UseDefaultCredentials = $true
        $handler.UseProxy = $true
        $handler.Proxy = $wp
    } else {
        $handler.UseProxy = $true
        $sysProxy = [System.Net.WebRequest]::GetSystemWebProxy()
        if ($sysProxy) {
            $sysProxy.Credentials = [System.Net.CredentialCache]::DefaultCredentials
            $handler.Proxy = $sysProxy
        }
    }
    $client = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromSeconds(120)
    $script:HttpClients[$key] = $client
    return $client
}

# ---- State Loaders / Savers ----

function Load-ProfilesStore {
    $raw = Read-MordorText $ProfilesPath
    if (-not [string]::IsNullOrWhiteSpace($raw)) {
        try {
            $parsed = ConvertFrom-MordorJson $raw
            if ($parsed -and $parsed.ContainsKey('profiles')) {
                return @{
                    activeProfileId = [string]$parsed['activeProfileId']
                    profiles        = @($parsed['profiles'])
                }
            }
        } catch { }
    }
    return @{
        activeProfileId = ''
        profiles        = @()
    }
}

function Save-ProfilesStore($Store) {
    $payload = @{
        version         = 1
        activeProfileId = [string]$Store.activeProfileId
        profiles        = [object[]]@($Store.profiles)
    }
    Write-MordorText -Path $ProfilesPath -Content (ConvertTo-MordorJson $payload)
}

function Normalize-MordorOntologyList($Ontologies) {
    $list = New-Object System.Collections.ArrayList
    foreach ($o in @($Ontologies)) {
        if ($o -and ($o -is [System.Collections.IDictionary])) {
            $api = [string]$o['apiName']
            $rid = [string]$o['rid']
            if ($api -or $rid) {
                [void]$list.Add(@{
                    apiName     = $api
                    displayName = [string]$o['displayName']
                    rid         = $rid
                })
            }
        }
    }
    return ,[object[]]$list.ToArray()
}

function Format-PublicProfile($Prof) {
    $hasTok = (-not [string]::IsNullOrEmpty([string]$Prof['tokenDpapi']))
    return @{
        id                   = [string]$Prof['id']
        name                 = [string]$Prof['name']
        baseUrl              = [string]$Prof['baseUrl']
        hasToken             = [bool]$hasTok
        tokenHint            = [string]$Prof['tokenHint']
        proxyMode            = $(if ($Prof['proxyMode']) { [string]$Prof['proxyMode'] } else { 'system' })
        customProxy          = [string]$Prof['customProxy']
        defaultOntology      = [string]$Prof['defaultOntology']
        defaultModel         = [string]$Prof['defaultModel']
        notes                = [string]$Prof['notes']
        createdAt            = [string]$Prof['createdAt']
        updatedAt            = [string]$Prof['updatedAt']
        lastVerifiedAt       = [string]$Prof['lastVerifiedAt']
        lastUser             = [string]$Prof['lastUser']
        discoveredModels     = (Normalize-MordorModelList $Prof['discoveredModels'])
        modelsDiscoveredAt   = [string]$Prof['modelsDiscoveredAt']
        modelsCatalogVersion = $(if ($Prof['modelsCatalogVersion']) { [int]$Prof['modelsCatalogVersion'] } else { 0 })
        cachedOntologies     = (Normalize-MordorOntologyList $Prof['cachedOntologies'])
        ontologiesSyncedAt   = [string]$Prof['ontologiesSyncedAt']
    }
}

function Get-PublicProfilesList($Store) {
    $list = New-Object System.Collections.ArrayList
    foreach ($p in @($Store.profiles)) {
        if ($p) { [void]$list.Add((Format-PublicProfile $p)) }
    }
    return ,[object[]]$list.ToArray()
}

function Load-SettingsStore {
    $defaults = @{
        themeMode        = 'system'
        seedColor        = 'cobalt-blue'
        defaultProxyMode = 'system'
        customProxy      = ''
        confirmWrites    = $true
        defaultModel     = ''
        customModelId    = ''
        reasoningEffort  = 'medium'
        chatMode         = 'chat'
        defaultChatMode  = 'chat'
        webSearchEnabled = $false
        workspaceFolder  = ''
        port             = $Port
    }
    $raw = Read-MordorText $SettingsPath
    if (-not [string]::IsNullOrWhiteSpace($raw)) {
        try {
            $parsed = ConvertFrom-MordorJson $raw
            if ($parsed) {
                foreach ($k in @('themeMode', 'seedColor', 'defaultProxyMode', 'customProxy', 'defaultModel', 'customModelId', 'reasoningEffort', 'chatMode', 'defaultChatMode', 'workspaceFolder')) {
                    if ($parsed.ContainsKey($k) -and $null -ne $parsed[$k]) {
                        $defaults[$k] = [string]$parsed[$k]
                    }
                }
                if ($defaults['seedColor'] -notin @('cobalt-blue', 'emerald-sage', 'violet-iris', 'crimson-ember', 'amber-ochre')) {
                    $defaults['seedColor'] = 'cobalt-blue'
                }
                foreach ($bk in @('confirmWrites', 'webSearchEnabled')) {
                    if ($parsed.ContainsKey($bk)) {
                        $defaults[$bk] = [bool]$parsed[$bk]
                    }
                }
            }
        } catch { }
    }
    return $defaults
}

function Save-SettingsStore($Settings) {
    Write-MordorText -Path $SettingsPath -Content (ConvertTo-MordorJson $Settings)
}

function Load-ChatsStore {
    $raw = Read-MordorText $ChatsPath
    if (-not [string]::IsNullOrWhiteSpace($raw)) {
        try {
            $parsed = ConvertFrom-MordorJson $raw
            if ($parsed -and $parsed.ContainsKey('threads')) {
                return ,[object[]]@($parsed['threads'])
            }
        } catch { }
    }
    return ,[object[]]@()
}

function Save-ChatsStore([object[]]$Threads) {
    $payload = @{
        version = 1
        threads = [object[]]@($Threads)
    }
    Write-MordorText -Path $ChatsPath -Content (ConvertTo-MordorJson $payload)
}

# ---- HTTP Response Helpers ----

function Send-MordorResponse(
    [System.Net.HttpListenerContext]$Ctx,
    [int]$StatusCode,
    [byte[]]$Bytes,
    [string]$ContentType = 'application/json; charset=utf-8'
) {
    $resp = $Ctx.Response
    try {
        $resp.StatusCode = $StatusCode
        $resp.ContentType = $ContentType
        $resp.Headers['Cache-Control'] = 'no-store'
        $resp.Headers['X-Content-Type-Options'] = 'nosniff'
        $resp.Headers['X-Frame-Options'] = 'SAMEORIGIN'
        if ($null -eq $Bytes) { $Bytes = [byte[]]@() }
        $resp.ContentLength64 = $Bytes.Length
        if ($Bytes.Length -gt 0) {
            $resp.OutputStream.Write($Bytes, 0, $Bytes.Length)
        }
    } catch {
        # Client disconnected mid-write
    } finally {
        try { $resp.OutputStream.Close() } catch { }
        try { $resp.Close() } catch { }
    }
}

function Send-MordorJson([System.Net.HttpListenerContext]$Ctx, [int]$StatusCode, $Payload) {
    $json = ConvertTo-MordorJson $Payload
    $bytes = (Get-MordorUtf8NoBom).GetBytes($json)
    Send-MordorResponse -Ctx $Ctx -StatusCode $StatusCode -Bytes $bytes -ContentType 'application/json; charset=utf-8'
}

function Read-RequestJson([System.Net.HttpListenerRequest]$Req) {
    if (-not $Req.HasEntityBody) { return @{} }
    $sr = New-Object System.IO.StreamReader($Req.InputStream, [System.Text.Encoding]::UTF8)
    try {
        $txt = $sr.ReadToEnd()
        if ([string]::IsNullOrWhiteSpace($txt)) { return @{} }
        $obj = ConvertFrom-MordorJson $txt
        if ($null -eq $obj) { return @{} }
        return $obj
    } finally {
        $sr.Dispose()
    }
}

function Test-LoopbackRequestAllowed([System.Net.HttpListenerRequest]$Req) {
    # Require explicit custom header so arbitrary websites cannot trigger cross-site actions
    $clientHdr = $Req.Headers['X-Mordor-Client']
    if ($clientHdr -ne '1') { return $false }
    $origin = $Req.Headers['Origin']
    if (-not [string]::IsNullOrEmpty($origin)) {
        if ($origin -notmatch ("^http://(127\.0\.0\.1|localhost):" + $Port + "$")) {
            return $false
        }
    }
    return $true
}

function Build-QueryString($QueryObj) {
    if ($null -eq $QueryObj) { return '' }
    $pairs = New-Object System.Collections.ArrayList
    foreach ($k in $QueryObj.Keys) {
        $val = $QueryObj[$k]
        if ($null -ne $val -and ([string]$val) -ne '') {
            $ek = [System.Uri]::EscapeDataString([string]$k)
            $ev = [System.Uri]::EscapeDataString([string]$val)
            [void]$pairs.Add("$ek=$ev")
        }
    }
    if ($pairs.Count -eq 0) { return '' }
    return ('?' + ($pairs -join '&'))
}

# ---- Async Outbound Palantir Job Builder ----

function Start-PalantirProxyJob([System.Net.HttpListenerContext]$Ctx, $Body) {
    $store = Load-ProfilesStore
    $settings = Load-SettingsStore

    $profId = [string]$Body['profileId']
    if ([string]::IsNullOrWhiteSpace($profId)) {
        $profId = [string]$store.activeProfileId
    }
    $prof = $null
    foreach ($p in @($store.profiles)) {
        if ($p -and ([string]$p['id'] -eq $profId)) { $prof = $p; break }
    }
    if (-not $prof) {
        Send-MordorJson -Ctx $Ctx -StatusCode 400 -Payload @{
            ok    = $false
            error = 'No active Palantir instance configured. Add or select an instance in Connections first.'
        }
        return $null
    }

    $baseUrl = Resolve-MordorBaseUrl ([string]$prof['baseUrl'])
    $relPath = [string]$Body['path']
    if ([string]::IsNullOrWhiteSpace($relPath)) {
        Send-MordorJson -Ctx $Ctx -StatusCode 400 -Payload @{ ok = $false; error = 'API path is required (for example /api/v2/ontologies).' }
        return $null
    }
    if (-not $relPath.StartsWith('/')) { $relPath = '/' + $relPath }
    if ($relPath.StartsWith('//') -or $relPath.Contains('..') -or $relPath -match '^[a-zA-Z]+://') {
        Send-MordorJson -Ctx $Ctx -StatusCode 400 -Payload @{ ok = $false; error = 'Path must be a clean relative API route on the configured Palantir instance.' }
        return $null
    }

    $qs = ''
    if ($Body.ContainsKey('query') -and $null -ne $Body['query']) {
        if ($relPath.Contains('?')) {
            $extra = (Build-QueryString $Body['query']).TrimStart('?')
            if ($extra) { $qs = '&' + $extra }
        } else {
            $qs = Build-QueryString $Body['query']
        }
    }
    $targetUrl = $baseUrl + $relPath + $qs

    $methodStr = $(if ($Body['method']) { ([string]$Body['method']).ToUpperInvariant() } else { 'GET' })
    if (@('GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'HEAD') -notcontains $methodStr) {
        Send-MordorJson -Ctx $Ctx -StatusCode 400 -Payload @{ ok = $false; error = "Unsupported HTTP method: $methodStr" }
        return $null
    }

    $plainToken = ''
    try {
        $plainToken = Unprotect-MordorSecret ([string]$prof['tokenDpapi'])
        if ([string]::IsNullOrWhiteSpace($plainToken)) {
            Send-MordorJson -Ctx $Ctx -StatusCode 400 -Payload @{
                ok    = $false
                error = "Profile '$($prof['name'])' has no saved API token. Paste your Bearer token in Connections."
            }
            return $null
        }

        $proxyMode = $(if ($prof['proxyMode']) { [string]$prof['proxyMode'] } else { [string]$settings['defaultProxyMode'] })
        $customProxy = $(if ($prof['customProxy']) { [string]$prof['customProxy'] } else { [string]$settings['customProxy'] })
        $client = Get-MordorHttpClient -ProxyMode $proxyMode -CustomProxy $customProxy

        $httpMethod = New-Object System.Net.Http.HttpMethod($methodStr)
        $reqMsg = New-Object System.Net.Http.HttpRequestMessage($httpMethod, $targetUrl)
        $reqMsg.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $plainToken.Trim())
        $reqMsg.Headers.Add('User-Agent', "Mordor/$script:MordorVersion")

        $acceptVal = 'application/json'
        if ($Body.ContainsKey('headers') -and $null -ne $Body['headers']) {
            $hdrMap = $Body['headers']
            foreach ($hk in $hdrMap.Keys) {
                if ($hk -ieq 'Authorization') { continue }
                if ($hk -ieq 'Accept') {
                    $acceptVal = [string]$hdrMap[$hk]
                } elseif ($hk -ine 'Content-Type') {
                    [void]$reqMsg.Headers.TryAddWithoutValidation([string]$hk, [string]$hdrMap[$hk])
                }
            }
        }
        [void]$reqMsg.Headers.TryAddWithoutValidation('Accept', $acceptVal)

        if ($methodStr -notin @('GET', 'HEAD') -and $Body.ContainsKey('body') -and $null -ne $Body['body']) {
            $rawBodyStr = ''
            if ($Body['body'] -is [string]) {
                $rawBodyStr = [string]$Body['body']
            } else {
                $rawBodyStr = ConvertTo-MordorJson $Body['body']
            }
            $reqMsg.Content = New-Object System.Net.Http.StringContent($rawBodyStr, (Get-MordorUtf8NoBom), 'application/json')
        }

        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $sendTask = $client.SendAsync($reqMsg)
        return @{
            Kind      = 'proxy'
            Context   = $Ctx
            Task      = $sendTask
            Request   = $reqMsg
            Stopwatch = $sw
            TargetUrl = $targetUrl
            Method    = $methodStr
            ProfileId = $profId
        }
    } finally {
        $plainToken = $null
    }
}

function Complete-PalantirProxyJob($Job) {
    $ctx = $Job.Context
    $sw  = $Job.Stopwatch
    $sw.Stop()
    $latencyMs = [int]$sw.ElapsedMilliseconds
    try {
        if ($Job.Task.IsFaulted) {
            $errMsg = $Job.Task.Exception.GetBaseException().Message
            Send-MordorJson -Ctx $ctx -StatusCode 502 -Payload @{
                ok        = $false
                status    = 0
                latencyMs = $latencyMs
                url       = $Job.TargetUrl
                error     = "Network/TLS error reaching Palantir instance: $errMsg"
            }
            return
        }
        if ($Job.Task.IsCanceled) {
            Send-MordorJson -Ctx $ctx -StatusCode 504 -Payload @{
                ok        = $false
                status    = 0
                latencyMs = $latencyMs
                url       = $Job.TargetUrl
                error     = 'Request to Palantir instance timed out.'
            }
            return
        }

        $httpResp = $Job.Task.Result
        try {
            $statusCode = [int]$httpResp.StatusCode
            $statusText = [string]$httpResp.ReasonPhrase
            $ct = ''
            if ($httpResp.Content -and $httpResp.Content.Headers -and $httpResp.Content.Headers.ContentType) {
                $ct = $httpResp.Content.Headers.ContentType.ToString()
            }
            $rawText = ''
            if ($httpResp.Content) {
                $bytes = $httpResp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
                if ($bytes.Length -gt 16777216) {
                    $rawText = (Get-MordorUtf8NoBom).GetString($bytes, 0, 16777216)
                } else {
                    $rawText = (Get-MordorUtf8NoBom).GetString($bytes)
                }
            }

            $parsedData = $null
            if ($ct -match 'json' -or ($rawText.TrimStart().StartsWith('{') -or $rawText.TrimStart().StartsWith('['))) {
                try { $parsedData = ConvertFrom-MordorJson $rawText } catch { $parsedData = $null }
            }

            $respHeaders = @{}
            foreach ($h in $httpResp.Headers) {
                $respHeaders[$h.Key.ToLowerInvariant()] = ($h.Value -join ', ')
            }

            $errSummary = ''
            if ($statusCode -ge 400) {
                if ($parsedData -and $parsedData -is [System.Collections.IDictionary]) {
                    if ($parsedData.ContainsKey('errorName')) {
                        $errSummary = "$($parsedData['errorName']) ($($parsedData['errorCode']))"
                        if ($parsedData.ContainsKey('errorInstanceId')) {
                            $errSummary += " [instance: $($parsedData['errorInstanceId'])]"
                        }
                    } elseif ($parsedData.ContainsKey('message')) {
                        $errSummary = [string]$parsedData['message']
                    }
                }
                if (-not $errSummary) { $errSummary = "HTTP $statusCode $statusText" }
            }

            Send-MordorJson -Ctx $ctx -StatusCode 200 -Payload @{
                ok          = ($statusCode -ge 200 -and $statusCode -lt 300)
                status      = $statusCode
                statusText  = $statusText
                latencyMs   = $latencyMs
                url         = $Job.TargetUrl
                contentType = $ct
                data        = $parsedData
                rawText     = $(if ($null -eq $parsedData) { $rawText } else { '' })
                headers     = $respHeaders
                error       = $errSummary
            }
        } finally {
            $httpResp.Dispose()
        }
    } catch {
        Send-MordorJson -Ctx $ctx -StatusCode 500 -Payload @{
            ok        = $false
            latencyMs = $latencyMs
            error     = $_.Exception.Message
        }
    } finally {
        try { $Job.Request.Dispose() } catch { }
    }
}

# ---- Connection Test Handler (Parallel Non-Blocking Ontologies + Current User) ----

function Start-ConnectionTestJob([System.Net.HttpListenerContext]$Ctx, $Body) {
    $store = Load-ProfilesStore
    $settings = Load-SettingsStore
    $profId = [string]$Body['profileId']
    $prof = $null
    if (-not [string]::IsNullOrWhiteSpace($profId)) {
        foreach ($p in @($store.profiles)) {
            if ($p -and ([string]$p['id'] -eq $profId)) { $prof = $p; break }
        }
    }

    $rawUrl = $(if ($Body['baseUrl']) { [string]$Body['baseUrl'] } elseif ($prof) { [string]$prof['baseUrl'] } else { '' })
    $baseUrl = Resolve-MordorBaseUrl $rawUrl

    $plainToken = [string]$Body['token']
    if ([string]::IsNullOrWhiteSpace($plainToken) -and $prof) {
        $plainToken = Unprotect-MordorSecret ([string]$prof['tokenDpapi'])
    }
    if ([string]::IsNullOrWhiteSpace($plainToken)) {
        Send-MordorJson -Ctx $Ctx -StatusCode 400 -Payload @{
            ok    = $false
            error = 'API token is required to test the Palantir connection.'
        }
        return $null
    }

    $proxyMode = $(if ($Body['proxyMode']) { [string]$Body['proxyMode'] } elseif ($prof -and $prof['proxyMode']) { [string]$prof['proxyMode'] } else { [string]$settings['defaultProxyMode'] })
    $customProxy = $(if ($Body.ContainsKey('customProxy')) { [string]$Body['customProxy'] } elseif ($prof) { [string]$prof['customProxy'] } else { [string]$settings['customProxy'] })

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $tok = $plainToken.Trim()
    $plainToken = $null
    try {
        try {
            $sp = [System.Net.ServicePointManager]::FindServicePoint([Uri]$baseUrl)
            if ($sp -and $sp.ConnectionLimit -lt 64) { $sp.ConnectionLimit = 64 }
        } catch { }
        $client = Get-MordorHttpClient -ProxyMode $proxyMode -CustomProxy $customProxy

        $ontReq = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, "$baseUrl/api/v2/ontologies")
        $ontReq.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $tok)
        $ontReq.Headers.Add('Accept', 'application/json')
        $ontCts = New-Object System.Threading.CancellationTokenSource(15000)

        $usrReq = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, "$baseUrl/api/v2/admin/users/getCurrent?preview=true")
        $usrReq.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $tok)
        $usrReq.Headers.Add('Accept', 'application/json')
        $usrCts = New-Object System.Threading.CancellationTokenSource(15000)

        $ontTask = $client.SendAsync($ontReq, [System.Net.Http.HttpCompletionOption]::ResponseContentRead, $ontCts.Token)
        $usrTask = $client.SendAsync($usrReq, [System.Net.Http.HttpCompletionOption]::ResponseContentRead, $usrCts.Token)
        $tok = $null

        return @{
            Kind      = 'test'
            Ctx       = $Ctx
            ProfileId = $(if ($prof) { [string]$prof['id'] } else { '' })
            BaseUrl   = $baseUrl
            ProxyMode = $proxyMode
            Stopwatch = $sw
            OntReq    = $ontReq
            OntCts    = $ontCts
            OntTask   = $ontTask
            UsrReq    = $usrReq
            UsrCts    = $usrCts
            UsrTask   = $usrTask
        }
    } catch {
        $tok = $null
        $sw.Stop()
        $baseErr = $_.Exception.GetBaseException().Message
        $hint = ''
        if ($proxyMode -eq 'system' -and ($baseErr -match 'proxy|name could not be resolved|connect')) {
            $hint = ' Tip: Try switching Proxy Mode to "Direct (Bypass Proxy)" if on VPN or a non-proxy network.'
        }
        Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{
            ok        = $false
            status    = 0
            latencyMs = [int]$sw.ElapsedMilliseconds
            baseUrl   = $baseUrl
            proxyMode = $proxyMode
            error     = "Could not reach ${baseUrl}: $baseErr.$hint"
        }
        return $null
    }
}

function Complete-ConnectionTestJob($Job) {
    $ctx = $Job.Ctx
    $baseUrl = $Job.BaseUrl
    $proxyMode = $Job.ProxyMode
    $Job.Stopwatch.Stop()
    $latencyMs = [int]$Job.Stopwatch.ElapsedMilliseconds
    try {
        $ontStatus = 0
        $ontText = ''
        $ontErr = ''
        try {
            $ontResp = $Job.OntTask.GetAwaiter().GetResult()
            try {
                $ontStatus = [int]$ontResp.StatusCode
                $ontText = $ontResp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            } finally { $ontResp.Dispose() }
        } catch {
            $ontErr = $_.Exception.GetBaseException().Message
        }

        $userSummary = ''
        $userObj = $null
        try {
            $usrResp = $Job.UsrTask.GetAwaiter().GetResult()
            try {
                if ($usrResp.IsSuccessStatusCode) {
                    $usrJson = $usrResp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                    $userObj = ConvertFrom-MordorJson $usrJson
                    if ($userObj) {
                        $uName = $(if ($userObj['username']) { [string]$userObj['username'] } else { [string]$userObj['id'] })
                        $fullName = ("$([string]$userObj['givenName']) $([string]$userObj['familyName'])").Trim()
                        $userSummary = $(if ($fullName) { "$fullName ($uName)" } else { $uName })
                    }
                }
            } finally { $usrResp.Dispose() }
        } catch { }

        if ($ontStatus -eq 0 -and ($null -eq $userObj)) {
            $hint = ''
            if ($proxyMode -eq 'system' -and ($ontErr -match 'proxy|name could not be resolved|connect')) {
                $hint = ' Tip: Try switching Proxy Mode to "Direct (Bypass Proxy)" if on VPN or a non-proxy network.'
            }
            Send-MordorJson -Ctx $ctx -StatusCode 200 -Payload @{
                ok        = $false
                status    = 0
                latencyMs = $latencyMs
                baseUrl   = $baseUrl
                proxyMode = $proxyMode
                error     = "Could not reach ${baseUrl}: $ontErr.$hint"
            }
            return
        }

        if ($ontStatus -eq 401) {
            Send-MordorJson -Ctx $ctx -StatusCode 200 -Payload @{
                ok        = $false
                status    = 401
                latencyMs = $latencyMs
                baseUrl   = $baseUrl
                proxyMode = $proxyMode
                error     = 'Authentication failed (HTTP 401). Check that your Palantir Bearer token is valid and unexpired.'
            }
            return
        }

        $ontologiesAll = New-Object System.Collections.ArrayList
        $ontologiesSample = New-Object System.Collections.ArrayList
        $ontCount = 0
        if ($ontStatus -ge 200 -and $ontStatus -lt 300) {
            try {
                $ontParsed = ConvertFrom-MordorJson $ontText
                if ($ontParsed -and $ontParsed.ContainsKey('data')) {
                    $arr = @($ontParsed['data'])
                    $ontCount = $arr.Count
                    foreach ($o in $arr) {
                        $item = @{
                            apiName     = [string]$o['apiName']
                            displayName = [string]$o['displayName']
                            rid         = [string]$o['rid']
                        }
                        [void]$ontologiesAll.Add($item)
                        if ($ontologiesSample.Count -lt 8) { [void]$ontologiesSample.Add($item) }
                    }
                }
            } catch { }
        }

        $connectedOk = (($ontStatus -ge 200 -and $ontStatus -lt 300) -or ($null -ne $userObj))
        if (-not $connectedOk) {
            Send-MordorJson -Ctx $ctx -StatusCode 200 -Payload @{
                ok        = $false
                status    = $ontStatus
                latencyMs = $latencyMs
                baseUrl   = $baseUrl
                proxyMode = $proxyMode
                error     = "Instance responded with HTTP $ontStatus. Verify the instance URL and token scopes."
            }
            return
        }

        $nowIso = [DateTime]::UtcNow.ToString('o')
        $allArr = [object[]]$ontologiesAll.ToArray()
        if ($Job.ProfileId) {
            try {
                $store = Load-ProfilesStore
                foreach ($p in @($store.profiles)) {
                    if ($p -and ([string]$p['id'] -eq $Job.ProfileId)) {
                        $p['lastVerifiedAt'] = $nowIso
                        if ($userSummary) { $p['lastUser'] = $userSummary }
                        if ($ontStatus -ge 200 -and $ontStatus -lt 300) {
                            $p['cachedOntologies']   = $allArr
                            $p['ontologiesSyncedAt'] = $nowIso
                        }
                        if ((-not $p['defaultOntology']) -and $allArr.Count -gt 0) {
                            $p['defaultOntology'] = [string]$allArr[0]['apiName']
                        }
                        Save-ProfilesStore $store
                        break
                    }
                }
            } catch { }
        }

        Send-MordorJson -Ctx $ctx -StatusCode 200 -Payload @{
            ok               = $true
            status           = $ontStatus
            latencyMs        = $latencyMs
            baseUrl          = $baseUrl
            proxyMode        = $proxyMode
            user             = $(if ($userSummary) { $userSummary } else { 'Authenticated token' })
            ontologyCount    = $ontCount
            ontologiesCount  = $ontCount
            ontologies       = $allArr
            ontologiesSample = [object[]]$ontologiesSample.ToArray()
            message          = "Connected to $baseUrl ($latencyMs ms) - $ontCount ontology(s) visible."
        }
    } catch {
        Send-MordorJson -Ctx $ctx -StatusCode 200 -Payload @{
            ok        = $false
            status    = 0
            latencyMs = $latencyMs
            baseUrl   = $baseUrl
            proxyMode = $proxyMode
            error     = $_.Exception.GetBaseException().Message
        }
    } finally {
        try { if ($Job.OntCts) { $Job.OntCts.Dispose() } } catch { }
        try { if ($Job.OntReq) { $Job.OntReq.Dispose() } } catch { }
        try { if ($Job.UsrCts) { $Job.UsrCts.Dispose() } } catch { }
        try { if ($Job.UsrReq) { $Job.UsrReq.Dispose() } } catch { }
    }
}

# ---- Non-Blocking Ontology Sync & Cache Handler ----

function Start-OntologiesSyncJob([System.Net.HttpListenerContext]$Ctx, $Body) {
    $profId = $(if ($Body -and $Body['profileId']) { [string]$Body['profileId'] } else { '' })
    $conn = Resolve-ActivePalantirConnection $profId
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        try {
            $sp = [System.Net.ServicePointManager]::FindServicePoint([Uri]$conn.baseUrl)
            if ($sp -and $sp.ConnectionLimit -lt 64) { $sp.ConnectionLimit = 64 }
        } catch { }
        $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, "$($conn.baseUrl)/api/v2/ontologies")
        $req.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $conn.token)
        $req.Headers.Add('Accept', 'application/json')
        $cts = New-Object System.Threading.CancellationTokenSource(15000)
        $task = $conn.client.SendAsync($req, [System.Net.Http.HttpCompletionOption]::ResponseContentRead, $cts.Token)
        $conn.token = $null
        return @{
            Kind      = 'ontologies'
            Ctx       = $Ctx
            ProfileId = [string]$conn.profile['id']
            Stopwatch = $sw
            Request   = $req
            Cts       = $cts
            Task      = $task
        }
    } catch {
        $conn.token = $null
        $sw.Stop()
        Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{
            ok        = $false
            status    = 0
            latencyMs = [int]$sw.ElapsedMilliseconds
            error     = $_.Exception.GetBaseException().Message
        }
        return $null
    }
}

function Complete-OntologiesSyncJob($Job) {
    $ctx = $Job.Ctx
    $Job.Stopwatch.Stop()
    $latencyMs = [int]$Job.Stopwatch.ElapsedMilliseconds
    try {
        $resp = $Job.Task.GetAwaiter().GetResult()
        try {
            $status = [int]$resp.StatusCode
            $txt = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            if ($status -lt 200 -or $status -ge 300) {
                Send-MordorJson -Ctx $ctx -StatusCode 200 -Payload @{
                    ok        = $false
                    status    = $status
                    latencyMs = $latencyMs
                    error     = "HTTP $status while loading ontologies."
                }
                return
            }
            $parsed = $null
            try { $parsed = ConvertFrom-MordorJson $txt } catch { }
            $rawList = $(if ($parsed -and $parsed.ContainsKey('data')) { @($parsed['data']) } else { @() })
            $onts = Normalize-MordorOntologyList $rawList
            $nowIso = [DateTime]::UtcNow.ToString('o')
            try {
                $store = Load-ProfilesStore
                foreach ($p in @($store.profiles)) {
                    if ($p -and ([string]$p['id'] -eq $Job.ProfileId)) {
                        $p['cachedOntologies']   = $onts
                        $p['ontologiesSyncedAt'] = $nowIso
                        $p['lastVerifiedAt']     = $nowIso
                        if ((-not $p['defaultOntology']) -and $onts.Count -gt 0) {
                            $p['defaultOntology'] = [string]$onts[0]['apiName']
                        }
                        Save-ProfilesStore $store
                        break
                    }
                }
            } catch { }
            Send-MordorJson -Ctx $ctx -StatusCode 200 -Payload @{
                ok         = $true
                status     = $status
                latencyMs  = $latencyMs
                count      = $onts.Count
                syncedAt   = $nowIso
                ontologies = $onts
            }
        } finally { $resp.Dispose() }
    } catch {
        Send-MordorJson -Ctx $ctx -StatusCode 200 -Payload @{
            ok        = $false
            status    = 0
            latencyMs = $latencyMs
            error     = $_.Exception.GetBaseException().Message
        }
    } finally {
        try { if ($Job.Cts) { $Job.Cts.Dispose() } } catch { }
        try { if ($Job.Request) { $Job.Request.Dispose() } } catch { }
    }
}

# ---- Non-Blocking Model Discovery Job ----

function Start-DiscoverModelsJob([System.Net.HttpListenerContext]$Ctx, $Body) {
    $st = New-MordorDiscoverState $Body
    return @{
        Kind  = 'discover'
        Ctx   = $Ctx
        State = $st
    }
}

# ---- Static Asset Serving ----

$MimeTypes = @{
    '.html' = 'text/html; charset=utf-8'
    '.css'  = 'text/css; charset=utf-8'
    '.js'   = 'application/javascript; charset=utf-8'
    '.json' = 'application/json; charset=utf-8'
    '.svg'  = 'image/svg+xml'
    '.ico'         = 'image/x-icon'
    '.png'         = 'image/png'
    '.webmanifest' = 'application/manifest+json'
}

function Serve-StaticAsset([System.Net.HttpListenerContext]$Ctx, [string]$UrlPath) {
    if ($UrlPath -eq '/favicon.ico') {
        if (-not (Test-Path -LiteralPath $IconPath)) { [void](New-MordorIcon -OutPath $IconPath) }
        if (Test-Path -LiteralPath $IconPath) {
            Send-MordorResponse -Ctx $Ctx -StatusCode 200 -Bytes ([System.IO.File]::ReadAllBytes($IconPath)) -ContentType 'image/x-icon'
            return
        }
    }
    if ($UrlPath -match '^/icon-(16|24|32|48|64|128|192|256|512)\.png$') {
        $iconPng = Join-Path $DataDir ($UrlPath.TrimStart('/'))
        if (-not (Test-Path -LiteralPath $iconPng)) { [void](New-MordorIcon -OutPath $IconPath) }
        if (Test-Path -LiteralPath $iconPng) {
            Send-MordorResponse -Ctx $Ctx -StatusCode 200 -Bytes ([System.IO.File]::ReadAllBytes($iconPng)) -ContentType 'image/png'
            return
        }
    }
    $rel = $UrlPath.TrimStart('/')
    if ([string]::IsNullOrEmpty($rel) -or $rel -notmatch '\.[a-zA-Z0-9]+$') {
        $rel = 'index.html'
    }
    $rel = $rel -replace '/', '\'
    if ($rel.Contains('..')) {
        Send-MordorJson -Ctx $Ctx -StatusCode 403 -Payload @{ ok = $false; error = 'Forbidden' }
        return
    }
    $full = Join-Path $AppDir $rel
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
        Send-MordorJson -Ctx $Ctx -StatusCode 404 -Payload @{ ok = $false; error = "Not found: $UrlPath" }
        return
    }
    $ext = [System.IO.Path]::GetExtension($full).ToLowerInvariant()
    $mime = $(if ($MimeTypes.ContainsKey($ext)) { $MimeTypes[$ext] } else { 'application/octet-stream' })
    $fileBytes = [System.IO.File]::ReadAllBytes($full)
    Send-MordorResponse -Ctx $Ctx -StatusCode 200 -Bytes $fileBytes -ContentType $mime
}

# ---- Main Request Router ----

$script:KeepRunning = $true

function Handle-IncomingContext([System.Net.HttpListenerContext]$Ctx) {
    $req = $Ctx.Request
    $urlPath = $req.Url.AbsolutePath
    $method = $req.HttpMethod.ToUpperInvariant()

    try {
        # Health check (unauthenticated loopback probe so launcher can verify identity)
        if ($urlPath -eq '/api/health' -and $method -eq 'GET') {
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{
                ok      = $true
                service = 'mordor-relay'
                version = $script:MordorVersion
                user    = $env:USERNAME
                pid     = $PID
                port    = $Port
            }
            return $null
        }

        # Static frontend files
        if (-not $urlPath.StartsWith('/api/')) {
            Serve-StaticAsset -Ctx $Ctx -UrlPath $urlPath
            return $null
        }

        # Protect all other /api/* routes with loopback header + Origin validation
        if (-not (Test-LoopbackRequestAllowed $req)) {
            Send-MordorJson -Ctx $Ctx -StatusCode 403 -Payload @{
                ok    = $false
                error = 'Forbidden: missing or invalid local client origin header.'
            }
            return $null
        }

        if ($urlPath -eq '/api/state' -and $method -eq 'GET') {
            $store = Load-ProfilesStore
            $settings = Load-SettingsStore
            $activeModels = @()
            $activeOnts = @()
            foreach ($pp in @($store.profiles)) {
                if ($pp -and ([string]$pp['id'] -eq [string]$store.activeProfileId)) {
                    if ($pp['discoveredModels']) { $activeModels = Normalize-MordorModelList $pp['discoveredModels'] }
                    if ($pp['cachedOntologies']) { $activeOnts = Normalize-MordorOntologyList $pp['cachedOntologies'] }
                    break
                }
            }
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{
                ok              = $true
                version         = $script:MordorVersion
                user            = $env:USERNAME
                activeProfileId = [string]$store.activeProfileId
                profiles        = (Get-PublicProfilesList $store)
                settings        = $settings
                models          = $activeModels
                ontologies      = $activeOnts
                usageLedger     = (Get-MordorUsageSummary ([string]$store.activeProfileId))
            }
            return $null
        }

        if ($urlPath -eq '/api/profiles/save' -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            $name = ([string]$body['name']).Trim()
            if ([string]::IsNullOrWhiteSpace($name)) {
                Send-MordorJson -Ctx $Ctx -StatusCode 400 -Payload @{ ok = $false; error = 'Connection name is required.' }
                return $null
            }
            $baseUrl = Resolve-MordorBaseUrl ([string]$body['baseUrl'])
            $store = Load-ProfilesStore
            $list = New-Object System.Collections.ArrayList
            foreach ($p in @($store.profiles)) { if ($p) { [void]$list.Add($p) } }

            $id = ([string]$body['id']).Trim()
            $nowIso = [DateTime]::UtcNow.ToString('o')
            $existing = $null
            if ($id) {
                foreach ($item in $list) {
                    if ([string]$item['id'] -eq $id) { $existing = $item; break }
                }
            }

            $rawToken = [string]$body['token']
            $savedProf = $null
            if ($existing) {
                $urlChanged = ([string]$existing['baseUrl'] -ine $baseUrl)
                $tokChanged = (-not [string]::IsNullOrWhiteSpace($rawToken)) -or ($body['clearToken'] -eq $true)
                $existing['name']            = $name
                $existing['baseUrl']         = $baseUrl
                $existing['proxyMode']       = $(if ($body['proxyMode']) { [string]$body['proxyMode'] } else { 'system' })
                $existing['customProxy']     = [string]$body['customProxy']
                $existing['defaultOntology'] = [string]$body['defaultOntology']
                $existing['defaultModel']    = [string]$body['defaultModel']
                $existing.Remove('defaultAgentRid')
                $existing['notes']           = [string]$body['notes']
                $existing['updatedAt']       = $nowIso
                if ($urlChanged -or $tokChanged) {
                    $existing['discoveredModels']     = @()
                    $existing['modelsDiscoveredAt']   = ''
                    $existing['modelsCatalogVersion'] = 0
                    $existing['cachedOntologies']     = @()
                    $existing['ontologiesSyncedAt']   = ''
                }
                if (-not [string]::IsNullOrWhiteSpace($rawToken)) {
                    $existing['tokenDpapi'] = Protect-MordorSecret $rawToken.Trim()
                    $existing['tokenHint']  = Get-MordorTokenHint $rawToken.Trim()
                } elseif ($body['clearToken'] -eq $true) {
                    $existing['tokenDpapi'] = ''
                    $existing['tokenHint']  = ''
                }
                $savedProf = $existing
            } else {
                $id = 'prof-' + [Guid]::NewGuid().ToString('N').Substring(0, 10)
                $newProf = @{
                    id                 = $id
                    name               = $name
                    baseUrl            = $baseUrl
                    tokenDpapi         = $(if (-not [string]::IsNullOrWhiteSpace($rawToken)) { Protect-MordorSecret $rawToken.Trim() } else { '' })
                    tokenHint          = $(if (-not [string]::IsNullOrWhiteSpace($rawToken)) { Get-MordorTokenHint $rawToken.Trim() } else { '' })
                    proxyMode          = $(if ($body['proxyMode']) { [string]$body['proxyMode'] } else { 'system' })
                    customProxy        = [string]$body['customProxy']
                    defaultOntology    = [string]$body['defaultOntology']
                    defaultModel       = [string]$body['defaultModel']
                    notes              = [string]$body['notes']
                    createdAt          = $nowIso
                    updatedAt          = $nowIso
                    lastVerifiedAt     = ''
                    lastUser           = ''
                    cachedOntologies   = @()
                    ontologiesSyncedAt = ''
                }
                [void]$list.Add($newProf)
                $savedProf = $newProf
            }
            $rawToken = $null

            $store.profiles = $list.ToArray()
            if ([string]::IsNullOrWhiteSpace($store.activeProfileId) -or ($body['makeActive'] -eq $true) -or ($body['setActive'] -ne $false)) {
                $store.activeProfileId = $id
            }
            Save-ProfilesStore $store
            $savedModels = $(if ($savedProf) { Normalize-MordorModelList $savedProf['discoveredModels'] } else { @() })
            $savedOnts = $(if ($savedProf) { Normalize-MordorOntologyList $savedProf['cachedOntologies'] } else { @() })
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{
                ok              = $true
                savedId         = $id
                activeProfileId = [string]$store.activeProfileId
                profiles        = (Get-PublicProfilesList $store)
                models          = $savedModels
                ontologies      = $savedOnts
            }
            return $null
        }

        if (($urlPath -eq '/api/profiles/activate' -or $urlPath -eq '/api/profiles/select') -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            $id = [string]$body['id']
            $store = Load-ProfilesStore
            $selProf = $null
            foreach ($p in @($store.profiles)) {
                if ($p -and ([string]$p['id'] -eq $id)) { $selProf = $p; break }
            }
            if (-not $selProf) {
                Send-MordorJson -Ctx $Ctx -StatusCode 404 -Payload @{ ok = $false; error = 'Profile not found.' }
                return $null
            }
            $store.activeProfileId = $id
            Save-ProfilesStore $store
            $cachedModels = Normalize-MordorModelList $selProf['discoveredModels']
            $cachedOnts = Normalize-MordorOntologyList $selProf['cachedOntologies']
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{
                ok              = $true
                activeProfileId = $id
                profiles        = (Get-PublicProfilesList $store)
                models          = $cachedModels
                ontologies      = $cachedOnts
                usageLedger     = (Get-MordorUsageSummary $id)
            }
            return $null
        }

        if ($urlPath -eq '/api/profiles/delete' -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            $id = [string]$body['id']
            $store = Load-ProfilesStore
            $rem = New-Object System.Collections.ArrayList
            foreach ($p in @($store.profiles)) {
                if ($p -and ([string]$p['id'] -ne $id)) { [void]$rem.Add($p) }
            }
            $store.profiles = $rem.ToArray()
            if ($store.activeProfileId -eq $id) {
                $store.activeProfileId = $(if ($rem.Count -gt 0) { [string]$rem[0]['id'] } else { '' })
            }
            Save-ProfilesStore $store
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{
                ok              = $true
                activeProfileId = [string]$store.activeProfileId
                profiles        = (Get-PublicProfilesList $store)
            }
            return $null
        }

        if ($urlPath -eq '/api/settings' -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            $settings = Load-SettingsStore
            foreach ($k in @('themeMode', 'seedColor', 'defaultProxyMode', 'customProxy', 'defaultModel', 'customModelId', 'reasoningEffort', 'chatMode', 'defaultChatMode', 'workspaceFolder')) {
                if ($body.ContainsKey($k) -and $null -ne $body[$k]) {
                    $settings[$k] = [string]$body[$k]
                }
            }
            if ($body.ContainsKey('defaultChatMode') -and -not $body.ContainsKey('chatMode')) {
                $settings['chatMode'] = [string]$body['defaultChatMode']
            } elseif ($body.ContainsKey('chatMode') -and -not $body.ContainsKey('defaultChatMode')) {
                $settings['defaultChatMode'] = [string]$body['chatMode']
            }
            foreach ($bk in @('confirmWrites', 'webSearchEnabled')) {
                if ($body.ContainsKey($bk)) {
                    $settings[$bk] = [bool]$body[$bk]
                }
            }
            Save-SettingsStore $settings
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{ ok = $true; settings = $settings }
            return $null
        }

        if ($urlPath -eq '/api/llm/usage' -and $method -eq 'GET') {
            $store = Load-ProfilesStore
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{
                ok     = $true
                ledger = (Get-MordorUsageSummary ([string]$store.activeProfileId))
            }
            return $null
        }

        if ($urlPath -eq '/api/llm/models' -and ($method -eq 'GET' -or $method -eq 'POST')) {
            $body = $(if ($method -eq 'POST') { Read-RequestJson $req } else { @{} })
            return (Start-DiscoverModelsJob -Ctx $Ctx -Body $body)
        }

        if ($urlPath -eq '/api/ontologies/sync' -and ($method -eq 'GET' -or $method -eq 'POST')) {
            $body = $(if ($method -eq 'POST') { Read-RequestJson $req } else { @{} })
            return (Start-OntologiesSyncJob -Ctx $Ctx -Body $body)
        }

        if ($urlPath -eq '/api/llm/chat' -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload (Invoke-MordorLlmChat $body)
            return $null
        }

        if ($urlPath -eq '/api/llm/compact' -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload (Invoke-MordorLlmCompact $body)
            return $null
        }

        if ($urlPath -eq '/api/docs/parse' -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            $fName = ([string]$body['fileName']).Trim()
            $bytes = $null
            if ($body['base64']) {
                $bytes = [Convert]::FromBase64String([string]$body['base64'])
                if ($bytes.Length -gt 20971520) { throw 'Attached document exceeds 20 MB limit.' }
            } elseif ($body['filePath']) {
                $fp = [string]$body['filePath']
                if (-not (Test-Path -LiteralPath $fp -PathType Leaf)) { throw "File not found: $fp" }
                $bytes = [System.IO.File]::ReadAllBytes($fp)
                if (-not $fName) { $fName = [System.IO.Path]::GetFileName($fp) }
            } else {
                throw 'Provide base64 or filePath for document parsing.'
            }
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload (Extract-MordorDocumentBytes -FileName $fName -Bytes $bytes)
            return $null
        }

        if ($urlPath -eq '/api/workspace/pick-folder' -and $method -eq 'POST') {
            $settings = Load-SettingsStore
            $chosen = Invoke-MordorFolderPicker ([string]$settings['workspaceFolder'])
            if (-not [string]::IsNullOrWhiteSpace($chosen)) {
                $settings['workspaceFolder'] = $chosen
                Save-SettingsStore $settings
                $cnt = @(Get-ChildItem -LiteralPath $chosen -Force -ErrorAction SilentlyContinue | Select-Object -First 200).Count
                Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{ ok = $true; picked = $true; workspaceFolder = $chosen; itemCount = $cnt }
            } else {
                Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{ ok = $true; picked = $false; workspaceFolder = [string]$settings['workspaceFolder'] }
            }
            return $null
        }

        if ($urlPath -eq '/api/workspace/set' -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            $settings = Load-SettingsStore
            $rawPath = ''
            if ($body -and $null -ne $body['workspaceFolder']) {
                $rawPath = ([string]$body['workspaceFolder']).Trim().Trim('"')
            }
            if ([string]::IsNullOrWhiteSpace($rawPath)) {
                $settings['workspaceFolder'] = ''
                Save-SettingsStore $settings
                Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{ ok = $true; workspaceFolder = ''; itemCount = 0 }
                return $null
            }
            if (-not (Test-Path -LiteralPath $rawPath -PathType Container)) {
                Send-MordorJson -Ctx $Ctx -StatusCode 400 -Payload @{ ok = $false; error = "Folder not found: $rawPath" }
                return $null
            }
            $fullDir = [System.IO.Path]::GetFullPath($rawPath).TrimEnd('\')
            if ($fullDir.Length -eq 2 -and $fullDir[1] -eq ':') { $fullDir += '\' }
            $settings['workspaceFolder'] = $fullDir
            Save-SettingsStore $settings
            $cnt = @(Get-ChildItem -LiteralPath $fullDir -Force -ErrorAction SilentlyContinue | Select-Object -First 200).Count
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{ ok = $true; workspaceFolder = $fullDir; itemCount = $cnt }
            return $null
        }

        if ($urlPath -eq '/api/workspace/op' -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            $settings = Load-SettingsStore
            $opName = $(if ($body['op']) { [string]$body['op'] } else { 'list' })
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload (Invoke-MordorWorkspaceOp -Op $opName -Body $body -Settings $settings)
            return $null
        }

        if ($urlPath -eq '/api/workspace/exec' -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            $settings = Load-SettingsStore
            $cmdText = [string]$body['command']
            if ([string]::IsNullOrWhiteSpace($cmdText)) {
                Send-MordorJson -Ctx $Ctx -StatusCode 400 -Payload @{ ok = $false; error = 'command is required.' }
                return $null
            }
            $workDir = [string]$settings['workspaceFolder']
            if ([string]::IsNullOrWhiteSpace($workDir) -or (-not (Test-Path -LiteralPath $workDir -PathType Container))) {
                $workDir = [Environment]::GetFolderPath('UserProfile')
            }
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = (Join-Path $PSHome 'powershell.exe')
            $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($cmdText))
            $psi.Arguments = "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $enc"
            $psi.WorkingDirectory = $workDir
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $proc = [System.Diagnostics.Process]::Start($psi)
            $outTask = $proc.StandardOutput.ReadToEndAsync()
            $errTask = $proc.StandardError.ReadToEndAsync()
            $exited = $proc.WaitForExit(30000)
            if (-not $exited) {
                try { $proc.Kill() } catch { }
                Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{ ok = $false; timedOut = $true; exitCode = -1; cwd = $workDir; stdout = ''; stderr = 'Command timed out after 30 seconds.' }
                return $null
            }
            $stdout = $outTask.GetAwaiter().GetResult()
            $stderr = $errTask.GetAwaiter().GetResult()
            if ($stdout.Length -gt 24000) { $stdout = $stdout.Substring(0, 24000) + "`n...[truncated]" }
            if ($stderr.Length -gt 8000)  { $stderr = $stderr.Substring(0, 8000) + "`n...[truncated]" }
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{
                ok       = ($proc.ExitCode -eq 0)
                exitCode = $proc.ExitCode
                cwd      = $workDir
                stdout   = $stdout
                stderr   = $stderr
            }
            return $null
        }

        if ($urlPath -eq '/api/web/search' -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            $settings = Load-SettingsStore
            $max = $(if ($body['max']) { [int]$body['max'] } else { 6 })
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload (Invoke-MordorWebSearch -Query ([string]$body['query']) -MaxResults $max -Settings $settings)
            return $null
        }

        if ($urlPath -eq '/api/web/fetch' -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            $settings = Load-SettingsStore
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload (Invoke-MordorWebFetch -Url ([string]$body['url']) -Settings $settings)
            return $null
        }

        if ($urlPath -eq '/api/chats' -and $method -eq 'GET') {
            $threads = Load-ChatsStore
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{ ok = $true; threads = $threads }
            return $null
        }

        if ($urlPath -eq '/api/chats/save' -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            if ($body.ContainsKey('threads') -and $null -ne $body['threads']) {
                $bulk = New-Object System.Collections.ArrayList
                foreach ($t in @($body['threads'])) {
                    if ($t) { [void]$bulk.Add($t) }
                    if ($bulk.Count -ge 100) { break }
                }
                $arr = [object[]]$bulk.ToArray()
                Save-ChatsStore $arr
                Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{ ok = $true; threads = $arr }
                return $null
            }

            $act = $(if ($body['action']) { [string]$body['action'] } else { 'upsert' })
            $existing = New-Object System.Collections.ArrayList
            foreach ($t in (Load-ChatsStore)) { if ($t) { [void]$existing.Add($t) } }

            if ($act -eq 'clear') {
                $existing.Clear()
            } elseif ($act -eq 'delete') {
                $tid = [string]$body['id']
                $next = New-Object System.Collections.ArrayList
                foreach ($t in $existing) {
                    if ([string]$t['id'] -ne $tid) { [void]$next.Add($t) }
                }
                $existing = $next
            } elseif ($act -eq 'upsert' -and $body['thread']) {
                $thr = $body['thread']
                $tid = [string]$thr['id']
                $replaced = $false
                for ($i = 0; $i -lt $existing.Count; $i++) {
                    if ([string]$existing[$i]['id'] -eq $tid) {
                        $existing[$i] = $thr
                        $replaced = $true
                        break
                    }
                }
                if (-not $replaced) {
                    $existing.Insert(0, $thr)
                }
                while ($existing.Count -gt 100) { $existing.RemoveAt($existing.Count - 1) }
            }

            $arr = [object[]]$existing.ToArray()
            Save-ChatsStore $arr
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{ ok = $true; threads = $arr }
            return $null
        }

        if ($urlPath -eq '/api/palantir/test' -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            return (Start-ConnectionTestJob -Ctx $Ctx -Body $body)
        }

        if (($urlPath -eq '/api/palantir/proxy' -or $urlPath -eq '/api/palantir/request') -and $method -eq 'POST') {
            $body = Read-RequestJson $req
            return (Start-PalantirProxyJob -Ctx $Ctx -Body $body)
        }

        if ($urlPath -eq '/api/shutdown' -and $method -eq 'POST') {
            $script:KeepRunning = $false
            Send-MordorJson -Ctx $Ctx -StatusCode 200 -Payload @{ ok = $true; message = 'Mordor relay stopping.' }
            return $null
        }

        Send-MordorJson -Ctx $Ctx -StatusCode 404 -Payload @{ ok = $false; error = "Unknown API endpoint: $urlPath" }
        return $null
    } catch {
        Send-MordorJson -Ctx $Ctx -StatusCode 400 -Payload @{
            ok    = $false
            error = $_.Exception.Message
        }
        return $null
    }
}

# ---- Start Loopback HttpListener with Non-Blocking Async Job Loop ----

$existingRelay = Test-MordorRelay -Port $Port
if ($existingRelay) {
    Write-Host "Mordor relay is already running on http://127.0.0.1:$Port (PID $($existingRelay['pid']))." -ForegroundColor Cyan
    exit 0
}

$listener = New-Object System.Net.HttpListener
$prefix = "http://127.0.0.1:$Port/"
$listener.Prefixes.Add($prefix)
$listener.Start()
Write-Host "Mordor relay listening on $prefix (AppDir: $AppDir)" -ForegroundColor Green

$pendingJobs = New-Object System.Collections.ArrayList
$acceptAsync = $listener.BeginGetContext($null, $null)

try {
    while ($script:KeepRunning -and $listener.IsListening) {
        $waitMs = $(if ($pendingJobs.Count -gt 0) { 15 } else { 250 })
        [void]$acceptAsync.AsyncWaitHandle.WaitOne($waitMs)

        if ($acceptAsync.IsCompleted) {
            $ctx = $null
            try {
                $ctx = $listener.EndGetContext($acceptAsync)
            } catch {
                if (-not $script:KeepRunning) { break }
            }
            if ($script:KeepRunning -and $listener.IsListening) {
                $acceptAsync = $listener.BeginGetContext($null, $null)
            }
            if ($ctx) {
                $job = Handle-IncomingContext -Ctx $ctx
                if ($null -ne $job) {
                    [void]$pendingJobs.Add($job)
                }
            }
        }

        # Complete or advance any finished outbound Palantir HTTP tasks without blocking the relay
        for ($i = $pendingJobs.Count - 1; $i -ge 0; $i--) {
            $j = $pendingJobs[$i]
            $kind = $(if ($j.ContainsKey('Kind')) { [string]$j.Kind } else { 'proxy' })
            if ($kind -eq 'test') {
                if ($j.OntTask.IsCompleted -and $j.UsrTask.IsCompleted) {
                    $pendingJobs.RemoveAt($i)
                    Complete-ConnectionTestJob -Job $j
                }
            } elseif ($kind -eq 'ontologies') {
                if ($j.Task.IsCompleted) {
                    $pendingJobs.RemoveAt($i)
                    Complete-OntologiesSyncJob -Job $j
                }
            } elseif ($kind -eq 'discover') {
                try {
                    $donePayload = Step-MordorDiscoverState $j.State
                    if ($null -ne $donePayload) {
                        $pendingJobs.RemoveAt($i)
                        try {
                            Send-MordorJson -Ctx $j.Ctx -StatusCode 200 -Payload $donePayload
                        } finally {
                            Dispose-MordorDiscoverState $j.State
                        }
                    }
                } catch {
                    $pendingJobs.RemoveAt($i)
                    try {
                        Send-MordorJson -Ctx $j.Ctx -StatusCode 200 -Payload @{
                            ok     = $false
                            error  = $_.Exception.GetBaseException().Message
                            models = @()
                        }
                    } finally {
                        Dispose-MordorDiscoverState $j.State
                    }
                }
            } else {
                if ($j.Task.IsCompleted) {
                    $pendingJobs.RemoveAt($i)
                    Complete-PalantirProxyJob -Job $j
                }
            }
        }
    }
} finally {
    foreach ($j in $pendingJobs) {
        try {
            if ($j.ContainsKey('Kind') -and $j.Kind -eq 'discover' -and $j.State) {
                Dispose-MordorDiscoverState $j.State
            }
        } catch { }
    }
    try { $listener.Stop() } catch { }
    try { $listener.Close() } catch { }
    foreach ($kv in $script:HttpClients.GetEnumerator()) {
        try { $kv.Value.Dispose() } catch { }
    }
}
