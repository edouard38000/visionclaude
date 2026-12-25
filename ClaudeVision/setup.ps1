# =======================================================================
# VisionClaude Setup for Windows (PowerShell) - the same steps as setup.sh
# Community-tested. Run from the ClaudeVision folder:
#   powershell -ExecutionPolicy Bypass -File .\setup.ps1
# Works in Windows PowerShell 5.1 and PowerShell 7+. This file is ASCII only
# on purpose: PowerShell 5.1 misreads UTF-8 scripts that have no BOM.
#
# Options (ticket #29):
#   -OllamaOnly  only the local model step (install Ollama, pull a model, write server\.env)
#   -DryRun      show what would be installed, pulled and written; change nothing
#   -Yes         accept every default
#   -RamGb N / -VramGb N   pretend this much RAM / graphics memory when picking the model
# =======================================================================
param(
    [switch]$OllamaOnly,
    [switch]$DryRun,
    [switch]$Yes,
    [double]$RamGb = 0,
    [double]$VramGb = -1
)

$ErrorActionPreference = 'Stop'
$ScriptDir = $PSScriptRoot

# -- Helpers -------------------------------------------------------------
function Write-Step($text) {
    Write-Host ''
    Write-Host ('=' * 62) -ForegroundColor DarkYellow
    Write-Host "  $text" -ForegroundColor White
    Write-Host ('=' * 62) -ForegroundColor DarkYellow
}
function Write-Ok($text)   { Write-Host "  [ok] $text" -ForegroundColor Green }
function Write-Fail($text) { Write-Host "  [x]  $text" -ForegroundColor Red }
function Write-Warn($text) { Write-Host "  [!]  $text" -ForegroundColor Yellow }
function Write-Info($text) { Write-Host "  ->   $text" -ForegroundColor Cyan }
function Write-Dim($text)  { Write-Host "       $text" -ForegroundColor DarkGray }

function Confirm-Step($question) {
    if ($Yes) { Write-Host "  > $question [Y/n] y"; return $true }
    $answer = Read-Host "  > $question [Y/n]"
    return -not ($answer -match '^(n|no)$')
}

function Read-Secret($question) {
    $secure = Read-Host "  > $question" -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

function Test-Command($name) {
    return [bool](Get-Command $name -ErrorAction SilentlyContinue)
}

# Writes UTF-8 without a BOM (Node's JSON.parse and .env readers choke on a BOM).
function Write-Utf8File($path, $text) {
    [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding $false))
}

# Adds a folder to PATH for this session (after an install).
function Add-SessionPath($dir) {
    if ((Test-Path -LiteralPath $dir) -and -not (($env:Path -split ';') -contains $dir)) {
        $env:Path = "$dir;$env:Path"
    }
}

# The address the phone should use: Tailscale IP or name, else this PC's name.
function Get-ComputerAddress {
    if (Test-Command 'tailscale') {
        try {
            $ip = (& tailscale ip -4 2>$null | Select-Object -First 1)
            if ($ip) { return $ip.Trim() }
        } catch {}
    }
    return $env:COMPUTERNAME
}

# -- Logo ----------------------------------------------------------------
function Show-Logo {
    Write-Host ''
    Write-Host '   __     ___     _              ____ _                 _      ' -ForegroundColor DarkYellow
    Write-Host '   \ \   / (_)___(_) ___  _ __  / ___| | __ _ _   _  __| | ___ ' -ForegroundColor DarkYellow
    Write-Host '    \ \ / /| / __| |/ _ \| ._ \| |   | |/ _` | | | |/ _` |/ _ \' -ForegroundColor Yellow
    Write-Host '     \ V / | \__ \ | (_) | | | | |___| | (_| | |_| | (_| |  __/' -ForegroundColor Yellow
    Write-Host '      \_/  |_|___/_|\___/|_| |_|\____|_|\__,_|\__,_|\__,_|\___|' -ForegroundColor Yellow
    Write-Host ''
    Write-Host '      Let Claude see the world through your eyes' -ForegroundColor White
    Write-Host '      Windows setup - community-tested' -ForegroundColor DarkGray
    Write-Host ''
    Write-Host '      Built by @mrdulasolutions - github.com/mrdulasolutions' -ForegroundColor DarkGray
    Write-Host '      Not affiliated with, endorsed by, or officially connected to' -ForegroundColor DarkGray
    Write-Host '      Anthropic, PBC or Meta Platforms, Inc. Claude is a trademark of' -ForegroundColor DarkGray
    Write-Host '      Anthropic. Meta and Ray-Ban are trademarks of Meta Platforms, Inc.' -ForegroundColor DarkGray
    Write-Host ''
}

