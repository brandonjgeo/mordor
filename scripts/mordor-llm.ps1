# Mordor - Dynamic Palantir Foundry Model Discovery & Multi-Shape LLM Engine (PS 5.1)
# Dynamic Foundry model probing (empty zero-token probes + paginated LMS function search),
# per-model dynamic reasoning capabilities, OpenAI Responses/Chat, Gemini, LMS Functions, and Anthropic.

$script:MordorCatalogVersion = 2

function New-MordorCandidate([string]$Id, [string]$Label, [string]$Group, [string]$Shape, [int]$Ctx, [string[]]$Wires, [hashtable]$Reasoning) {
    return @{
        id            = $Id
        label         = $Label
        group         = $Group
        shape         = $Shape
        contextWindow = $Ctx
        wires         = $Wires
        reasoning     = $Reasoning
        capabilities  = (Get-MordorModelCapabilities -ModelId $Id -Shape $Shape)
    }
}

function Get-MordorNormalizedKey([string]$Value) {
    if ([string]::IsNullOrWhiteSpace($Value)) { return '' }
    return ([regex]::Replace($Value.ToLowerInvariant(), '[^a-z0-9]', ''))
}

function Get-MordorModelCapabilities([string]$ModelId, [string]$Shape = 'openai', [string[]]$LmsFunctions = @()) {
    $id = ([string]$ModelId).Trim().ToLowerInvariant()
    $sh = ([string]$Shape).Trim().ToLowerInvariant()
    if (-not $sh) {
        if ($id -match '^gemini') { $sh = 'gemini' }
        elseif ($id -match '^claude') { $sh = 'anthropic' }
        elseif ($id -match '^(llama|mistral|mixtral|qwen|gemma|cohere|command)') { $sh = 'function' }
        else { $sh = 'openai' }
    }
    if ($sh -eq 'openai') {
        $vision = $(if ($id -match '^o3-mini($|[-.])') { 'none' } else { 'native' })
        $route = $(if ($id -match '^gpt-5') { 'openai-responses' } else { 'openai-chat' })
        return @{
            vision    = $vision
            tools     = 'native'
            streaming = $true
            route     = $route
        }
    }
    if ($sh -eq 'gemini') {
        return @{
            vision    = 'native'
            tools     = 'native'
            streaming = $true
            route     = 'gemini'
        }
    }
    if ($sh -eq 'anthropic') {
        return @{
            vision    = 'native'
            tools     = 'native'
            streaming = $true
            route     = 'anthropic'
        }
    }
    $lmsVision = 'none'
    foreach ($fnName in @($LmsFunctions)) {
        if ([string]$fnName -match 'Vision') { $lmsVision = 'native'; break }
    }
    return @{
        vision       = $lmsVision
        tools        = 'none'
        streaming    = $false
        route        = 'foundry-lms'
        lmsFunctions = @($LmsFunctions)
    }
}

function Add-MordorModelMetadata($ModelObj) {
    if (-not $ModelObj) { return $ModelObj }
    $id = [string]$ModelObj['id']
    $sh = [string]$ModelObj['shape']
    $out = @{}
    foreach ($k in $ModelObj.Keys) { $out[$k] = $ModelObj[$k] }
    if (-not $out['capabilities'] -or -not ($out['capabilities'] -is [System.Collections.IDictionary])) {
        $out['capabilities'] = Get-MordorModelCapabilities -ModelId $id -Shape $sh
    }
    if (-not $out['reasoning'] -or -not ($out['reasoning'] -is [System.Collections.IDictionary])) {
        $out['reasoning'] = Get-MordorReasoningSpec $id $sh
    }
    if (-not $out['label']) { $out['label'] = $id }
    $out['group'] = 'Foundry'
    return $out
}

function Normalize-MordorModelList($Models) {
    $list = New-Object System.Collections.ArrayList
    foreach ($m in @($Models)) {
        if ($m -and ($m -is [System.Collections.IDictionary])) {
            [void]$list.Add((Add-MordorModelMetadata $m))
        }
    }
    return ,[object[]]$list.ToArray()
}

function Get-MordorReasoningSpec([string]$ModelId, [string]$Shape = 'openai') {
    $id = ([string]$ModelId).Trim().ToLowerInvariant()
    if ($id -match '^gpt-5\.6') {
        return @{ mode = 'openai'; default = 'medium'; levels = @(@{value='none';label='None'},@{value='low';label='Low'},@{value='medium';label='Medium'},@{value='high';label='High'},@{value='xhigh';label='Extra High'},@{value='max';label='Max'}) }
    }
    if ($id -match '^gpt-5\.(2|3|4|5)') {
        return @{ mode = 'openai'; default = 'medium'; levels = @(@{value='none';label='None'},@{value='low';label='Low'},@{value='medium';label='Medium'},@{value='high';label='High'},@{value='xhigh';label='Extra High'}) }
    }
    if ($id -match '^gpt-5') {
        return @{ mode = 'openai'; default = 'medium'; levels = @(@{value='none';label='None'},@{value='low';label='Low'},@{value='medium';label='Medium'},@{value='high';label='High'}) }
    }
    if ($id -match '^(o3|o4|gpt-oss)') {
        return @{ mode = 'openai'; default = 'medium'; levels = @(@{value='low';label='Low'},@{value='medium';label='Medium'},@{value='high';label='High'}) }
    }
    if ($id -match '^gemini-4-hydrogen') {
        return @{ mode = 'thinkingLevel'; default = 'medium'; levels = @(@{value='minimal';label='Minimal'},@{value='low';label='Low'},@{value='medium';label='Medium'},@{value='high';label='High'},@{value='xhigh';label='Extra High'}) }
    }
    if ($id -match '^gemini-4-neon') {
        return @{ mode = 'thinkingLevel'; default = 'medium'; levels = @(@{value='low';label='Low'},@{value='medium';label='Medium'},@{value='high';label='High'},@{value='xhigh';label='Extra High'}) }
    }
    if ($id -match '^gemini-(3\.5-flash|3\.1-flash-lite|3-flash)') {
        return @{ mode = 'thinkingLevel'; default = 'medium'; levels = @(@{value='minimal';label='Minimal'},@{value='low';label='Low'},@{value='medium';label='Medium'},@{value='high';label='High'}) }
    }
    if ($id -match '^gemini-(3|4)') {
        return @{ mode = 'thinkingLevel'; default = 'medium'; levels = @(@{value='low';label='Low'},@{value='medium';label='Medium'},@{value='high';label='High'}) }
    }
    if ($id -match '^gemini-2\.5-pro') {
        return @{ mode = 'thinkingBudget'; default = 'medium'; levels = @(@{value='low';label='Low'},@{value='medium';label='Medium'},@{value='high';label='High'}) }
    }
    if ($id -match '^gemini-2\.5') {
        return @{ mode = 'thinkingBudget'; default = 'medium'; levels = @(@{value='none';label='Off'},@{value='low';label='Low'},@{value='medium';label='Medium'},@{value='high';label='High'}) }
    }
    if ($id -match '^claude-.*(4-6|4-7|4-8|5)') {
        return @{ mode = 'anthropic'; default = 'medium'; levels = @(@{value='low';label='Low'},@{value='medium';label='Medium'},@{value='high';label='High'}) }
    }
    if ($id -match '^(gpt-4|gpt-3|meta-llama|llama|mistral|mixtral|cohere|command|qwen|gemma)') {
        return @{ mode = 'none'; default = ''; levels = @() }
    }
    return @{ mode = 'none'; default = ''; levels = @() }
}

