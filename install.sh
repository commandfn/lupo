#!/bin/sh
# Installs the Lupo desktop app on macOS or Linux:
#   curl -fsSL https://raw.githubusercontent.com/commandfn/lupo/main/install.sh | sh
# Running it again updates Lupo. LUPO_DIR overrides where it goes.
# LUPO_ARCHIVE installs a local .tar.gz instead of downloading one.
set -eu

repo="commandfn/lupo"
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) asset=lupo-macos-arm64 ;;
  Darwin-x86_64) asset=lupo-macos-x64 ;;
  Linux-x86_64 | Linux-amd64) asset=lupo-linux-x64 ;;
  Linux-aarch64 | Linux-arm64) asset=lupo-linux-arm64 ;;
  *)
    echo "lupo: no build for $(uname -s) $(uname -m) yet" >&2
    exit 1
    ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [ -n "${LUPO_ARCHIVE:-}" ]; then
  cp "$LUPO_ARCHIVE" "$tmp/lupo.tar.gz" # a local build, for testing this script
else
  echo "downloading $asset"
  curl -fL --progress-bar "https://github.com/$repo/releases/latest/download/$asset.tar.gz" -o "$tmp/lupo.tar.gz"
fi
tar -xzf "$tmp/lupo.tar.gz" -C "$tmp"

if [ "$(uname -s)" = Darwin ]; then
  dest="${LUPO_DIR:-/Applications}"
  [ -w "$dest" ] || dest="$HOME/Applications"
  mkdir -p "$dest"
  rm -rf "$dest/Lupo.app"
  mv "$tmp/Lupo.app" "$dest/Lupo.app"
  echo "installed $dest/Lupo.app"
  echo "open it from Launchpad or Spotlight, or run: open \"$dest/Lupo.app\""
else
  dest="${LUPO_DIR:-$HOME/.local/bin}"
  mkdir -p "$dest"
  install -m 755 "$tmp/lupo" "$dest/lupo"
  icons="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps"
  mkdir -p "$icons"
  cp "$tmp/icon-256.png" "$icons/lupo.png"
  apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  mkdir -p "$apps"
  cat > "$apps/lupo.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Lupo
Comment=Download videos and audio
Exec=$dest/lupo
Icon=lupo
Terminal=false
Categories=AudioVideo;Network;
EOF
  echo "installed $dest/lupo (and Lupo in your app menu)"
  case ":$PATH:" in
    *":$dest:"*) ;;
    *) echo "$dest isn't on your PATH; start Lupo from the app menu or run $dest/lupo" ;;
  esac
fi
