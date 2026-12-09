[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -ne 5) {
    throw 'Run this offline regression check with Windows PowerShell 5.1 (powershell.exe).'
}

Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;

public sealed class LaunchAuthLoopbackServer : IDisposable {
    private readonly TcpListener listener;
    private readonly Thread worker;
    private readonly int responseStatus;
    private readonly byte[] responseBody;
    private readonly string expectedRequestPrefix;
    private readonly bool authPost;
    public int Port { get; private set; }
    public bool RequestShapeValid { get; private set; }

    public LaunchAuthLoopbackServer(int status, string body)
        : this(status, body, "POST /auth/v1/token?grant_type=password ", true) { }

    public LaunchAuthLoopbackServer(int status, string body, string requestPrefix, bool isAuthPost) {
        responseStatus = status;
        responseBody = Encoding.UTF8.GetBytes(body);
        expectedRequestPrefix = requestPrefix;
        authPost = isAuthPost;
        listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        Port = ((IPEndPoint)listener.LocalEndpoint).Port;
        worker = new Thread(new ThreadStart(Serve));
        worker.IsBackground = true;
        worker.Start();
    }

    private void Serve() {
        try {
            using (TcpClient client = listener.AcceptTcpClient())
            using (NetworkStream stream = client.GetStream()) {
                MemoryStream headerBytes = new MemoryStream();
                byte[] tail = new byte[4];
                int tailCount = 0;
                int nextByte;
                while ((nextByte = stream.ReadByte()) >= 0) {
                    headerBytes.WriteByte((byte)nextByte);
                    if (tailCount < 4) tail[tailCount++] = (byte)nextByte;
                    else {
                        tail[0] = tail[1]; tail[1] = tail[2]; tail[2] = tail[3]; tail[3] = (byte)nextByte;
                    }
                    if (tailCount == 4 && tail[0] == 13 && tail[1] == 10 && tail[2] == 13 && tail[3] == 10) break;
                    if (headerBytes.Length > 32768) return;
                }

                string headers = Encoding.ASCII.GetString(headerBytes.ToArray());
                int contentLength = 0;
                foreach (string line in headers.Split(new string[] { "\r\n" }, StringSplitOptions.None)) {
                    if (line.StartsWith("Content-Length:", StringComparison.OrdinalIgnoreCase)) {
                        Int32.TryParse(line.Substring(15).Trim(), out contentLength);
                    }
                }
                byte[] bodyBytes = new byte[contentLength];
                int received = 0;
                while (received < contentLength) {
                    int count = stream.Read(bodyBytes, received, contentLength - received);
                    if (count <= 0) break;
                    received += count;
                }

                string body = Encoding.UTF8.GetString(bodyBytes, 0, received);
                string firstLine = headers.Split(new string[] { "\r\n" }, StringSplitOptions.None)[0];
                bool commonShape = firstLine.StartsWith(expectedRequestPrefix, StringComparison.Ordinal) &&
                    headers.IndexOf("apikey: synthetic-only", StringComparison.OrdinalIgnoreCase) >= 0;
                if (authPost) {
                    RequestShapeValid = commonShape &&
                        headers.IndexOf("Content-Type: application/json", StringComparison.OrdinalIgnoreCase) >= 0 &&
                        body.IndexOf("synthetic-user@example.invalid", StringComparison.Ordinal) >= 0 &&
                        body.IndexOf("synthetic-password-never-used", StringComparison.Ordinal) >= 0;
                } else {
                    RequestShapeValid = commonShape &&
                        headers.IndexOf("Authorization: Bearer synthetic-token", StringComparison.OrdinalIgnoreCase) >= 0 &&
                        received == 0;
                }

                string reason = responseStatus >= 400 ? "Bad Request" : "OK";
                string responseHeaders = "HTTP/1.1 " + responseStatus + " " + reason + "\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: " + responseBody.Length + "\r\nConnection: close\r\n\r\n";
                byte[] headerOutput = Encoding.ASCII.GetBytes(responseHeaders);
                stream.Write(headerOutput, 0, headerOutput.Length);
                stream.Write(responseBody, 0, responseBody.Length);
                stream.Flush();
            }
        } catch { }
    }

