[CmdletBinding()]
param(
    [switch]$SingleAccountDiagnostic
)

$ErrorActionPreference = 'Stop'

$script:Checks = [System.Collections.Generic.List[object]]::new()
$script:BaseUrl = $null
$script:AnonKey = $null

function Add-Check {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][ValidateSet('PASS', 'FAIL', 'BLOCKED', 'SKIPPED')][string]$Result,
        [Parameter(Mandatory)][string]$Coverage,
        [AllowNull()][Nullable[int]]$HttpStatus = $null,
        [AllowNull()][string]$ErrorCategory = $null,
        [AllowNull()][string]$ExceptionType = $null,
        [AllowNull()][string]$PowerShellCategory = $null,
        [AllowNull()][string]$NetworkCode = $null,
        [AllowNull()][Nullable[int]]$ScriptLineNumber = $null,
        [AllowNull()][string]$ExceptionMethod = $null,
        [AllowNull()][string]$ExceptionMethods = $null,
        [AllowNull()][string]$RequestStage = $null
    )

    $safeCategory = if ([string]::IsNullOrWhiteSpace($ErrorCategory)) { 'not_applicable' } else { $ErrorCategory }
    $script:Checks.Add([pscustomobject]@{
        Result = $Result
        Check = $Name
        Coverage = $Coverage
        HttpStatus = $HttpStatus
        ErrorCategory = $safeCategory
        ExceptionType = if ($ExceptionType) { $ExceptionType } else { 'none' }
        PowerShellCategory = if ($PowerShellCategory) { $PowerShellCategory } else { 'not_applicable' }
        NetworkCode = if ($NetworkCode) { $NetworkCode } else { 'not_applicable' }
        ScriptLineNumber = $ScriptLineNumber
        ExceptionMethod = if ($ExceptionMethod) { $ExceptionMethod } else { 'not_available' }
        ExceptionMethods = if ($ExceptionMethods) { $ExceptionMethods } else { 'not_available' }
        RequestStage = if ($RequestStage) { $RequestStage } else { 'not_available' }
    })
}

function Get-SafeRequestErrorDiagnostics {
    param([AllowNull()][object]$ErrorRecord)

    $types = [System.Collections.Generic.List[string]]::new()
    $methodNames = [System.Collections.Generic.List[string]]::new()
    $networkCode = $null
    $category = $null
    $targetMethod = 'not_available'
    $current = if ($null -ne $ErrorRecord) { $ErrorRecord.Exception } else { $null }
    $depth = 0

    while ($current -and $depth -lt 5) {
        $typeName = $current.GetType().Name
        if ($types.Count -lt 4 -and $typeName -notin $types) { $types.Add($typeName) }

        # PowerShell and web cmdlets often wrap the useful exception. Keep only
        # type/method names from the bounded chain; never record messages/data.
        try {
            if ($current.TargetSite) {
                $target = $current.TargetSite
                $targetType = if ($target.DeclaringType) { $target.DeclaringType.FullName } else { 'unknown_type' }
                $name = "$targetType.$($target.Name)"
                if ($name -notin $methodNames -and $methodNames.Count -lt 12) { $methodNames.Add($name) }
                # Prefer the deepest inner exception's target as the source.
                $targetMethod = $name
            }
            $trace = [System.Diagnostics.StackTrace]::new($current, $false)
            foreach ($frame in $trace.GetFrames()) {
                if ($methodNames.Count -ge 12) { break }
                $method = $frame.GetMethod()
                if ($method) {
                    $declaringType = if ($method.DeclaringType) { $method.DeclaringType.FullName } else { 'unknown_type' }
                    $name = "$declaringType.$($method.Name)"
                    if ($name -notin $methodNames) { $methodNames.Add($name) }
                }
            }
        } catch { }

        if ($current -is [System.Net.Sockets.SocketException]) {
            $networkCode = [string]$current.SocketErrorCode
            switch ([string]$current.SocketErrorCode) {
                { $_ -in @('HostNotFound', 'NoData', 'TryAgain') } { $category = 'dns_resolution_failure'; break }
                'ConnectionRefused' { $category = 'tcp_connection_refused'; break }
                'TimedOut' { $category = 'network_timeout'; break }
                'NetworkUnreachable' { $category = 'network_unreachable'; break }
                'HostUnreachable' { $category = 'host_unreachable'; break }
                'AccessDenied' { $category = 'socket_access_denied'; break }
                default { if (-not $category) { $category = 'socket_error' } }
            }
        } elseif ($current -is [System.Security.Authentication.AuthenticationException]) {
            $category = 'tls_authentication_or_handshake_failure'
        } elseif ($current -is [System.Net.WebException]) {
            $networkCode = [string]$current.Status
            switch ([string]$current.Status) {
                'NameResolutionFailure' { $category = 'dns_resolution_failure' }
                'ProxyNameResolutionFailure' { $category = 'proxy_dns_failure' }
                'ConnectFailure' { $category = 'connection_failure' }
                'TrustFailure' { $category = 'tls_certificate_validation_failed' }
                'SecureChannelFailure' { $category = 'tls_secure_channel_failure' }
                'Timeout' { $category = 'network_timeout' }
                'ProtocolError' { $category = 'http_protocol_error' }
            }
        } elseif ($current -is [System.OperationCanceledException]) {
            $category = 'request_timeout_or_cancellation'
        }

        $current = $current.InnerException
        $depth++
    }

    $status = Get-HttpStatusCode -ErrorRecord $ErrorRecord
    if (-not $category) {
        $category = if ($status -gt 0) { Get-SafeHttpErrorCategory -Status $status } else { 'request_exception_unclassified' }
    }

    $psCategory = 'not_specified'
    try {
        if ($null -ne $ErrorRecord -and $ErrorRecord.CategoryInfo -and $ErrorRecord.CategoryInfo.Category) {
            $psCategory = [string]$ErrorRecord.CategoryInfo.Category
        }
    } catch { }
    if ([string]::IsNullOrWhiteSpace($psCategory) -or $psCategory -eq 'NotSpecified') { $psCategory = 'not_specified' }
    $scriptLineNumber = $null
    try {
        $candidateLine = if ($null -ne $ErrorRecord -and $ErrorRecord.InvocationInfo) { [int]$ErrorRecord.InvocationInfo.ScriptLineNumber } else { 0 }
        if ($candidateLine -gt 0) { $scriptLineNumber = $candidateLine }
    } catch { }

    return [pscustomobject]@{
        HttpStatus = $status
        ErrorCategory = $category
        ExceptionType = if ($types.Count -gt 0) { $types -join ' -> ' } else { 'unknown' }
        PowerShellCategory = $psCategory
        NetworkCode = if ($networkCode) { $networkCode } else { 'not_available' }
        ScriptLineNumber = $scriptLineNumber
        ExceptionMethod = $targetMethod
        ExceptionMethods = if ($methodNames.Count -gt 0) { $methodNames -join ' -> ' } else { 'not_available' }
    }
}

function Get-SafeHttpErrorCategory {
    param(
        [int]$Status,
        [ValidateSet('api', 'auth')][string]$Context = 'api'
    )

    switch ($Status) {
        0 { return 'no_http_response' }
        400 {
            if ($Context -eq 'auth') { return 'authentication_rejected' }
            return 'request_rejected'
        }
        401 { return 'authentication_or_session_rejected' }
        403 { return 'authorization_denied' }
        404 { return 'endpoint_not_found' }
        429 { return 'rate_limited' }
        default {
            if ($Status -ge 500) { return 'server_error' }
            if ($Status -ge 400) { return 'http_error' }
            return 'none'
        }
    }
}

