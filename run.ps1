<#
.SYNOPSIS
  All-in-one: installs and runs the whole RentEase project - PostgreSQL database,
  FastAPI backend and the two front ends - with sample data.

.DESCRIPTION
  1. Creates the Python virtual environment and installs packages (first run only).
  2. PostgreSQL 17: downloads it (first run only, about 330 MB, no installer and no
     admin rights needed) into %LOCALAPPDATA%\RentalApp, creates the database
     server and the rentease_db database, and starts it on port 5433.
     It is stopped again when you stop the script.
  3. Creates the tables and adds sample users, items and orders.
  4. Starts the API on http://127.0.0.1:8000.
  5. Builds the Flutter app for the web (only when the code changed) and serves it;
     the React admin dashboard is served by the API itself:
        RentEase app (owners and renters)  http://127.0.0.1:8081
        Admin dashboard (React)            http://127.0.0.1:8000/admin/
     Each is its own website to the browser, so both can be logged in at once.
  6. Opens both in your browser and prints all links and the sample logins.
     Press Enter to stop everything.

.EXAMPLE
  .\run.ps1                 # API + the two web front ends
.EXAMPLE
  .\run.ps1 -App android    # also run the app on an Android emulator or USB phone
.EXAMPLE
  .\run.ps1 -Lan            # let phones on the same Wi-Fi use the API (for the installed APK)
.EXAMPLE
  .\run.ps1 -Reset          # start again from fresh sample data
.EXAMPLE
  .\run.ps1 -NoBrowser      # do not open browser tabs, just print the links
.EXAMPLE
  .\run.ps1 -Database sqlite     # quick try without PostgreSQL (a single file database)
.EXAMPLE
  .\run.ps1 -Database external   # your own PostgreSQL server, as set in backend\.env
#>
param(
    [ValidateSet('web', 'android', 'none')]
    [string]$App = 'web',      # 'android' = web front ends + the app on a device; 'none' = API only
    [ValidateSet('postgres', 'sqlite', 'external')]
    [string]$Database = 'postgres', # postgres = the script's own PostgreSQL; external = backend\.env
    [switch]$Reset,            # empty the database and delete uploaded photos first
    [switch]$NoBrowser,        # don't open the front ends in the browser
    [switch]$Lan,              # accept phones on the same Wi-Fi (the installed APK)
    [int]$Port = 8000,         # API port
    [int]$WebPort = 8081,      # port of the Flutter web app (the admin dashboard is on the API port)
    [int]$DbPort = 5433        # port of the script's own PostgreSQL (5433 so it never clashes
                               # with another PostgreSQL on the usual 5432)
)

$ErrorActionPreference = 'Stop'
$root     = $PSScriptRoot
$backend  = Join-Path $root 'backend'
$flutter  = Join-Path $root 'rental_app'
$webDir   = Join-Path $flutter 'build\web'
$venvPy   = Join-Path $backend '.venv\Scripts\python.exe'
$logDir   = Join-Path $root 'logs'
$procs    = @()

# the script's own PostgreSQL lives outside the project (and outside OneDrive,
# which must never sync a running database's files)
$pgVersion = '17.7-1'
$pgRoot    = Join-Path $env:LOCALAPPDATA 'RentalApp'
$pgHome    = Join-Path $pgRoot "postgresql-$pgVersion"
$pgBin     = Join-Path $pgHome 'bin'
$pgData    = Join-Path $pgRoot 'pgdata'
$pgPwFile  = Join-Path $pgRoot 'postgres-password.txt'
$pgLog     = Join-Path $pgRoot 'postgres.log'
$dbName    = 'rentease_db'
$pgStarted = $false

# the Flutter app for owners and renters; the React admin dashboard is served by the API at /admin/
$portals = @(
    [pscustomobject]@{ Name = 'RentEase app'; Key = 'app'; Port = $WebPort; Login = 'renter@demo.test' }
)
foreach ($p in $portals) { $p | Add-Member Url "http://127.0.0.1:$($p.Port)/?portal=$($p.Key)" }
$adminUrl = "http://127.0.0.1:$Port/admin/"

