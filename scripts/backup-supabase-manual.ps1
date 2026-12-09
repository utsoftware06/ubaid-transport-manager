[CmdletBinding()]
param(
    [string]$BackupRoot = (Join-Path $env:LOCALAPPDATA 'UTSoftware\Backups'),
    [string]$SourceMajorVersion
)

$ErrorActionPreference = 'Stop'

function Stop-BeforeConnection {
    param([Parameter(Mandatory)][string]$Message, [int]$ExitCode = 2)
    Write-Host $Message -ForegroundColor Red
    exit $ExitCode
}

function Set-PrivateDirectoryAcl {
    param([Parameter(Mandatory)][string]$Path)

    $currentSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    if ($null -eq $currentSid) { throw 'Could not determine the current Windows user SID.' }

    $acl = [System.Security.AccessControl.DirectorySecurity]::new()
    $acl.SetAccessRuleProtection($true, $false)
    $inheritance = [System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor
        [System.Security.AccessControl.InheritanceFlags]::ObjectInherit
    $propagation = [System.Security.AccessControl.PropagationFlags]::None
    $allow = [System.Security.AccessControl.AccessControlType]::Allow
    $fullControl = [System.Security.AccessControl.FileSystemRights]::FullControl

    foreach ($sid in @(
        $currentSid,
        [System.Security.Principal.SecurityIdentifier]::new('S-1-5-18')
    )) {
        $rule = [System.Security.AccessControl.FileSystemAccessRule]::new(
            $sid, $fullControl, $inheritance, $propagation, $allow
        )
        [void]$acl.AddAccessRule($rule)
    }

    Set-Acl -LiteralPath $Path -AclObject $acl
}

function Test-ArchiveContents {
    param(
        [Parameter(Mandatory)][string]$DockerExecutable,
        [Parameter(Mandatory)][string]$Image,
        [Parameter(Mandatory)][string]$ArchiveFileName
    )

    $mountSpec = "type=bind,source=$script:RunDirectory,target=/out"
    $listOutput = & $DockerExecutable run '--rm' '--pull=missing' '--mount' $mountSpec `
        '--entrypoint' 'pg_restore' $Image '--list' "/out/$ArchiveFileName" 2>$null
    if ($LASTEXITCODE -ne 0) { return $false }

    $listText = $listOutput -join "`n"
    $hasPublicSchema = $listText -match '(?m)^\s*\d+;\s+\d+\s+\d+\s+SCHEMA\s+-\s+public(?:\s|$)'
    $hasAuthSchema = $listText -match '(?m)^\s*\d+;\s+\d+\s+\d+\s+SCHEMA\s+-\s+auth(?:\s|$)'
    $hasAuthUsersData = $listText -match '(?m)^\s*\d+;\s+\d+\s+\d+\s+TABLE DATA\s+auth\s+users(?:\s|$)'
    return ($hasPublicSchema -and $hasAuthSchema -and $hasAuthUsersData)
}

if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
    Stop-BeforeConnection 'LOCALAPPDATA is unavailable. No database connection was attempted.'
}

if ([string]::IsNullOrWhiteSpace($SourceMajorVersion)) {
    $SourceMajorVersion = Read-Host 'Enter the current Supabase PostgreSQL major version (for example 17); blank cancels'
}
if ($SourceMajorVersion -notmatch '^(1[0-9]|[2-9][0-9])$') {
    Stop-BeforeConnection 'A valid PostgreSQL major version from 10 through 99 is required. No database connection was attempted.'
}

$sourceMajor = [int]$SourceMajorVersion
$image = "postgres:$sourceMajor"
$dockerCommand = Get-Command 'docker.exe' -CommandType Application -ErrorAction SilentlyContinue |
    Select-Object -First 1
if (-not $dockerCommand) {
    $dockerCommand = Get-Command 'docker' -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
}
if (-not $dockerCommand) {
    Stop-BeforeConnection 'Docker was not found. No database connection was attempted.'
}
$dockerExecutable = $dockerCommand.Source

Write-Host "Checking local Docker Engine and $image client; this check does not connect to Supabase."
$engineVersion = & $dockerExecutable info '--format' '{{.ServerVersion}}' 2>$null
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace(($engineVersion | Out-String).Trim())) {
    Stop-BeforeConnection 'Docker Engine is unavailable to this PowerShell session. No database connection was attempted.'
}
$clientVersionOutput = & $dockerExecutable run '--rm' '--pull=missing' '--entrypoint' 'pg_dump' $image '--version' 2>$null
if ($LASTEXITCODE -ne 0) {
    Stop-BeforeConnection 'Could not start the local Docker pg_dump client. No database connection was attempted.'
}
$clientVersionText = ($clientVersionOutput | Out-String).Trim()
if ($clientVersionText -notmatch 'pg_dump\s+\(PostgreSQL\)\s+(?<major>\d+)') {
    Stop-BeforeConnection 'Could not parse the local pg_dump version. No database connection was attempted.'
}
$clientMajor = [int]$Matches.major
if ($clientMajor -ne $sourceMajor) {
    Stop-BeforeConnection "Docker pg_dump major $clientMajor does not match the supplied source major $sourceMajor. No database connection was attempted."
}