function Read-Setting {
    param([Parameter(Mandatory)][string]$Name)

    $quoteChars = [char[]]@(34, 39)
    $value = [Environment]::GetEnvironmentVariable($Name, 'Process')
    if ($value) { return $value.Trim().Trim($quoteChars) }

    $envFile = Join-Path $PSScriptRoot '..\.env.local'
    if (Test-Path -LiteralPath $envFile -PathType Leaf) {
        foreach ($line in [IO.File]::ReadAllLines((Resolve-Path -LiteralPath $envFile).Path)) {
            if ($line -match "^\s*$([regex]::Escape($Name))\s*=\s*(.*?)\s*$") {
                return $Matches[1].Trim().Trim($quoteChars)
            }
        }
    }

    return $null
}

function Get-SupabaseTargetConfiguration {
    param([switch]$PromptForMissing)

    $url = Read-Setting -Name 'NEXT_PUBLIC_SUPABASE_URL'
    $apiKey = Read-Setting -Name 'NEXT_PUBLIC_SUPABASE_ANON_KEY'
    if ($PromptForMissing -and [string]::IsNullOrWhiteSpace($url)) {
        $url = Read-Host 'Supabase project URL (no secret)'
    }
    if ($PromptForMissing -and [string]::IsNullOrWhiteSpace($apiKey)) {
        $secureApiKey = Read-Host 'Supabase anon/publishable API key (hidden; service-role keys are rejected)' -AsSecureString
        try { $apiKey = SecureString-ToTemporaryPlainText -Value $secureApiKey }
        finally { if ($secureApiKey) { $secureApiKey.Dispose() } }
    }

    $errorCategory = $null
    if ([string]::IsNullOrWhiteSpace($url)) { $errorCategory = 'supabase_url_not_configured' }
    elseif ([string]::IsNullOrWhiteSpace($apiKey)) { $errorCategory = 'anon_key_not_configured' }
    elseif ($apiKey -match '^sb_secret_' -or $apiKey -match 'service_role') { $errorCategory = 'service_role_key_rejected' }
    elseif ($apiKey -match '^eyJ') {
        try {
            $payloadPart = $apiKey.Split('.')[1].Replace('-', '+').Replace('_', '/')
            while (($payloadPart.Length % 4) -ne 0) { $payloadPart += '=' }
            $keyPayload = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($payloadPart)) | ConvertFrom-Json
            if ([string]$keyPayload.role -eq 'service_role') { $errorCategory = 'service_role_key_rejected' }
        } catch {
            if (-not $errorCategory) { $errorCategory = 'anon_key_type_unverifiable' }
        }
    }

    $uri = $null
    if (-not $errorCategory -and -not [Uri]::TryCreate($url, [UriKind]::Absolute, [ref]$uri)) { $errorCategory = 'supabase_url_invalid' }
    if (-not $errorCategory -and $uri.Scheme -ne 'https' -and -not $uri.IsLoopback) { $errorCategory = 'remote_supabase_url_requires_https' }

    return [pscustomobject]@{
        IsValid = [string]::IsNullOrWhiteSpace($errorCategory)
        ErrorCategory = if ($errorCategory) { $errorCategory } else { 'none' }
        BaseUrl = if ($uri) { $url.TrimEnd('/') } else { $null }
        AnonKey = if (-not $errorCategory) { $apiKey } else { $null }
    }
}

function Initialize-SupabaseTarget {
    param([Parameter(Mandatory)]$Configuration)

    if (-not $Configuration.IsValid -or
        [string]::IsNullOrWhiteSpace($Configuration.BaseUrl) -or
        [string]::IsNullOrWhiteSpace($Configuration.AnonKey)) {
        throw [System.InvalidOperationException]::new('Supabase target configuration is invalid.')
    }
    $script:BaseUrl = $Configuration.BaseUrl.TrimEnd('/')
    $script:AnonKey = $Configuration.AnonKey
}

function SecureString-ToTemporaryPlainText {
    param([Parameter(Mandatory)][Security.SecureString]$Value)

    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Value)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
}

