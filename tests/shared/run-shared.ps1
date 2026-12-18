# Run the multi-worker shared-pool harness against a local PostgreSQL.
#
# By default this starts its OWN Docker container (named
# cp3-postgres-shared-test; no other containers are touched) on 127.0.0.1
# :55432 and removes it afterwards. Pass -NoStart to reuse a server that
# is already listening on -Port.
#
# Examples:
#   pwsh -File tests/shared/run-shared.ps1
#   pwsh -File tests/shared/run-shared.ps1 -NoStart -Port 5432
#
# Requires a cp3 build with the SharedResource runtime (std/concurrency);
# see the header of src/createclient.cp3.

param(
    [int]$Port = 55432,
    [string]$Database = "cp3_test",
    [string]$User = "postgres",
    [string]$Cp3 = "",
    [switch]$NoStart,
    [switch]$KeepServer
)

$ErrorActionPreference = "Stop"

$here = $PSScriptRoot
$container = "cp3-postgres-shared-test"

function Resolve-Cp3([string]$explicit) {
    if ($explicit) {
        if (Test-Path $explicit -PathType Leaf) {
            return (Resolve-Path $explicit).Path
        }
        $candidate = Join-Path $explicit "cp3.cmd"
        if (Test-Path $candidate) { return $candidate }
        throw "cp3 executable not found: $explicit"
    }
    $cmd = Get-Command cp3 -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $known = Join-Path $env:LOCALAPPDATA "Programs\cp3\bin\cp3.cmd"
    if (Test-Path $known) { return $known }
    throw "Could not find cp3. Pass -Cp3 <path-to-cp3.cmd> or add it to PATH."
}

$cp3Exe = Resolve-Cp3 $Cp3
$started = $false

try {
    if (-not $NoStart) {
        docker rm -f $container 2>$null | Out-Null
        Write-Host "starting own PostgreSQL container $container on 127.0.0.1:$Port"
        docker run -d --name $container `
            -p "127.0.0.1:${Port}:5432" `
            -e POSTGRES_HOST_AUTH_METHOD=trust `
            -e "POSTGRES_DB=$Database" `
            postgres:17 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "docker run failed" }
        $started = $true

        $ready = $false
        for ($i = 0; $i -lt 60; $i++) {
            docker exec $container pg_isready -U $User 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) { $ready = $true; break }
            Start-Sleep -Milliseconds 500
        }
        if (-not $ready) { throw "PostgreSQL did not become ready" }
    }

    $env:CP3_PG_HOST = "127.0.0.1"
    $env:CP3_PG_PORT = "$Port"
    $env:CP3_PG_DB = $Database
    $env:CP3_PG_USER = $User
    $env:CP3_PG_PASSWORD = ""
    Remove-Item Env:CP3_PG_CONNINFO -ErrorAction SilentlyContinue

    Push-Location $here
    & $cp3Exe clean
    if ($LASTEXITCODE -ne 0) { throw "cp3 clean failed" }
    & $cp3Exe run main.cp3
    $exitCode = $LASTEXITCODE
}
finally {
    Pop-Location
    if ($started -and -not $KeepServer) {
        Write-Host "removing PostgreSQL container $container"
        docker rm -f $container 2>$null | Out-Null
    }
}

exit $exitCode