function Get-MordorCandidateCatalog {
    $ridPfx = 'ri.language-model-service..language-model.'
    # Full Foundry model catalog ordering (flat presentation, no developer optgroups)
    $raw = @(
        # OpenAI models on Foundry LLM Proxy
        @('gpt-5.6-sol', 'gpt-5.6-sol', 'Foundry', 'openai', 400000, 'gpt-5-6-sol'),
        @('gpt-5.6-terra', 'gpt-5.6-terra', 'Foundry', 'openai', 400000, 'gpt-5-6-terra'),
        @('gpt-5.6-luna', 'gpt-5.6-luna', 'Foundry', 'openai', 400000, 'gpt-5-6-luna'),
        @('gpt-5.5', 'gpt-5.5', 'Foundry', 'openai', 400000, 'gpt-5-5'),
        @('gpt-5.4', 'gpt-5.4', 'Foundry', 'openai', 400000, 'gpt-5-4'),
        @('gpt-5.4-mini', 'gpt-5.4-mini', 'Foundry', 'openai', 400000, 'gpt-5-4-mini'),
        @('gpt-5.4-nano', 'gpt-5.4-nano', 'Foundry', 'openai', 400000, 'gpt-5-4-nano'),
        @('gpt-5.3-codex', 'gpt-5.3-codex', 'Foundry', 'openai', 400000, 'gpt-5-3-codex'),
        @('gpt-5.2', 'gpt-5.2', 'Foundry', 'openai', 400000, 'gpt-5-2'),
        @('gpt-5.1', 'gpt-5.1', 'Foundry', 'openai', 400000, 'gpt-5-1'),
        @('gpt-5.1-codex', 'gpt-5.1-codex', 'Foundry', 'openai', 400000, 'gpt-5-1-codex'),
        @('gpt-5.1-codex-mini', 'gpt-5.1-codex-mini', 'Foundry', 'openai', 400000, 'gpt-5-1-codex-mini'),
        @('gpt-5', 'gpt-5', 'Foundry', 'openai', 400000, 'gpt-5'),
        @('gpt-5-pro', 'gpt-5-pro', 'Foundry', 'openai', 400000, 'gpt-5-pro'),
        @('gpt-5-codex', 'gpt-5-codex', 'Foundry', 'openai', 400000, 'gpt-5-codex'),
        @('gpt-5-mini', 'gpt-5-mini', 'Foundry', 'openai', 400000, 'gpt-5-mini'),
        @('gpt-5-nano', 'gpt-5-nano', 'Foundry', 'openai', 400000, 'gpt-5-nano'),
        @('o3', 'o3', 'Foundry', 'openai', 200000, 'o3'),
        @('o4-mini', 'o4-mini', 'Foundry', 'openai', 200000, 'o4-mini'),
        @('o3-mini', 'o3-mini', 'Foundry', 'openai', 200000, 'o3-mini'),
        @('gpt-4.1', 'gpt-4.1', 'Foundry', 'openai', 1000000, 'gpt-4-1'),
        @('gpt-4.1-mini', 'gpt-4.1-mini', 'Foundry', 'openai', 1000000, 'gpt-4-1-mini'),
        @('gpt-4.1-nano', 'gpt-4.1-nano', 'Foundry', 'openai', 1000000, 'gpt-4-1-nano'),
        @('gpt-4o', 'gpt-4o', 'Foundry', 'openai', 128000, 'gpt-4o'),
        @('gpt-4o-mini', 'gpt-4o-mini', 'Foundry', 'openai', 128000, 'gpt-4o-mini'),
        # Gemini 4 / 3.x / 2.5 models on Foundry LLM Proxy
        @('gemini-4-argon', 'gemini-4-argon', 'Foundry', 'gemini', 1000000, 'gemini-4-argon'),
        @('gemini-4-neon', 'gemini-4-neon', 'Foundry', 'gemini', 1000000, 'gemini-4-neon'),
        @('gemini-4-carbon', 'gemini-4-carbon', 'Foundry', 'gemini', 1000000, 'gemini-4-carbon'),
        @('gemini-4-hydrogen', 'gemini-4-hydrogen', 'Foundry', 'gemini', 1000000, 'gemini-4-hydrogen'),
        @('gemini-3.8-flash', 'gemini-3.8-flash', 'Foundry', 'gemini', 1000000, 'gemini-3-8-flash'),
        @('gemini-3.7-flash', 'gemini-3.7-flash', 'Foundry', 'gemini', 1000000, 'gemini-3-7-flash'),
        @('gemini-3.6-flash', 'gemini-3.6-flash', 'Foundry', 'gemini', 1000000, 'gemini-3-6-flash'),
        @('gemini-3.5-pro', 'gemini-3.5-pro', 'Foundry', 'gemini', 1000000, 'gemini-3-5-pro'),
        @('gemini-3.5-flash', 'gemini-3.5-flash', 'Foundry', 'gemini', 1000000, 'gemini-3-5-flash'),
        @('gemini-3.5-flash-lite', 'gemini-3.5-flash-lite', 'Foundry', 'gemini', 1000000, 'gemini-3-5-flash-lite'),
        @('gemini-3.1-pro-preview', 'gemini-3.1-pro-preview', 'Foundry', 'gemini', 1000000, 'gemini-3-1-pro-preview'),
        @('gemini-3.1-pro', 'gemini-3.1-pro', 'Foundry', 'gemini', 1000000, 'gemini-3-1-pro'),
        @('gemini-3.1-flash-lite', 'gemini-3.1-flash-lite', 'Foundry', 'gemini', 1000000, 'gemini-3-1-flash-lite'),
        @('gemini-3-flash', 'gemini-3-flash', 'Foundry', 'gemini', 1000000, 'gemini-3-flash'),
        @('gemini-3-flash-preview', 'gemini-3-flash-preview', 'Foundry', 'gemini', 1000000, 'gemini-3-flash-preview'),
        @('gemini-2.5-pro', 'gemini-2.5-pro', 'Foundry', 'gemini', 1000000, 'gemini-2-5-pro'),
        @('gemini-2.5-flash', 'gemini-2.5-flash', 'Foundry', 'gemini', 1000000, 'gemini-2-5-flash'),
        @('gemini-2.5-flash-lite', 'gemini-2.5-flash-lite', 'Foundry', 'gemini', 1000000, 'gemini-2-5-flash-lite'),
        # Anthropic models (when enabled on enrollment proxy)
        @('claude-opus-4-6', 'claude-opus-4-6', 'Foundry', 'anthropic', 200000, 'claude-opus-4-6'),
        @('claude-sonnet-4-6', 'claude-sonnet-4-6', 'Foundry', 'anthropic', 200000, 'claude-sonnet-4-6'),
        @('claude-haiku-4-5', 'claude-haiku-4-5', 'Foundry', 'anthropic', 200000, 'claude-haiku-4-5'),
        @('claude-opus-4-5', 'claude-opus-4-5', 'Foundry', 'anthropic', 200000, 'claude-opus-4-5'),
        @('claude-sonnet-4-5', 'claude-sonnet-4-5', 'Foundry', 'anthropic', 200000, 'claude-sonnet-4-5'),
        @('claude-3-7-sonnet', 'claude-3-7-sonnet', 'Foundry', 'anthropic', 200000, 'claude-3-7-sonnet'),
        @('claude-3-5-sonnet-v2', 'claude-3-5-sonnet-v2', 'Foundry', 'anthropic', 200000, 'claude-3-5-sonnet-v2'),
        @('claude-3-5-haiku', 'claude-3-5-haiku', 'Foundry', 'anthropic', 200000, 'claude-3-5-haiku'),
        # Palantir-hosted open-source LMS function models (Pass 3)
        @('llama-3.3-70b-instruct', 'llama-3.3-70b-instruct', 'Foundry', 'function', 128000, 'llama3370binstruct'),
        @('llama-3.1-8b-instruct', 'llama-3.1-8b-instruct', 'Foundry', 'function', 128000, 'llama318binstruct'),
        @('mistral-small-24b-instruct', 'mistral-small-24b-instruct', 'Foundry', 'function', 32000, 'mistralsmall24binstruct')
    )
    $list = New-Object System.Collections.ArrayList
    foreach ($r in $raw) {
        $wires = $(if ($r[3] -eq 'function') { @($r[5]) } else { @($r[0], ($ridPfx + $r[5])) })
        [void]$list.Add((New-MordorCandidate -Id $r[0] -Label $r[1] -Group $r[2] -Shape $r[3] -Ctx $r[4] -Wires $wires -Reasoning (Get-MordorReasoningSpec $r[0] $r[3])))
    }
    return ,[object[]]$list.ToArray()
}

function Classify-MordorFunctionCheck([int]$Status, [string]$Raw) {
    if ($Status -eq 200) { return 'on' }
    if ($Status -eq 401) { return 'auth' }
    if ($Status -eq 403) { return 'forbidden' }
    $errName = ''
    try {
        $d = ConvertFrom-MordorJson $Raw
        if ($d -and $d['errorName']) { $errName = [string]$d['errorName'] }
    } catch { }
    if ($Status -eq 500 -and $errName -eq 'Default:Internal') { return 'off' }
    if ($Status -eq 404 -and ($errName -eq 'QueryNotFound' -or $errName -eq 'Functions:QueryNotFound')) { return 'off' }
    return 'unknown'
}

$script:MordorGeminiPathSeg = 'goo' + 'gle'

function Get-MordorProxyUrl([string]$BaseUrl, [string]$Shape, [string]$Wire, [bool]$UseResponses = $false) {
    $b = $BaseUrl.TrimEnd('/')
    if ($Shape -eq 'gemini') {
        return "$b/api/v2/llm/proxy/$($script:MordorGeminiPathSeg)/v1/models/$([Uri]::EscapeDataString($Wire)):generateContent"
    }
    if ($Shape -eq 'anthropic') {
        return "$b/api/v2/llm/proxy/anthropic/v1/messages"
    }
    if ($Shape -eq 'function') {
        return "$b/api/v2/functions/queries/com.foundry.languagemodelservice.models.$Wire.CreateChatCompletion/execute?preview=true"
    }
    if ($UseResponses) {
        return "$b/api/v2/llm/proxy/openai/v1/responses"
    }
    return "$b/api/v2/llm/proxy/openai/v1/chat/completions"
}

function Test-MordorUsesResponses([string]$ModelId) {
    return ([string]$ModelId -match '^gpt-5')
}

function Classify-MordorProbe([int]$Status, [string]$Raw) {
    if ($Status -eq 401 -or $Status -eq 403) { return 'auth' }
    if ($Status -ge 200 -and $Status -lt 300) { return 'available' }
    if ($Status -eq 404) { return 'absent' }
    $errName = ''
    try {
        $d = ConvertFrom-MordorJson $Raw
        if ($d -and $d['errorName']) { $errName = [string]$d['errorName'] }
    } catch { }
    if ($errName -match 'ProxyModelNotFound|LanguageModelNotAvailable|NotFound') { return 'absent' }
    if ($Status -eq 400 -and ($errName -eq 'LanguageModelService:LlmHttpClientError' -or $Raw -match 'messages|contents|empty|invalid|required')) {
        return 'available'
    }
    return 'unknown'
}

function Start-MordorAsyncJsonPost($Client, [string]$Url, [string]$Token, $PayloadObj, [int]$TimeoutMs = 10000) {
    $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Post, $Url)
    $req.Headers.TryAddWithoutValidation('Authorization', "Bearer $Token") | Out-Null
    $req.Headers.TryAddWithoutValidation('Accept', 'application/json') | Out-Null
    $json = ConvertTo-MordorJson $PayloadObj
    $req.Content = New-Object System.Net.Http.StringContent($json, [System.Text.Encoding]::UTF8, 'application/json')
    $cts = New-Object System.Threading.CancellationTokenSource($TimeoutMs)
    try {
        $task = $Client.SendAsync($req, [System.Net.Http.HttpCompletionOption]::ResponseContentRead, $cts.Token)
        return @{ req = $req; cts = $cts; task = $task; initError = '' }
    } catch {
        try { $cts.Dispose() } catch { }
        try { $req.Dispose() } catch { }
        return @{ req = $null; cts = $null; task = $null; initError = $_.Exception.Message }
    }
}

function Complete-MordorAsyncPost($Handle) {
    if (-not $Handle) { return @{ status = 0; raw = '' } }
    if ($Handle.initError) { return @{ status = 0; raw = [string]$Handle.initError } }
    try {
        $resp = $Handle.task.GetAwaiter().GetResult()
        try {
            $code = [int]$resp.StatusCode
            $txt = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            return @{ status = $code; raw = $txt }
        } finally { $resp.Dispose() }
    } catch {
        return @{ status = 0; raw = $_.Exception.GetBaseException().Message }
    } finally {
        if ($Handle.cts) { try { $Handle.cts.Dispose() } catch { } }
        if ($Handle.req) { try { $Handle.req.Dispose() } catch { } }
    }
}