    public void Dispose() {
        try { listener.Stop(); } catch { }
        try { worker.Join(1000); } catch { }
    }
}

public sealed class LaunchAuthProfileLoopbackServer : IDisposable {
    private readonly TcpListener listener;
    private readonly Thread worker;
    private readonly int authStatus;
    private readonly int profileStatus;
    private readonly byte[] authBody;
    private readonly byte[] profileBody;
    public int Port { get; private set; }
    public int RequestCount { get; private set; }
    public bool AuthRequestShapeValid { get; private set; }
    public bool ProfileRequestShapeValid { get; private set; }

    public LaunchAuthProfileLoopbackServer(int authCode, string authJson, int profileCode, string profileJson) {
        authStatus = authCode;
        profileStatus = profileCode;
        authBody = Encoding.UTF8.GetBytes(authJson);
        profileBody = Encoding.UTF8.GetBytes(profileJson);
        listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        Port = ((IPEndPoint)listener.LocalEndpoint).Port;
        worker = new Thread(new ThreadStart(Serve));
        worker.IsBackground = true;
        worker.Start();
    }

    private static string ReadRequest(NetworkStream stream, out string body) {
        MemoryStream headerBytes = new MemoryStream();
        byte[] tail = new byte[4];
        int tailCount = 0;
        int nextByte;
        while ((nextByte = stream.ReadByte()) >= 0) {
            headerBytes.WriteByte((byte)nextByte);
            if (tailCount < 4) tail[tailCount++] = (byte)nextByte;
            else {
                tail[0] = tail[1]; tail[1] = tail[2]; tail[2] = tail[3]; tail[3] = (byte)nextByte;
            }
            if (tailCount == 4 && tail[0] == 13 && tail[1] == 10 && tail[2] == 13 && tail[3] == 10) break;
            if (headerBytes.Length > 32768) { body = ""; return ""; }
        }
        string headers = Encoding.ASCII.GetString(headerBytes.ToArray());
        int contentLength = 0;
        foreach (string line in headers.Split(new string[] { "\r\n" }, StringSplitOptions.None)) {
            if (line.StartsWith("Content-Length:", StringComparison.OrdinalIgnoreCase)) {
                Int32.TryParse(line.Substring(15).Trim(), out contentLength);
            }
        }
        byte[] bodyBytes = new byte[contentLength];
        int received = 0;
        while (received < contentLength) {
            int count = stream.Read(bodyBytes, received, contentLength - received);
            if (count <= 0) break;
            received += count;
        }
        body = Encoding.UTF8.GetString(bodyBytes, 0, received);
        return headers;
    }

    private static void WriteResponse(NetworkStream stream, int status, byte[] body) {
        string reason = status == 403 ? "Forbidden" : (status >= 400 ? "Bad Request" : "OK");
        string responseHeaders = "HTTP/1.1 " + status + " " + reason + "\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: " + body.Length + "\r\nConnection: close\r\n\r\n";
        byte[] headerOutput = Encoding.ASCII.GetBytes(responseHeaders);
        stream.Write(headerOutput, 0, headerOutput.Length);
        stream.Write(body, 0, body.Length);
        stream.Flush();
    }

    private void Serve() {
        try {
            for (int requestIndex = 0; requestIndex < 2; requestIndex++) {
                using (TcpClient client = listener.AcceptTcpClient())
                using (NetworkStream stream = client.GetStream()) {
                    string body;
                    string headers = ReadRequest(stream, out body);
                    string firstLine = headers.Split(new string[] { "\r\n" }, StringSplitOptions.None)[0];
                    RequestCount++;
                    if (requestIndex == 0) {
                        AuthRequestShapeValid = firstLine.StartsWith("POST /auth/v1/token?grant_type=password ", StringComparison.Ordinal) &&
                            headers.IndexOf("Content-Type: application/json", StringComparison.OrdinalIgnoreCase) >= 0 &&
                            headers.IndexOf("apikey: synthetic-only", StringComparison.OrdinalIgnoreCase) >= 0 &&
                            body.IndexOf("synthetic-user@example.invalid", StringComparison.Ordinal) >= 0 &&
                            body.IndexOf("synthetic-password-never-used", StringComparison.Ordinal) >= 0;
                        WriteResponse(stream, authStatus, authBody);
                    } else {
                        ProfileRequestShapeValid = firstLine.StartsWith("GET /rest/v1/profiles?id=eq.synthetic-user-id&select=id,adda_id,role,is_active&limit=2 ", StringComparison.Ordinal) &&
                            headers.IndexOf("apikey: synthetic-only", StringComparison.OrdinalIgnoreCase) >= 0 &&
                            headers.IndexOf("Authorization: Bearer synthetic-token", StringComparison.OrdinalIgnoreCase) >= 0 &&
                            body.Length == 0;
                        WriteResponse(stream, profileStatus, profileBody);
                    }
                }
            }
        } catch { }
    }

