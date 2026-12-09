#!/usr/bin/env bash
# Installs the Codex CLI or the Gemini CLI for VisionClaude's subscription CLI
# Brains (ticket #28), then opens its sign-in. The sign-in itself is yours: the
# script never sees or stores a password or key.
#
#   ./scripts/setup-cli-brain.sh codex    # ChatGPT plan
#   ./scripts/setup-cli-brain.sh gemini   # Google AI plan
set -euo pipefail

which_cli="${1:-}"
case "$which_cli" in
  codex)  exe=codex;  npm_pkg=@openai/codex;     brew_args=(install --cask codex) ;;
  gemini) exe=gemini; npm_pkg=@google/gemini-cli; brew_args=(install gemini-cli) ;;
  *) echo "usage: $0 codex|gemini" >&2; exit 2 ;;
esac

if command -v "$exe" >/dev/null 2>&1; then
  echo "$exe is already installed: $(command -v "$exe")"
elif command -v npm >/dev/null 2>&1; then
  echo "Installing $npm_pkg with npm..."
  npm install -g "$npm_pkg"
elif command -v brew >/dev/null 2>&1; then
  echo "Installing $exe with Homebrew..."
  brew "${brew_args[@]}"
else
  echo "Install Node.js (for npm) or Homebrew first, then run this again." >&2
  exit 1
fi

if [ "$which_cli" = codex ]; then
  if codex login status >/dev/null 2>&1; then
    echo "Codex is already signed in."
  else
    echo "Opening the Codex sign-in: choose 'Sign in with ChatGPT' in your browser."
    codex login
  fi
  brain=codex
else
  echo "Starting Gemini CLI: choose 'Sign in with Google', finish in your browser, then type /quit."
  gemini
  brain=gemini-cli
fi

echo
echo "Done. In ClaudeVision/server/.env set BRAIN=$brain (or add it to BRAIN_CHOICES), then restart the gateway."