function Get-JsonPropertyValue {
    param(
        [AllowNull()][object]$InputObject,
        [Parameter(Mandatory)][string]$Name
    )

    if ($null -eq $InputObject) { return $null }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Test-ReadOnlyConfirmation {
    param([AllowNull()][string]$Value)

    if ($null -eq $Value) { return $false }
    return $Value.Trim() -ceq 'READ ONLY API CHECK'
}

function Get-HttpStatusCode {
    param([AllowNull()][object]$ErrorRecord)

    try {
        if ($null -eq $ErrorRecord) { return 0 }
        $exception = $ErrorRecord.Exception
        if ($null -eq $exception) { return 0 }
        $responseProperty = $exception.GetType().GetProperty('Response')
        if ($null -eq $responseProperty) { return 0 }
        $response = $responseProperty.GetValue($exception, $null)
        if ($null -eq $response) { return 0 }
        $statusProperty = $response.GetType().GetProperty('StatusCode')
        if ($null -ne $statusProperty) {
            $value = $statusProperty.GetValue($response, $null)
            if ($null -ne $value) { return [int]$value }
        }
    } catch { }

    return 0
}

function Invoke-AuthLogin {
    param(
        [Parameter(Mandatory)][string]$Label,
        [AllowNull()][string]$ApiKey
    )

    $email = Read-Host "$Label email (not echoed in results)"
    $securePassword = Read-Host "$Label password (hidden)" -AsSecureString
    $plainPassword = $null
    $bodyJson = $null
    $token = $null
    $userId = $null
    $status = 0
    $errorCategory = $null
    $requestError = $null
    $authStage = 'request'
    $requestInputErrorCategory = $null
    $response = $null
    $authUri = $null
    $httpRequest = $null
    $requestStream = $null
    $responseStream = $null
    $responseReader = $null
    $responseContent = $null

    try {
        $plainPassword = SecureString-ToTemporaryPlainText -Value $securePassword
        $bodyJson = @{ email = $email; password = $plainPassword } | ConvertTo-Json -Compress
        $authStage = 'validate_request_inputs'
        if ([string]::IsNullOrWhiteSpace($script:BaseUrl)) { $requestInputErrorCategory = 'auth_base_url_missing'; throw [System.InvalidOperationException]::new() }
        if ([string]::IsNullOrWhiteSpace($ApiKey)) { $requestInputErrorCategory = 'auth_api_key_missing'; throw [System.InvalidOperationException]::new() }
        if ([string]::IsNullOrWhiteSpace($bodyJson)) { $requestInputErrorCategory = 'auth_request_body_missing'; throw [System.InvalidOperationException]::new() }
        $authUriText = "$($script:BaseUrl.TrimEnd('/'))/auth/v1/token?grant_type=password"
        if (-not [Uri]::TryCreate($authUriText, [UriKind]::Absolute, [ref]$authUri)) { $requestInputErrorCategory = 'auth_request_uri_invalid'; throw [System.InvalidOperationException]::new() }
        $requestBytes = [Text.Encoding]::UTF8.GetBytes($bodyJson)
        if ($null -eq $requestBytes -or $requestBytes.Length -eq 0) { $requestInputErrorCategory = 'auth_request_body_invalid'; throw [System.InvalidOperationException]::new() }

        $authStage = 'construct_request'
        $httpRequest = [System.Net.HttpWebRequest][System.Net.WebRequest]::Create($authUri)
        if ($null -eq $httpRequest) { $requestInputErrorCategory = 'auth_request_object_missing'; throw [System.InvalidOperationException]::new() }
        $httpRequest.Method = 'POST'
        $httpRequest.Accept = 'application/json'
        $httpRequest.ContentType = 'application/json'
        $httpRequest.Headers['apikey'] = $ApiKey
        $httpRequest.ContentLength = $requestBytes.Length
        $httpRequest.ServicePoint.Expect100Continue = $false

        $authStage = 'write_request'
        $requestStream = $httpRequest.GetRequestStream()
        if ($null -eq $requestStream) { throw [System.InvalidOperationException]::new() }
        $requestStream.Write($requestBytes, 0, $requestBytes.Length)
        $requestStream.Dispose()
        $requestStream = $null

        $authStage = 'receive_response'
        try {
            $response = $httpRequest.GetResponse()
        } catch [System.Net.WebException] {
            $response = $_.Exception.Response
            if ($null -eq $response) { throw }
        }
        if ($null -eq $response) { throw [System.InvalidOperationException]::new() }
        $status = [int]$response.StatusCode
        if ($status -lt 200 -or $status -ge 300) {
            $errorCategory = Get-SafeHttpErrorCategory -Status $status -Context 'auth'
        } else {
            $authStage = 'read_response_body'
            $responseStream = $response.GetResponseStream()
            if ($null -eq $responseStream) { throw [System.InvalidOperationException]::new() }
            $responseReader = [IO.StreamReader]::new($responseStream, [Text.Encoding]::UTF8, $true)
            $responseContent = $responseReader.ReadToEnd()
            $authStage = 'parse_response'
            $payload = $responseContent | ConvertFrom-Json
            $authStage = 'extract_session_fields'
            $token = [string](Get-JsonPropertyValue -InputObject $payload -Name 'access_token')
            $user = Get-JsonPropertyValue -InputObject $payload -Name 'user'
            $userId = [string](Get-JsonPropertyValue -InputObject $user -Name 'id')
        }
    } catch {
        $requestError = Get-SafeRequestErrorDiagnostics -ErrorRecord $_
        if ($status -gt 0 -and $response) {
            # Preserve a received HTTP status when response processing fails.
            $requestError.HttpStatus = $status
            $requestError.ErrorCategory = switch ($authStage) {
                'parse_response' { 'auth_response_parse_failure' }
                'extract_session_fields' { 'auth_response_processing_failure' }
                'read_response_body' { 'auth_response_read_failure' }
                default { 'auth_response_processing_failure' }
            }
            $errorCategory = $requestError.ErrorCategory
        } else {
            $status = $requestError.HttpStatus
            $errorCategory = if ($requestInputErrorCategory) { $requestInputErrorCategory } elseif ($status -eq 400) { 'authentication_rejected' } else { $requestError.ErrorCategory }
        }
    } finally {
        $plainPassword = $null
        $bodyJson = $null
        $responseContent = $null
        if ($securePassword) { $securePassword.Dispose() }
        if ($responseReader) { $responseReader.Dispose() }
        elseif ($responseStream) { $responseStream.Dispose() }
        if ($response) { $response.Close() }
        if ($requestStream) { $requestStream.Dispose() }
        $email = $null
    }

    $ok = ($status -ge 200 -and $status -lt 300 -and $token -and $userId)
    if ($ok) {
        $errorCategory = 'none'
    } elseif (-not $errorCategory) {
        $errorCategory = if ($status -ge 200 -and $status -lt 300) { 'unexpected_auth_response' } else { Get-SafeHttpErrorCategory -Status $status -Context 'auth' }
    }
    Add-Check -Name "AUTH $Label" -Result $(if ($ok) { 'PASS' } else { 'BLOCKED' }) -Coverage $(if ($ok) { 'Auth token issued; token kept in memory only' } else { 'Sign-in unavailable; protected reads cannot be assessed' }) -HttpStatus $status -ErrorCategory $errorCategory -ExceptionType $(if ($requestError) { $requestError.ExceptionType } else { 'none' }) -PowerShellCategory $(if ($requestError) { $requestError.PowerShellCategory } else { 'not_applicable' }) -NetworkCode $(if ($requestError) { $requestError.NetworkCode } else { 'not_applicable' }) -ScriptLineNumber $(if ($requestError) { $requestError.ScriptLineNumber } else { $null }) -ExceptionMethod $(if ($requestError) { $requestError.ExceptionMethod } else { 'not_available' }) -ExceptionMethods $(if ($requestError) { $requestError.ExceptionMethods } else { 'not_available' }) -RequestStage $authStage

    return [pscustomobject]@{
        Label = $Label
        Token = $token
        UserId = $userId
        Profile = $null
        AddaId = $null
        Role = $null
        IsActive = $null
        ProfileStatus = $null
        ProfileErrorCategory = $null
        ProfileFixtureOk = $null
        LoginOk = [bool]$ok
    }
}

function Invoke-ApiGet {
    param(
        [Parameter(Mandatory)][string]$PathAndQuery,
        [AllowNull()][string]$Token,
        [AllowNull()][string]$ApiKey = $script:AnonKey
    )

    if ([string]::IsNullOrWhiteSpace($ApiKey)) {
        return [pscustomobject]@{ Status = 0; Rows = @(); ErrorCategory = 'auth_api_key_missing'; ExceptionType = 'none'; PowerShellCategory = 'not_applicable'; NetworkCode = 'not_applicable'; ScriptLineNumber = $null; ExceptionMethod = 'not_available'; ExceptionMethods = 'not_available'; RequestStage = 'validate_request_inputs' }
    }

    $headers = @{
        apikey = $ApiKey
        Accept = 'application/json'
    }
    if ($Token) { $headers.Authorization = "Bearer $Token" }

    $response = $null
    $status = 0
    $requestError = $null
    $requestStage = 'construct_request'
    try {
        $requestStage = 'send_request'
        $response = Invoke-WebRequest `
            -Method Get `
            -Uri "$script:BaseUrl/rest/v1/$PathAndQuery" `
            -Headers $headers `
            -UseBasicParsing
        $status = [int]$response.StatusCode
        $requestStage = 'parse_response'
        $data = $response.Content | ConvertFrom-Json
        return [pscustomobject]@{ Status = $status; Rows = @($data); ErrorCategory = 'none'; ExceptionType = 'none'; PowerShellCategory = 'not_applicable'; NetworkCode = 'not_applicable'; ScriptLineNumber = $null; ExceptionMethod = 'not_available'; ExceptionMethods = 'not_available'; RequestStage = 'complete' }
    } catch {
        $requestError = Get-SafeRequestErrorDiagnostics -ErrorRecord $_
        if ($status -gt 0 -and $response) {
            # Preserve a received response status even if its JSON cannot be parsed.
            $requestError.HttpStatus = $status
            $category = if ($requestStage -eq 'parse_response') { 'invalid_json_response' } else { Get-SafeHttpErrorCategory -Status $status }
        } else {
            $status = $requestError.HttpStatus
            $category = if ($status -gt 0) { Get-SafeHttpErrorCategory -Status $status } else { $requestError.ErrorCategory }
        }
        return [pscustomobject]@{ Status = $status; Rows = @(); ErrorCategory = $category; ExceptionType = $requestError.ExceptionType; PowerShellCategory = $requestError.PowerShellCategory; NetworkCode = $requestError.NetworkCode; ScriptLineNumber = $requestError.ScriptLineNumber; ExceptionMethod = $requestError.ExceptionMethod; ExceptionMethods = $requestError.ExceptionMethods; RequestStage = $requestStage }
    }
}

function Get-Profile {
    param(
        [Parameter(Mandatory)]$Account,
        [AllowNull()][string]$ApiKey = $script:AnonKey
    )

    if (-not $Account.LoginOk) {
        Add-Check -Name "OWN PROFILE $($Account.Label)" -Result 'BLOCKED' -Coverage 'Not requested because authentication did not produce a session' -HttpStatus $null -ErrorCategory 'auth_session_unavailable'
        return $false
    }
    $query = "profiles?id=eq.$($Account.UserId)&select=id,adda_id,role,is_active&limit=2"
    $result = Invoke-ApiGet -PathAndQuery $query -Token $Account.Token -ApiKey $ApiKey
    $Account.ProfileStatus = $result.Status
    $Account.ProfileErrorCategory = $result.ErrorCategory
    if ($result.Status -ne 200 -or $result.Rows.Count -ne 1) {
        $category = if ($result.Status -eq 200) { 'missing_or_ambiguous_profile' } else { $result.ErrorCategory }
        Add-Check -Name "OWN PROFILE $($Account.Label)" -Result 'FAIL' -Coverage 'Expected exactly one readable own profile row' -HttpStatus $result.Status -ErrorCategory $category -ExceptionType $result.ExceptionType -PowerShellCategory $result.PowerShellCategory -NetworkCode $result.NetworkCode -ScriptLineNumber $result.ScriptLineNumber -ExceptionMethod $result.ExceptionMethod -ExceptionMethods $result.ExceptionMethods -RequestStage $result.RequestStage
        return $false
    }

    $profile = $result.Rows[0]
    $Account.Profile = $profile
    $Account.AddaId = [string]$profile.adda_id
    $Account.Role = [string]$profile.role
    $Account.IsActive = [bool]$profile.is_active
    Add-Check -Name "OWN PROFILE $($Account.Label)" -Result 'PASS' -Coverage 'Exactly one row for auth.uid(); no profile fields printed' -HttpStatus $result.Status -ErrorCategory 'none' -RequestStage $result.RequestStage
    return $true
}

function Get-TenantRows {
    param(
        [Parameter(Mandatory)][string]$Table,
        [Parameter(Mandatory)][string]$AddaId,
        [Parameter(Mandatory)][string]$Token,
        [Parameter(Mandatory)][string]$ApiKey
    )

    $query = "$Table`?select=id,adda_id&adda_id=eq.$AddaId&limit=2"
    return Invoke-ApiGet -PathAndQuery $query -Token $Token -ApiKey $ApiKey
}

function Get-ExactRow {
    param(
        [Parameter(Mandatory)][string]$Table,
        [Parameter(Mandatory)][string]$RowId,
        [AllowNull()][string]$Token,
        [Parameter(Mandatory)][string]$ApiKey
    )

    $query = "$Table`?select=id,adda_id&id=eq.$([Uri]::EscapeDataString($RowId))&limit=2"
    return Invoke-ApiGet -PathAndQuery $query -Token $Token -ApiKey $ApiKey
}

function Test-ExpectedRows {
    param(
        [Parameter(Mandatory)]$Response,
        [Parameter(Mandatory)][string]$ExpectedAddaId
    )

    if ($Response.Status -ne 200 -or $Response.Rows.Count -lt 1) { return $false }
    foreach ($row in $Response.Rows) {
        if ([string]$row.adda_id -ne $ExpectedAddaId) { return $false }
    }
    return $true
}

function Add-DenialCheck {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)]$Response,
        [Parameter(Mandatory)][string]$PositiveControlDescription
    )

    if (($Response.Status -eq 200) -and $Response.Rows.Count -eq 0) {
        Add-Check -Name $Name -Result 'PASS' -Coverage "Known existing row denied; $PositiveControlDescription" -HttpStatus $Response.Status -ErrorCategory $Response.ErrorCategory -ExceptionType $Response.ExceptionType -PowerShellCategory $Response.PowerShellCategory -NetworkCode $Response.NetworkCode -ScriptLineNumber $Response.ScriptLineNumber
    } elseif ($Response.Status -in @(401, 403)) {
        Add-Check -Name $Name -Result 'PASS' -Coverage "Request denied; $PositiveControlDescription" -HttpStatus $Response.Status -ErrorCategory $Response.ErrorCategory -ExceptionType $Response.ExceptionType -PowerShellCategory $Response.PowerShellCategory -NetworkCode $Response.NetworkCode -ScriptLineNumber $Response.ScriptLineNumber
    } elseif ($Response.Status -eq 200 -and $Response.Rows.Count -gt 0) {
        Add-Check -Name $Name -Result 'FAIL' -Coverage 'Known other-tenant row was returned' -HttpStatus $Response.Status -ErrorCategory 'unexpected_data_access'
    } else {
        Add-Check -Name $Name -Result 'BLOCKED' -Coverage 'Request did not yield a conclusive denial' -HttpStatus $Response.Status -ErrorCategory $Response.ErrorCategory -ExceptionType $Response.ExceptionType -PowerShellCategory $Response.PowerShellCategory -NetworkCode $Response.NetworkCode -ScriptLineNumber $Response.ScriptLineNumber
    }
}