    public void Dispose() {
        try { listener.Stop(); } catch { }
        try { worker.Join(1000); } catch { }
    }
}

public static class LaunchAuthSyntheticFailure {
    public static void ThrowNullReference() {
        throw new NullReferenceException("synthetic request-layer exception");
    }
}
"@

$script:Checks = [System.Collections.Generic.List[object]]::new()
$script:AnonKey = 'synthetic-only'
$script:BaseUrl = $null
$script:ReadHostCalls = [System.Collections.Generic.List[object]]::new()
$sourcePath = Join-Path $PSScriptRoot 'test-launch-auth-rls-readonly.ps1'
$tokens = $null
$parseErrors = $null
$sourceAst = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $sourcePath).Path, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -gt 0) { throw 'Auth harness source did not parse.' }

$functionNames = @(
    'Add-Check',
    'Get-SafeRequestErrorDiagnostics',
    'Get-SafeHttpErrorCategory',
    'Read-Setting',
    'Get-SupabaseTargetConfiguration',
    'Initialize-SupabaseTarget',
    'SecureString-ToTemporaryPlainText',
    'Get-JsonPropertyValue',
    'Test-ReadOnlyConfirmation',
    'Get-HttpStatusCode',
    'Invoke-AuthLogin',
    'Invoke-ApiGet',
    'Get-Profile',
    'Read-TestAccount',
    'Invoke-FullModeAdminAEntry',
    'Invoke-SingleAccountDiagnosticCore'
)
$definitions = $sourceAst.FindAll({
    param($node)
    ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and ($functionNames -contains $node.Name)
}, $true)
foreach ($definition in $definitions) { Invoke-Expression $definition.Extent.Text }

function Read-Host {
    param([string]$Prompt, [switch]$AsSecureString)
    $script:ReadHostCalls.Add([pscustomobject]@{ Prompt = $Prompt; AsSecureString = [bool]$AsSecureString })
    if ($AsSecureString) {
        return ConvertTo-SecureString -String 'synthetic-password-never-used' -AsPlainText -Force
    }
    return 'synthetic-user@example.invalid'
}

function Read-Setting {
    param([Parameter(Mandatory)][string]$Name)
    if ($script:MockSettings -and $script:MockSettings.Contains($Name)) { return [string]$script:MockSettings[$Name] }
    return $null
}

