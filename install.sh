#!/bin/bash
# Builds dictate, installs it to ~/Applications and starts it at login.
set -euo pipefail
cd "$(dirname "$0")"

label=com.dunckr.dictate
app="$HOME/Applications/dictate.app"
agent="$HOME/Library/LaunchAgents/$label.plist"

swift build -c release
mkdir -p "$app/Contents/MacOS"
cp .build/release/dictate "$app/Contents/MacOS/dictate"
cp Info.plist "$app/Contents/Info.plist"

# A real identity keeps the Accessibility and Microphone grants across rebuilds;
# an ad-hoc signature changes every build and macOS asks again.
identity=$(security find-identity -p codesigning -v | awk -F'"' '/Apple Development/ { print $2; exit }')
codesign --force --sign "${identity:--}" --identifier "$label" "$app"

# Settings live in this repo; the app reads them from ~/.config/dictate.
config="$HOME/.config/dictate/config.json"
mkdir -p "$(dirname "$config")"
if [[ -e "$config" && ! -L "$config" ]]; then mv "$config" "$config.backup.$(date +%s)"; fi
ln -sfn "$PWD/config.json" "$config"

mkdir -p "$(dirname "$agent")"
cat > "$agent" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>$app/Contents/MacOS/dictate</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/dictate.log</string>
</dict>
</plist>
PLIST

domain="gui/$(id -u)"
launchctl bootout "$domain/$label" 2>/dev/null || true
# bootout returns before the job is gone; bootstrap fails until it is.
for _ in $(seq 50); do
  launchctl print "$domain/$label" >/dev/null 2>&1 || break
  sleep 0.1
done
launchctl bootstrap "$domain" "$agent"
echo "dictate installed; grant Microphone and Accessibility when asked"
