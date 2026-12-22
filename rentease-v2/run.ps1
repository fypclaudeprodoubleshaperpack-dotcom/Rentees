# Starts RentEase: builds the user app (only when its code changed), starts the server,
# and opens the app in the browser.
#
#   .\run.ps1          start everything
#   .\run.ps1 -Phone   also connect a phone on USB (adb reverse)
#   .\run.ps1 -Reset   delete all data and start again with sample data

param([switch]$Phone, [switch]$Reset)

$ErrorActionPreference = 'Stop'
$server = Join-Path $PSScriptRoot 'server'
$python = Join-Path $server '.venv\Scripts\python.exe'
$appUrl = 'http://127.0.0.1:8000/app/'

# 1. Python packages (first time only)
if (-not (Test-Path $python)) {
    Write-Host 'Installing Python packages (first time only)...' -ForegroundColor Cyan
    python -m venv (Join-Path $server '.venv')
    & $python -m pip install -q -r (Join-Path $server 'requirements.txt')
}

# 2. The user app for the browser. Built again only when a file in the app changed.
$appDir = Join-Path $PSScriptRoot 'app'
$built = Join-Path $appDir 'build\web\main.dart.js'
$index = Join-Path $appDir 'build\web\index.html'
$needBuild = -not (Test-Path $built) -or -not (Select-String -Path $index -Pattern 'href="/app/"' -Quiet)
if (-not $needBuild) {
    $builtTime = (Get-Item $built).LastWriteTime
    $changed = Get-ChildItem (Join-Path $appDir 'lib'), (Join-Path $appDir 'assets'), (Join-Path $appDir 'web'), (Join-Path $appDir 'pubspec.yaml') -Recurse -File |
        Where-Object { $_.LastWriteTime -gt $builtTime }
    $needBuild = [bool]$changed
}
if ($needBuild) {
    Write-Host 'Building the user app (1-3 minutes, only after the app code changes)...' -ForegroundColor Cyan
    $flutter = (Get-Command flutter -ErrorAction SilentlyContinue).Source
    if (-not $flutter) { $flutter = 'D:\flutter\bin\flutter.bat' }
    Push-Location $appDir
    & $flutter build web --release --base-href /app/ --no-web-resources-cdn --dart-define=SERVER=http://127.0.0.1:8000
    Pop-Location
    if ($LASTEXITCODE -ne 0) { Write-Host 'The app did not build. The server still starts; see the error above.' -ForegroundColor Yellow }
}

# Already running? Then just open the app.
try {
    Invoke-WebRequest 'http://127.0.0.1:8000/api/categories' -UseBasicParsing -TimeoutSec 3 | Out-Null
    Write-Host "The server is already running. Opening $appUrl" -ForegroundColor Green
    Start-Process $appUrl
    exit
} catch {}

# 3. Database: server\.env if you made one, otherwise the PostgreSQL from version 1, otherwise SQLite
$pgRoot = Join-Path $env:LOCALAPPDATA 'RentalApp'
$pgBin = Get-ChildItem $pgRoot -Directory -Filter 'postgresql-*' -ErrorAction SilentlyContinue | Select-Object -First 1
if (Test-Path (Join-Path $server '.env')) {
    Write-Host 'Using the database from server\.env'
} elseif ($pgBin) {
    $bin = Join-Path $pgBin.FullName 'bin'
    $data = Join-Path $pgRoot 'pgdata'
    $env:PGPASSWORD = (Get-Content (Join-Path $pgRoot 'postgres-password.txt') -Raw).Trim()
    & "$bin\pg_ctl.exe" status -D $data | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host 'Starting PostgreSQL...' -ForegroundColor Cyan
        # wait only for pg_ctl itself, not for the database it starts
        $p = Start-Process "$bin\pg_ctl.exe" -ArgumentList "start -D `"$data`" -l `"$pgRoot\postgres.log`" -w -o `"-p 5433 -c listen_addresses=127.0.0.1`"" -WindowStyle Hidden -PassThru
        $null = $p.Handle
        $p.WaitForExit()
    }
    if ($Reset) { & "$bin\psql.exe" -h 127.0.0.1 -p 5433 -U postgres -c "DROP DATABASE IF EXISTS rentease_v2 WITH (FORCE)" | Out-Null }
    $exists = & "$bin\psql.exe" -h 127.0.0.1 -p 5433 -U postgres -tAc "SELECT 1 FROM pg_database WHERE datname='rentease_v2'"
    if ($exists -ne '1') { & "$bin\psql.exe" -h 127.0.0.1 -p 5433 -U postgres -c "CREATE DATABASE rentease_v2" | Out-Null }
    $env:DATABASE_URL = "postgresql+psycopg://postgres:$($env:PGPASSWORD)@127.0.0.1:5433/rentease_v2"
    Write-Host 'Using PostgreSQL (database rentease_v2 on port 5433)'
} else {
    if ($Reset) { Remove-Item (Join-Path $server 'rentease.db') -ErrorAction SilentlyContinue }
    Write-Host 'PostgreSQL not found, using a SQLite file instead (see README to use PostgreSQL).' -ForegroundColor Yellow
}
if ($Reset) { Remove-Item (Join-Path $server 'uploads') -Recurse -Force -ErrorAction SilentlyContinue }

# 4. Phone on USB: the phone's 127.0.0.1:8000 goes to this PC
if ($Phone) {
    & "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" reverse tcp:8000 tcp:8000
    Write-Host 'Phone connected. In the app set Server to 127.0.0.1:8000' -ForegroundColor Green
}

# 5. Open the browser as soon as the server answers
$null = Start-Job -ArgumentList $appUrl -ScriptBlock {
    param($url)
    for ($i = 0; $i -lt 60; $i++) {
        try { Invoke-WebRequest $url -UseBasicParsing -TimeoutSec 2 | Out-Null; Start-Process $url; return } catch { Start-Sleep 1 }
    }
}

# 6. Start the server
Write-Host ''
Write-Host 'User app:         http://127.0.0.1:8000/app/' -ForegroundColor Green
Write-Host 'Admin dashboard:  http://127.0.0.1:8000/admin   (admin@demo.test / Demo@1234)' -ForegroundColor Green
Write-Host 'API docs:         http://127.0.0.1:8000/docs'
Write-Host 'App logins:       renter@demo.test or owner@demo.test (password Demo@1234)'
Write-Host 'Press Ctrl+C to stop.'
Write-Host ''
Set-Location $server
& $python -m uvicorn main:app --reload --host 0.0.0.0 --port 8000