function Assert-SingleAccountDiagnosticCore {
    $authJson = '{"access_token":"synthetic-token","user":{"id":"synthetic-user-id"}}'
    $profileJson = '[{"id":"synthetic-user-id","adda_id":"synthetic-adda-id","role":"adda_admin","is_active":true}]'
    $scriptHash = (Get-FileHash -LiteralPath $sourcePath -Algorithm SHA256).Hash

    $server = [LaunchAuthProfileLoopbackServer]::new(200, $authJson, 200, $profileJson)
    try {
        $script:ReadHostCalls.Clear()
        $configuration = [pscustomobject]@{ IsValid = $true; ErrorCategory = 'none'; BaseUrl = "http://localhost:$($server.Port)"; AnonKey = 'synthetic-only' }
        $report = Invoke-SingleAccountDiagnosticCore -Configuration $configuration -ScriptSha256 $scriptHash
        $serialized = ConvertTo-Json -InputObject $report -Depth 6
        if ($report.Overall -ne 'PASS' -or $report.ScriptSha256 -ne $scriptHash -or $report.Checks.Count -ne 3 -or
            $server.RequestCount -ne 2 -or -not $server.AuthRequestShapeValid -or -not $server.ProfileRequestShapeValid -or
            $script:ReadHostCalls.Count -ne 2 -or -not $script:ReadHostCalls[1].AsSecureString -or
            $script:ReadHostCalls[0].Prompt -notlike '*Adda Admin A email*' -or
            $serialized -match 'synthetic-user@example\.invalid|synthetic-password-never-used|synthetic-token|synthetic-user-id|synthetic-adda-id') {
            throw "single-account success regression failed: overall=$($report.Overall); requests=$($server.RequestCount); prompts=$($script:ReadHostCalls.Count); checks=$($report.Checks.Count)."
        }
        Write-Host 'PASS single-account mode prompts twice, performs only auth plus own-profile GET, reports script hash, and excludes synthetic secrets/records'
    } finally {
        $server.Dispose()
        $script:BaseUrl = $null
        $script:AnonKey = $null
        $script:ReadHostCalls.Clear()
    }

    $authFailureServer = [LaunchAuthProfileLoopbackServer]::new(400, '{"msg":"synthetic rejection"}', 200, $profileJson)
    try {
        $configuration = [pscustomobject]@{ IsValid = $true; ErrorCategory = 'none'; BaseUrl = "http://localhost:$($authFailureServer.Port)"; AnonKey = 'synthetic-only' }
        $report = Invoke-SingleAccountDiagnosticCore -Configuration $configuration -ScriptSha256 $scriptHash
        if ($report.Overall -ne 'BLOCKED' -or $report.Checks.Count -ne 1 -or $authFailureServer.RequestCount -ne 1 -or
            $report.Checks[0].HttpStatus -ne 400 -or $report.Checks[0].RequestStage -ne 'receive_response') {
            throw "single-account stop-at-login-failure regression failed: overall=$($report.Overall); checks=$($report.Checks.Count); requests=$($authFailureServer.RequestCount)."
        }
        Write-Host 'PASS single-account mode stops after login failure and preserves HTTP 400 without attempting profile GET'
    } finally {
        $authFailureServer.Dispose()
        $script:BaseUrl = $null
        $script:AnonKey = $null
        $script:ReadHostCalls.Clear()
    }

    $profileFailureServer = [LaunchAuthProfileLoopbackServer]::new(200, $authJson, 403, '{"message":"synthetic denial"}')
    try {
        $configuration = [pscustomobject]@{ IsValid = $true; ErrorCategory = 'none'; BaseUrl = "http://localhost:$($profileFailureServer.Port)"; AnonKey = 'synthetic-only' }
        $report = Invoke-SingleAccountDiagnosticCore -Configuration $configuration -ScriptSha256 $scriptHash
        $profileCheck = $report.Checks[1]
        if ($report.Overall -ne 'FAIL' -or $report.Checks.Count -ne 2 -or $profileFailureServer.RequestCount -ne 2 -or
            $profileCheck.HttpStatus -ne 403 -or $profileCheck.ErrorCategory -ne 'authorization_denied' -or
            $profileCheck.RequestStage -ne 'send_request') {
            throw "single-account profile-failure regression failed: overall=$($report.Overall); checks=$($report.Checks.Count); HTTP=$($profileCheck.HttpStatus); stage=$($profileCheck.RequestStage)."
        }
        Write-Host 'PASS single-account mode stops at profile failure and reports sanitized status, stage, and method diagnostics'
    } finally {
        $profileFailureServer.Dispose()
        $script:BaseUrl = $null
        $script:AnonKey = $null
        $script:ReadHostCalls.Clear()
    }
}

