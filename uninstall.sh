#!/bin/zsh
# Removes Voice Typing: the app, its settings, its logs, its saved history,
# the API key it stored in your Keychain, and its permission entries.
# If you turned on "Open at Login", turn it off in Settings first
# (or remove it in System Settings > General > Login Items).
set -uo pipefail

BUNDLE_ID="io.github.wakeupjeff-ai.voice-typing"

pkill -x VoiceTyping 2>/dev/null
for dir in "${INSTALL_DIR:-$HOME/Applications}" "$HOME/Applications" "/Applications"; do
  if [[ -d "$dir/Voice Typing.app" ]]; then
    rm -rf "$dir/Voice Typing.app" && echo "Removed: $dir/Voice Typing.app"
  fi
done

defaults delete "$BUNDLE_ID" 2>/dev/null && echo "Removed settings"
security delete-generic-password -s "$BUNDLE_ID" -a openai-api-key >/dev/null 2>&1 \
  && echo "Removed the API key from your Keychain (the key itself still exists in your OpenAI account)"
rm -rf "$HOME/Library/Logs/VoiceTyping" "$HOME/Library/Application Support/VoiceTyping"
rm -rf "${TMPDIR:-/tmp}/VoiceTyping"
tccutil reset Microphone "$BUNDLE_ID" >/dev/null 2>&1
tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1
echo "Done."
