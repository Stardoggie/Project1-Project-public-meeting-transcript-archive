<#
.SYNOPSIS
    Starts everything for local testing on Windows in one go: the local Postgres, the database tables, the chatbot,
    the website and the Vue frontend. Ctrl+C stops them all together. The Windows counterpart of run-local.sh.

.DESCRIPTION
    Open the frontend's address: the chat page (/chat) is Vue's, and it passes /admin/, /accounts/ and /api/ on to
    Django. The chat page and signing in only work through the frontend's address.

.EXAMPLE
    .\run-local.ps1                                                  frontend on 5173, website on 8000, chatbot on 8090
.EXAMPLE
    .\run-local.ps1 -FrontendPort 5273 -WebsitePort 8100 -ChatbotPort 8190
.EXAMPLE
    .\run-local.ps1 -NoFrontend                                      only Django and the chatbot

.NOTES
    It always uses the local docker database, never the RDS database or its secret. Make your own sign-in once, in
    this folder, with:
        $env:DATABASE_URL = "postgresql+psycopg://postgres:root@localhost:5432/transcript_archive"
        $env:DJANGO_DEBUG = "1"; $env:MEETING_BUCKET_NAME = "lg-transcription-bucket"; $env:AWS_REGION = "us-east-1"
        uv run python manage.py createsuperuser
    If PowerShell refuses to run scripts, start it with: powershell -ExecutionPolicy Bypass -File .\run-local.ps1
#>
param(
    [int]$WebsitePort = 8000,
    [int]$ChatbotPort = 8090,
    [int]$FrontendPort = 5173,
    [switch]$NoFrontend
)
$ErrorActionPreference = 'Stop'

$WebsiteDir = $PSScriptRoot
$ProjectDir = Split-Path $WebsiteDir -Parent
$ArchiveDir = Join-Path (Split-Path $ProjectDir -Parent) 'public_meeting_transcript_archive'
$FrontendDir = Join-Path $ProjectDir 'frontend'
$ChatbotLog = Join-Path $WebsiteDir 'chatbot.log'
$FrontendLog = Join-Path $WebsiteDir 'frontend.log'

# The docker Postgres from public_meeting_transcript_archive/docker-compose.yml. These only last for this window, and
# the chatbot and frontend started below inherit them.
$env:DATABASE_URL = 'postgresql+psycopg://postgres:root@localhost:5432/transcript_archive'
$env:DJANGO_DEBUG = '1'
$env:CHATBOT_URL = "http://127.0.0.1:$ChatbotPort/invocations"
# Where the frontend's proxy (frontend/vite.config.js) sends Django's paths
$env:DJANGO_URL = "http://127.0.0.1:$WebsitePort"
# The archive's config refuses to load without these. Locally the bucket only matters for uploads in the admin.
if (-not $env:MEETING_BUCKET_NAME) { $env:MEETING_BUCKET_NAME = 'lg-transcription-bucket' }
if (-not $env:AWS_REGION) { $env:AWS_REGION = 'us-east-1' }
# run-local.sh sets CHATBOT_RUNTIME_ARN to "" so Django talks to the local chatbot. PowerShell can't hold an empty
# variable, so make sure nothing sets it instead.
Remove-Item Env:CHATBOT_RUNTIME_ARN -ErrorAction SilentlyContinue

function Test-PortInUse([int]$Port) {
    [bool](Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue)
}

function Stop-Script([string]$Message) {
    Write-Host $Message -ForegroundColor Red
    exit 1
}

# Runs a program and stops the script if it fails (PowerShell 5.1 doesn't stop on a program's exit code by itself)
function Invoke-Step([string]$Description, [scriptblock]$Command) {
    Write-Host $Description
    & $Command
    if ($LASTEXITCODE -ne 0) { throw "$Description failed (exit code $LASTEXITCODE)" }
}

# Starts a command in the background through cmd.exe (agentcore, npm and npx are .cmd shims), with its output in a log
function Start-Logged([string]$Directory, [string]$Command, [string]$Log) {
    Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', "$Command > `"$Log`" 2>&1" -WorkingDirectory $Directory `
        -WindowStyle Hidden -PassThru
}

# Waits up to $Seconds for a port to open, giving up early if the process that should open it has stopped
function Wait-ForPort([int]$Port, $Process, [int]$Seconds) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    while (-not (Test-PortInUse $Port) -and -not $Process.HasExited -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 500
    }
    Test-PortInUse $Port
}

# Stops a background process and everything it started (agentcore's server, vite's esbuild)
function Stop-Tree($Process, [string]$Name) {
    if ($Process -and -not $Process.HasExited) {
        Write-Host "Stopping the $Name"
        & cmd.exe /c "taskkill /PID $($Process.Id) /T /F >nul 2>&1"
    }
}