function Dispose-MordorAsyncHandle($Handle) {
    if (-not $Handle) { return }
    if ($Handle.cts) { try { $Handle.cts.Cancel(); $Handle.cts.Dispose() } catch { } }
    if ($Handle.req) { try { $Handle.req.Dispose() } catch { } }
}

function Format-MordorLlmError([int]$Status, [string]$Raw, [string]$ModelId) {
    $detail = $Raw
    try {
        $d = ConvertFrom-MordorJson $Raw
        if ($d) {
            if ($d['parameters'] -and $d['parameters']['responseBody']) {
                $detail = [string]$d['parameters']['responseBody']
                try {
                    $inner = ConvertFrom-MordorJson $detail
                    if ($inner -and $inner['error'] -and $inner['error']['message']) { $detail = [string]$inner['error']['message'] }
                } catch { }
            } elseif ($d['error'] -and $d['error']['message']) {
                $detail = [string]$d['error']['message']
            } elseif ($d['errorName']) {
                $detail = "$($d['errorName']): $($d['errorCode'])"
            }
        }
    } catch { }
    if ($detail.Length -gt 480) { $detail = $detail.Substring(0, 480) + '...' }
    if ($Status -eq 401) { return "HTTP 401 Unauthorized - your Palantir token expired or is invalid. Update it in Settings. ($detail)" }
    if ($Status -eq 403) { return "HTTP 403 Forbidden - your account lacks permission for model '$ModelId'. ($detail)" }
    if ($Status -eq 404) { return "HTTP 404 - model '$ModelId' is not enabled on this Palantir instance. Click Sync Models to refresh available models. ($detail)" }
    if ($Status -eq 429) { return "HTTP 429 Rate limited by Palantir Foundry - wait a moment and retry. ($detail)" }
    return "Palantir LLM HTTP $Status for '$ModelId': $detail"
}

function Get-MordorProbeBody([string]$Shape, [string]$Wire) {
    if ($Shape -eq 'gemini') { return @{ contents = @() } }
    if ($Shape -eq 'anthropic') { return @{ model = $Wire; max_tokens = 1; messages = @() } }
    return @{ model = $Wire; messages = @() }
}

function Test-MordorHandlesReady($Handles) {
    if (-not $Handles -or $Handles.Count -eq 0) { return $true }
    foreach ($item in $Handles) {
        if ($item.h -and $item.h.task -and (-not $item.h.task.IsCompleted)) {
            return $false
        }
    }
    return $true
}

function Start-MordorProxyProbeWave($State, $Candidates, [int]$StartIdx, [int]$WireIndex) {
    $handles = New-Object System.Collections.ArrayList
    $end = [Math]::Min($StartIdx + $State.BatchSize, $Candidates.Count)
    for ($j = $StartIdx; $j -lt $end; $j++) {
        $cand = $Candidates[$j]
        $wire = [string]$cand.wires[$WireIndex]
        $url = Get-MordorProxyUrl -BaseUrl $State.Conn.baseUrl -Shape $cand.shape -Wire $wire
        $probeBody = Get-MordorProbeBody -Shape $cand.shape -Wire $wire
        $h = Start-MordorAsyncJsonPost -Client $State.Conn.client -Url $url -Token $State.Conn.token -PayloadObj $probeBody -TimeoutMs 10000
        [void]$handles.Add(@{ cand = $cand; wire = $wire; h = $h })
    }
    return ,$handles
}

function Start-MordorLmsRegistryPage($State, [string]$NextToken) {
    $fnBody = @{
        filter   = @{ type = 'stringFields'; stringFields = @{ query = 'languagemodelservice' } }
        pageSize = 100
    }
    if (-not [string]::IsNullOrWhiteSpace($NextToken)) {
        $fnBody['pageToken'] = $NextToken
    }
    return (Start-MordorAsyncJsonPost -Client $State.Conn.client -Url "$($State.Conn.baseUrl)/function-registry/api/functions/search" -Token $State.Conn.token -PayloadObj $fnBody -TimeoutMs 12000)
}

function Start-MordorLmsProbeWave($State, [int]$StartIdx) {
    $fnProbePayload = @{
        parameters = @{
            messages = @(@{ role = 'USER'; content = 'Reply with OK.' })
            params   = @{ temperature = 0; maxTokens = 16 }
        }
    }
    $handles = New-Object System.Collections.ArrayList
    $end = [Math]::Min($StartIdx + $State.FnBatchSize, $State.FnQueue.Count)
    for ($j = $StartIdx; $j -lt $end; $j++) {
        $fq = $State.FnQueue[$j]
        $u = Get-MordorProxyUrl -BaseUrl $State.Conn.baseUrl -Shape 'function' -Wire $fq.wire
        [void]$handles.Add(@{ item = $fq; h = (Start-MordorAsyncJsonPost -Client $State.Conn.client -Url $u -Token $State.Conn.token -PayloadObj $fnProbePayload -TimeoutMs 12000) })
    }
    return ,$handles
}

function Dispose-MordorDiscoverState($State) {
    if (-not $State) { return }
    if ($State.Handles) {
        foreach ($item in $State.Handles) {
            if ($item -and $item.h) { Dispose-MordorAsyncHandle $item.h }
        }
        $State.Handles = $null
    }
    if ($State.RegHandle) {
        Dispose-MordorAsyncHandle $State.RegHandle
        $State.RegHandle = $null
    }
    if ($State.Conn) { $State.Conn.token = $null }
}

function New-MordorDiscoverState($Body) {
    $profileId = $(if ($Body -and $Body['profileId']) { [string]$Body['profileId'] } else { '' })
    $conn = Resolve-ActivePalantirConnection $profileId
    try {
        if ([System.Net.ServicePointManager]::DefaultConnectionLimit -lt 64) {
            [System.Net.ServicePointManager]::DefaultConnectionLimit = 64
        }
        $sp = [System.Net.ServicePointManager]::FindServicePoint([Uri]$conn.baseUrl)
        if ($sp -and $sp.ConnectionLimit -lt 64) { $sp.ConnectionLimit = 64 }
    } catch { }

    $catalog = Get-MordorCandidateCatalog
    $proxyCands = New-Object System.Collections.ArrayList
    $fnCatalog  = New-Object System.Collections.ArrayList
    foreach ($cand in $catalog) {
        if ($cand.shape -eq 'function') { [void]$fnCatalog.Add($cand) }
        else { [void]$proxyCands.Add($cand) }
    }

    $state = @{
        Conn         = $conn
        Stopwatch    = [System.Diagnostics.Stopwatch]::StartNew()
        BatchSize    = 24
        FnBatchSize  = 16
        ProxyCands   = $proxyCands
        FnCatalog    = $fnCatalog
        Found        = (New-Object System.Collections.ArrayList)
        FoundById    = @{}
        SeenKeys     = @{}
        RetryRid     = (New-Object System.Collections.ArrayList)
        AuthError    = $false
        Phase        = 'pass1'
        Pass1Idx     = 0
        Pass2Idx     = 0
        Handles      = (New-Object System.Collections.ArrayList)
        # Overlap Pass 3 (LMS Function Registry page 1) immediately alongside Pass 1
        RegHandle    = $null
        RegPage      = 0
        RegTotalSeen = 0
        RegSearchOk  = $false
        RegTruncated = $false
        RegByWire    = @{}
        FnQueue      = (New-Object System.Collections.ArrayList)
        FnIdx        = 0
    }

    $state.RegHandle = Start-MordorLmsRegistryPage -State $state -NextToken ''
    if ($proxyCands.Count -gt 0) {
        $state.Handles = Start-MordorProxyProbeWave -State $state -Candidates $proxyCands -StartIdx 0 -WireIndex 0
        $state.Pass1Idx = [Math]::Min($state.BatchSize, $proxyCands.Count)
    } else {
        $state.Phase = 'lms_search'
    }
    return $state
}

function Finalize-MordorDiscoverState($State) {
    $State.Stopwatch.Stop()
    $elapsedMs = [int]$State.Stopwatch.ElapsedMilliseconds
    if ($State.RegHandle) {
        Dispose-MordorAsyncHandle $State.RegHandle
        $State.RegHandle = $null
    }
    $profId = [string]$State.Conn.profile['id']
    $State.Conn.token = $null

    if ($State.AuthError -and $State.Found.Count -eq 0) {
        return @{ ok = $false; latencyMs = $elapsedMs; error = 'Authentication failed (HTTP 401/403) while probing Palantir models. Verify your Bearer token in Settings.'; models = @() }
    }

    $probedIso = [DateTime]::UtcNow.ToString('o')
    $foundArr = [object[]]$State.Found.ToArray()
    try {
        $store = Load-ProfilesStore
        foreach ($pp in @($store.profiles)) {
            if ($pp -and ([string]$pp['id'] -eq $profId)) {
                $pp['discoveredModels']     = $foundArr
                $pp['modelsDiscoveredAt']   = $probedIso
                $pp['modelsCatalogVersion'] = $script:MordorCatalogVersion
                break
            }
        }
        Save-ProfilesStore $store
    } catch { }

    return @{
        ok              = $true
        profileId       = $profId
        discoveredCount = $State.Found.Count
        catalogVersion  = $script:MordorCatalogVersion
        probedAt        = $probedIso
        latencyMs       = $elapsedMs
        models          = $foundArr
        message         = $(if ($State.Found.Count -eq 0) { 'Connected, but zero candidate LLM models responded as enabled for this token.' } else { '' })
    }
}

