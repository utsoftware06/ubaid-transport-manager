[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$script:DiagnosticChecks = [System.Collections.Generic.List[object]]::new()

function Read-ProjectUrl {
    $value = [Environment]::GetEnvironmentVariable('NEXT_PUBLIC_SUPABASE_URL', 'Process')
    if ($value) { return $value.Trim().Trim([char[]]@(34, 39)) }

    $envFile = Join-Path $PSScriptRoot '..\.env.local'
    if (Test-Path -LiteralPath $envFile -PathType Leaf) {
        foreach ($line in [IO.File]::ReadAllLines((Resolve-Path -LiteralPath $envFile).Path)) {
            if ($line -match '^\s*NEXT_PUBLIC_SUPABASE_URL\s*=\s*(.*?)\s*$') {
                return $Matches[1].Trim().Trim([char[]]@(34, 39))
            }
        }
    }

    return Read-Host 'Supabase project URL (not a credential; input is not saved)'
}

function Get-SafeExceptionSummary {
    param([Parameter(Mandatory)]$ErrorRecord)

    $types = [System.Collections.Generic.List[string]]::new()
    $networkCode = $null
    $category = $null
    $status = 0
    $current = $ErrorRecord.Exception
    $depth = 0

    while ($current -and $depth -lt 5) {
        $typeName = $current.GetType().Name
        if ($types.Count -lt 4 -and $typeName -notin $types) { $types.Add($typeName) }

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

        try {
            $responseProperty = $current.GetType().GetProperty('Response')
            if ($responseProperty) {
                $responseObject = $responseProperty.GetValue($current, $null)
                if ($responseObject) {
                    $statusProperty = $responseObject.GetType().GetProperty('StatusCode')
                    if ($statusProperty) { $status = [int]$statusProperty.GetValue($responseObject, $null) }
                }
            }
        } catch { }
        $current = $current.InnerException
        $depth++
    }

    if (-not $category) { $category = if ($status -gt 0) { 'http_response_received' } else { 'transport_failure_unclassified' } }
    $psCategory = [string]$ErrorRecord.CategoryInfo.Category
    if ([string]::IsNullOrWhiteSpace($psCategory) -or $psCategory -eq 'NotSpecified') { $psCategory = 'not_specified' }

    return [pscustomobject]@{
        HttpStatus = $status
        ErrorCategory = $category
        ExceptionType = if ($types.Count -gt 0) { $types -join ' -> ' } else { 'unknown' }
        PowerShellCategory = $psCategory
        NetworkCode = if ($networkCode) { $networkCode } else { 'not_available' }
    }
}

function Add-DiagnosticCheck {
    param(
        [string]$Name,
        [ValidateSet('PASS', 'BLOCKED', 'INFO')][string]$Result,
        [AllowNull()][Nullable[int]]$HttpStatus = $null,
        [string]$ErrorCategory = 'not_applicable',
        [string]$ExceptionType = 'none',
        [string]$PowerShellCategory = 'not_applicable',
        [string]$NetworkCode = 'not_applicable',
        [string]$Note
    )

    $script:DiagnosticChecks.Add([pscustomobject][ordered]@{
        check = $Name
        result = $Result
        http_status = $HttpStatus
        error_category = $ErrorCategory
        exception_type = $ExceptionType
        powershell_category = $PowerShellCategory
        network_code = $NetworkCode
        note = $Note
    })
}

$connectivity = 'BLOCKED'
$url = $null
$uri = $null

try {
    $url = Read-ProjectUrl
    if ([string]::IsNullOrWhiteSpace($url) -or -not [Uri]::TryCreate($url.Trim(), [UriKind]::Absolute, [ref]$uri)) {
        Add-DiagnosticCheck -Name 'PROJECT URL' -Result 'BLOCKED' -ErrorCategory 'invalid_or_missing_url' -Note 'Provide a valid Supabase URL; URL value is not saved.'
    } elseif (($uri.Scheme -ne 'https') -and -not $uri.IsLoopback) {
        Add-DiagnosticCheck -Name 'PROJECT URL' -Result 'BLOCKED' -ErrorCategory 'https_required_for_remote' -Note 'Remote Supabase URLs must use HTTPS.'
    } else {
        Add-DiagnosticCheck -Name 'PROJECT URL' -Result 'PASS' -Note 'URL syntax and secure scheme validated; value is not saved.'

        $dnsOk = $false
        try {
            $addresses = [System.Net.Dns]::GetHostAddresses($uri.DnsSafeHost)
            $dnsOk = $addresses.Count -gt 0
            Add-DiagnosticCheck -Name 'DNS' -Result $(if ($dnsOk) { 'PASS' } else { 'BLOCKED' }) -ErrorCategory $(if ($dnsOk) { 'none' } else { 'no_addresses_returned' }) -Note $(if ($dnsOk) { "Resolved to $($addresses.Count) address(es); address values omitted." } else { 'No addresses returned.' })
        } catch {
            $details = Get-SafeExceptionSummary -ErrorRecord $_
            Add-DiagnosticCheck -Name 'DNS' -Result 'BLOCKED' -HttpStatus $details.HttpStatus -ErrorCategory $details.ErrorCategory -ExceptionType $details.ExceptionType -PowerShellCategory $details.PowerShellCategory -NetworkCode $details.NetworkCode -Note 'Name lookup failed; exception message and host address are omitted.'
        }

        $proxyEnvironmentNames = @('HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY') | Where-Object {
            -not [string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($_, 'Process'))
        }
        $systemProxyState = 'unknown'
        try {
            $systemProxy = [System.Net.WebRequest]::DefaultWebProxy
            if ($systemProxy) {
                $systemProxyState = if ($systemProxy.IsBypassed($uri)) { 'bypassed_for_target' } else { 'configured_for_target' }
            } else {
                $systemProxyState = 'not_configured'
            }
        } catch {
            $systemProxyState = 'configuration_unavailable'
        }
        $proxyNote = "Environment proxy variables present: $($proxyEnvironmentNames.Count); system proxy: $systemProxyState. Proxy values/addresses omitted."
        Add-DiagnosticCheck -Name 'PROXY CONFIGURATION' -Result 'INFO' -Note $proxyNote

        $tcpOk = $false
        if ($dnsOk) {
            $client = $null
            try {
                $client = [System.Net.Sockets.TcpClient]::new()
                $asyncResult = $client.BeginConnect($uri.DnsSafeHost, $uri.Port, $null, $null)
                if (-not $asyncResult.AsyncWaitHandle.WaitOne(5000)) { throw [System.TimeoutException]::new() }
                $client.EndConnect($asyncResult)
                $tcpOk = $true
                Add-DiagnosticCheck -Name 'DIRECT TCP' -Result 'PASS' -Note "Direct TCP connection to port $($uri.Port) succeeded; no address recorded."
            } catch {
                $details = Get-SafeExceptionSummary -ErrorRecord $_
                Add-DiagnosticCheck -Name 'DIRECT TCP' -Result 'BLOCKED' -HttpStatus $details.HttpStatus -ErrorCategory $details.ErrorCategory -ExceptionType $details.ExceptionType -PowerShellCategory $details.PowerShellCategory -NetworkCode $details.NetworkCode -Note 'Direct TCP may be unavailable when network policy requires an HTTP proxy; HTTPS probe below uses PowerShell default proxy handling.'
            } finally {
                if ($client) { $client.Dispose() }
            }
        } else {
            Add-DiagnosticCheck -Name 'DIRECT TCP' -Result 'BLOCKED' -ErrorCategory 'dns_prerequisite_failed' -Note 'Skipped because DNS did not resolve.'
        }

        $healthUri = [Uri]::new($url.TrimEnd('/') + '/auth/v1/health')
        try {
            $webResponse = Invoke-WebRequest -Method Get -Uri $healthUri -Headers @{ Accept = 'application/json' } -UseBasicParsing -TimeoutSec 15 -MaximumRedirection 3
            $httpStatus = [int]$webResponse.StatusCode
            $httpResult = if ($httpStatus -lt 500) { 'PASS' } else { 'BLOCKED' }
            $httpCategory = if ($httpStatus -lt 500) { 'http_response_received' } else { 'service_server_error' }
            Add-DiagnosticCheck -Name 'UNAUTHENTICATED HTTPS PROBE' -Result $httpResult -HttpStatus $httpStatus -ErrorCategory $httpCategory -Note 'Unauthenticated GET to the Auth health route; response body discarded. No API key or user credentials sent.'
            if ($httpStatus -lt 500) { $connectivity = 'PASS' }
        } catch {
            $details = Get-SafeExceptionSummary -ErrorRecord $_
            $result = if ($details.HttpStatus -ge 100 -and $details.HttpStatus -lt 500) { 'PASS' } else { 'BLOCKED' }
            $category = if ($result -eq 'PASS') { 'http_response_received' } else { $details.ErrorCategory }
            Add-DiagnosticCheck -Name 'UNAUTHENTICATED HTTPS PROBE' -Result $result -HttpStatus $details.HttpStatus -ErrorCategory $category -ExceptionType $details.ExceptionType -PowerShellCategory $details.PowerShellCategory -NetworkCode $details.NetworkCode -Note 'No API key or credentials sent; response body and exception message omitted.'
            if ($result -eq 'PASS') { $connectivity = 'PASS' }
        }
    }
} catch {
    $details = Get-SafeExceptionSummary -ErrorRecord $_
    Add-DiagnosticCheck -Name 'DIAGNOSTIC SETUP' -Result 'BLOCKED' -HttpStatus $details.HttpStatus -ErrorCategory $details.ErrorCategory -ExceptionType $details.ExceptionType -PowerShellCategory $details.PowerShellCategory -NetworkCode $details.NetworkCode -Note 'Setup failed; exception message and URL are omitted.'
}

$jsonPath = $null
try {
    $repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
    $resultRoot = if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) { Join-Path $env:LOCALAPPDATA 'UTSoftware\AuthRlsReadOnlyResults' } else { Join-Path ([IO.Path]::GetTempPath()) 'UTSoftware\AuthRlsReadOnlyResults' }
    $resultRoot = [IO.Path]::GetFullPath($resultRoot)
    if ($resultRoot.StartsWith($repoRoot + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -or $resultRoot.Equals($repoRoot, [StringComparison]::OrdinalIgnoreCase)) { throw 'Outside-repository result path required.' }
    [void][IO.Directory]::CreateDirectory($resultRoot)
    $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')
    $jsonPath = Join-Path $resultRoot "launch-auth-connectivity-$stamp-$PID.json"
    $report = [pscustomobject][ordered]@{
        generated_at_utc = [DateTime]::UtcNow.ToString('o')
        connectivity = $connectivity
        checks = @($script:DiagnosticChecks)
    }
    [IO.File]::WriteAllText($jsonPath, (ConvertTo-Json -InputObject $report -Depth 5), [System.Text.UTF8Encoding]::new($false))
} catch {
    $jsonPath = $null
}

Write-Host ''
Write-Host 'CREDENTIAL-FREE SUPABASE CONNECTIVITY RESULTS'
foreach ($check in $script:DiagnosticChecks) {
    $http = if ($null -eq $check.HttpStatus) { 'n/a' } else { [string]$check.HttpStatus }
    Write-Host "[$($check.Result)] $($check.check) | HTTP=$http | $($check.error_category)"
    Write-Host "  Exception=$($check.exception_type) | PowerShell=$($check.powershell_category) | Network=$($check.network_code)"
    Write-Host "  $($check.note)"
}
Write-Host "CONNECTIVITY=$connectivity"
if ($jsonPath) { Write-Host "SANITIZED_JSON_RESULT=$jsonPath" } else { Write-Host 'SANITIZED_JSON_RESULT=FAILED_TO_SAVE' }
Write-Host 'No password, API key, Auth token, response body, account, or business data was requested or saved.'

if ($connectivity -ne 'PASS') { exit 2 }
exit 0