function Show-Welcome {
    Write-Host '  This installer will set up:' -ForegroundColor DarkYellow
    Write-Host ''
    Write-Host '  1. Channel Mode (Recommended - connects to Claude Code)' -ForegroundColor Yellow
    Write-Dim 'Direct integration with your Claude Code session'
    Write-Dim 'ALL your MCP tools + skills available through voice'
    Write-Host '  2. VisionClaude iOS App (Swift - runs on your iPhone)' -ForegroundColor Yellow
    Write-Dim 'Building it needs a Mac with Xcode; the phone then connects to this PC'
    Write-Host '  3. ElevenLabs TTS (optional - premium voice responses)' -ForegroundColor Yellow
    Write-Host ''
    Write-Dim 'Or choose Gateway Mode (standalone, uses Claude API key directly)'
    Write-Host ''
}

# =======================================================================
# STEP 1: Check System Dependencies
# =======================================================================
function Test-Dependencies {
    Write-Step 'Step 1/7 - Checking Dependencies'
    $allGood = $true

    if ($IsWindows -or $env:OS -eq 'Windows_NT') {
        Write-Ok "Windows detected ($([Environment]::OSVersion.VersionString))"
    } else {
        Write-Fail 'This script is for Windows. On macOS run ./setup.sh'
        exit 1
    }
    Write-Ok "PowerShell $($PSVersionTable.PSVersion)"

    if (Test-Command 'node') {
        $nodeVersion = (& node -v)
        $major = [int](($nodeVersion -replace '^v', '').Split('.')[0])
        if ($major -ge 18) { Write-Ok "Node.js $nodeVersion" }
        else { Write-Fail "Node.js $nodeVersion - version 18+ required"; $allGood = $false }
    } else {
        Write-Fail 'Node.js not found'
        Write-Info 'Install: winget install OpenJS.NodeJS.LTS'
        $allGood = $false
    }

    if (Test-Command 'npm') { Write-Ok "npm $(& npm -v)" }
    else { Write-Fail 'npm not found (comes with Node.js)'; $allGood = $false }

    Write-Warn 'Xcode is macOS-only: build the iOS app on a Mac (or get it from someone who can)'

    if (Test-Command 'bun') { Write-Ok "Bun $(& bun --version)" }
    else {
        Write-Warn 'Bun not found - needed for Channel Mode (recommended)'
        Write-Info 'Install: powershell -c "irm bun.sh/install.ps1 | iex"'
    }

    if (Test-Command 'claude') { Write-Ok 'Claude Code CLI installed' }
    else {
        Write-Warn 'Claude Code CLI not found - needed for Channel Mode'
        Write-Info 'Install: npm install -g @anthropic-ai/claude-code'
    }

    if (Test-Command 'tailscale') { Write-Ok 'Tailscale installed (the phone can reach this PC by its Tailscale name or IP)' }
    else {
        Write-Warn 'Tailscale not found - recommended: Windows has no .local names for the phone'
        Write-Info 'Install: winget install Tailscale.Tailscale'
    }

    if ($env:ANTHROPIC_API_KEY) { Write-Ok 'ANTHROPIC_API_KEY found in environment' }
    else { Write-Dim 'ANTHROPIC_API_KEY not in environment (will prompt later)' }

    Write-Host ''
    if (-not $allGood) {
        Write-Fail 'Missing required dependencies. Please install them and re-run.'
        if (-not (Confirm-Step 'Install missing dependencies with winget / npm?')) { exit 1 }
        if (-not (Test-Command 'winget')) {
            Write-Fail 'winget not found. Install Node.js 18+ from https://nodejs.org and re-run.'
            exit 1
        }
        if ((Test-Command 'node') -and [int]((& node -v) -replace '^v', '').Split('.')[0] -lt 18) {
            Write-Info 'Upgrading Node.js...'
            & winget upgrade --id OpenJS.NodeJS.LTS -e --accept-source-agreements --accept-package-agreements
            Write-Warn 'Open a new PowerShell window so the new Node.js is used, then re-run this script.'
            exit 1
        }
        if (-not (Test-Command 'node')) {
            Write-Info 'Installing Node.js...'
            & winget install --id OpenJS.NodeJS.LTS -e --accept-source-agreements --accept-package-agreements
            Add-SessionPath "$env:ProgramFiles\nodejs"
            Write-Ok 'Node.js installed'
        }
        if (-not (Test-Command 'bun')) {
            Write-Info 'Installing Bun...'
            & powershell -NoProfile -Command 'irm bun.sh/install.ps1 | iex'
            Add-SessionPath "$env:USERPROFILE\.bun\bin"
            Write-Ok 'Bun installed'
        }
        if (-not (Test-Command 'claude')) {
            Write-Info 'Installing Claude Code CLI...'
            & npm install -g @anthropic-ai/claude-code
            Add-SessionPath "$env:APPDATA\npm"
            if (Test-Command 'claude') { Write-Ok 'Claude Code CLI installed' }
            else { Write-Fail 'Claude Code CLI install failed. Install manually: npm install -g @anthropic-ai/claude-code' }
        }
    }
}

