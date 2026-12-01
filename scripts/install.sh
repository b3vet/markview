#!/usr/bin/env bash
# Installs MarkView.app into ~/Applications and the `mdv` command into ~/.local/bin.
#   scripts/install.sh            # build + install
#   scripts/install.sh --default  # also make MarkView the default app for .md files
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build.sh

DEST="$HOME/Applications/MarkView.app"
mkdir -p "$HOME/Applications"
osascript -e 'tell application id "dev.berke.markview" to quit' >/dev/null 2>&1 || true
rm -rf "$DEST"
cp -R build/MarkView.app "$DEST"

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -f "$DEST"

# Register the Quick Look extension and refresh Quick Look's cache.
# (Replacing the bundle can drop the registration, so retry until it sticks.)
for _ in 1 2 3 4 5; do
  sleep 1
  pluginkit -a "$DEST/Contents/PlugIns/MarkViewQL.appex" || true
  pluginkit -m -i dev.berke.markview.quicklook | grep -q markview && break
done
pluginkit -e use -i dev.berke.markview.quicklook || true
pluginkit -m -i dev.berke.markview.quicklook | grep -q markview \
  && echo "Quick Look extension registered" || echo "WARNING: Quick Look extension not registered"
qlmanage -r >/dev/null 2>&1 || true
qlmanage -r cache >/dev/null 2>&1 || true

# Developer convenience: `mdv` from this checkout (the app also offers to install
# its bundled copy at /usr/local/bin/mdv for everyone else).
mkdir -p "$HOME/.local/bin"
ln -sf "$PWD/bin/mdv" "$HOME/.local/bin/mdv"
chmod +x bin/mdv

echo "Installed $DEST"
echo "Installed command: $HOME/.local/bin/mdv"

if [[ "${1:-}" == "--default" ]]; then
  "$DEST/Contents/MacOS/MarkView" --register-default
fi