function Step-MordorDiscoverState($State) {
    $fnNsPrefix = 'com.foundry.languagemodelservice.models.'
    $validKinds = @('CreateChatCompletion', 'CreateChatCompletionStreamed', 'CreateChatVisionCompletion', 'CreateCompletion')

    if ($State.Phase -eq 'pass1') {
        if (-not (Test-MordorHandlesReady $State.Handles)) { return $null }
        foreach ($item in $State.Handles) {
            $res = Complete-MordorAsyncPost $item.h
            $cls = Classify-MordorProbe -Status $res.status -Raw $res.raw
            if ($cls -eq 'auth') { $State.AuthError = $true }
            elseif ($cls -eq 'available') {
                $c = $item.cand
                $State.FoundById[$c.id] = @{
                    id            = $c.id
                    label         = $c.label
                    group         = $c.group
                    shape         = $c.shape
                    wire          = $item.wire
                    contextWindow = $c.contextWindow
                    reasoning     = $c.reasoning
                    capabilities  = (Get-MordorModelCapabilities -ModelId $c.id -Shape $c.shape)
                    discovered    = $true
                }
                $nk = Get-MordorNormalizedKey $c.id
                if ($nk) { $State.SeenKeys[$nk] = $true }
            } elseif ($item.cand.wires.Count -gt 1) {
                [void]$State.RetryRid.Add($item.cand)
            }
        }
        $State.Handles = New-Object System.Collections.ArrayList

        if ((-not $State.AuthError) -and ($State.Pass1Idx -lt $State.ProxyCands.Count)) {
            $State.Handles = Start-MordorProxyProbeWave -State $State -Candidates $State.ProxyCands -StartIdx $State.Pass1Idx -WireIndex 0
            $State.Pass1Idx = [Math]::Min($State.Pass1Idx + $State.BatchSize, $State.ProxyCands.Count)
            return $null
        }

        if ((-not $State.AuthError) -and ($State.RetryRid.Count -gt 0)) {
            $State.Phase = 'pass2'
            $State.Handles = Start-MordorProxyProbeWave -State $State -Candidates $State.RetryRid -StartIdx 0 -WireIndex 1
            $State.Pass2Idx = [Math]::Min($State.BatchSize, $State.RetryRid.Count)
            return $null
        }

        foreach ($cand in $State.ProxyCands) {
            if ($State.FoundById.ContainsKey($cand.id)) {
                [void]$State.Found.Add($State.FoundById[$cand.id])
            }
        }
        if ($State.AuthError) {
            $State.Phase = 'done'
            return (Finalize-MordorDiscoverState $State)
        }
        $State.Phase = 'lms_search'
    }

    if ($State.Phase -eq 'pass2') {
        if (-not (Test-MordorHandlesReady $State.Handles)) { return $null }
        foreach ($item in $State.Handles) {
            $res = Complete-MordorAsyncPost $item.h
            $cls = Classify-MordorProbe -Status $res.status -Raw $res.raw
            if ($cls -eq 'auth') { $State.AuthError = $true }
            elseif ($cls -eq 'available') {
                $c = $item.cand
                if (-not $State.FoundById.ContainsKey($c.id)) {
                    $State.FoundById[$c.id] = @{
                        id            = $c.id
                        label         = $c.label
                        group         = $c.group
                        shape         = $c.shape
                        wire          = $item.wire
                        contextWindow = $c.contextWindow
                        reasoning     = $c.reasoning
                        capabilities  = (Get-MordorModelCapabilities -ModelId $c.id -Shape $c.shape)
                        discovered    = $true
                    }
                    $nk = Get-MordorNormalizedKey $c.id
                    if ($nk) { $State.SeenKeys[$nk] = $true }
                }
            }
        }
        $State.Handles = New-Object System.Collections.ArrayList

        if ((-not $State.AuthError) -and ($State.Pass2Idx -lt $State.RetryRid.Count)) {
            $State.Handles = Start-MordorProxyProbeWave -State $State -Candidates $State.RetryRid -StartIdx $State.Pass2Idx -WireIndex 1
            $State.Pass2Idx = [Math]::Min($State.Pass2Idx + $State.BatchSize, $State.RetryRid.Count)
            return $null
        }

        foreach ($cand in $State.ProxyCands) {
            if ($State.FoundById.ContainsKey($cand.id)) {
                [void]$State.Found.Add($State.FoundById[$cand.id])
            }
        }
        if ($State.AuthError) {
            $State.Phase = 'done'
            return (Finalize-MordorDiscoverState $State)
        }
        $State.Phase = 'lms_search'
    }

    if ($State.Phase -eq 'lms_search') {
        $maxPages = 10
        $maxFuncs = 300
        if ($State.RegHandle) {
            if ($State.RegHandle.task -and (-not $State.RegHandle.task.IsCompleted)) {
                return $null
            }
            $rRes = Complete-MordorAsyncPost $State.RegHandle
            $State.RegHandle = $null
            $rOk = ($rRes.status -ge 200 -and $rRes.status -lt 300 -and (-not [string]::IsNullOrWhiteSpace($rRes.raw)))
            if ($rOk) {
                $State.RegSearchOk = $true
                $rData = $null
                try { $rData = ConvertFrom-MordorJson $rRes.raw } catch { }
                $pageCount = 0
                if ($rData -and $rData['results']) {
                    foreach ($entry in @($rData['results'])) {
                        $pageCount++
                        $apiName = ''
                        if ($entry -is [System.Collections.IDictionary]) {
                            if ($entry['metadata'] -is [System.Collections.IDictionary] -and $entry['metadata']['apiName']) {
                                $apiName = [string]$entry['metadata']['apiName']
                            } elseif ($entry['apiName']) {
                                $apiName = [string]$entry['apiName']
                            }
                        }
                        if ($apiName -and $apiName.StartsWith($fnNsPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                            $rest = $apiName.Substring($fnNsPrefix.Length).Split('.')
                            if ($rest.Length -eq 2 -and ($validKinds -contains $rest[1])) {
                                $wName = $rest[0].ToLowerInvariant()
                                if ($wName -match '^[a-z0-9]{2,60}$') {
                                    if (-not $State.RegByWire.ContainsKey($wName)) { $State.RegByWire[$wName] = New-Object System.Collections.ArrayList }
                                    if ($State.RegByWire[$wName] -notcontains $rest[1]) { [void]$State.RegByWire[$wName].Add($rest[1]) }
                                }
                            }
                        }
                    }
                }
                foreach ($m in [regex]::Matches($rRes.raw, 'com\.foundry\.languagemodelservice\.models\.([a-zA-Z0-9]+)\.(CreateChatCompletion|CreateChatCompletionStreamed|CreateChatVisionCompletion|CreateCompletion)')) {
                    $wName = $m.Groups[1].Value.ToLowerInvariant()
                    $kName = $m.Groups[2].Value
                    if ($wName -match '^[a-z0-9]{2,60}$') {
                        if (-not $State.RegByWire.ContainsKey($wName)) { $State.RegByWire[$wName] = New-Object System.Collections.ArrayList }
                        if ($State.RegByWire[$wName] -notcontains $kName) { [void]$State.RegByWire[$wName].Add($kName) }
                    }
                }
                $State.RegTotalSeen += $pageCount
                $State.RegPage += 1
                $nextToken = ''
                if ($rData) {
                    if ($rData['nextPageToken']) { $nextToken = [string]$rData['nextPageToken'] }
                    elseif ($rData['pageToken']) { $nextToken = [string]$rData['pageToken'] }
                }
                if (-not [string]::IsNullOrWhiteSpace($nextToken)) {
                    if ($State.RegTotalSeen -ge $maxFuncs -or $State.RegPage -ge $maxPages) {
                        $State.RegTruncated = $true
                    } else {
                        $State.RegHandle = Start-MordorLmsRegistryPage -State $State -NextToken $nextToken
                        return $null
                    }
                }
            }
        }

        # Build LMS function probe queue
        $queuedWires = @{}
        foreach ($fc in $State.FnCatalog) {
            $fw = ([string]$fc.wires[0]).ToLowerInvariant()
            if ($State.RegSearchOk -and (-not $State.RegTruncated) -and (-not $State.RegByWire.ContainsKey($fw))) {
                continue
            }
            if (-not $queuedWires.ContainsKey($fw)) {
                $queuedWires[$fw] = $true
                $fnList = $(if ($State.RegByWire.ContainsKey($fw)) { [string[]]$State.RegByWire[$fw].ToArray() } else { @('CreateChatCompletion') })
                [void]$State.FnQueue.Add(@{ id = $fc.id; label = $fc.label; wire = $fw; ctx = $fc.contextWindow; reasoning = $fc.reasoning; lmsFunctions = $fnList })
            }
        }
        if ($State.RegSearchOk) {
            $extraWires = New-Object System.Collections.ArrayList
            foreach ($wName in $State.RegByWire.Keys) {
                $funcs = @($State.RegByWire[$wName])
                if ($funcs -notcontains 'CreateChatCompletion') { continue }
                if ($queuedWires.ContainsKey($wName)) { continue }
                $nk = Get-MordorNormalizedKey $wName
                if ($nk -and $State.SeenKeys.ContainsKey($nk)) { continue }
                [void]$extraWires.Add($wName)
            }
            $sortedExtra = @($extraWires.ToArray() | Sort-Object -Descending)
            foreach ($wName in $sortedExtra) {
                $queuedWires[$wName] = $true
                [void]$State.FnQueue.Add(@{ id = $wName; label = $wName; wire = $wName; ctx = 24000; reasoning = (Get-MordorReasoningSpec $wName 'function'); lmsFunctions = [string[]]$State.RegByWire[$wName].ToArray() })
            }
        }

        if ($State.FnQueue.Count -gt 0) {
            $State.Phase = 'lms_probe'
            $State.Handles = Start-MordorLmsProbeWave -State $State -StartIdx 0
            $State.FnIdx = [Math]::Min($State.FnBatchSize, $State.FnQueue.Count)
            return $null
        }

        $State.Phase = 'done'
        return (Finalize-MordorDiscoverState $State)
    }

    if ($State.Phase -eq 'lms_probe') {
        if (-not (Test-MordorHandlesReady $State.Handles)) { return $null }
        foreach ($fh in $State.Handles) {
            $fr = Complete-MordorAsyncPost $fh.h
            $fCls = Classify-MordorFunctionCheck -Status $fr.status -Raw $fr.raw
            if ($fCls -eq 'auth') { $State.AuthError = $true }
            elseif ($fCls -eq 'on') {
                $fq = $fh.item
                $nk = Get-MordorNormalizedKey $fq.id
                if (-not $State.FoundById.ContainsKey($fq.id)) {
                    $State.FoundById[$fq.id] = $true
                    if ($nk) { $State.SeenKeys[$nk] = $true }
                    [void]$State.Found.Add(@{
                        id            = $fq.id
                        label         = $fq.label
                        group         = 'Foundry'
                        shape         = 'function'
                        wire          = $fq.wire
                        contextWindow = $fq.ctx
                        reasoning     = $fq.reasoning
                        capabilities  = (Get-MordorModelCapabilities -ModelId $fq.id -Shape 'function' -LmsFunctions $fq.lmsFunctions)
                        discovered    = $true
                    })
                }
            }
        }
        $State.Handles = New-Object System.Collections.ArrayList

        if ((-not $State.AuthError) -and ($State.FnIdx -lt $State.FnQueue.Count)) {
            $State.Handles = Start-MordorLmsProbeWave -State $State -StartIdx $State.FnIdx
            $State.FnIdx = [Math]::Min($State.FnIdx + $State.FnBatchSize, $State.FnQueue.Count)
            return $null
        }

        $State.Phase = 'done'
        return (Finalize-MordorDiscoverState $State)
    }

    return (Finalize-MordorDiscoverState $State)
}

function Invoke-MordorDiscoverModels($Body) {
    $st = New-MordorDiscoverState $Body
    try {
        while ($true) {
            $done = Step-MordorDiscoverState $st
            if ($null -ne $done) { return $done }
            Start-Sleep -Milliseconds 15
        }
    } finally {
        Dispose-MordorDiscoverState $st
    }
}

function Resolve-MordorModelTarget($Profile, [string]$ModelId) {
    $mid = ([string]$ModelId).Trim()
    if ($Profile -and $Profile['discoveredModels']) {
        foreach ($dm in @($Profile['discoveredModels'])) {
            if ($dm -and ([string]$dm['id'] -ieq $mid)) {
                return @{ id = [string]$dm['id']; shape = [string]$dm['shape']; wire = [string]$dm['wire']; reasoning = $dm['reasoning'] }
            }
        }
    }
    foreach ($cm in (Get-MordorCandidateCatalog)) {
        if ([string]$cm['id'] -ieq $mid) {
            return @{ id = [string]$cm['id']; shape = [string]$cm['shape']; wire = [string]$cm['wires'][0]; reasoning = $cm['reasoning'] }
        }
    }
    $shape = 'openai'
    if ($mid -match '^gemini') { $shape = 'gemini' }
    elseif ($mid -match '^claude') { $shape = 'anthropic' }
    elseif ($mid -match '^(llama|mistral|qwen)') { $shape = 'function' }
    return @{ id = $mid; shape = $shape; wire = $mid; reasoning = (Get-MordorReasoningSpec $mid $shape) }
}

function Get-MordorToolSpec($ToolObj) {
    if (-not $ToolObj) { return $null }
    if ($ToolObj['function'] -and $ToolObj['function']['name']) {
        $fn = $ToolObj['function']
        return @{
            name        = [string]$fn['name']
            description = [string]$fn['description']
            parameters  = $(if ($fn['parameters']) { $fn['parameters'] } else { @{ type = 'object'; properties = @{} } })
        }
    }
    if ($ToolObj['name']) {
        return @{
            name        = [string]$ToolObj['name']
            description = [string]$ToolObj['description']
            parameters  = $(if ($ToolObj['parameters']) { $ToolObj['parameters'] } else { @{ type = 'object'; properties = @{} } })
        }
    }
    return $null
}

function Normalize-MordorOutboundToolCall([string]$Id, [string]$Name, $ArgsVal, [string]$ThoughtSignature = '') {
    $argsObj = @{}
    $rawArgs = '{}'
    if ($ArgsVal -is [string]) {
        $rawArgs = $ArgsVal
        if (-not [string]::IsNullOrWhiteSpace($ArgsVal)) {
            try {
                $p = ConvertFrom-MordorJson $ArgsVal
                if ($p -is [System.Collections.IDictionary]) { $argsObj = $p }
            } catch { }
        }
    } elseif ($ArgsVal -is [System.Collections.IDictionary]) {
        $argsObj = $ArgsVal
        $rawArgs = ConvertTo-MordorJson $ArgsVal
    }
    $out = @{
        id           = $Id
        name         = $Name
        arguments    = $argsObj
        rawArguments = $rawArgs
    }
    if (-not [string]::IsNullOrWhiteSpace($ThoughtSignature)) {
        $out['thoughtSignature'] = $ThoughtSignature
    }
    return $out
}

function Get-MordorMessageToolCalls($Msg) {
    $rawList = $null
    if ($Msg['toolCalls']) { $rawList = @($Msg['toolCalls']) }
    elseif ($Msg['tool_calls']) { $rawList = @($Msg['tool_calls']) }
    if (-not $rawList -or $rawList.Count -eq 0) { return @() }
    $out = New-Object System.Collections.ArrayList
    $idx = 0
    foreach ($tc in $rawList) {
        if (-not $tc) { continue }
        $idx++
        $cid = $(if ($tc['id']) { [string]$tc['id'] } else { "call_$idx" })
        $tsig = $(if ($tc['thoughtSignature']) { [string]$tc['thoughtSignature'] } else { '' })
        if ($tc['function']) {
            $fn = $tc['function']
            [void]$out.Add((Normalize-MordorOutboundToolCall -Id $cid -Name ([string]$fn['name']) -ArgsVal $fn['arguments'] -ThoughtSignature $tsig))
        } else {
            $av = $(if ($tc.ContainsKey('arguments')) { $tc['arguments'] } elseif ($tc.ContainsKey('rawArguments')) { $tc['rawArguments'] } else { @{} })
            [void]$out.Add((Normalize-MordorOutboundToolCall -Id $cid -Name ([string]$tc['name']) -ArgsVal $av -ThoughtSignature $tsig))
        }
    }
    return ,[object[]]$out.ToArray()
}

function ConvertTo-MordorPairedToolResults($ToolCalls, $RawToolMessages) {
    $tcs = @($ToolCalls)
    $raws = @($RawToolMessages)
    $used = @{}
    $paired = New-Object System.Collections.ArrayList

    # Match each tool call 1:1 (exact id -> matching name -> positional -> synthetic error)
    $matches = @{}
    for ($ti = 0; $ti -lt $tcs.Count; $ti++) {
        $tc = $tcs[$ti]
        $tcId = [string]$tc.id
        if (-not [string]::IsNullOrWhiteSpace($tcId)) {
            for ($ri = 0; $ri -lt $raws.Count; $ri++) {
                if ($used.ContainsKey($ri)) { continue }
                $rm = $raws[$ri]
                $rid = $(if ($rm['toolCallId']) { [string]$rm['toolCallId'] } else { [string]$rm['tool_call_id'] })
                if ($rid -eq $tcId) {
                    $matches[$ti] = $rm
                    $used[$ri] = $true
                    break
                }
            }
        }
    }
    for ($ti = 0; $ti -lt $tcs.Count; $ti++) {
        if ($matches.ContainsKey($ti)) { continue }
        $tc = $tcs[$ti]
        for ($ri = 0; $ri -lt $raws.Count; $ri++) {
            if ($used.ContainsKey($ri)) { continue }
            $rm = $raws[$ri]
            $rName = [string]$rm['name']
            if ($rName -and ($rName -ieq [string]$tc.name)) {
                $matches[$ti] = $rm
                $used[$ri] = $true
                break
            }
        }
    }
    for ($ti = 0; $ti -lt $tcs.Count; $ti++) {
        if ($matches.ContainsKey($ti)) { continue }
        for ($ri = 0; $ri -lt $raws.Count; $ri++) {
            if ($used.ContainsKey($ri)) { continue }
            $matches[$ti] = $raws[$ri]
            $used[$ri] = $true
            break
        }
    }

    for ($ti = 0; $ti -lt $tcs.Count; $ti++) {
        $tc = $tcs[$ti]
        if ($matches.ContainsKey($ti)) {
            $rm = $matches[$ti]
            [void]$paired.Add(@{
                id      = [string]$tc.id
                name    = $(if ($tc.name) { [string]$tc.name } elseif ($rm['name']) { [string]$rm['name'] } else { 'tool_result' })
                content = [string]$rm['content']
            })
        } else {
            [void]$paired.Add(@{
                id      = [string]$tc.id
                name    = $(if ($tc.name) { [string]$tc.name } else { 'tool_result' })
                content = '{"ok":false,"error":"No tool response was recorded for this function call."}'
            })
        }
    }
    return ,[object[]]$paired.ToArray()
}

function Add-MordorGeminiTextTurn($Contents, [string]$Role, [string]$Text) {
    $txt = [string]$Text
    if ($Contents.Count -gt 0) {
        $last = $Contents[$Contents.Count - 1]
        if ($last['role'] -eq $Role) {
            $hasToolPart = $false
            foreach ($p in @($last['parts'])) {
                if ($p.ContainsKey('functionCall') -or $p.ContainsKey('functionResponse')) { $hasToolPart = $true; break }
            }
            if (-not $hasToolPart) {
                $merged = New-Object System.Collections.ArrayList
                foreach ($p in @($last['parts'])) { [void]$merged.Add($p) }
                [void]$merged.Add(@{ text = $txt })
                $last['parts'] = [object[]]$merged.ToArray()
                return
            }
        }
    }
    [void]$Contents.Add(@{ role = $Role; parts = @(@{ text = $txt }) })
}

function Build-MordorGeminiContents($InMessages) {
    $contents = New-Object System.Collections.ArrayList
    $sigPlaceholder = 'skip_thought_signature_validator'
    $arr = @($InMessages)
    $i = 0
    while ($i -lt $arr.Count) {
        $m = $arr[$i]
        $r = ([string]$m['role']).ToLowerInvariant()
        if ($r -eq 'assistant') {
            $tcs = Get-MordorMessageToolCalls $m
            if ($tcs.Count -gt 0) {
                $parts = New-Object System.Collections.ArrayList
                if (-not [string]::IsNullOrEmpty([string]$m['content'])) {
                    [void]$parts.Add(@{ text = [string]$m['content'] })
                }
                foreach ($tc in $tcs) {
                    $sig = $(if ($tc['thoughtSignature']) { [string]$tc['thoughtSignature'] } else { $sigPlaceholder })
                    [void]$parts.Add(@{ thoughtSignature = $sig; functionCall = @{ name = $tc.name; args = $tc.arguments } })
                }
                [void]$contents.Add(@{ role = 'model'; parts = [object[]]$parts.ToArray() })

                # Gather ALL consecutive role='tool' responses and emit ONE batched user turn with exact 1:1 count
                $rawTools = New-Object System.Collections.ArrayList
                while ((($i + 1) -lt $arr.Count) -and (([string]$arr[$i + 1]['role']).ToLowerInvariant() -eq 'tool')) {
                    $i++
                    [void]$rawTools.Add($arr[$i])
                }
                $paired = ConvertTo-MordorPairedToolResults -ToolCalls $tcs -RawToolMessages $rawTools
                $fnRespParts = New-Object System.Collections.ArrayList
                foreach ($pr in $paired) {
                    $respObj = @{ result = [string]$pr.content }
                    try {
                        $parsedR = ConvertFrom-MordorJson ([string]$pr.content)
                        if ($parsedR -is [System.Collections.IDictionary]) { $respObj = $parsedR }
                    } catch { }
                    [void]$fnRespParts.Add(@{ functionResponse = @{ name = [string]$pr.name; response = $respObj } })
                }
                [void]$contents.Add(@{ role = 'user'; parts = [object[]]$fnRespParts.ToArray() })
            } elseif (-not [string]::IsNullOrEmpty([string]$m['content'])) {
                Add-MordorGeminiTextTurn -Contents $contents -Role 'model' -Text ([string]$m['content'])
            }
        } elseif ($r -eq 'tool') {
            # Orphaned tool output without a preceding assistant functionCall turn -> plain user text
            $fnName = $(if ($m['name']) { [string]$m['name'] } else { 'tool_result' })
            Add-MordorGeminiTextTurn -Contents $contents -Role 'user' -Text ("[Tool result ($fnName)]`n" + [string]$m['content'])
        } else {
            Add-MordorGeminiTextTurn -Contents $contents -Role 'user' -Text ([string]$m['content'])
        }
        $i++
    }
    return ,[object[]]$contents.ToArray()
}

function Build-MordorAnthropicMessages($InMessages) {
    $aMsgs = New-Object System.Collections.ArrayList
    $arr = @($InMessages)
    $i = 0
    while ($i -lt $arr.Count) {
        $m = $arr[$i]
        $r0 = ([string]$m['role']).ToLowerInvariant()
        if ($r0 -eq 'assistant') {
            $tcs = Get-MordorMessageToolCalls $m
            if ($tcs.Count -gt 0) {
                $blks = New-Object System.Collections.ArrayList
                if (-not [string]::IsNullOrEmpty([string]$m['content'])) {
                    [void]$blks.Add(@{ type = 'text'; text = [string]$m['content'] })
                }
                foreach ($tc in $tcs) {
                    [void]$blks.Add(@{ type = 'tool_use'; id = $tc.id; name = $tc.name; input = $tc.arguments })
                }
                [void]$aMsgs.Add(@{ role = 'assistant'; content = [object[]]$blks.ToArray() })

                $rawTools = New-Object System.Collections.ArrayList
                while ((($i + 1) -lt $arr.Count) -and (([string]$arr[$i + 1]['role']).ToLowerInvariant() -eq 'tool')) {
                    $i++
                    [void]$rawTools.Add($arr[$i])
                }
                $paired = ConvertTo-MordorPairedToolResults -ToolCalls $tcs -RawToolMessages $rawTools
                $resBlks = New-Object System.Collections.ArrayList
                foreach ($pr in $paired) {
                    [void]$resBlks.Add(@{ type = 'tool_result'; tool_use_id = [string]$pr.id; content = [string]$pr.content })
                }
                [void]$aMsgs.Add(@{ role = 'user'; content = [object[]]$resBlks.ToArray() })
            } else {
                [void]$aMsgs.Add(@{ role = 'assistant'; content = [string]$m['content'] })
            }
        } elseif ($r0 -eq 'tool') {
            $fnName = $(if ($m['name']) { [string]$m['name'] } else { 'tool_result' })
            $txt = "[Tool result ($fnName)]`n" + [string]$m['content']
            if ($aMsgs.Count -gt 0 -and $aMsgs[$aMsgs.Count - 1]['role'] -eq 'user' -and ($aMsgs[$aMsgs.Count - 1]['content'] -is [string])) {
                $aMsgs[$aMsgs.Count - 1]['content'] = [string]$aMsgs[$aMsgs.Count - 1]['content'] + "`n`n" + $txt
            } else {
                [void]$aMsgs.Add(@{ role = 'user'; content = $txt })
            }
        } else {
            $txt = [string]$m['content']
            if ($aMsgs.Count -gt 0 -and $aMsgs[$aMsgs.Count - 1]['role'] -eq 'user' -and ($aMsgs[$aMsgs.Count - 1]['content'] -is [string])) {
                $aMsgs[$aMsgs.Count - 1]['content'] = [string]$aMsgs[$aMsgs.Count - 1]['content'] + "`n`n" + $txt
            } else {
                [void]$aMsgs.Add(@{ role = 'user'; content = $txt })
            }
        }
        $i++
    }
    return ,[object[]]$aMsgs.ToArray()
}

function Build-MordorOpenAiResponsesInput([string]$SysPrompt, $InMessages) {
    $inp = New-Object System.Collections.ArrayList
    if (-not [string]::IsNullOrWhiteSpace($SysPrompt)) { [void]$inp.Add(@{ role = 'developer'; content = $SysPrompt }) }
    $arr = @($InMessages)
    $i = 0
    while ($i -lt $arr.Count) {
        $m = $arr[$i]
        $r0 = ([string]$m['role']).ToLowerInvariant()
        if ($r0 -eq 'assistant') {
            if (-not [string]::IsNullOrEmpty([string]$m['content'])) { [void]$inp.Add(@{ role = 'assistant'; content = [string]$m['content'] }) }
            $tcs = Get-MordorMessageToolCalls $m
            if ($tcs.Count -gt 0) {
                foreach ($tc in $tcs) {
                    [void]$inp.Add(@{ type = 'function_call'; call_id = $tc.id; name = $tc.name; arguments = $tc.rawArguments })
                }
                $rawTools = New-Object System.Collections.ArrayList
                while ((($i + 1) -lt $arr.Count) -and (([string]$arr[$i + 1]['role']).ToLowerInvariant() -eq 'tool')) {
                    $i++
                    [void]$rawTools.Add($arr[$i])
                }
                $paired = ConvertTo-MordorPairedToolResults -ToolCalls $tcs -RawToolMessages $rawTools
                foreach ($pr in $paired) {
                    [void]$inp.Add(@{ type = 'function_call_output'; call_id = [string]$pr.id; output = [string]$pr.content })
                }
            }
        } elseif ($r0 -eq 'tool') {
            $fnName = $(if ($m['name']) { [string]$m['name'] } else { 'tool_result' })
            [void]$inp.Add(@{ role = 'user'; content = "[Tool result ($fnName)]`n" + [string]$m['content'] })
        } else {
            [void]$inp.Add(@{ role = 'user'; content = [string]$m['content'] })
        }
        $i++
    }
    return ,[object[]]$inp.ToArray()
}

function Build-MordorOpenAiChatMessages([string]$SysPrompt, $InMessages) {
    $oaiMsgs = New-Object System.Collections.ArrayList
    if (-not [string]::IsNullOrWhiteSpace($SysPrompt)) { [void]$oaiMsgs.Add(@{ role = 'system'; content = $SysPrompt }) }
    $arr = @($InMessages)
    $i = 0
    while ($i -lt $arr.Count) {
        $m = $arr[$i]
        $r0 = ([string]$m['role']).ToLowerInvariant()
        if ($r0 -eq 'assistant') {
            $e = @{ role = 'assistant'; content = [string]$m['content'] }
            $tcs = Get-MordorMessageToolCalls $m
            if ($tcs.Count -gt 0) {
                $wireTcs = New-Object System.Collections.ArrayList
                foreach ($tc in $tcs) {
                    [void]$wireTcs.Add(@{ id = $tc.id; type = 'function'; function = @{ name = $tc.name; arguments = $tc.rawArguments } })
                }
                $e['tool_calls'] = [object[]]$wireTcs.ToArray()
                [void]$oaiMsgs.Add($e)

                $rawTools = New-Object System.Collections.ArrayList
                while ((($i + 1) -lt $arr.Count) -and (([string]$arr[$i + 1]['role']).ToLowerInvariant() -eq 'tool')) {
                    $i++
                    [void]$rawTools.Add($arr[$i])
                }
                $paired = ConvertTo-MordorPairedToolResults -ToolCalls $tcs -RawToolMessages $rawTools
                foreach ($pr in $paired) {
                    [void]$oaiMsgs.Add(@{ role = 'tool'; tool_call_id = [string]$pr.id; content = [string]$pr.content })
                }
            } else {
                [void]$oaiMsgs.Add($e)
            }
        } elseif ($r0 -eq 'tool') {
            $fnName = $(if ($m['name']) { [string]$m['name'] } else { 'tool_result' })
            [void]$oaiMsgs.Add(@{ role = 'user'; content = "[Tool result ($fnName)]`n" + [string]$m['content'] })
        } else {
            [void]$oaiMsgs.Add(@{ role = 'user'; content = [string]$m['content'] })
        }
        $i++
    }
    return ,[object[]]$oaiMsgs.ToArray()
}

function Invoke-MordorLlmChat($Body) {
    $conn = Resolve-ActivePalantirConnection ([string]$Body['profileId'])
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $modelId = ([string]$Body['model']).Trim()
        if (-not $modelId) { throw 'No model selected. Sync models from your Palantir instance first.' }
        $target = Resolve-MordorModelTarget -Profile $conn.profile -ModelId $modelId
        $effort = $(if ($Body['effort']) { ([string]$Body['effort']).Trim().ToLowerInvariant() } else { [string]$target.reasoning['default'] })
        $maxTok = $(if ($Body['maxTokens'] -and [int]$Body['maxTokens'] -gt 128) { [int]$Body['maxTokens'] } elseif ($effort -in @('high','xhigh','max','thorough')) { 12000 } elseif ($effort -in @('quick','minimal','none','low')) { 4096 } else { 8192 })

        # Extract any role=='system' entries from messages into $sysPrompt so every wire shape handles system instructions properly
        $sysParts = New-Object System.Collections.ArrayList
        if (-not [string]::IsNullOrWhiteSpace([string]$Body['systemPrompt'])) {
            [void]$sysParts.Add(([string]$Body['systemPrompt']).Trim())
        }
        $inMessages = New-Object System.Collections.ArrayList
        foreach ($m in @($Body['messages'])) {
            if (-not $m) { continue }
            $r = ([string]$m['role']).ToLowerInvariant()
            if ($r -eq 'system') {
                if (-not [string]::IsNullOrWhiteSpace([string]$m['content'])) {
                    [void]$sysParts.Add(([string]$m['content']).Trim())
                }
            } else {
                [void]$inMessages.Add($m)
            }
        }
        $sysPrompt = ($sysParts.ToArray() -join "`n`n")

        # Normalize tool definitions across flat and OpenAI-wrapped formats
        $toolSpecs = New-Object System.Collections.ArrayList
        foreach ($t in @($Body['tools'])) {
            $sp = Get-MordorToolSpec $t
            if ($sp) { [void]$toolSpecs.Add($sp) }
        }

        $promptChars = $sysPrompt.Length
        foreach ($m in $inMessages) { if ($m -and $m['content']) { $promptChars += ([string]$m['content']).Length } }

        $replyText = ''
        $routeUsed = $target.shape
        $toolCalls = New-Object System.Collections.ArrayList
        $promptTok = 0; $compTok = 0; $totTok = 0; $uSource = 'estimated'

        if ($target.shape -eq 'gemini') {
            $routeUsed = 'gemini'
            $contents = Build-MordorGeminiContents $inMessages
            $genCfg = @{ maxOutputTokens = $maxTok }
            if ($target.reasoning['mode'] -eq 'thinkingLevel' -and $effort -in @('minimal','low','medium','high','xhigh')) {
                $genCfg['thinkingConfig'] = @{ thinkingLevel = $effort.ToUpperInvariant() }
            } elseif ($target.reasoning['mode'] -eq 'thinkingBudget') {
                $bMap = @{ none = 0; low = 1024; medium = 8192; high = 24576 }
                if ($bMap.ContainsKey($effort)) { $genCfg['thinkingConfig'] = @{ thinkingBudget = $bMap[$effort] } }
            }
            $gPayload = @{ contents = [object[]]$contents; generationConfig = $genCfg }
            if (-not [string]::IsNullOrWhiteSpace($sysPrompt)) {
                $gPayload['systemInstruction'] = @{ role = 'user'; parts = @(@{ text = $sysPrompt }) }
            }
            if ($toolSpecs.Count -gt 0) {
                $decls = New-Object System.Collections.ArrayList
                foreach ($sp in $toolSpecs) {
                    [void]$decls.Add(@{ name = $sp.name; description = $sp.description; parameters = $sp.parameters })
                }
                $gPayload['tools'] = @(@{ functionDeclarations = [object[]]$decls.ToArray() })
            }
            $gUrl = Get-MordorProxyUrl -BaseUrl $conn.baseUrl -Shape 'gemini' -Wire $target.wire
            $r = Send-AuthorizedJsonRequest -Client $conn.client -Method 'POST' -Url $gUrl -Token $conn.token -PayloadObj $gPayload
            if ((-not $r.ok) -and $r.status -eq 400 -and $genCfg.ContainsKey('thinkingConfig')) {
                $genCfg.Remove('thinkingConfig')
                $r = Send-AuthorizedJsonRequest -Client $conn.client -Method 'POST' -Url $gUrl -Token $conn.token -PayloadObj $gPayload
            }
            if (-not $r.ok) { throw (Format-MordorLlmError -Status $r.status -Raw $r.raw -ModelId $modelId) }
            $txtParts = New-Object System.Collections.ArrayList
            $idxCall = 0
            $turnTag = [Guid]::NewGuid().ToString('N').Substring(0, 8)
            if ($r.data -and $r.data['candidates']) {
                $cand0 = @($r.data['candidates'])[0]
                if ($cand0 -and $cand0['content'] -and $cand0['content']['parts']) {
                    foreach ($pt in @($cand0['content']['parts'])) {
                        if ($pt['thought'] -eq $true) { continue }
                        if ($pt['text']) { [void]$txtParts.Add([string]$pt['text']) }
                        if ($pt['functionCall']) {
                            $idxCall++
                            $fc = $pt['functionCall']
                            $tsig = $(if ($pt['thoughtSignature']) { [string]$pt['thoughtSignature'] } else { '' })
                            [void]$toolCalls.Add((Normalize-MordorOutboundToolCall -Id "call_gem_${turnTag}_$idxCall" -Name ([string]$fc['name']) -ArgsVal $fc['args'] -ThoughtSignature $tsig))
                        }
                    }
                }
            }
            $replyText = ($txtParts.ToArray() -join '')
            if ($r.data -and $r.data['usageMetadata']) {
                $um = $r.data['usageMetadata']
                $promptTok = [int]$um['promptTokenCount']
                $compTok   = [int]$um['candidatesTokenCount']
                $totTok    = [int]$um['totalTokenCount']
                if ($totTok -gt 0 -or $promptTok -gt 0) { $uSource = 'reported' }
            }
        } elseif ($target.shape -eq 'function') {
            $routeUsed = 'foundry-lms'
            $lmsMsgs = New-Object System.Collections.ArrayList
            if (-not [string]::IsNullOrWhiteSpace($sysPrompt)) { [void]$lmsMsgs.Add(@{ role = 'SYSTEM'; content = $sysPrompt }) }
            foreach ($m in $inMessages) {
                $ru = ([string]$m['role']).ToUpperInvariant()
                if ($ru -eq 'TOOL') { $ru = 'USER' }
                if ($ru -notin @('SYSTEM','USER','ASSISTANT')) { $ru = 'USER' }
                [void]$lmsMsgs.Add(@{ role = $ru; content = [string]$m['content'] })
            }
            $fPayload = @{ parameters = @{ messages = [object[]]$lmsMsgs.ToArray(); params = @{ maxTokens = $maxTok } } }
            $fUrl = Get-MordorProxyUrl -BaseUrl $conn.baseUrl -Shape 'function' -Wire $target.wire
            $r = Send-AuthorizedJsonRequest -Client $conn.client -Method 'POST' -Url $fUrl -Token $conn.token -PayloadObj $fPayload
            if (-not $r.ok) { throw (Format-MordorLlmError -Status $r.status -Raw $r.raw -ModelId $modelId) }
            if ($r.data -and $r.data['value']) {
                $val = $r.data['value']
                if ($val -is [string]) { $replyText = $val }
                elseif ($val['completion']) { $replyText = [string]$val['completion'] }
                elseif ($val['content']) { $replyText = [string]$val['content'] }
                elseif ($val['message'] -and $val['message']['content']) { $replyText = [string]$val['message']['content'] }
                else { $replyText = ConvertTo-MordorJson $val }
                if ($val -is [System.Collections.IDictionary] -and $val['tokenUsage']) {
                    $tu = $val['tokenUsage']
                    $promptTok = [int]$tu['promptTokens']; $compTok = [int]$tu['completionTokens']
                    $totTok = $promptTok + $compTok
                    if ($totTok -gt 0) { $uSource = 'reported' }
                }
            }
        } elseif ($target.shape -eq 'anthropic') {
            $routeUsed = 'anthropic'
            $aMsgs = Build-MordorAnthropicMessages $inMessages
            $aPayload = @{ model = $target.wire; max_tokens = $maxTok; messages = [object[]]$aMsgs }
            if ($sysPrompt) { $aPayload['system'] = $sysPrompt }
            if ($target.reasoning['mode'] -eq 'anthropic' -and $effort -in @('low','medium','high')) {
                $tbMap = @{ low = 2048; medium = 6144; high = 12288 }
                if ($tbMap.ContainsKey($effort) -and $maxTok -gt $tbMap[$effort]) {
                    $aPayload['thinking'] = @{ type = 'enabled'; budget_tokens = $tbMap[$effort] }
                }
            }
            if ($toolSpecs.Count -gt 0) {
                $aTools = New-Object System.Collections.ArrayList
                foreach ($sp in $toolSpecs) {
                    [void]$aTools.Add(@{ name = $sp.name; description = $sp.description; input_schema = $sp.parameters })
                }
                $aPayload['tools'] = [object[]]$aTools.ToArray()
            }
            $aUrl = Get-MordorProxyUrl -BaseUrl $conn.baseUrl -Shape 'anthropic' -Wire $target.wire
            $r = Send-AuthorizedJsonRequest -Client $conn.client -Method 'POST' -Url $aUrl -Token $conn.token -PayloadObj $aPayload
            if ((-not $r.ok) -and $r.status -eq 400 -and $aPayload.ContainsKey('thinking')) {
                $aPayload.Remove('thinking')
                $r = Send-AuthorizedJsonRequest -Client $conn.client -Method 'POST' -Url $aUrl -Token $conn.token -PayloadObj $aPayload
            }
            if (-not $r.ok) { throw (Format-MordorLlmError -Status $r.status -Raw $r.raw -ModelId $modelId) }
            $tParts = New-Object System.Collections.ArrayList
            foreach ($blk in @($r.data['content'])) {
                if ($blk['type'] -eq 'text') { [void]$tParts.Add([string]$blk['text']) }
                elseif ($blk['type'] -eq 'tool_use') {
                    [void]$toolCalls.Add((Normalize-MordorOutboundToolCall -Id ([string]$blk['id']) -Name ([string]$blk['name']) -ArgsVal $blk['input']))
                }
            }
            $replyText = ($tParts.ToArray() -join '')
            if ($r.data['usage']) {
                $promptTok = [int]$r.data['usage']['input_tokens']; $compTok = [int]$r.data['usage']['output_tokens']
                $totTok = $promptTok + $compTok; if ($totTok -gt 0) { $uSource = 'reported' }
            }
        } else {
            # ---- OpenAI: Responses API for GPT-5* (with automatic Chat Completions fallback), Chat Completions otherwise ----
            $useResp = Test-MordorUsesResponses $target.id
            $respOk = $false
            if ($useResp) {
                $inp = Build-MordorOpenAiResponsesInput -SysPrompt $sysPrompt -InMessages $inMessages
                $rPayload = @{ model = $target.wire; input = [object[]]$inp; max_output_tokens = $maxTok; store = $false }
                if ($target.reasoning['mode'] -eq 'openai' -and $effort -in @('none','minimal','low','medium','high','xhigh','max')) {
                    $rPayload['reasoning'] = @{ effort = $effort }
                }
                if ($toolSpecs.Count -gt 0) {
                    $rTools = New-Object System.Collections.ArrayList
                    foreach ($sp in $toolSpecs) {
                        [void]$rTools.Add(@{ type = 'function'; name = $sp.name; description = $sp.description; parameters = $sp.parameters })
                    }
                    $rPayload['tools'] = [object[]]$rTools.ToArray()
                }
                $rUrl = Get-MordorProxyUrl -BaseUrl $conn.baseUrl -Shape 'openai' -Wire $target.wire -UseResponses $true
                $rr = Send-AuthorizedJsonRequest -Client $conn.client -Method 'POST' -Url $rUrl -Token $conn.token -PayloadObj $rPayload
                if ($rr.ok -and $rr.data) {
                    $respOk = $true
                    $routeUsed = 'openai-responses'
                    $tParts = New-Object System.Collections.ArrayList
                    foreach ($item in @($rr.data['output'])) {
                        if ($item['type'] -eq 'message') {
                            foreach ($c in @($item['content'])) {
                                if ($c['type'] -in @('output_text','text') -and $c['text']) { [void]$tParts.Add([string]$c['text']) }
                            }
                        } elseif ($item['type'] -eq 'function_call') {
                            $cid = $(if ($item['call_id']) { [string]$item['call_id'] } else { [string]$item['id'] })
                            [void]$toolCalls.Add((Normalize-MordorOutboundToolCall -Id $cid -Name ([string]$item['name']) -ArgsVal ([string]$item['arguments'])))
                        }
                    }
                    $replyText = $(if ($tParts.Count -gt 0) { ($tParts.ToArray() -join '') } elseif ($rr.data['output_text']) { [string]$rr.data['output_text'] } else { '' })
                    if ($rr.data['usage']) {
                        $promptTok = [int]$rr.data['usage']['input_tokens']; $compTok = [int]$rr.data['usage']['output_tokens']
                        $totTok = [int]$rr.data['usage']['total_tokens']; if ($totTok -le 0) { $totTok = $promptTok + $compTok }
                        if ($totTok -gt 0) { $uSource = 'reported' }
                    }
                } elseif ($rr.status -notin @(400, 404, 405, 501)) {
                    throw (Format-MordorLlmError -Status $rr.status -Raw $rr.raw -ModelId $modelId)
                }
            }

            if (-not $respOk) {
                $routeUsed = 'openai-chat'
                $oaiMsgs = Build-MordorOpenAiChatMessages -SysPrompt $sysPrompt -InMessages $inMessages
                $cPayload = @{ model = $target.wire; messages = [object[]]$oaiMsgs; max_completion_tokens = $maxTok }
                if ($target.reasoning['mode'] -eq 'openai' -and $effort -in @('none','minimal','low','medium','high','xhigh')) {
                    $cPayload['reasoning_effort'] = $effort
                }
                if ($toolSpecs.Count -gt 0) {
                    $cTools = New-Object System.Collections.ArrayList
                    foreach ($sp in $toolSpecs) {
                        [void]$cTools.Add(@{ type = 'function'; function = @{ name = $sp.name; description = $sp.description; parameters = $sp.parameters } })
                    }
                    $cPayload['tools'] = [object[]]$cTools.ToArray()
                }
                $cUrl = Get-MordorProxyUrl -BaseUrl $conn.baseUrl -Shape 'openai' -Wire $target.wire -UseResponses $false
                $cr = Send-AuthorizedJsonRequest -Client $conn.client -Method 'POST' -Url $cUrl -Token $conn.token -PayloadObj $cPayload
                if ((-not $cr.ok) -and $cr.status -in @(400, 422) -and $cPayload.ContainsKey('reasoning_effort')) {
                    $cPayload.Remove('reasoning_effort')
                    $cr = Send-AuthorizedJsonRequest -Client $conn.client -Method 'POST' -Url $cUrl -Token $conn.token -PayloadObj $cPayload
                }
                if ((-not $cr.ok) -and $cr.status -eq 400 -and $cr.raw -match 'max_completion_tokens') {
                    $cPayload.Remove('max_completion_tokens')
                    $cPayload['max_tokens'] = $maxTok
                    $cr = Send-AuthorizedJsonRequest -Client $conn.client -Method 'POST' -Url $cUrl -Token $conn.token -PayloadObj $cPayload
                }
                if (-not $cr.ok) { throw (Format-MordorLlmError -Status $cr.status -Raw $cr.raw -ModelId $modelId) }
                if ($cr.data -and $cr.data['choices']) {
                    $msg0 = @($cr.data['choices'])[0]['message']
                    if ($msg0) {
                        if ($msg0['content']) { $replyText = [string]$msg0['content'] }
                        if ($msg0['tool_calls']) {
                            foreach ($tc in @($msg0['tool_calls'])) {
                                $fn = $tc['function']
                                if ($fn) {
                                    [void]$toolCalls.Add((Normalize-MordorOutboundToolCall -Id ([string]$tc['id']) -Name ([string]$fn['name']) -ArgsVal ([string]$fn['arguments'])))
                                }
                            }
                        }
                    }
                }
                if ($cr.data -and $cr.data['usage']) {
                    $promptTok = [int]$cr.data['usage']['prompt_tokens']; $compTok = [int]$cr.data['usage']['completion_tokens']
                    $totTok = [int]$cr.data['usage']['total_tokens']; if ($totTok -le 0) { $totTok = $promptTok + $compTok }
                    if ($totTok -gt 0) { $uSource = 'reported' }
                }
            }
        }

        if ($totTok -le 0) {
            $promptTok = [int][Math]::Ceiling($promptChars / 4.0)
            $compTok   = Estimate-MordorTokens $replyText
            $totTok    = $promptTok + $compTok
            $uSource   = 'estimated'
        }
        $ledger = Record-MordorTokenUsage -ProfileId ([string]$conn.profile['id']) -Model $modelId -PromptTokens $promptTok -CompletionTokens $compTok -TotalTokens $totTok -Source $uSource
        $sw.Stop()
        $ms = [int]$sw.ElapsedMilliseconds
        return @{
            ok          = $true
            model       = $modelId
            shape       = $target.shape
            route       = $routeUsed
            wire        = $target.wire
            effort      = $effort
            latencyMs   = $ms
            elapsedMs   = $ms
            content     = $replyText
            toolCalls   = [object[]]$toolCalls.ToArray()
            usage       = @{ promptTokens = $promptTok; completionTokens = $compTok; totalTokens = $totTok; source = $uSource }
            ledger      = $ledger
            usageLedger = $ledger
        }
    } finally {
        $conn.token = $null
    }
}