# Firebase push (optional): set FIREBASE_API_KEY, FIREBASE_APP_ID, FIREBASE_SENDER_ID,
# FIREBASE_PROJECT_ID (and FIREBASE_VAPID_KEY for the web) before running; see README.md
function Get-FirebaseDefines {
    @('FIREBASE_API_KEY', 'FIREBASE_APP_ID', 'FIREBASE_SENDER_ID', 'FIREBASE_PROJECT_ID', 'FIREBASE_VAPID_KEY') |
        Where-Object { [Environment]::GetEnvironmentVariable($_) } |
        ForEach-Object { "--dart-define=$_=$([Environment]::GetEnvironmentVariable($_))" }
}
function Step($text) { Write-Host "`n==> $text" -ForegroundColor Cyan }
function Fail($text) {
    Write-Host "`nERROR: $text" -ForegroundColor Red
    foreach ($p in $procs) { Stop-Tree $p }
    Stop-Postgres
    exit 1
}
function Run-Python { & $venvPy @args; if ($LASTEXITCODE -ne 0) { Fail "python $($args -join ' ') failed." } }
function Stop-Tree($p) { if ($p -and -not $p.HasExited) { & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null } }
function Invoke-Pg($exe, [string[]]$arguments) {
    # pg_ctl's server keeps any console pipe open, so run it detached with its
    # output going to files, and only wait for pg_ctl itself.
    $out = Join-Path $pgRoot "$exe-out.txt"; $err = Join-Path $pgRoot "$exe-err.txt"
    $p = Start-Process (Join-Path $pgBin "$exe.exe") -ArgumentList $arguments -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput $out -RedirectStandardError $err
    $null = $p.Handle; $p.WaitForExit()
    return [pscustomobject]@{ Code = $p.ExitCode; Text = ((Get-Content $out, $err -Raw -ErrorAction SilentlyContinue) -join '').Trim() }
}
function Psql([string]$sql, [string]$db = 'postgres') {
    $ErrorActionPreference = 'Continue'   # psql NOTICEs go to stderr; only the exit code matters
    $r =& (Join-Path $pgBin 'psql.exe') -h 127.0.0.1 -p $DbPort -U postgres -d $db -v ON_ERROR_STOP=1 -tAc $sql 2>&1
    if ($LASTEXITCODE -ne 0) { Fail "PostgreSQL command failed: $sql`n$r" }
    return "$r".Trim()
}
function Stop-Postgres {
    if ($pgStarted) {
        Write-Host 'Stopping PostgreSQL...'
        $null = Invoke-Pg 'pg_ctl' @('stop', '-D', "`"$pgData`"", '-m', 'fast', '-w')
    }
}
function Wait-Http($url, $proc) {
    for ($i = 0; $i -lt 60; $i++) {
        if ($proc.HasExited) { return $false }
        try { Invoke-WebRequest $url -UseBasicParsing -TimeoutSec 2 | Out-Null; return $true } catch { Start-Sleep -Milliseconds 500 }
    }
    return $false
}

# ---------- checks ----------
Step 'Checking tools'
$python = $null
foreach ($c in @('py', 'python')) {
    if (Get-Command $c -ErrorAction SilentlyContinue) { $python = $c; break }
}
if (-not (Test-Path $venvPy) -and -not $python) { Fail 'Python 3.10+ is not installed (https://www.python.org/downloads/).' }
if ($App -ne 'none' -and -not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Fail 'Flutter is not installed or not on PATH (https://docs.flutter.dev/get-started/install).'
}
$ports = @($Port)
if ($App -ne 'none') { $ports += $portals.Port }
foreach ($p in $ports) {
    if (Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue) {
        Fail "Port $p is already in use (is the project already running?). Stop it, or pick other ports with -Port / -WebPort."
    }
}

# ---------- Python environment ----------
if (-not (Test-Path $venvPy)) {
    Step 'Creating Python virtual environment (first run)'
    if ($python -eq 'py') { & py -3 -m venv (Join-Path $backend '.venv') } else { & python -m venv (Join-Path $backend '.venv') }
    if ($LASTEXITCODE -ne 0) { Fail 'Could not create the virtual environment.' }
}
$reqFile  = Join-Path $backend 'requirements.txt'
$hashFile = Join-Path $backend '.venv\requirements.sha256'
$reqHash  = (Get-FileHash $reqFile -Algorithm SHA256).Hash
if (-not (Test-Path $hashFile) -or (Get-Content $hashFile -Raw).Trim() -ne $reqHash) {
    Step 'Installing Python packages'
    Run-Python -m pip install --disable-pip-version-check -q -r $reqFile
    Set-Content $hashFile $reqHash
}

# ---------- Android device (optional) ----------
$bindHost = '127.0.0.1'
$deviceApiHost = $null
if ($App -eq 'android') {
    Step 'Looking for an Android emulator or phone'
    $devices = (& flutter devices --machine 2>$null | Out-String) | ConvertFrom-Json
    $android = @($devices | Where-Object { $_.targetPlatform -like 'android*' }) | Select-Object -First 1
    if (-not $android) {
        Fail ("No Android device found. Start an emulator (Android Studio > Device Manager) " +
              "or plug in a phone with USB debugging, then run this again. Or just use: .\run.ps1")
    }
    $bindHost = '0.0.0.0'
    if ($android.emulator) {
        $deviceApiHost = '10.0.2.2'       # the emulator's name for this PC
    } else {
        $deviceApiHost = (Get-NetIPAddress -AddressFamily IPv4 |
            Where-Object { $_.PrefixOrigin -in 'Dhcp', 'Manual' -and $_.IPAddress -notlike '169.254*' } |
            Select-Object -First 1).IPAddress
        if (-not $deviceApiHost) { Fail 'Could not find this PC''s Wi-Fi IP address for the phone.' }
        Write-Host "Phone must be on the same Wi-Fi. API address: http://${deviceApiHost}:$Port" -ForegroundColor Yellow
    }
    Write-Host "Using $($android.name)"
}
if ($Lan) {
    $bindHost = '0.0.0.0'
    $lanIp = (Get-NetIPAddress -AddressFamily IPv4 |
        Where-Object { $_.PrefixOrigin -in 'Dhcp', 'Manual' -and $_.IPAddress -notlike '169.254*' } |
        Select-Object -First 1).IPAddress
}

# ---------- database ----------
if ($Database -eq 'postgres') {
    New-Item -ItemType Directory -Force $pgRoot | Out-Null

    # 1. PostgreSQL program files (first run only)
    if (-not (Test-Path (Join-Path $pgBin 'pg_ctl.exe'))) {
        if (-not (Test-Path "$env:WINDIR\System32\vcruntime140.dll")) {
            Fail ('PostgreSQL needs the Microsoft Visual C++ Redistributable. Install it from ' +
                  'https://aka.ms/vs/17/release/vc_redist.x64.exe and run this again.')
        }
        $url = "https://get.enterprisedb.com/postgresql/postgresql-$pgVersion-windows-x64-binaries.zip"
        $zip = Join-Path $pgRoot "postgresql-$pgVersion.zip"
        if (-not (Test-Path $zip)) {
            Step "Downloading PostgreSQL $pgVersion (about 330 MB, first run only)"
            Write-Host "From $url"
            $part = "$zip.part"
            if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
                & curl.exe -L --fail --retry 3 -C - -o $part $url
                if ($LASTEXITCODE -ne 0) { Fail 'Download failed. Check the internet connection and run this again (it resumes).' }
            } else {
                $ProgressPreference = 'SilentlyContinue'
                Invoke-WebRequest $url -OutFile $part -UseBasicParsing
            }
            Move-Item $part $zip -Force
        }
        Step 'Unpacking PostgreSQL'
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $tmp = "$pgHome.tmp"
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        $archive = [IO.Compression.ZipFile]::OpenRead($zip)
        try {
            foreach ($e in $archive.Entries) {
                # only the database itself: skip pgAdmin, StackBuilder, docs and debug symbols
                if ($e.FullName -notlike 'pgsql/*' -or $e.FullName -match '^pgsql/(pgAdmin 4|StackBuilder|doc|symbols)/') { continue }
                $dest = Join-Path $tmp ($e.FullName.Substring(6) -replace '/', '\')
                if ($e.FullName.EndsWith('/')) { New-Item -ItemType Directory -Force $dest | Out-Null; continue }
                New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
                [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dest, $true)
            }
        } finally { $archive.Dispose() }
        if (-not (Test-Path (Join-Path $tmp 'bin\pg_ctl.exe'))) { Remove-Item $zip -Force; Fail 'The PostgreSQL download was damaged. Run this again to download it again.' }
        Move-Item $tmp $pgHome
        Remove-Item $zip -Force
    }

    # 2. the database server's data folder and password (first run only)
    if (-not (Test-Path $pgPwFile)) {
        $chars = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789'
        $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
        $bytes = New-Object byte[] 24; $rng.GetBytes($bytes)
        Set-Content $pgPwFile (-join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })) -NoNewline
    }
    $pgPassword = (Get-Content $pgPwFile -Raw).Trim()
    if (-not (Test-Path (Join-Path $pgData 'PG_VERSION'))) {
        Step 'Creating the PostgreSQL database server (first run only)'
        Remove-Item $pgData -Recurse -Force -ErrorAction SilentlyContinue
        $r = Invoke-Pg 'initdb' @('-D', "`"$pgData`"", '-U', 'postgres', '-A', 'scram-sha-256',
                                  "--pwfile=`"$pgPwFile`"", '-E', 'UTF8', '--locale=C')
        if ($r.Code -ne 0) { Fail "initdb failed:`n$($r.Text)" }
    }

    # 3. start it (only reachable from this PC)
    $status = Invoke-Pg 'pg_ctl' @('status', '-D', "`"$pgData`"")
    if ($status.Code -eq 0) {
        Write-Host 'PostgreSQL was already running; using it.'
    } else {
        if (Get-NetTCPConnection -LocalPort $DbPort -State Listen -ErrorAction SilentlyContinue) {
            Fail "Port $DbPort is used by another program. Pick another with -DbPort 5434."
        }
        Step "Starting PostgreSQL on 127.0.0.1:$DbPort"
        $r = Invoke-Pg 'pg_ctl' @('start', '-D', "`"$pgData`"", '-l', "`"$pgLog`"", '-w', '-t', '60',
                                  '-o', "`"-p $DbPort -c listen_addresses=127.0.0.1`"")
        if ($r.Code -ne 0) { Fail "PostgreSQL did not start. See $pgLog`n$($r.Text)" }
    }
    $pgStarted = $true

    # 4. the app's database
    $env:PGPASSWORD = $pgPassword
    if ($Reset) {
        Step "Emptying database $dbName and deleting uploaded photos"
        $null = Psql "DROP DATABASE IF EXISTS $dbName WITH (FORCE)"
        Remove-Item (Join-Path $backend 'media') -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ((Psql "SELECT 1 FROM pg_database WHERE datname = '$dbName'") -ne '1') {
        Step "Creating database $dbName"
        $null = Psql "CREATE DATABASE $dbName ENCODING 'UTF8'"
    }
    Write-Host 'PostgreSQL is ready.' -ForegroundColor Green

    # tell the API (these win over anything in backend\.env)
    $env:USE_SQLITE = '0'
    $env:POSTGRES_DB = $dbName
    $env:POSTGRES_USER = 'postgres'
    $env:POSTGRES_PASSWORD = $pgPassword
    $env:POSTGRES_HOST = '127.0.0.1'
    $env:POSTGRES_PORT = "$DbPort"
} elseif ($Database -eq 'external') {
    if (-not (Test-Path (Join-Path $backend '.env'))) { Fail 'backend\.env not found. Copy backend\.env.example to backend\.env and fill in your PostgreSQL details.' }
    $env:USE_SQLITE = '0'
    if ($Reset) { Write-Host '-Reset does not empty an external database; its data is kept.' -ForegroundColor Yellow }
} else {
    $env:USE_SQLITE = '1'
    if ($Reset) {
        Step 'Deleting the SQLite database and uploaded photos'
        Remove-Item (Join-Path $backend 'rentease.sqlite3') -ErrorAction SilentlyContinue
        Remove-Item (Join-Path $backend 'media') -Recurse -Force -ErrorAction SilentlyContinue
    }
}
$env:PYTHONIOENCODING = 'utf-8'

Push-Location $backend
try {
    Step 'Setting up the database'
    Run-Python manage.py migrate
    Step 'Adding sample data'
    Run-Python manage.py seed_demo
} finally { Pop-Location }

# ---------- web build (skipped when nothing changed) ----------
$apiUrl = "http://127.0.0.1:$Port/api/"
if ($App -ne 'none') {
    $defines = @("--dart-define=API_URL=$apiUrl", '--dart-define=DEMO_LOGINS=true') + (Get-FirebaseDefines)
    $inputs = @(Get-ChildItem (Join-Path $flutter 'lib'), (Join-Path $flutter 'web') -Recurse -File) +
              @(Get-Item (Join-Path $flutter 'pubspec.yaml'), (Join-Path $flutter 'pubspec.lock'))
    $stamp = (($inputs | Sort-Object FullName | Get-FileHash -Algorithm SHA256 | ForEach-Object Hash) + $defines) -join ''
    $stamp = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($stamp)))
    $stampFile = Join-Path $webDir '.run-stamp'
    if ((Test-Path $stampFile) -and (Get-Content $stampFile -Raw).Trim() -eq $stamp) {
        Step 'Web app is up to date (no rebuild needed)'
    } else {
        Step 'Building the web app (takes a minute; only when the code changed)'
        Push-Location $flutter
        try {
            & flutter build web @defines --no-tree-shake-icons
            if ($LASTEXITCODE -ne 0) { Fail 'flutter build web failed (see above).' }
        } finally { Pop-Location }
        Set-Content $stampFile $stamp
    }
}

