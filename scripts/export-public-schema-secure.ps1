[CmdletBinding()]
param(
    [string]$OutputDirectory = (Join-Path $env:USERPROFILE 'Downloads\ut-schema-only-baselines'),
    [string]$PgDumpPath,
    [string]$SourceMajorVersion
)

$ErrorActionPreference = 'Stop'

function Stop-BeforeConnection([string]$Message, [int]$ExitCode = 2) {
    Write-Host $Message -ForegroundColor Red
    exit $ExitCode
}

if (-not $SourceMajorVersion) {
    $SourceMajorVersion = Read-Host 'Enter the source PostgreSQL major version from Supabase settings (for example 17); blank cancels'
}

if ($SourceMajorVersion -notmatch '^(1[0-9]|[2-9][0-9])$') {
    Stop-BeforeConnection 'A valid PostgreSQL major version from 10 through 99 is required. No database connection was attempted.'
}

$sourceMajor = [int]$SourceMajorVersion
$clientMode = $null
$pgDumpExecutable = $null
$dockerExecutable = $null
$image = "postgres:$sourceMajor"

if ($PgDumpPath) {
    if (-not (Test-Path -LiteralPath $PgDumpPath -PathType Leaf)) {
        Stop-BeforeConnection "The supplied pg_dump path does not exist: $PgDumpPath. No database connection was attempted."
    }
    $pgDumpExecutable = (Get-Item -LiteralPath $PgDumpPath).FullName
    $clientMode = 'native'
} else {
    $nativePgDump = Get-Command 'pg_dump.exe' -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $nativePgDump) {
        $nativePgDump = Get-Command 'pg_dump' -CommandType Application -ErrorAction SilentlyContinue |
            Select-Object -First 1
    }

    if ($nativePgDump) {
        $pgDumpExecutable = $nativePgDump.Source
        $clientMode = 'native'
    } else {
        $dockerCommand = Get-Command 'docker.exe' -CommandType Application -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if (-not $dockerCommand) {
            $dockerCommand = Get-Command 'docker' -CommandType Application -ErrorAction SilentlyContinue |
                Select-Object -First 1
        }
        if (-not $dockerCommand) {
            Stop-BeforeConnection 'Neither pg_dump nor Docker was found. Install PostgreSQL client tools or Docker Desktop. No database connection was attempted.'
        }
        $dockerExecutable = $dockerCommand.Source
        $clientMode = 'docker'
    }
}

if ($clientMode -eq 'native') {
    Write-Host "Checking local client: $pgDumpExecutable"
    $clientVersionOutput = & $pgDumpExecutable '--version' 2>&1
    if ($LASTEXITCODE -ne 0) {
        Stop-BeforeConnection 'Could not read the local pg_dump version. No database connection was attempted.'
    }
} else {
    Write-Host "Checking Docker Engine and $image client image; this local client check does not connect to Supabase."
    $engineVersionOutput = & $dockerExecutable info '--format' '{{.ServerVersion}}' 2>&1
    if ($LASTEXITCODE -ne 0) {
        Stop-BeforeConnection "Docker Engine is unavailable to this PowerShell session. $($engineVersionOutput | Out-String) No database connection was attempted."
    }

    # If needed, Docker may pull this official PostgreSQL client image. No
    # database connection occurs during this version check.
    $clientVersionOutput = & $dockerExecutable run '--rm' '--pull=missing' '--entrypoint' 'pg_dump' $image '--version' 2>&1
    if ($LASTEXITCODE -ne 0) {
        Stop-BeforeConnection "Could not start the Docker pg_dump client. $($clientVersionOutput | Out-String) No database connection was attempted."
    }
}

$clientVersionText = ($clientVersionOutput | Out-String).Trim()
if ($clientVersionText -notmatch 'pg_dump\s+\(PostgreSQL\)\s+(?<major>\d+)') {
    Stop-BeforeConnection "Could not parse pg_dump version output: $clientVersionText. No database connection was attempted."
}
$clientMajor = [int]$Matches.major
if ($clientMajor -ne $sourceMajor) {
    Stop-BeforeConnection "Client major $clientMajor does not match source major $sourceMajor. No database connection was attempted."
}

Write-Host "Verified pg_dump major version $clientMajor matches the source major."
Write-Host ''
Write-Host 'This exports schema definitions from the public schema only.'
Write-Host 'It excludes table rows, the auth schema (including Auth users), and database credentials.'
Write-Host 'Public function definitions are included; review the resulting SQL locally for embedded literals before sharing it.'
$confirmation = Read-Host 'To continue and connect to the configured Supabase database, type EXPORT PUBLIC SCHEMA'
if ($confirmation -cne 'EXPORT PUBLIC SCHEMA') {
    Write-Host 'Cancelled. No database connection was attempted.'
    exit 0
}