function Assert-FullModeEntryPath {
    $profileJson = '[{"id":"synthetic-user-id","adda_id":"synthetic-adda-id","role":"adda_admin","is_active":true}]'
    $server = [LaunchAuthProfileLoopbackServer]::new(200, '{"access_token":"synthetic-token","user":{"id":"synthetic-user-id"}}', 200, $profileJson)
    try {
        $script:Checks.Clear()
        $script:MockSettings = @{
            NEXT_PUBLIC_SUPABASE_URL = "http://localhost:$($server.Port)"
            NEXT_PUBLIC_SUPABASE_ANON_KEY = 'synthetic-only'
        }
        $script:ReadHostCalls.Clear()
        $configuration = Get-SupabaseTargetConfiguration
        if (-not $configuration.IsValid -or $script:ReadHostCalls.Count -ne 0) {
            throw "synthetic full-mode config did not validate without prompts: valid=$($configuration.IsValid); prompts=$($script:ReadHostCalls.Count)."
        }

        $account = Invoke-FullModeAdminAEntry -Configuration $configuration
        $serializedChecks = ConvertTo-Json -InputObject @($script:Checks.ToArray()) -Depth 6
        if (-not $account.LoginOk -or -not $account.ProfileFixtureOk -or $account.ProfileStatus -ne 200 -or
            $account.Role -ne 'adda_admin' -or $account.IsActive -ne $true -or
            $script:AnonKey -ne 'synthetic-only' -or
            $server.RequestCount -ne 2 -or -not $server.AuthRequestShapeValid -or -not $server.ProfileRequestShapeValid -or
            $script:ReadHostCalls.Count -ne 2 -or -not $script:ReadHostCalls[1].AsSecureString -or
            $script:Checks.Count -ne 3 -or $script:Checks[0].Result -ne 'PASS' -or
            $serializedChecks -match 'synthetic-user@example\.invalid|synthetic-password-never-used|synthetic-token|synthetic-user-id|synthetic-adda-id|synthetic-only') {
            throw "normal full-mode Admin A entry regression failed: login=$($account.LoginOk); profile=$($account.ProfileFixtureOk); requests=$($server.RequestCount); prompts=$($script:ReadHostCalls.Count); checks=$($script:Checks.Count)."
        }
        Write-Host 'PASS normal full-mode config loader -> scope initializer -> Admin A login/profile request path with synthetic values'
    } finally {
        if ($account) { $account.Token = $null; $account.Profile = $null; $account.UserId = $null; $account.AddaId = $null; $account.Role = $null }
        $configuration.AnonKey = $null
        $script:AnonKey = $null
        $script:BaseUrl = $null
        $script:MockSettings = $null
        $script:ReadHostCalls.Clear()
        $script:Checks.Clear()
        $server.Dispose()
    }

    $script:MockSettings = @{ NEXT_PUBLIC_SUPABASE_URL = 'http://localhost:54321' }
    $script:ReadHostCalls.Clear()
    $missing = Get-SupabaseTargetConfiguration
    if ($missing.IsValid -or $missing.ErrorCategory -ne 'anon_key_not_configured' -or $script:ReadHostCalls.Count -ne 0) {
        throw 'Full-mode configuration validation prompted for account credentials or accepted a missing anon key.'
    }
    Write-Host 'PASS normal full-mode validates configuration before any account credential prompts'
    $script:MockSettings = $null
}

function Assert-LoopbackCase {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][int]$Status,
        [Parameter(Mandatory)][string]$Body,
        [Parameter(Mandatory)][string]$ExpectedResult,
        [Parameter(Mandatory)][string]$ExpectedCategory
    )

    $server = [LaunchAuthLoopbackServer]::new($Status, $Body)
    try {
        $script:BaseUrl = "http://localhost:$($server.Port)"
        $script:Checks.Clear()
        $account = Invoke-AuthLogin -Label 'Synthetic loopback account' -ApiKey 'synthetic-only'
        $check = $script:Checks[0]

        if (-not $server.RequestShapeValid) { throw "${Name}: request shape did not match the harness contract." }
        if ($check.Result -ne $ExpectedResult -or $check.HttpStatus -ne $Status -or $check.ErrorCategory -ne $ExpectedCategory) {
            throw "${Name}: assertion mismatch result=$($check.Result) status=$($check.HttpStatus) category=$($check.ErrorCategory)."
        }
        if (($Status -eq 200) -and ($ExpectedResult -eq 'PASS') -and (-not $account.LoginOk)) {
            throw "${Name}: valid synthetic session was not accepted."
        }
        if (($Status -ge 400) -and $account.LoginOk) { throw "${Name}: error response unexpectedly created a session." }
        Write-Host "PASS $Name (HTTP $($check.HttpStatus), $($check.ErrorCategory))"
    } finally {
        $server.Dispose()
        $script:BaseUrl = $null
    }
}

