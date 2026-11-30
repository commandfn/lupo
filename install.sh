#!/bin/sh
# Installs the Lupo desktop app on macOS or Linux:
#   curl -fsSL https://raw.githubusercontent.com/commandfn/lupo/main/install.sh | sh
# Running it again updates Lupo. LUPO_DIR overrides where it goes, NO_COLOR turns colour off.
# LUPO_ARCHIVE installs a local .tar.gz instead of downloading one.
set -eu

repo="commandfn/lupo"

# Colour and animation only on a real terminal, so logs stay plain
fancy=0 bold='' dim='' red='' green='' accent='' reset=''
if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ]; then
  fancy=1
  if [ -z "${NO_COLOR:-}" ]; then
    esc=$(printf '\033')
    bold="${esc}[1m" dim="${esc}[2m" red="${esc}[31m" green="${esc}[32m" accent="${esc}[38;5;208m" reset="${esc}[0m"
  fi
fi

tmp=$(mktemp -d)
job=''
cleanup() {
  [ -z "$job" ] || kill "$job" 2>/dev/null || true
  [ "$fancy" = 0 ] || printf '\033[?25h' # show the cursor again
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

banner() {
  printf '\n'
  while IFS= read -r line; do
    printf '  %s%s%s\n' "$accent" "$line" "$reset"
    [ "$fancy" = 0 ] || sleep 0.05
  done <<'ART'
╷  ╷ ╷╭─╮╭─╮   ╷╭╮╷╭─╮╶┬╴╭─╮╷  ╷  ╭─╴╭─╮
│  │ │├─╯│ │   ││╰┤╰─╮ │ ├─┤│  │  ├╴ ├┬╯
╰─╴╰─╯╵  ╰─╯   ╵╵ ╵╰─╯ ╵ ╵ ╵╰─╴╰─╴╰─╴╵╰╴
ART
  printf '\n'
  [ "$fancy" = 0 ] || printf '\033[?25l' # hide the cursor while animating
}

clear_line() { [ "$fancy" = 0 ] || printf '\r\033[K'; }
ok() {
  clear_line
  printf '  %s✓%s %-10s %s%s%s\n' "$green" "$reset" "$1" "$dim" "$2" "$reset"
}
die() {
  clear_line
  printf '  %s✗ %s%s\n' "$red" "$1" "$reset" >&2
  [ ! -s "$tmp/log" ] || sed 's/^/    /' "$tmp/log" >&2
  printf '\n' >&2
  exit 1
}

# step <label> <detail> <command...>: spinner while it runs, then a tick or the error
step() {
  label=$1 detail=$2
  shift 2
  "$@" >"$tmp/log" 2>&1 &
  job=$!
  if [ "$fancy" = 1 ]; then
    while kill -0 "$job" 2>/dev/null; do
      for frame in ⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏; do
        printf '\r  %s%s%s %-10s %s%s%s\033[K' "$accent" "$frame" "$reset" "$label" "$dim" "$detail" "$reset"
        sleep 0.08
        kill -0 "$job" 2>/dev/null || break
      done
    done
  fi
  wait "$job" || die "$label failed"
  job=''
  ok "$label" "$detail"
}

mb() { awk -v b="$1" 'BEGIN { printf "%.1f MB", b / 1048576 }'; }

# download <url> <file>: a progress bar drawn from the size of the file so far
download() {
  total=0
  if [ "$fancy" = 1 ]; then
    total=$(curl -fsSIL "$1" 2>/dev/null | tr -d '\r' | awk 'tolower($1) == "content-length:" { n = $2 } END { print n + 0 }')
  fi
  curl -fsSL "$1" -o "$2" 2>"$tmp/log" &
  job=$!
  if [ "$fancy" = 1 ] && [ "$total" -gt 0 ]; then
    while kill -0 "$job" 2>/dev/null; do
      have=0
      [ ! -f "$2" ] || have=$(($(wc -c <"$2")))
      bar=$(awk -v h="$have" -v t="$total" 'BEGIN {
        p = h / t; if (p > 1) p = 1
        for (i = 0; i < 24; i++) s = s (i < int(p * 24) ? "━" : "─")
        printf "%s %3d%%", s, p * 100 }')
      printf '\r  %s↓%s %-10s %s %s%s%s\033[K' "$accent" "$reset" download "$bar" "$dim" "$(mb "$total")" "$reset"
      sleep 0.1
    done
  fi
  wait "$job" || die "download failed: $1"
  job=''
  ok download "$(mb $(($(wc -c <"$2"))))"
}

banner

case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) asset=lupo-macos-arm64 system="macOS, Apple chip" ;;
  Darwin-x86_64) asset=lupo-macos-x64 system="macOS, Intel" ;;
  Linux-x86_64 | Linux-amd64) asset=lupo-linux-x64 system="Linux, x64" ;;
  Linux-aarch64 | Linux-arm64) asset=lupo-linux-arm64 system="Linux, ARM64" ;;
  *) die "no build for $(uname -s) $(uname -m) yet" ;;
esac
ok system "$system"

if [ -n "${LUPO_ARCHIVE:-}" ]; then
  step copy "local archive" cp "$LUPO_ARCHIVE" "$tmp/lupo.tar.gz" # a local build, for testing this script
else
  download "https://github.com/$repo/releases/latest/download/$asset.tar.gz" "$tmp/lupo.tar.gz"
fi
step unpack "$asset" tar -xzf "$tmp/lupo.tar.gz" -C "$tmp"

install_mac() {
  mkdir -p "$dest"
  rm -rf "$dest/Lupo.app"
  mv "$tmp/Lupo.app" "$dest/Lupo.app"
}

install_linux() {
  mkdir -p "$dest"
  install -m 755 "$tmp/lupo" "$dest/lupo"
  data="${XDG_DATA_HOME:-$HOME/.local/share}"
  mkdir -p "$data/icons/hicolor/256x256/apps" "$data/applications"
  cp "$tmp/icon-256.png" "$data/icons/hicolor/256x256/apps/lupo.png"
  cat >"$data/applications/lupo.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Lupo
Comment=Download videos and audio
Exec=$dest/lupo
Icon=lupo
Terminal=false
Categories=AudioVideo;Network;
EOF
}

if [ "$(uname -s)" = Darwin ]; then
  dest="${LUPO_DIR:-/Applications}"
  [ -w "$dest" ] || dest="$HOME/Applications"
  step install "$dest/Lupo.app" install_mac
  launch="open \"$dest/Lupo.app\""
  hint="or find Lupo in Spotlight and Launchpad"
else
  dest="${LUPO_DIR:-$HOME/.local/bin}"
  step install "$dest/lupo" install_linux
  launch="$dest/lupo"
  hint="or find Lupo in your app menu"
fi

printf '\n  %sLupo is ready.%s\n\n  %s%s%s\n  %s%s%s\n  %srun this installer again to update%s\n\n' \
  "$bold" "$reset" "$accent" "$launch" "$reset" "$dim" "$hint" "$reset" "$dim" "$reset"
