# Installs the Codex CLI or the Gemini CLI for VisionClaude's subscription CLI
# Brains (ticket #28), then opens its sign-in. The sign-in itself is yours: the
# script never sees or stores a password or key.
#
#   .\scripts\setup-cli-brain.ps1 codex    # ChatGPT plan
#   .\scripts\setup-cli-brain.ps1 gemini   # Google AI plan
param([Parameter(Mandatory = $true)][ValidateSet("codex", "gemini")][string]$Cli)
$ErrorActionPreference = "Stop"

$npmPkg = if ($Cli -eq "codex") { "@openai/codex" } else { "@google/gemini-cli" }

if (Get-Command $Cli -ErrorAction SilentlyContinue) {
  Write-Host "$Cli is already installed: $((Get-Command $Cli).Source)"
} elseif (Get-Command npm -ErrorAction SilentlyContinue) {
  Write-Host "Installing $npmPkg with npm..."
  npm install -g $npmPkg
  if ($LASTEXITCODE -ne 0) { throw "npm install failed" }
} else {
  throw "Install Node.js (for npm) first, then run this again: https://nodejs.org"
}

if ($Cli -eq "codex") {
  codex login status *> $null
  if ($LASTEXITCODE -eq 0) {
    Write-Host "Codex is already signed in."
  } else {
    Write-Host "Opening the Codex sign-in: choose 'Sign in with ChatGPT' in your browser."
    codex login
  }
  $brain = "codex"
} else {
  Write-Host "Starting Gemini CLI: choose 'Sign in with Google', finish in your browser, then type /quit."
  gemini
  $brain = "gemini-cli"
}

Write-Host ""
Write-Host "Done. In ClaudeVision\server\.env set BRAIN=$brain (or add it to BRAIN_CHOICES), then restart the gateway."