function Assert-ProfileReadLoopbackCase {
    param(
        [Parameter(Mandatory)][int]$Status,
        [Parameter(Mandatory)][string]$Body,
        [Parameter(Mandatory)][string]$ExpectedCategory
    )

    $prefix = 'GET /rest/v1/profiles?id=eq.synthetic-user-id&select=id,adda_id,role,is_active&limit=2 '
    $server = [LaunchAuthLoopbackServer]::new($Status, $Body, $prefix, $false)
    $authServer = $null
    try {
        $script:Checks.Clear()
        $script:BaseUrl = "http://localhost:$($server.Port)"

        if ($Status -eq 200) {
            $authServer = [LaunchAuthLoopbackServer]::new(200, '{"access_token":"synthetic-token","user":{"id":"synthetic-user-id"}}')
            $script:BaseUrl = "http://localhost:$($authServer.Port)"
            $account = Invoke-AuthLogin -Label 'Synthetic profile control' -ApiKey 'synthetic-only'
            $authCheck = $script:Checks[0]
            if (-not $authServer.RequestShapeValid -or -not $account.LoginOk -or $authCheck.Result -ne 'PASS') {
                throw "synthetic auth prerequisite failed before profile path: shape=$($authServer.RequestShapeValid); result=$($authCheck.Result)."
            }

            # The production harness changes endpoint from auth to REST only
            # after login, while carrying the in-memory token into the profile GET.
            $script:BaseUrl = "http://localhost:$($server.Port)"
            $profileReadOk = Get-Profile -Account $account -ApiKey 'synthetic-only'
            $check = $script:Checks[1]
            if (-not $server.RequestShapeValid -or -not $profileReadOk -or
                $account.ProfileStatus -ne 200 -or $account.AddaId -ne 'synthetic-adda-id' -or
                $account.Role -ne 'operator' -or -not $account.IsActive -or $check.Result -ne 'PASS') {
                throw "full auth-to-profile loopback failed: shape=$($server.RequestShapeValid); profile=$profileReadOk; status=$($account.ProfileStatus); result=$($check.Result)."
            }
            Write-Host 'PASS full authentication-to-profile read path through real Windows PowerShell 5.1 HTTP handling'
        } else {
            $result = Invoke-ApiGet -PathAndQuery 'profiles?id=eq.synthetic-user-id&select=id,adda_id,role,is_active&limit=2' -Token 'synthetic-token' -ApiKey 'synthetic-only'
            if (-not $server.RequestShapeValid -or $result.Status -ne $Status -or $result.ErrorCategory -ne $ExpectedCategory -or $result.Rows.Count -ne 0) {
                throw "profile HTTP error loopback failed: shape=$($server.RequestShapeValid); status=$($result.Status); category=$($result.ErrorCategory)."
            }
            Write-Host "PASS profile HTTP error preserves status $Status ($ExpectedCategory) through Windows PowerShell 5.1"
        }
    } finally {
        $server.Dispose()
        if ($authServer) { $authServer.Dispose() }
        $script:BaseUrl = $null
        $script:Checks.Clear()
    }
}

function Assert-ProfileMalformedJsonLoopback {
    $prefix = 'GET /rest/v1/profiles?id=eq.synthetic-user-id&select=id,adda_id,role,is_active&limit=2 '
    $server = [LaunchAuthLoopbackServer]::new(200, 'not-json', $prefix, $false)
    try {
        $script:BaseUrl = "http://localhost:$($server.Port)"
        $result = Invoke-ApiGet -PathAndQuery 'profiles?id=eq.synthetic-user-id&select=id,adda_id,role,is_active&limit=2' -Token 'synthetic-token' -ApiKey 'synthetic-only'
        if (-not $server.RequestShapeValid -or $result.Status -ne 200 -or
            $result.ErrorCategory -ne 'invalid_json_response' -or $result.RequestStage -ne 'parse_response' -or
            $result.ExceptionType -eq 'none' -or $result.Rows.Count -ne 0) {
            throw "profile malformed-body loopback failed: shape=$($server.RequestShapeValid); status=$($result.Status); category=$($result.ErrorCategory); stage=$($result.RequestStage); exception=$($result.ExceptionType)."
        }
        Write-Host 'PASS malformed profile response preserves HTTP 200 and reports parse stage without retaining its body'
    } finally {
        $server.Dispose()
        $script:BaseUrl = $null
    }
}