function Invoke-ControlledDenialCheck {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Table,
        [Parameter(Mandatory)][string]$RowId,
        [Parameter(Mandatory)][string]$OwnerToken,
        [Parameter(Mandatory)][string]$OwnerAddaId,
        [Parameter(Mandatory)][string]$ApiKey,
        [AllowNull()][string]$AttackerToken,
        [AllowNull()][string]$AttackerControlRowId,
        [AllowNull()][string]$AttackerAddaId,
        [AllowNull()][string]$AttackerOwnProfileId
    )

    $positiveControl = Get-ExactRow -Table $Table -RowId $RowId -Token $OwnerToken -ApiKey $ApiKey
    if (-not (Test-ExpectedRows -Response $positiveControl -ExpectedAddaId $OwnerAddaId)) {
        Add-Check -Name $Name -Result 'BLOCKED' -Coverage 'Owner positive control no longer sees the exact row; denial cannot be interpreted' -HttpStatus $positiveControl.Status -ErrorCategory $positiveControl.ErrorCategory -ExceptionType $positiveControl.ExceptionType -PowerShellCategory $positiveControl.PowerShellCategory -NetworkCode $positiveControl.NetworkCode -ScriptLineNumber $positiveControl.ScriptLineNumber
        return
    }

    if ($AttackerToken -and $AttackerControlRowId -and $AttackerAddaId) {
        $attackerPositive = Get-ExactRow -Table $Table -RowId $AttackerControlRowId -Token $AttackerToken -ApiKey $ApiKey
        if (-not (Test-ExpectedRows -Response $attackerPositive -ExpectedAddaId $AttackerAddaId)) {
            Add-Check -Name $Name -Result 'BLOCKED' -Coverage 'Requester session no longer sees its own positive-control row; denial cannot be interpreted' -HttpStatus $attackerPositive.Status -ErrorCategory $attackerPositive.ErrorCategory -ExceptionType $attackerPositive.ExceptionType -PowerShellCategory $attackerPositive.PowerShellCategory -NetworkCode $attackerPositive.NetworkCode -ScriptLineNumber $attackerPositive.ScriptLineNumber
            return
        }
    }

    if ($AttackerToken -and $AttackerOwnProfileId) {
        $profileQuery = "profiles?id=eq.$AttackerOwnProfileId&select=id,is_active&limit=2"
        $attackerProfile = Invoke-ApiGet -PathAndQuery $profileQuery -Token $AttackerToken -ApiKey $ApiKey
        if ($attackerProfile.Status -ne 200 -or $attackerProfile.Rows.Count -ne 1 -or
            [string]$attackerProfile.Rows[0].id -ne $AttackerOwnProfileId -or
            $attackerProfile.Rows[0].is_active -ne $false) {
            $category = if ($attackerProfile.Status -eq 200) { 'inactive_profile_positive_control_mismatch' } else { $attackerProfile.ErrorCategory }
            Add-Check -Name $Name -Result 'BLOCKED' -Coverage 'Inactive requester session/profile positive control failed; business-data denial cannot be interpreted' -HttpStatus $attackerProfile.Status -ErrorCategory $category -ExceptionType $attackerProfile.ExceptionType -PowerShellCategory $attackerProfile.PowerShellCategory -NetworkCode $attackerProfile.NetworkCode
            return
        }
    }

    $attempt = Get-ExactRow -Table $Table -RowId $RowId -Token $AttackerToken -ApiKey $ApiKey
    Add-DenialCheck -Name $Name -Response $attempt -PositiveControlDescription "owner re-read the exact row immediately before the denial check in public.$Table"
}