# =======================================================================
# STEP 2: Configure API Key (Gateway Mode)
# =======================================================================
function Set-ApiKey {
    Write-Step 'Step 2/7 - Anthropic API Key'
    $envFile = Join-Path $ScriptDir 'server\.env'
    $apiKey = ''

    if (Test-Path -LiteralPath $envFile) {
        $line = Select-String -LiteralPath $envFile -Pattern '^ANTHROPIC_API_KEY=' | Select-Object -First 1
        if ($line) {
            $existing = $line.Line.Substring('ANTHROPIC_API_KEY='.Length)
            if ($existing -and $existing -ne 'sk-ant-...' -and $existing.Length -gt 16) {
                Write-Ok "API key found in .env: $($existing.Substring(0, 12))...$($existing.Substring($existing.Length - 4))"
                if (Confirm-Step 'Keep this API key?') { return }
            }
        }
    }

    if ($env:ANTHROPIC_API_KEY) {
        $k = $env:ANTHROPIC_API_KEY
        if ($k.Length -gt 16) { Write-Ok "API key found in environment: $($k.Substring(0, 12))...$($k.Substring($k.Length - 4))" }
        if (Confirm-Step 'Use this API key?') { $apiKey = $k }
    }

    if (-not $apiKey) {
        Write-Host '  You need an Anthropic API key to use Gateway Mode.' -ForegroundColor White
        Write-Dim 'Get one at: https://console.anthropic.com/settings/keys'
        $apiKey = Read-Secret 'Enter your Anthropic API key:'
        if (-not $apiKey) {
            Write-Fail 'No API key provided. You can add it later in server\.env'
            $apiKey = 'sk-ant-...'
        }
    }

    if ($apiKey -like 'sk-ant-*') { Write-Ok 'API key format looks valid' }
    elseif ($apiKey -ne 'sk-ant-...') { Write-Warn "API key doesn't start with 'sk-ant-' - double-check it" }

    # Every other line of .env stays: a gateway that loses its GATEWAY_API_KEY answers
    # anyone on the network. The key goes last, because the last line with a name counts.
    $others = @()
    if (Test-Path -LiteralPath $envFile) {
        $others = @([IO.File]::ReadAllLines($envFile) | Where-Object { $_ -notlike 'ANTHROPIC_API_KEY=*' })
    }
    if (-not $others) { $others = @('PORT=18790') }
    Write-Utf8File $envFile ((($others + "ANTHROPIC_API_KEY=$apiKey") -join "`n") + "`n")
    Write-Ok 'API key saved to server\.env'
}