# ---------- start everything ----------
New-Item -ItemType Directory -Force $logDir | Out-Null
try {
    Step "Starting the API on http://${bindHost}:$Port"
    $api = Start-Process $venvPy -ArgumentList 'manage.py', 'runserver', "${bindHost}:$Port" `
        -WorkingDirectory $backend -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput (Join-Path $logDir 'backend.log') -RedirectStandardError (Join-Path $logDir 'backend-errors.log')
    $procs += $api
    if (-not (Wait-Http "http://127.0.0.1:$Port/api/categories/" $api)) { Fail "The API did not start. See $logDir\backend-errors.log" }
    Write-Host 'API is running.' -ForegroundColor Green

    if ($App -ne 'none') {
        Step 'Starting the front ends'
        foreach ($p in $portals) {
            $web = Start-Process $venvPy -ArgumentList '-m', 'http.server', $p.Port, '--bind', '127.0.0.1', '--directory', "`"$webDir`"" `
                -WindowStyle Hidden -PassThru `
                -RedirectStandardOutput (Join-Path $logDir "web-$($p.Key).log") -RedirectStandardError (Join-Path $logDir "web-$($p.Key)-errors.log")
            $procs += $web
            if (-not (Wait-Http "http://127.0.0.1:$($p.Port)/" $web)) { Fail "$($p.Name) did not start. See $logDir\web-$($p.Key)-errors.log" }
            Write-Host "$($p.Name) is running." -ForegroundColor Green
        }
        if (-not $NoBrowser) { foreach ($p in $portals) { Start-Process $p.Url } }
    }
    if (-not $NoBrowser) { Start-Process $adminUrl }

    if ($App -eq 'android') {
        Step 'Starting the app on the Android device in a new window'
        Write-Host 'The first build takes a few minutes. In that window: r = reload, q = quit the app.'
        $procs += Start-Process 'cmd.exe' -WorkingDirectory $flutter -PassThru -ArgumentList '/k', `
            "title RentEase (Android) && flutter run -d $($android.id) --dart-define=API_URL=http://${deviceApiHost}:$Port/api/ $((Get-FirebaseDefines) -join ' ')"
    }

    # ---------- sample details and links ----------
    Push-Location $backend
    try { Run-Python manage.py demo_details --api "http://127.0.0.1:$Port" } finally { Pop-Location }

    if ($App -ne 'none') {
        Write-Host ''
        Write-Host 'FRONT ENDS' -ForegroundColor Green -NoNewline
        Write-Host '   (each opens with its sample login filled in; just tap Log in)'
        foreach ($p in $portals) { Write-Host ('  {0,-25} {1,-40} {2}' -f $p.Name, $p.Url, $p.Login) }
        Write-Host ('  {0,-25} {1,-40} {2}' -f 'Admin dashboard (React)', $adminUrl, 'admin@demo.test')
        Write-Host ''
    }
    if ($App -eq 'android') { Write-Host "  Android app talks to:  http://${deviceApiHost}:$Port/api/" }
    if ($Lan) {
        Write-Host ''
        Write-Host 'PHONES (APK)' -ForegroundColor Green -NoNewline
        Write-Host "   in the app, tap 'Server' on the login screen and enter:  ${lanIp}:$Port"
        Write-Host '  The phone must be on the same Wi-Fi. If Windows asks, allow Python on private networks.'
    }
    $dbText = switch ($Database) {
        'postgres' { "PostgreSQL $($pgVersion -replace '-\d+$','') at 127.0.0.1:$DbPort, database $dbName, user postgres (password in $pgPwFile)" }
        'external' { 'PostgreSQL from backend\.env' }
        default    { 'SQLite file backend\rentease.sqlite3' }
    }
    Write-Host "  Database: $dbText"
    Write-Host "  Logs: $logDir`n"

    Write-Host 'Everything is running. Press Enter here to stop it all.' -ForegroundColor Green
    [void](Read-Host)
}
finally {
    Write-Host 'Stopping...'
    foreach ($p in $procs) { Stop-Tree $p }
    Stop-Postgres
    Write-Host 'Stopped.'
}