function Invoke-MordorCompactConversation($Body) {
    $msgs = @($Body['messages'])
    if ($msgs.Count -lt 2) {
        return @{ ok = $false; error = 'Conversation needs at least 2 turns before compacting.' }
    }
    $keepLast = $(if ($Body['keepLast'] -and [int]$Body['keepLast'] -ge 1) { [int]$Body['keepLast'] } else { 2 })
    if ($keepLast -ge $msgs.Count) { $keepLast = [Math]::Max(1, $msgs.Count - 1) }

    $olderCount = $msgs.Count - $keepLast
    $older = @($msgs[0..($olderCount - 1)])
    $recent = @($msgs[$olderCount..($msgs.Count - 1)])

    $beforeChars = 0
    foreach ($m in $msgs) { $beforeChars += ([string]$m['content']).Length }
    $beforeEst = [int][Math]::Ceiling($beforeChars / 4.0)

    $transcript = New-Object System.Text.StringBuilder
    foreach ($m in $older) {
        $snip = [string]$m['content']
        if ($snip.Length -gt 3500) { $snip = $snip.Substring(0, 3500) + '... [truncated]' }
        [void]$transcript.AppendLine("[$(([string]$m['role']).ToUpperInvariant())]: $snip")
    }

    $summary = ''
    $usedLlm = $false
    $ledger = $null
    $usage = $null
    if ($Body['model']) {
        try {
            $llmRes = Invoke-MordorLlmChat @{
                profileId    = $Body['profileId']
                model        = $Body['model']
                effort       = 'low'
                maxTokens    = 900
                systemPrompt = 'Compact older conversation turns into a crisp bulleted memory block preserving exact RIDs, ontology/object names, SQL, file paths, decisions, and open tasks.'
                messages     = @(@{ role = 'user'; content = "Compact these $olderCount earlier turns:`n`n$($transcript.ToString())" })
            }
            if ($llmRes.ok -and $llmRes.content) {
                $summary = [string]$llmRes.content
                $usedLlm = $true
                $ledger = $llmRes.ledger
                $usage = $llmRes.usage
            }
        } catch { }
    }
    if (-not $summary) {
        $bullets = New-Object System.Collections.ArrayList
        foreach ($m in $older) {
            $line = (([string]$m['content']) -replace '\s+', ' ').Trim()
            if ($line.Length -gt 180) { $line = $line.Substring(0, 180) + '...' }
            if ($line) { [void]$bullets.Add("- **$(([string]$m['role']).ToUpperInvariant())**: $line") }
        }
        $summary = ($bullets.ToArray() -join "`n")
    }

    $compacted = New-Object System.Collections.ArrayList
    [void]$compacted.Add(@{ role = 'assistant'; content = "**Compacted Conversation Context ($olderCount earlier turn(s)):**`n`n$summary"; compacted = $true })
    foreach ($rm in $recent) { [void]$compacted.Add($rm) }

    $afterChars = 0
    foreach ($cm in $compacted) { $afterChars += ([string]$cm['content']).Length }
    $afterEst = [int][Math]::Ceiling($afterChars / 4.0)
    $saved = [Math]::Max(0, $beforeEst - $afterEst)

    return @{
        ok                = $true
        usedLlm           = $usedLlm
        summary           = $summary
        compactedMessages = [object[]]$compacted.ToArray()
        summarizedCount   = $olderCount
        beforeTokensEst   = $beforeEst
        afterTokensEst    = $afterEst
        savedTokensEst    = $saved
        tokensSaved       = $saved
        usage             = $usage
        ledger            = $ledger
        usageLedger       = $ledger
    }
}

function Invoke-MordorLlmCompact($Body) {
    return (Invoke-MordorCompactConversation $Body)
}