# =======================================================================
# STEP 3: ElevenLabs TTS (Optional)
# =======================================================================
function Set-ElevenLabs {
    Write-Step 'Step 3/7 - ElevenLabs Voice (Optional)'
    Write-Host '  ElevenLabs provides premium text-to-speech voices.' -ForegroundColor DarkYellow
    Write-Dim "Much more natural than the phone's built-in voice. Free tier: ~10,000 characters/month."
    Write-Dim 'Voices: Rachel (default), Drew, Clyde, Paul, Domi, Dave, Fin, Sarah, Antoni, Elli'
    Write-Dim 'Get a key at: https://elevenlabs.io/app/settings/api-keys'
    Write-Host ''

    Write-Host '  Enter your key in the iOS app:' -ForegroundColor White
    Write-Dim 'Settings -> Voice -> ElevenLabs Key -> paste key'
    Write-Dim 'Then select your preferred voice from the picker.'
    Write-Dim "Without a key, the app uses the phone's built-in voice."
}

# =======================================================================
# STEP 3b: Local Model with Ollama (Optional, ticket #29)
# =======================================================================
# Shared logic (model pick, .env, health check) is in server\src\ollama-setup.ts.
# -DryRun prints what would be installed, pulled and written, and does none of it.
function Test-OllamaUp {
    try {
        Invoke-WebRequest -Uri 'http://localhost:11434/api/tags' -UseBasicParsing -TimeoutSec 2 | Out-Null
        return $true
    } catch { return $false }
}