function Read-TestAccount {
    param(
        [Parameter(Mandatory)][string]$Label,
        [Parameter(Mandatory)][string]$ExpectedRole,
        [Parameter(Mandatory)][ValidateSet('true', 'false', 'any')][string]$ExpectedActive,
        [Parameter(Mandatory)]$Configuration
    )

    $account = Invoke-AuthLogin -Label $Label -ApiKey $Configuration.AnonKey
    if (-not $account.LoginOk) { return $account }
    if (-not (Get-Profile -Account $account -ApiKey $Configuration.AnonKey)) { return $account }

    $valid = $true
    if ($ExpectedRole -eq 'tenant_member' -and $account.Role -notin @('adda_admin', 'operator')) { $valid = $false }
    elseif ($ExpectedRole -and $ExpectedRole -notin @('tenant_member', 'any') -and $account.Role -ne $ExpectedRole) { $valid = $false }
    if ($ExpectedActive -ne 'any' -and $account.IsActive -ne ($ExpectedActive -eq 'true')) { $valid = $false }
    if ($ExpectedRole -ne 'super_admin' -and [string]::IsNullOrWhiteSpace($account.AddaId)) { $valid = $false }

    if ($valid) {
        Add-Check -Name "PROFILE EXPECTATION $Label" -Result 'PASS' -Coverage 'Role, active state, and tenant shape match the designated fixture' -HttpStatus $account.ProfileStatus -ErrorCategory 'none'
    } else {
        Add-Check -Name "PROFILE EXPECTATION $Label" -Result 'BLOCKED' -Coverage 'The supplied account is not the required role/tenant fixture' -HttpStatus $account.ProfileStatus -ErrorCategory 'profile_fixture_mismatch'
    }
    $account.ProfileFixtureOk = [bool]$valid
    return $account
}

function Invoke-FullModeAdminAEntry {
    param([Parameter(Mandatory)]$Configuration)

    Initialize-SupabaseTarget -Configuration $Configuration
    return Read-TestAccount -Label 'Active Adda Admin (tenant A)' -ExpectedRole 'adda_admin' -ExpectedActive 'true' -Configuration $Configuration
}

function Invoke-SingleAccountDiagnosticCore {
    param(
        [Parameter(Mandatory)]$Configuration,
        [Parameter(Mandatory)][string]$ScriptSha256
    )

    $script:Checks.Clear()
    Initialize-SupabaseTarget -Configuration $Configuration
    $account = $null
    $overall = 'PASS'
    try {
        $account = Invoke-AuthLogin -Label 'Adda Admin A' -ApiKey $Configuration.AnonKey
        if (-not $account.LoginOk) {
            # Stop here. Never issue a profile or business-data request after
            # an unsuccessful login.
            $overall = 'BLOCKED'
        } else {
            $profileOk = Get-Profile -Account $account -ApiKey $Configuration.AnonKey
            if (-not $profileOk) {
                $overall = 'FAIL'
            } elseif ($account.Role -ne 'adda_admin' -or $account.IsActive -ne $true -or
                [string]::IsNullOrWhiteSpace($account.AddaId)) {
                Add-Check -Name 'PROFILE EXPECTATION Adda Admin A' -Result 'FAIL' -Coverage 'Own profile read completed but did not match an active Adda Admin with an Adda; profile values withheld' -HttpStatus $account.ProfileStatus -ErrorCategory 'profile_fixture_mismatch' -RequestStage 'validate_profile'
                $overall = 'FAIL'
            } else {
                Add-Check -Name 'PROFILE EXPECTATION Adda Admin A' -Result 'PASS' -Coverage 'Active Adda Admin profile and tenant shape verified in memory; values withheld' -HttpStatus $account.ProfileStatus -ErrorCategory 'none' -RequestStage 'validate_profile'
            }
        }

        return [pscustomobject][ordered]@{
            ScriptSha256 = $ScriptSha256
            Overall = $overall
            Checks = @($script:Checks.ToArray())
        }
    } finally {
        if ($account) {
            $account.Token = $null
            $account.Profile = $null
            $account.UserId = $null
            $account.AddaId = $null
            $account.Role = $null
        }
        $script:AnonKey = $null
        $script:BaseUrl = $null
    }
}

function Write-SingleAccountDiagnosticResult {
    param([Parameter(Mandatory)]$Report)

    $repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
    $resultRoot = if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        Join-Path $env:LOCALAPPDATA 'UTSoftware\AuthRlsReadOnlyResults'
    } else {
        Join-Path ([IO.Path]::GetTempPath()) 'UTSoftware\AuthRlsReadOnlyResults'
    }
    $resultRoot = [IO.Path]::GetFullPath($resultRoot)
    if ($resultRoot.StartsWith($repoRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -or
        $resultRoot.Equals($repoRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Result directory must be outside the repository.'
    }
    [void][IO.Directory]::CreateDirectory($resultRoot)

    $safeChecks = @($Report.Checks | ForEach-Object {
        [pscustomobject][ordered]@{
            check = [string]$_.Check
            result = [string]$_.Result
            http_status = if ($null -eq $_.HttpStatus) { $null } else { [int]$_.HttpStatus }
            error_category = [string]$_.ErrorCategory
            exception_type = [string]$_.ExceptionType
            powershell_category = [string]$_.PowerShellCategory
            network_code = [string]$_.NetworkCode
            script_line = if ($null -eq $_.ScriptLineNumber) { $null } else { [int]$_.ScriptLineNumber }
            exception_method = [string]$_.ExceptionMethod
            exception_methods = [string]$_.ExceptionMethods
            request_stage = [string]$_.RequestStage
            coverage = [string]$_.Coverage
        }
    })
    $safeReport = [pscustomobject][ordered]@{
        schema_version = 2
        mode = 'single_account_login_and_own_profile'
        generated_at_utc = [DateTime]::UtcNow.ToString('o')
        script_sha256 = [string]$Report.ScriptSha256
        overall = [string]$Report.Overall
        checks = $safeChecks
    }
    $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')
    $path = Join-Path $resultRoot "launch-auth-single-diagnostic-$stamp-$PID.json"
    [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $safeReport -Depth 6), [System.Text.UTF8Encoding]::new($false))
    return $path
}

if ($SingleAccountDiagnostic) {
    $scriptHash = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash
    Write-Host "SCRIPT_SHA256=$scriptHash"
    $targetConfiguration = Get-SupabaseTargetConfiguration
    if (-not $targetConfiguration.IsValid) {
        $script:Checks.Clear()
        Add-Check -Name 'CONFIGURATION' -Result 'BLOCKED' -Coverage 'Single-account diagnostic requires a configured HTTPS project URL and anon/publishable key; it does not prompt for configuration' -ErrorCategory $targetConfiguration.ErrorCategory
        $report = [pscustomobject][ordered]@{ ScriptSha256 = $scriptHash; Overall = 'BLOCKED'; Checks = @($script:Checks.ToArray()) }
    } else {
        Write-Host 'Single-account diagnostic: login and own-profile GET only; it stops at the first failure.'
        $report = Invoke-SingleAccountDiagnosticCore -Configuration $targetConfiguration -ScriptSha256 $scriptHash
        $targetConfiguration.AnonKey = $null
    }

    try { $savedPath = Write-SingleAccountDiagnosticResult -Report $report }
    catch { $savedPath = $null }
    foreach ($check in $report.Checks) {
        $httpStatus = if ($null -eq $check.HttpStatus) { 'n/a' } else { [string]$check.HttpStatus }
        Write-Host "[$($check.Result)] $($check.Check) | HTTP=$httpStatus | stage=$($check.RequestStage) | error=$($check.ErrorCategory)"
        Write-Host "  exception=$($check.ExceptionType) | source=$($check.ExceptionMethod) | line=$($check.ScriptLineNumber)"
        Write-Host "  methods=$($check.ExceptionMethods)"
    }
    Write-Host "DIAGNOSTIC_OVERALL=$($report.Overall)"
    if ($savedPath) { Write-Host "SANITIZED_RESULT=$savedPath" } else { Write-Host 'SANITIZED_RESULT=FAILED_TO_SAVE' }
    if ($report.Overall -eq 'PASS') { exit 0 }
    if ($report.Overall -eq 'FAIL') { exit 1 }
    exit 2
}