foreach ($envFile in @((Join-Path $ProjectDir '.env'), (Join-Path (Split-Path $ProjectDir -Parent) '.env'))) {
    if ((Test-Path $envFile) -and (Select-String -Path $envFile -Pattern '^\s*CHATBOT_RUNTIME_ARN\s*=\s*\S' -Quiet)) {
        Write-Warning "$envFile sets CHATBOT_RUNTIME_ARN, so Django would call the deployed chatbot, not the local one."
    }
}

if (Test-PortInUse $WebsitePort) {
    Stop-Script "Port $WebsitePort is already in use (a website still running?). Stop it, or use -WebsitePort."
}
if (-not $NoFrontend) {
    if (Test-PortInUse $FrontendPort) {
        Stop-Script "Port $FrontendPort is already in use (a frontend still running?). Stop it, or use -FrontendPort."
    }
    if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
        Stop-Script "npm isn't installed; the frontend needs Node.js 22.18+ or 24.12+ (https://nodejs.org)."
    }
    # The frontend's package.json engines: ^22.18.0 || >=24.12.0 (older versions only warn during npm ci, then Vite fails)
    $node = [version](& node -p 'process.versions.node')
    if (-not (($node.Major -eq 22 -and $node.Minor -ge 18) -or ($node.Major -eq 24 -and $node.Minor -ge 12) -or
              $node.Major -gt 24)) {
        Stop-Script "Node.js $node is too old for the frontend; it needs 22.18+ or 24.12+ (https://nodejs.org)."
    }
}

$chatbot = $null
$frontend = $null
try {
    Push-Location $ArchiveDir
    try {
        Invoke-Step 'Starting the local Postgres' { docker compose up -d --wait db }
        Invoke-Step "Bringing the archive's tables up to date" {
            uv run -q flask --app meeting_transcript.app db upgrade
        }
    }
    finally { Pop-Location }

    Set-Location $WebsiteDir
    Invoke-Step "Bringing Django's tables and the Clerks and Viewers groups up to date" { uv sync -q }
    Invoke-Step '  migrate' { uv run python manage.py migrate -v0 }
    Invoke-Step '  setup_groups' { uv run python manage.py setup_groups }

    if (-not $NoFrontend) {
        # Installs the frontend's packages the first time, and again whenever package-lock.json changes
        $installed = Join-Path $FrontendDir 'node_modules\.package-lock.json'
        $lock = Join-Path $FrontendDir 'package-lock.json'
        if (-not (Test-Path $installed) -or (Get-Item $lock).LastWriteTime -gt (Get-Item $installed).LastWriteTime) {
            Push-Location $FrontendDir
            try { Invoke-Step "Installing the frontend's packages" { npm ci --no-audit --no-fund } }
            finally { Pop-Location }
        }
    }

    if (Test-PortInUse $ChatbotPort) {
        Write-Host "Port $ChatbotPort is already in use, so using the chatbot that's already there"
    }
    else {
        Write-Host "Starting the chatbot on port $ChatbotPort (its output goes to chatbot.log)"
        $chatbot = Start-Logged $ProjectDir "agentcore dev --agent chatbot --port $ChatbotPort" $ChatbotLog
        # Wait for it, so a chatbot that fails to start shows up here rather than as an error on the page
        if (-not (Wait-ForPort $ChatbotPort $chatbot 90)) {
            Write-Warning "The chatbot isn't listening on port $ChatbotPort. The end of chatbot.log:"
            Get-Content $ChatbotLog -Tail 25 -ErrorAction SilentlyContinue | Write-Host
            Write-Warning 'The website will still start, but the chat page will say it cannot reach the chatbot.'
        }
    }

    if (-not $NoFrontend) {
        Write-Host "Starting the frontend on port $FrontendPort (its output goes to frontend.log)"
        $frontend = Start-Logged $FrontendDir "npx vite --host 127.0.0.1 --port $FrontendPort --strictPort" $FrontendLog
        # Wait for Vite, so a failed start is reported here instead of only in frontend.log
        if (-not (Wait-ForPort $FrontendPort $frontend 15)) {
            Write-Host "The frontend didn't start. The end of frontend.log:" -ForegroundColor Red
            Get-Content $FrontendLog -Tail 20 -ErrorAction SilentlyContinue | Write-Host
            exit 1
        }
    }

    Write-Host ''
    if (-not $NoFrontend) {
        Write-Host "Open http://127.0.0.1:$FrontendPort   (chatbot at /chat, admin at /admin/, API at /api/v1/)" `
            -ForegroundColor Green
        Write-Host "The website itself is on http://127.0.0.1:$WebsitePort (chatbot endpoints at /api/chat/); the chat"
        Write-Host "page and signing in only work through the frontend's address."
    }
    else {
        Write-Host "Django: http://127.0.0.1:$WebsitePort  (admin at /admin/, chatbot endpoints at /api/chat/, API at /api/v1/)"
    }
    Write-Host 'Ctrl+C stops everything.'
    Write-Host ''
    uv run python manage.py runserver "127.0.0.1:$WebsitePort"
}
finally {
    Stop-Tree $frontend 'frontend'
    Stop-Tree $chatbot 'chatbot'
}
