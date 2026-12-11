#!/bin/zsh
# Builds Voice Typing on this Mac, installs it and starts it.
#
#   ./install.sh                      install to ~/Applications
#   INSTALL_DIR=/Applications ./install.sh
#   NO_LAUNCH=1 ./install.sh          install without starting it
set -euo pipefail
cd "${0:A:h}"

INSTALL_DIR="${INSTALL_DIR:-$HOME/Applications}"
TARGET="$INSTALL_DIR/Voice Typing.app"
UPDATING=0
[[ -d "$TARGET" ]] && UPDATING=1

./build.sh

# Quit a running copy before replacing it.
pkill -x VoiceTyping 2>/dev/null || true
mkdir -p "$INSTALL_DIR"
rm -rf "$TARGET"
ditto "build/Voice Typing.app" "$TARGET"
echo "Installed: $TARGET"

if [[ "$UPDATING" == "1" ]]; then
  echo
  echo "You replaced an earlier build. macOS ties Microphone and Accessibility"
  echo "permission to the exact build, so the shortcut may stop working until you"
  echo "grant them again. See \"更新以后快捷键没反应\" in README.md."
fi

if [[ "${NO_LAUNCH:-0}" != "1" ]]; then
  open "$TARGET"
  echo
  echo "Started. A Settings window opens with three things to do:"
  echo "  1. add your OpenAI API key   2. allow Microphone   3. allow Accessibility"
  echo "Then hold Option + Space in any text field and speak."
fi