try {
    $scriptHash = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash
    Write-Host "SCRIPT_SHA256=$scriptHash"
    $targetConfiguration = Get-SupabaseTargetConfiguration -PromptForMissing
    if (-not $targetConfiguration.IsValid) {
        Add-Check -Name 'CONFIGURATION' -Result 'BLOCKED' -Coverage 'Configured Supabase endpoint/key did not pass safety validation; no account credentials requested' -ErrorCategory $targetConfiguration.ErrorCategory
        throw 'Stopped before sending requests.'
    }
    Initialize-SupabaseTarget -Configuration $targetConfiguration
    $uri = [Uri]$targetConfiguration.BaseUrl

    Write-Host ''
    Write-Host "Target host: $($uri.Host)"
    Write-Host 'This test signs in four designated accounts through Supabase Auth (which may update Auth sign-in metadata). All business-table requests are GET only.'
    Write-Host 'No service-role key is used. No profile, business, financial, or Storage data is written or changed.'
    $confirmation = Read-Host 'Type READ ONLY API CHECK to continue'
    if (-not (Test-ReadOnlyConfirmation -Value $confirmation)) {
        Add-Check -Name 'TARGET CONFIRMATION' -Result 'BLOCKED' -Coverage 'User did not confirm the displayed target host'
        throw 'Stopped before sending requests.'
    }

    Write-Host ''
    Write-Host 'Enter designated test accounts. Credentials and profile identifiers are not printed.'
    $includeInactiveAnswer = Read-Host 'Include optional inactive-user checks? Enter Y to include; default N skips them'
    $includeInactive = $includeInactiveAnswer -match '^(?i)y(es)?$'
    $adminA = Invoke-FullModeAdminAEntry -Configuration $targetConfiguration
    $operatorA = Read-TestAccount -Label 'Active Operator (tenant A)' -ExpectedRole 'operator' -ExpectedActive 'true' -Configuration $targetConfiguration
    $activeB = Read-TestAccount -Label 'Active non-Super-Admin tenant B control (Adda Admin or Operator)' -ExpectedRole 'tenant_member' -ExpectedActive 'true' -Configuration $targetConfiguration
    $superAdmin = Read-TestAccount -Label 'Active Super Admin (cross-tenant positive control)' -ExpectedRole 'super_admin' -ExpectedActive 'true' -Configuration $targetConfiguration
    $inactiveB = $null
    if ($includeInactive) {
        $inactiveB = Read-TestAccount -Label 'Inactive account (same tenant B)' -ExpectedRole 'any' -ExpectedActive 'false' -Configuration $targetConfiguration
    }

    $profilesUsable = $adminA.LoginOk -and $operatorA.LoginOk -and $activeB.LoginOk -and
        $adminA.Profile -and $operatorA.Profile -and $activeB.Profile -and
        $adminA.ProfileFixtureOk -and $operatorA.ProfileFixtureOk -and $activeB.ProfileFixtureOk

    if (-not $profilesUsable) {
        Add-Check -Name 'TENANT TOPOLOGY' -Result 'BLOCKED' -Coverage 'Active Adda Admin, Operator, and non-Super-Admin tenant B profiles are required before tenant controls can be evaluated'
    } elseif ($adminA.AddaId -eq $operatorA.AddaId -and
        $adminA.AddaId -ne $activeB.AddaId) {
        Add-Check -Name 'TENANT TOPOLOGY' -Result 'PASS' -Coverage 'Admin and Operator share tenant A; non-Super-Admin control belongs to distinct tenant B'
    } else {
        Add-Check -Name 'TENANT TOPOLOGY' -Result 'BLOCKED' -Coverage 'Designated account tenants do not provide the required A/B positive-control arrangement'
    }

    if ($profilesUsable -and $adminA.AddaId -ne $operatorA.AddaId) {
        Add-Check -Name 'ACTIVE ADMIN/OPERATOR TENANT MATCH' -Result 'BLOCKED' -Coverage 'The supplied Admin and Operator fixtures are not in the same Adda'
    }

    $tableCandidates = @('bookings', 'vehicles', 'drivers', 'company_settings', 'oil_products', 'oil_purchases', 'oil_vehicle_entries', 'oil_external_sales', 'workshops')
    $selected = $null
    if ($profilesUsable -and $adminA.AddaId -eq $operatorA.AddaId -and $adminA.AddaId -ne $activeB.AddaId) {
        foreach ($table in $tableCandidates) {
            $rowsAdminA = Get-TenantRows -Table $table -AddaId $adminA.AddaId -Token $adminA.Token -ApiKey $targetConfiguration.AnonKey
            $rowsOperatorA = Get-TenantRows -Table $table -AddaId $operatorA.AddaId -Token $operatorA.Token -ApiKey $targetConfiguration.AnonKey
            $rowsActiveB = Get-TenantRows -Table $table -AddaId $activeB.AddaId -Token $activeB.Token -ApiKey $targetConfiguration.AnonKey
            if ((Test-ExpectedRows -Response $rowsAdminA -ExpectedAddaId $adminA.AddaId) -and
                (Test-ExpectedRows -Response $rowsOperatorA -ExpectedAddaId $operatorA.AddaId) -and
                (Test-ExpectedRows -Response $rowsActiveB -ExpectedAddaId $activeB.AddaId)) {
                $selected = [pscustomobject]@{
                    Table = $table
                    RowA = [string]$rowsAdminA.Rows[0].id
                    OperatorRowA = [string]$rowsOperatorA.Rows[0].id
                    RowB = [string]$rowsActiveB.Rows[0].id
                }
                break
            }
        }
    }

    if (-not $selected) {
        Add-Check -Name 'POSITIVE CONTROLS' -Result 'BLOCKED' -Coverage 'No whitelisted business relation has a known row visible to Admin A, Operator A, and active tenant B; no empty denial response will be counted as PASS'
        Add-Check -Name 'ACTIVE ADDa ADMIN OWN-ADDA READ' -Result 'BLOCKED' -Coverage 'A shared positive-control relation with known rows for both tenants was not established'
        Add-Check -Name 'ACTIVE OPERATOR OWN-ADDA READ' -Result 'BLOCKED' -Coverage 'A shared positive-control relation with known rows for both tenants was not established'
        Add-Check -Name 'ACTIVE TENANT B CONTROL READ' -Result 'BLOCKED' -Coverage 'A shared positive-control relation with known rows for both tenants was not established'
        Add-Check -Name 'ANON BUSINESS DATA DENIAL' -Result 'BLOCKED' -Coverage 'No known existing business row was established for the denial check'
        Add-Check -Name 'ADDa ADMIN CROSS-ADDa DENIAL' -Result 'BLOCKED' -Coverage 'No non-Super-Admin cross-tenant positive control row was established'
        Add-Check -Name 'OPERATOR CROSS-ADDa DENIAL' -Result 'BLOCKED' -Coverage 'No non-Super-Admin cross-tenant positive control row was established'
        Add-Check -Name 'TENANT B CROSS-ADDa DENIAL' -Result 'BLOCKED' -Coverage 'No non-Super-Admin cross-tenant positive control row was established'
        Add-Check -Name 'SUPER ADMIN ACCESS TENANT A' -Result 'BLOCKED' -Coverage 'No known tenant A row was established'
        Add-Check -Name 'SUPER ADMIN ACCESS TENANT B' -Result 'BLOCKED' -Coverage 'No known tenant B row was established'
    } else {
        $table = $selected.Table
        Add-Check -Name 'POSITIVE CONTROLS' -Result 'PASS' -Coverage "Authorized rows confirmed in public.$table for both tenants and both tenant A roles"

        $adminOwn = Get-ExactRow -Table $table -RowId $selected.RowA -Token $adminA.Token -ApiKey $targetConfiguration.AnonKey
        $operatorOwn = Get-ExactRow -Table $table -RowId $selected.OperatorRowA -Token $operatorA.Token -ApiKey $targetConfiguration.AnonKey
        $activeBOwn = Get-ExactRow -Table $table -RowId $selected.RowB -Token $activeB.Token -ApiKey $targetConfiguration.AnonKey
        if ((Test-ExpectedRows -Response $adminOwn -ExpectedAddaId $adminA.AddaId)) {
        Add-Check -Name 'ACTIVE ADDa ADMIN OWN-ADDA READ' -Result 'PASS' -Coverage "Known row readable in public.$table" -HttpStatus $adminOwn.Status -ErrorCategory 'none'
        } else {
        Add-Check -Name 'ACTIVE ADDa ADMIN OWN-ADDA READ' -Result 'FAIL' -Coverage "Known positive-control row not readable in public.$table" -HttpStatus $adminOwn.Status -ErrorCategory $adminOwn.ErrorCategory
        }
        if ((Test-ExpectedRows -Response $operatorOwn -ExpectedAddaId $operatorA.AddaId)) {
        Add-Check -Name 'ACTIVE OPERATOR OWN-ADDA READ' -Result 'PASS' -Coverage "Known row readable in public.$table" -HttpStatus $operatorOwn.Status -ErrorCategory 'none'
        } else {
        Add-Check -Name 'ACTIVE OPERATOR OWN-ADDA READ' -Result 'FAIL' -Coverage "Known positive-control row not readable in public.$table" -HttpStatus $operatorOwn.Status -ErrorCategory $operatorOwn.ErrorCategory
        }
        if ((Test-ExpectedRows -Response $activeBOwn -ExpectedAddaId $activeB.AddaId)) {
        Add-Check -Name 'ACTIVE TENANT B CONTROL READ' -Result 'PASS' -Coverage "Known row readable in public.$table" -HttpStatus $activeBOwn.Status -ErrorCategory 'none'
        } else {
        Add-Check -Name 'ACTIVE TENANT B CONTROL READ' -Result 'FAIL' -Coverage "Known positive-control row not readable in public.$table" -HttpStatus $activeBOwn.Status -ErrorCategory $activeBOwn.ErrorCategory
        }

        Invoke-ControlledDenialCheck -Name 'ANON BUSINESS DATA DENIAL' -Table $table -RowId $selected.RowA -OwnerToken $adminA.Token -OwnerAddaId $adminA.AddaId -ApiKey $targetConfiguration.AnonKey -AttackerToken $null -AttackerControlRowId $null -AttackerAddaId $null -AttackerOwnProfileId $null
        Invoke-ControlledDenialCheck -Name 'ADDa ADMIN CROSS-ADDa DENIAL' -Table $table -RowId $selected.RowB -OwnerToken $activeB.Token -OwnerAddaId $activeB.AddaId -ApiKey $targetConfiguration.AnonKey -AttackerToken $adminA.Token -AttackerControlRowId $selected.RowA -AttackerAddaId $adminA.AddaId -AttackerOwnProfileId $null
        Invoke-ControlledDenialCheck -Name 'OPERATOR CROSS-ADDa DENIAL' -Table $table -RowId $selected.RowB -OwnerToken $activeB.Token -OwnerAddaId $activeB.AddaId -ApiKey $targetConfiguration.AnonKey -AttackerToken $operatorA.Token -AttackerControlRowId $selected.OperatorRowA -AttackerAddaId $operatorA.AddaId -AttackerOwnProfileId $null
        Invoke-ControlledDenialCheck -Name 'TENANT B CROSS-ADDa DENIAL' -Table $table -RowId $selected.RowA -OwnerToken $adminA.Token -OwnerAddaId $adminA.AddaId -ApiKey $targetConfiguration.AnonKey -AttackerToken $activeB.Token -AttackerControlRowId $selected.RowB -AttackerAddaId $activeB.AddaId -AttackerOwnProfileId $null


        if ($superAdmin.LoginOk -and $superAdmin.ProfileFixtureOk) {
            $controlA = Get-ExactRow -Table $table -RowId $selected.RowA -Token $adminA.Token -ApiKey $targetConfiguration.AnonKey
            $controlB = Get-ExactRow -Table $table -RowId $selected.RowB -Token $activeB.Token -ApiKey $targetConfiguration.AnonKey
            $superAdminProfile = Invoke-ApiGet -PathAndQuery "profiles?id=eq.$($superAdmin.UserId)&select=id,role,is_active&limit=2" -Token $superAdmin.Token -ApiKey $targetConfiguration.AnonKey
            $superAdminSessionValid = $superAdminProfile.Status -eq 200 -and $superAdminProfile.Rows.Count -eq 1 -and
                $superAdminProfile.Rows[0].role -eq 'super_admin' -and $superAdminProfile.Rows[0].is_active -eq $true
            if (-not (Test-ExpectedRows -Response $controlA -ExpectedAddaId $adminA.AddaId) -or
                -not (Test-ExpectedRows -Response $controlB -ExpectedAddaId $activeB.AddaId) -or
                -not $superAdminSessionValid) {
                Add-Check -Name 'SUPER ADMIN ACCESS TENANT A' -Result 'BLOCKED' -Coverage 'A tenant row or the active Super Admin session positive control was unavailable at test time' -HttpStatus $superAdminProfile.Status -ErrorCategory $(if ($superAdminProfile.Status -eq 200) { 'positive_control_mismatch' } else { $superAdminProfile.ErrorCategory })
                Add-Check -Name 'SUPER ADMIN ACCESS TENANT B' -Result 'BLOCKED' -Coverage 'A tenant row or the active Super Admin session positive control was unavailable at test time' -HttpStatus $superAdminProfile.Status -ErrorCategory $(if ($superAdminProfile.Status -eq 200) { 'positive_control_mismatch' } else { $superAdminProfile.ErrorCategory })
            } else {
                $superAdminA = Get-ExactRow -Table $table -RowId $selected.RowA -Token $superAdmin.Token -ApiKey $targetConfiguration.AnonKey
                $superAdminB = Get-ExactRow -Table $table -RowId $selected.RowB -Token $superAdmin.Token -ApiKey $targetConfiguration.AnonKey
                if (Test-ExpectedRows -Response $superAdminA -ExpectedAddaId $adminA.AddaId) {
                    Add-Check -Name 'SUPER ADMIN ACCESS TENANT A' -Result 'PASS' -Coverage "Known tenant A row readable in public.$table" -HttpStatus $superAdminA.Status -ErrorCategory 'none'
                } else {
                    Add-Check -Name 'SUPER ADMIN ACCESS TENANT A' -Result 'FAIL' -Coverage "Known tenant A row not readable in public.$table" -HttpStatus $superAdminA.Status -ErrorCategory $superAdminA.ErrorCategory
                }
                if (Test-ExpectedRows -Response $superAdminB -ExpectedAddaId $activeB.AddaId) {
                    Add-Check -Name 'SUPER ADMIN ACCESS TENANT B' -Result 'PASS' -Coverage "Known tenant B row readable in public.$table" -HttpStatus $superAdminB.Status -ErrorCategory 'none'
                } else {
                    Add-Check -Name 'SUPER ADMIN ACCESS TENANT B' -Result 'FAIL' -Coverage "Known tenant B row not readable in public.$table" -HttpStatus $superAdminB.Status -ErrorCategory $superAdminB.ErrorCategory
                }
            }
        } else {
            Add-Check -Name 'SUPER ADMIN ACCESS TENANT A' -Result 'BLOCKED' -Coverage 'No valid active Super Admin fixture was supplied'
            Add-Check -Name 'SUPER ADMIN ACCESS TENANT B' -Result 'BLOCKED' -Coverage 'No valid active Super Admin fixture was supplied'
        }
    }

    if (-not $includeInactive) {
        Add-Check -Name 'INACTIVE OWN-PROFILE ACCESS' -Result 'SKIPPED' -Coverage 'No inactive account requested; not verified'
        Add-Check -Name 'INACTIVE BUSINESS DATA DENIAL' -Result 'SKIPPED' -Coverage 'No inactive account requested; not verified'
    } elseif (-not $inactiveB.LoginOk -or -not $inactiveB.Profile -or -not $inactiveB.ProfileFixtureOk) {
        Add-Check -Name 'INACTIVE OWN-PROFILE ACCESS' -Result 'BLOCKED' -Coverage 'No valid authenticated inactive-profile fixture was supplied' -HttpStatus $inactiveB.ProfileStatus -ErrorCategory $(if ($inactiveB.ProfileErrorCategory) { $inactiveB.ProfileErrorCategory } else { 'inactive_profile_fixture_missing' })
        Add-Check -Name 'INACTIVE BUSINESS DATA DENIAL' -Result 'BLOCKED' -Coverage 'No valid authenticated inactive-profile fixture was supplied' -HttpStatus $inactiveB.ProfileStatus -ErrorCategory $(if ($inactiveB.ProfileErrorCategory) { $inactiveB.ProfileErrorCategory } else { 'inactive_profile_fixture_missing' })
    } else {
        $inactiveOwnProfile = $inactiveB.Profile.id -eq $inactiveB.UserId -and $inactiveB.Profile.is_active -eq $false
        Add-Check -Name 'INACTIVE OWN-PROFILE ACCESS' -Result $(if ($inactiveOwnProfile) { 'PASS' } else { 'FAIL' }) -Coverage 'Own inactive profile remains readable for the inactive-account message' -HttpStatus $inactiveB.ProfileStatus -ErrorCategory $(if ($inactiveOwnProfile) { 'none' } else { 'inactive_profile_assertion_failed' })
        if (-not $selected -or $inactiveB.AddaId -ne $activeB.AddaId) {
        Add-Check -Name 'INACTIVE BUSINESS DATA DENIAL' -Result 'BLOCKED' -Coverage 'A tenant B inactive user and matching known tenant B business row are required' -HttpStatus $inactiveB.ProfileStatus -ErrorCategory 'inactive_business_positive_control_missing'
        } else {
            Invoke-ControlledDenialCheck -Name 'INACTIVE BUSINESS DATA DENIAL' -Table $selected.Table -RowId $selected.RowB -OwnerToken $activeB.Token -OwnerAddaId $activeB.AddaId -ApiKey $targetConfiguration.AnonKey -AttackerToken $inactiveB.Token -AttackerControlRowId $null -AttackerAddaId $null -AttackerOwnProfileId $inactiveB.UserId
        }
    }

} catch {
    if ($_.Exception.Message -ne 'Stopped before sending requests.') {
        Add-Check -Name 'HARNESS SETUP' -Result 'BLOCKED' -Coverage 'Configuration or transport setup failed; details suppressed to avoid disclosing credentials or response data' -HttpStatus $null -ErrorCategory 'configuration_or_transport_setup_error'
    }
} finally {
    foreach ($variableName in @('adminA', 'operatorA', 'activeB', 'superAdmin', 'inactiveB', 'selected', 'rowsAdminA', 'rowsOperatorA', 'rowsActiveB')) {
        Remove-Variable -Name $variableName -Scope Script -ErrorAction SilentlyContinue
    }
    $script:AnonKey = $null
    $script:BaseUrl = $null
    if ($targetConfiguration) { $targetConfiguration.AnonKey = $null }
}