function Start-Ollama {
    if (Test-OllamaUp) { return $true }
    if ($DryRun) { Write-Dim '[dry run] would start Ollama (ollama serve)'; return $true }
    Start-Process -FilePath 'ollama' -ArgumentList 'serve' -WindowStyle Hidden
    for ($i = 0; $i -lt 20; $i++) {
        if (Test-OllamaUp) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}

function Set-Ollama {
    Write-Step 'Step 3b - Local Model with Ollama (Optional)'
    Write-Host '  A model on this computer answers even without internet.' -ForegroundColor DarkYellow
    Write-Dim 'Free and private, slower than Claude. It downloads once, while online.'
    Write-Host ''

    if (-not (Confirm-Step 'Set up a local model with Ollama?')) {
        Write-Dim 'Skipped - run .\setup.ps1 -OllamaOnly later to add it'
        return
    }

    $helper = Join-Path $ScriptDir 'server\src\ollama-setup.ts'
    if (-not (Test-Command 'bun')) {
        Write-Fail 'Bun is needed for this step: powershell -c "irm bun.sh/install.ps1 | iex"'
        return
    }

    # 1. Ollama itself (install command from ollama.com/download)
    if (Test-Command 'ollama') {
        Write-Ok "Ollama found: $(& ollama --version 2>$null | Select-Object -Last 1)"
    } else {
        Write-Warn 'Ollama not installed'
        Write-Info 'Installer: irm https://ollama.com/install.ps1 | iex'
        if (-not (Confirm-Step 'Install Ollama now?')) {
            Write-Dim 'Skipped - install it from https://ollama.com/download, then run .\setup.ps1 -OllamaOnly'
            return
        }
        if ($DryRun) {
            Write-Dim '[dry run] would run: irm https://ollama.com/install.ps1 | iex'
        } else {
            & powershell -NoProfile -Command 'irm https://ollama.com/install.ps1 | iex'
            Add-SessionPath "$env:LOCALAPPDATA\Programs\Ollama"
            if (-not (Test-Command 'ollama')) {
                Write-Fail 'Ollama install failed. Install it from https://ollama.com/download'
                return
            }
        }
    }

    # 2. The model that suits this PC (RAM, and the graphics card's memory)
    $pickArgs = @('pick')
    if ($RamGb -gt 0) { $pickArgs += @('--ram-gb', "$RamGb") }
    if ($VramGb -ge 0) { $pickArgs += @('--vram-gb', "$VramGb") }
    $picked = & bun $helper @pickArgs
    if ($LASTEXITCODE -eq 3) {
        # Too small for any model of the table (server\src\model-table.ts)
        Write-Warn "No local model fits this PC: $("$picked".Split("`t", 2)[1])"
        return
    }
    if ($LASTEXITCODE -ne 0 -or -not $picked) { Write-Fail 'Could not pick a model'; return }
    $model, $why = "$picked".Split("`t", 2)
    Write-Info "Suggested model: $model ($why)"
    if (-not (Confirm-Step "Use $model?")) {
        $model = Read-Host '  > Model to pull (a vision model, e.g. gemma4:e2b)'
        if (-not $model) { Write-Dim 'Skipped'; return }
    }

    # 3. Running, then the one download
    if (-not (Start-Ollama)) {
        Write-Fail 'Ollama is not answering on localhost:11434. Open Ollama, then run .\setup.ps1 -OllamaOnly'
        return
    }
    Write-Info "Downloading $model (once; needs internet)..."
    if ($DryRun) {
        Write-Dim "[dry run] would run: ollama pull $model"
    } else {
        & ollama pull $model
        if ($LASTEXITCODE -ne 0) { Write-Fail "ollama pull $model failed"; return }
    }

    # 4. server\.env: BRAIN_CHOICES gets ollama, OLLAMA_MODEL the model
    $envFile = Join-Path $ScriptDir 'server\.env'
    if ($DryRun) {
        Write-Dim '[dry run] server\.env would become:'
        & bun $helper env --file $envFile --model $model --dry-run | ForEach-Object { Write-Dim "  $_" }
        Write-Dim "[dry run] would check: bun server\src\ollama-setup.ts check --model $model"
        return
    }
    & bun $helper env --file $envFile --model $model
    Write-Ok "server\.env: ollama added to BRAIN_CHOICES, OLLAMA_MODEL=$model"

    # 5. Health check: reachable, pulled, vision, answers a picture
    Write-Info "Checking $model answers a picture (the first answer loads it, give it a minute)..."
    & bun $helper check --model $model | ForEach-Object { Write-Host "    $_" }
    if ($LASTEXITCODE -eq 0) { Write-Ok 'Local model ready - pick it in the app: Settings -> Brain' }
    else { Write-Warn "Check failed. Rerun it with: bun server\src\ollama-setup.ts check --model $model" }
}

# =======================================================================
# STEP 4: Build Gateway Server
# =======================================================================
function Build-Gateway {
    Write-Step 'Step 4/7 - Building Gateway Server'
    Push-Location -LiteralPath (Join-Path $ScriptDir 'server')
    try {
        Write-Info 'Installing npm dependencies...'
        & npm install --silent
        if ($LASTEXITCODE -ne 0) { Write-Fail 'npm install failed'; exit 1 }
        Write-Ok 'Dependencies installed'

        Write-Info 'Compiling TypeScript...'
        & npx tsc
        if ($LASTEXITCODE -ne 0) {
            Write-Fail 'Build failed. Run manually to see errors:'
            Write-Dim 'cd server; npx tsc'
            exit 1
        }
        Write-Ok 'TypeScript compiled successfully'
    } finally { Pop-Location }

    $mcpConfig = Join-Path $env:APPDATA 'Claude\claude_desktop_config.json'
    if (Test-Path -LiteralPath $mcpConfig) {
        $count = 0
        try {
            $cfg = Get-Content -LiteralPath $mcpConfig -Raw | ConvertFrom-Json
            if ($cfg.mcpServers) { $count = @($cfg.mcpServers.PSObject.Properties).Count }
        } catch {}
        Write-Ok "Found Claude Desktop config with $count MCP server(s)"
        Write-Dim 'These MCP tools will be available through VisionClaude'
    } else {
        Write-Warn 'No Claude Desktop config found - gateway will work without MCP tools'
        Write-Dim "MCP servers can be added later in $mcpConfig"
    }
    Write-Ok 'Gateway server built successfully'
    Write-Dim 'Restart the gateway after adding MCP servers to discover new tools.'
}

# =======================================================================
# STEP 5: iOS App
# =======================================================================
function Show-IosSteps {
    Write-Step 'Step 5/7 - iOS App Setup'
    Write-Warn 'The iOS app is built with Xcode, which only runs on macOS.'
    Write-Dim 'Build and install it from a Mac (see the README), then point it at this PC.'
    Write-Host ''
    $address = Get-ComputerAddress
    Write-Ok "Address for the phone: $address"
    Write-Dim 'Use your Tailscale name or IP (100.x.y.z) - Windows has no .local name.'
    Write-Dim 'Phone and PC both need Tailscale, signed in to the same tailnet.'
    Write-Host ''
    if (Confirm-Step 'Do you have Meta Ray-Ban Smart Glasses?') {
        Write-Dim 'Pair them in the Meta AI app, turn on Developer Mode, then in VisionClaude:'
        Write-Dim 'Settings -> Connect Glasses via Meta AI -> switch camera source to Meta Ray-Ban.'
        Write-Dim 'Full steps and the Meta Wearables Developer Terms are in the README.'
    }
}

# =======================================================================
# STEP 6: Channel Mode Setup
# =======================================================================
function Set-ChannelMode {
    Write-Step 'Step 6/7 - Channel Mode Setup (Recommended)'
    Write-Dim 'Channel Mode connects your phone directly to your Claude Code session.'
    Write-Host ''
    if (-not (Confirm-Step 'Set up Channel Mode?')) {
        Write-Dim 'Skipping. You can use Gateway Mode instead (see completion screen).'
        return
    }

    if (-not (Test-Command 'bun')) {
        Write-Info 'Installing Bun (required for channel server)...'
        & powershell -NoProfile -Command 'irm bun.sh/install.ps1 | iex'
        Add-SessionPath "$env:USERPROFILE\.bun\bin"
        if (Test-Command 'bun') { Write-Ok 'Bun installed' }
        else { Write-Fail 'Bun install failed. Install manually: powershell -c "irm bun.sh/install.ps1 | iex"'; return }
    } else { Write-Ok "Bun $(& bun --version)" }

    if (-not (Test-Command 'claude')) {
        Write-Info 'Installing Claude Code CLI...'
        & npm install -g @anthropic-ai/claude-code
        Add-SessionPath "$env:APPDATA\npm"
        if (Test-Command 'claude') { Write-Ok 'Claude Code CLI installed' }
        else { Write-Fail 'Claude Code CLI install failed. Install manually: npm install -g @anthropic-ai/claude-code' }
    } else { Write-Ok 'Claude Code CLI installed' }

    Write-Info 'Installing channel server dependencies...'
    Push-Location -LiteralPath (Join-Path $ScriptDir 'channel')
    try { & bun install --no-summary } finally { Pop-Location }
    if ($LASTEXITCODE -ne 0) { Write-Fail 'bun install failed in channel\'; return }
    Write-Ok 'Channel dependencies installed'

    $channelPath = Join-Path $ScriptDir 'channel\server.ts'
    $mcpJson = Join-Path (Split-Path $ScriptDir -Parent) '.mcp.json'
    if (Test-Path -LiteralPath $mcpJson) {
        if (Select-String -LiteralPath $mcpJson -Pattern 'visionclaude' -Quiet) {
            Write-Ok 'VisionClaude already configured in .mcp.json'
        } else {
            Write-Warn ".mcp.json exists but doesn't have visionclaude - add it manually:"
            $entry = @{ command = 'bun'; args = @('run', $channelPath) } | ConvertTo-Json -Compress
            Write-Dim "`"visionclaude`": $entry"
        }
    } else {
        # ConvertTo-Json escapes the backslashes in the Windows path.
        $config = @{ mcpServers = @{ visionclaude = @{ command = 'bun'; args = @('run', $channelPath) } } }
        Write-Utf8File $mcpJson (($config | ConvertTo-Json -Depth 5) + "`n")
        Write-Ok 'Created .mcp.json with VisionClaude channel'
    }

    Write-Host ''
    Write-Host '  How to connect your phone:' -ForegroundColor White
    Write-Dim '1. Start Claude Code with the channel:'
    Write-Dim '   claude --dangerously-load-development-channels "server:visionclaude"'
    Write-Dim '2. Dashboard opens at http://localhost:18790 (token + copy buttons)'
    Write-Dim "3. In the iOS app -> Settings: Host = $(Get-ComputerAddress), Port = 18790, Channel Token = from dashboard"
    Write-Dim '4. Tap Connect -> green status = ready!'
    Write-Dim 'Windows Firewall may ask to allow bun on private networks: allow it.'
    Write-Dim 'Sending setup info by iMessage from the dashboard needs a Mac; copy it by hand here.'
}

# =======================================================================
# Quick-start script for Gateway Mode (start.ps1, like start.sh)
# =======================================================================
function New-StartScript {
    $start = @'
$ErrorActionPreference = 'Stop'
Write-Host ''
Write-Host '  > Starting VisionClaude Gateway...' -ForegroundColor DarkYellow
Set-Location (Join-Path $PSScriptRoot 'server')
if (-not (Test-Path 'node_modules')) { Write-Host '  Installing dependencies...'; npm install --silent }
if (-not (Test-Path 'dist')) {
    Write-Host '  Building...'
    npx tsc
    if ($LASTEXITCODE -ne 0) { Write-Host '  Build failed: run npx tsc in server\ to see why.' -ForegroundColor Red; exit 1 }
}
npm start
'@
    Write-Utf8File (Join-Path $ScriptDir 'start.ps1') $start
}

# =======================================================================
# STEP 7: Final Summary
# =======================================================================
function Show-Summary {
    Write-Step 'Step 7/7 - Setup Complete!'
    $address = Get-ComputerAddress
    $root = Split-Path $ScriptDir -Parent
    $mcpJson = Join-Path $root '.mcp.json'

    Write-Host '  VisionClaude is ready to go!' -ForegroundColor Green
    Write-Host ''
    Write-Host '  CHANNEL MODE (Recommended)' -ForegroundColor DarkYellow
    Write-Dim '1. Start the channel:'
    Write-Dim '   claude --dangerously-load-development-channels "server:visionclaude"'
    Write-Dim '2. Dashboard opens automatically at http://localhost:18790'
    Write-Dim "3. Copy the token from the dashboard; host for the phone: $address"
    Write-Host ''
    Write-Host '  GATEWAY MODE (Standalone alternative)' -ForegroundColor DarkYellow
    Write-Dim "cd `"$ScriptDir\server`"; npm start"
    $start = Join-Path $ScriptDir 'start.ps1'
    if (Test-Path -LiteralPath $start) { Write-Dim "Or: powershell -ExecutionPolicy Bypass -File `"$start`"" } # Channel Mode doesn't write it
    Write-Dim "Health: http://${address}:18790/health"
    Write-Host ''

    if ((Test-Command 'claude') -and (Test-Path -LiteralPath $mcpJson) -and (Select-String -LiteralPath $mcpJson -Pattern 'visionclaude' -Quiet)) {
        if (Confirm-Step 'Launch Channel Mode now? (opens dashboard + Claude Code)') {
            Set-Location $root
            & claude --dangerously-load-development-channels 'server:visionclaude'
            exit $LASTEXITCODE
        }
    }
    if (Test-Path -LiteralPath (Join-Path $ScriptDir 'server\dist\index.js')) {
        if (Confirm-Step 'Launch Gateway Mode now?') {
            Set-Location (Join-Path $ScriptDir 'server')
            & npm start
            exit $LASTEXITCODE
        }
    }

    Write-Dim 'You can start VisionClaude anytime with:'
    if (Test-Command 'claude') {
        Write-Dim "cd `"$root`"; claude --dangerously-load-development-channels `"server:visionclaude`""
    } else {
        Write-Dim "cd `"$ScriptDir\server`"; npm start"
    }
}

# =======================================================================
# Main
# =======================================================================
if ($OllamaOnly) {
    Set-Ollama
    exit 0
}

Clear-Host
Show-Logo
Show-Welcome

if (-not (Confirm-Step 'Ready to begin setup?')) {
    Write-Dim 'Setup cancelled. Run again when ready.'
    exit 0
}

Test-Dependencies

Write-Host ''
Write-Host '  Choose your connection mode:' -ForegroundColor White
Write-Dim 'Channel Mode (Recommended): connects directly to Claude Code on this PC'
Write-Dim 'Gateway Mode (Standalone): uses the Claude API directly with your own key'
Write-Host ''

if (Confirm-Step 'Use Channel Mode? (Recommended - connects to Claude Code)') {
    Set-ElevenLabs
    Set-Ollama
    Show-IosSteps
    Set-ChannelMode
} else {
    Write-Dim 'Using Gateway Mode - will need your Anthropic API key.'
    Set-ApiKey
    Set-ElevenLabs
    Set-Ollama
    Build-Gateway
    Show-IosSteps
    New-StartScript
}

Show-Summary