$OutputDirectory = [IO.Path]::GetFullPath($OutputDirectory)
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$suffix = [Guid]::NewGuid().ToString('N').Substring(0, 8)
$fileName = "public-schema-$timestamp-$suffix.sql"
$outputPath = Join-Path $OutputDirectory $fileName
if (Test-Path -LiteralPath $outputPath) {
    Stop-BeforeConnection "Output file already exists; refusing to overwrite it: $outputPath" 3
}

$dumpInvoked = $false
$dumpSucceeded = $false
$scriptExitCode = 0
$savedPgPassword = [Environment]::GetEnvironmentVariable('PGPASSWORD', 'Process')
$savedPgPassFile = [Environment]::GetEnvironmentVariable('PGPASSFILE', 'Process')
$savedPgService = [Environment]::GetEnvironmentVariable('PGSERVICE', 'Process')
$savedPgServiceFile = [Environment]::GetEnvironmentVariable('PGSERVICEFILE', 'Process')
$savedPgHostAddress = [Environment]::GetEnvironmentVariable('PGHOSTADDR', 'Process')

try {
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null

    # Prevent ambient libpq credentials or connection profiles from being used.
    # Docker receives no host environment variables; native mode clears these
    # for the pg_dump child. The password is supplied only at pg_dump's prompt.
    [Environment]::SetEnvironmentVariable('PGPASSWORD', $null, 'Process')
    [Environment]::SetEnvironmentVariable('PGPASSFILE', $null, 'Process')
    [Environment]::SetEnvironmentVariable('PGSERVICE', $null, 'Process')
    [Environment]::SetEnvironmentVariable('PGSERVICEFILE', $null, 'Process')
    [Environment]::SetEnvironmentVariable('PGHOSTADDR', $null, 'Process')

    $connection = 'host=aws-1-ap-southeast-1.pooler.supabase.com port=5432 dbname=postgres user=postgres.wayjwsobcmvchhxkdbbk sslmode=require'
    Write-Host ''
    Write-Host 'pg_dump will request the database password without echoing it.'
    Write-Host 'The password is not written to command arguments, environment variables, logs, or a file.'

    if ($clientMode -eq 'docker') {
        $mountSpec = "type=bind,source=$OutputDirectory,target=/out"
        $containerOutputPath = "/out/$fileName"
        $dockerArgs = @(
            'run', '--rm', '--interactive', '--tty', '--pull=missing',
            '--mount', $mountSpec,
            '--entrypoint', 'pg_dump',
            $image,
            '--schema-only', '--schema=public',
            '--file', $containerOutputPath,
            '--dbname', $connection,
            '--password'
        )
        $dumpInvoked = $true
        & $dockerExecutable @dockerArgs
    } else {
        $nativeArgs = @(
            '--schema-only', '--schema=public',
            '--file', $outputPath,
            '--dbname', $connection,
            '--password'
        )
        $dumpInvoked = $true
        & $pgDumpExecutable @nativeArgs
    }

    $dumpExitCode = $LASTEXITCODE
    if ($dumpExitCode -ne 0) {
        $scriptExitCode = $dumpExitCode
        Write-Host "pg_dump failed with exit code $dumpExitCode. Any partial output file will be removed." -ForegroundColor Red
    } else {
        $dumpSucceeded = $true
        Write-Host "Schema-only export complete: $outputPath"
        Write-Host 'Review the SQL locally for embedded literals before using or sharing it.'
    }
} catch {
    $scriptExitCode = 1
    Write-Host "Export failed: $($_.Exception.Message)" -ForegroundColor Red
} finally {
    [Environment]::SetEnvironmentVariable('PGPASSWORD', $savedPgPassword, 'Process')
    [Environment]::SetEnvironmentVariable('PGPASSFILE', $savedPgPassFile, 'Process')
    [Environment]::SetEnvironmentVariable('PGSERVICE', $savedPgService, 'Process')
    [Environment]::SetEnvironmentVariable('PGSERVICEFILE', $savedPgServiceFile, 'Process')
    [Environment]::SetEnvironmentVariable('PGHOSTADDR', $savedPgHostAddress, 'Process')

    if ($dumpInvoked -and -not $dumpSucceeded -and (Test-Path -LiteralPath $outputPath)) {
        Remove-Item -LiteralPath $outputPath -Force -ErrorAction SilentlyContinue
    }
}

if ($scriptExitCode -ne 0) {
    exit $scriptExitCode
}