$failed = @($script:Checks | Where-Object Result -eq 'FAIL').Count
$blocked = @($script:Checks | Where-Object Result -eq 'BLOCKED').Count
$passed = @($script:Checks | Where-Object Result -eq 'PASS').Count
$skipped = @($script:Checks | Where-Object Result -eq 'SKIPPED').Count
$overall = if ($failed -gt 0) { 'FAIL' } elseif ($blocked -gt 0) { 'BLOCKED' } else { 'PASS' }

$resultFilePath = $null
$resultFileStatus = 'FAILED'
try {
    $repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
    $resultRoot = if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        Join-Path $env:LOCALAPPDATA 'UTSoftware\AuthRlsReadOnlyResults'
    } else {
        Join-Path ([IO.Path]::GetTempPath()) 'UTSoftware\AuthRlsReadOnlyResults'
    }
    $resultRoot = [IO.Path]::GetFullPath($resultRoot)
    if ($resultRoot.StartsWith($repoRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -or
        $resultRoot.Equals($repoRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Result directory must be outside the repository.'
    }

    [void][IO.Directory]::CreateDirectory($resultRoot)
    $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')
    $fileName = "launch-auth-rls-readonly-$stamp-$PID.json"
    $resultFilePath = Join-Path $resultRoot $fileName
    $safeChecks = @($script:Checks | ForEach-Object {
        [pscustomobject][ordered]@{
            check = [string]$_.Check
            result = [string]$_.Result
            http_status = if ($null -eq $_.HttpStatus) { $null } else { [int]$_.HttpStatus }
            error_category = [string]$_.ErrorCategory
            exception_type = [string]$_.ExceptionType
            powershell_category = [string]$_.PowerShellCategory
            network_code = [string]$_.NetworkCode
            script_line = if ($null -eq $_.ScriptLineNumber) { $null } else { [int]$_.ScriptLineNumber }
            exception_method = [string]$_.ExceptionMethod
            exception_methods = [string]$_.ExceptionMethods
            request_stage = [string]$_.RequestStage
            coverage = [string]$_.Coverage
        }
    })
    $report = [pscustomobject][ordered]@{
        schema_version = 2
        generated_at_utc = [DateTime]::UtcNow.ToString('o')
        script_sha256 = $scriptHash
        overall = $overall
        counts = [pscustomobject][ordered]@{
            pass = $passed
            fail = $failed
            blocked = $blocked
            skipped = $skipped
        }
        inactive_user_tests = if ($skipped -gt 0) { 'NOT VERIFIED' } elseif ($includeInactive) { 'REQUESTED' } else { 'NOT VERIFIED' }
        checks = $safeChecks
    }
    $json = ConvertTo-Json -InputObject $report -Depth 6
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    [IO.File]::WriteAllText($resultFilePath, $json, $utf8NoBom)
    $resultFileStatus = 'SAVED'
} catch {
    $resultFileStatus = 'FAILED'
    $resultFilePath = $null
}

Write-Host ''
Write-Host 'READ-ONLY DIRECT API/RLS RESULTS'
if ($script:Checks.Count -gt 0) {
    foreach ($check in $script:Checks) {
        $http = if ($null -eq $check.HttpStatus) { 'n/a' } else { [string]$check.HttpStatus }
        Write-Host "[$($check.Result)] $($check.Check)"
        Write-Host "  HTTP status: $http | Error: $($check.ErrorCategory)"
        Write-Host "  Exception: $($check.ExceptionType) | PowerShell category: $($check.PowerShellCategory) | Network: $($check.NetworkCode)"
        if ($null -ne $check.ScriptLineNumber) { Write-Host "  Script line: $($check.ScriptLineNumber)" }
        if ($check.ExceptionMethod -ne 'not_available') { Write-Host "  Exception method: $($check.ExceptionMethod)" }
        if ($check.ExceptionMethods -ne 'not_available') { Write-Host "  Exception methods: $($check.ExceptionMethods)" }
        if ($check.RequestStage -ne 'not_available') { Write-Host "  Request stage: $($check.RequestStage)" }
        Write-Host "  Coverage: $($check.Coverage)"
    }
} else {
    Write-Host 'BLOCKED — no checks ran.'
}

Write-Host "READ_ONLY_OVERALL=$overall PASS=$passed FAIL=$failed BLOCKED=$blocked"
if ($skipped -gt 0) { Write-Host "SKIPPED=$skipped; INACTIVE_USER_TESTS=NOT VERIFIED" }
if ($resultFileStatus -eq 'SAVED') {
    Write-Host "SANITIZED_JSON_RESULT=$resultFilePath"
} else {
    Write-Host 'SANITIZED_JSON_RESULT=FAILED_TO_SAVE; no result file was written'
}
Write-Host 'Coverage is limited to one positive-control relation selected from the built-in tenant-owned allow-list. It does not test every table, RPC, mutation, Storage operation, or UI route.'
Write-Host 'PROTECTED_RPC_WRITE_TESTS=NOT RUN — test separately in staging with synthetic fixtures; this harness never calls writes or deactivates users.'

if ($overall -eq 'FAIL') { exit 1 }
if ($overall -eq 'BLOCKED') { exit 2 }
exit 0
