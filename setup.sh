#!/bin/bash
# The installer is ClaudeVision/setup.sh. This only starts it, so that ./setup.sh
# works from the top folder too.
exec bash "$(dirname "$0")/ClaudeVision/setup.sh" "$@"