Write-Host "Verified Docker pg_dump major $clientMajor."
Write-Host ''
Write-Host 'This creates one custom-format logical archive of the public and auth schemas.'
Write-Host 'It includes application schema and rows plus Auth schema/data (including password hashes).'
Write-Host 'It does not include Storage schema/files, project Dashboard settings, API/JWT secrets, SMTP/provider configuration, Edge Functions, or global role/password definitions.'
Write-Host 'The archive contains sensitive business and Auth data. Store it only on a protected device; this script applies a private Windows ACL but does not encrypt the archive itself.'
Write-Host 'Use a Supabase-compatible restore path and matching managed Auth/Postgres version; do not blindly restore this raw archive over a live project.'
$confirmation = Read-Host 'To continue and connect to the configured Supabase database, type BACK UP SUPABASE DATA'
if ($confirmation -cne 'BACK UP SUPABASE DATA') {
    Write-Host 'Cancelled. No database connection was attempted.'
    exit 0
}

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$backupRootFull = [IO.Path]::GetFullPath($BackupRoot)
$repoPrefix = $repoRoot.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
if ($backupRootFull.StartsWith($repoPrefix, [StringComparison]::OrdinalIgnoreCase) -or
    $backupRootFull.Equals($repoRoot, [StringComparison]::OrdinalIgnoreCase)) {
    Stop-BeforeConnection 'BackupRoot must be outside the repository. No database connection was attempted.'
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$suffix = [Guid]::NewGuid().ToString('N').Substring(0, 8)
$script:RunDirectory = Join-Path $backupRootFull "supabase-backup-$stamp-$suffix"
$archiveFileName = "supabase-public-auth-$stamp-$suffix.dump"
$archivePath = Join-Path $script:RunDirectory $archiveFileName
$manifestPath = Join-Path $script:RunDirectory 'backup-manifest.json'

if (Test-Path -LiteralPath $script:RunDirectory) {
    Stop-BeforeConnection 'The unique backup directory already exists; refusing to overwrite it. No database connection was attempted.'
}

$createdRunDirectory = $false
$dumpSucceeded = $false
$failureMessage = $null
$savedPgEnvironment = @{}
foreach ($name in @('PGPASSWORD','PGPASSFILE','PGSERVICE','PGSERVICEFILE','PGHOSTADDR','PGHOST','PGPORT','PGDATABASE','PGUSER')) {
    $savedPgEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}

try {
    [void][IO.Directory]::CreateDirectory($script:RunDirectory)
    $createdRunDirectory = $true
    Set-PrivateDirectoryAcl -Path $script:RunDirectory

    # Prevent ambient libpq credentials/profiles from being used. Docker does
    # not receive host environment variables; pg_dump prompts interactively.
    foreach ($name in $savedPgEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $null, 'Process')
    }

    $connection = 'host=aws-1-ap-southeast-1.pooler.supabase.com port=5432 dbname=postgres user=postgres.wayjwsobcmvchhxkdbbk sslmode=require passfile=/dev/null'
    $mountSpec = "type=bind,source=$script:RunDirectory,target=/out"
    $dockerArgs = @(
        'run', '--rm', '--interactive', '--tty', '--pull=missing',
        '--mount', $mountSpec,
        '--entrypoint', 'pg_dump', $image,
        '--format=custom', '--schema=public', '--schema=auth',
        '--file', "/out/$archiveFileName",
        '--dbname', $connection,
        '--password'
    )

    Write-Host ''
    Write-Host 'pg_dump will ask for the database password in a hidden interactive prompt.'
    Write-Host 'The connection password is not placed in arguments, environment variables, logs, or a file.'
    Write-Host 'No database records or Auth values will be printed.'
    & $dockerExecutable @dockerArgs
    $dumpExitCode = $LASTEXITCODE
    if ($dumpExitCode -ne 0) {
        throw "pg_dump exited with code $dumpExitCode."
    }

    if (-not (Test-Path -LiteralPath $archivePath -PathType Leaf) -or
        (Get-Item -LiteralPath $archivePath).Length -le 0) {
        throw 'pg_dump did not produce a non-empty archive.'
    }
    if (-not (Test-ArchiveContents -DockerExecutable $dockerExecutable -Image $image -ArchiveFileName $archiveFileName)) {
        throw 'Archive verification failed: expected public/auth schemas and auth.users data were not confirmed.'
    }

    $hash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash
    $manifest = [ordered]@{
        format = 'PostgreSQL custom archive'
        created_at_utc = [DateTime]::UtcNow.ToString('o')
        source_postgresql_major = $sourceMajor
        client_image = $image
        included_schemas = @('public','auth')
        auth_users_data_confirmed_in_archive_list = $true
        archive_file = $archiveFileName
        archive_sha256 = $hash
        independently_encrypted = $false
    }
    [IO.File]::WriteAllText(
        $manifestPath,
        (ConvertTo-Json -InputObject $manifest -Depth 4),
        [System.Text.UTF8Encoding]::new($false)
    )
    $dumpSucceeded = $true
    Write-Host ''
    Write-Host "Backup archive created and structurally checked: $archivePath"
    Write-Host "SHA-256: $hash"
    Write-Host "Manifest: $manifestPath"
    Write-Host 'This is not a restore test. Storage files and Dashboard configuration remain separate.'
} catch {
    $failureMessage = $_.Exception.Message
} finally {
    foreach ($name in $savedPgEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $savedPgEnvironment[$name], 'Process')
    }
    if ($createdRunDirectory -and -not $dumpSucceeded) {
        foreach ($partialPath in @($archivePath, $manifestPath)) {
            if (Test-Path -LiteralPath $partialPath -PathType Leaf) {
                Remove-Item -LiteralPath $partialPath -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

if ($failureMessage) {
    Write-Host "Backup failed: $failureMessage" -ForegroundColor Red
    Write-Host 'The archive/manifest files from this run were removed if present; the unique private folder may remain empty.'
    exit 1
}