try {
    Assert-LoopbackCase -Name 'real Windows PowerShell auth POST success' -Status 200 -Body '{"access_token":"synthetic-token","user":{"id":"synthetic-user-id"}}' -ExpectedResult 'PASS' -ExpectedCategory 'none'
    Assert-LoopbackCase -Name 'real Windows PowerShell auth POST HTTP error' -Status 400 -Body '{"msg":"synthetic rejection"}' -ExpectedResult 'BLOCKED' -ExpectedCategory 'authentication_rejected'
    Assert-LoopbackCase -Name 'real Windows PowerShell auth POST malformed JSON' -Status 200 -Body 'not-json' -ExpectedResult 'BLOCKED' -ExpectedCategory 'auth_response_parse_failure'
    Assert-ProfileReadLoopbackCase -Status 200 -Body '[{"id":"synthetic-user-id","adda_id":"synthetic-adda-id","role":"operator","is_active":true}]' -ExpectedCategory 'none'
    Assert-ProfileReadLoopbackCase -Status 403 -Body '{"message":"synthetic denial"}' -ExpectedCategory 'authorization_denied'
    Assert-ProfileMalformedJsonLoopback
    Assert-SingleAccountDiagnosticCore
    Assert-FullModeEntryPath

    if (-not (Test-ReadOnlyConfirmation -Value '  READ ONLY API CHECK  ')) { throw 'Confirmation whitespace regression failed.' }
    if (Test-ReadOnlyConfirmation -Value 'READ ONLY API CHECK extra') { throw 'Confirmation accepted unexpected text.' }
    Write-Host 'PASS confirmation trims surrounding whitespace and still requires the exact phrase'

    $syntheticDiagnostic = $null
    try { [LaunchAuthSyntheticFailure]::ThrowNullReference() }
    catch { $syntheticDiagnostic = Get-SafeRequestErrorDiagnostics -ErrorRecord $_ }
    if ($syntheticDiagnostic.ExceptionType -notlike '*NullReferenceException*' -or
        $syntheticDiagnostic.ErrorCategory -ne 'request_exception_unclassified' -or
        $null -eq $syntheticDiagnostic.ScriptLineNumber -or
        $syntheticDiagnostic.ScriptLineNumber -le 0 -or
        $syntheticDiagnostic.ExceptionMethods -notlike '*LaunchAuthSyntheticFailure.ThrowNullReference*') {
        throw "NullReference diagnostic regression failed: type=$($syntheticDiagnostic.ExceptionType); category=$($syntheticDiagnostic.ErrorCategory); line=$($syntheticDiagnostic.ScriptLineNumber); method=$($syntheticDiagnostic.ExceptionMethod)."
    }
    Write-Host 'PASS NullReference diagnostics retain the inner source method and remain unclassified, not a network failure'

    $missingExceptionRecord = [pscustomobject]@{ Exception = $null; CategoryInfo = $null; InvocationInfo = $null }
    $missingExceptionDiagnostic = Get-SafeRequestErrorDiagnostics -ErrorRecord $missingExceptionRecord
    if ($missingExceptionDiagnostic.HttpStatus -ne 0 -or
        $missingExceptionDiagnostic.ExceptionType -ne 'unknown' -or
        $missingExceptionDiagnostic.ErrorCategory -ne 'request_exception_unclassified' -or
        (Get-HttpStatusCode -ErrorRecord $null) -ne 0) {
        throw 'Null exception-context regression failed; diagnostics must not dereference a missing exception or label it as a network failure.'
    }
    Write-Host 'PASS missing exception context is handled without null dereference or false network classification'
    Write-Host 'No credentials, external requests, response bodies, or persistent test records were used.'
} finally {
    $script:AnonKey = $null
    $script:Checks.Clear()
}
