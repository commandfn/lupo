#!/bin/sh
# Removes the Lupo desktop app from macOS or Linux, with everything it left behind:
#   curl -fsSL https://raw.githubusercontent.com/commandfn/lupo/main/uninstall.sh | sh
# Downloaded videos and music are never touched. NO_COLOR turns colour off.
# LUPO_APPLICATIONS replaces /Applications, for testing this script.
set -eu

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
  # Start on a clean screen. Earlier output stays in the scrollback.
  [ "$fancy" = 0 ] || printf '\033[2J\033[H'
  printf '\n'
  while IFS= read -r line; do
    printf '  %s%s%s\n' "$accent" "$line" "$reset"
    [ "$fancy" = 0 ] || sleep 0.05
  done <<'ART'
╷  ╷ ╷╭─╮╭─╮   ╷ ╷╭╮╷╷╭╮╷╭─╮╶┬╴╭─╮╷  ╷  ╭─╴╭─╮
│  │ │├─╯│ │   │ ││╰┤││╰┤╰─╮ │ ├─┤│  │  ├╴ ├┬╯
╰─╴╰─╯╵  ╰─╯   ╰─╯╵ ╵╵╵ ╵╰─╯ ╵ ╵ ╵╰─╴╰─╴╰─╴╵╰╴
ART
  printf '\n  %suninstaller by Nam Nguyen%s\n\n' "$dim" "$reset"
  [ "$fancy" = 0 ] || printf '\033[?25l' # hide the cursor while animating
}

# Shown at the end, eyes closed, saying goodbye
dog() {
  printf '\n'
  while IFS= read -r line; do
    printf '  %s%s%s\n' "$bold" "$line" "$reset"
    [ "$fancy" = 0 ] || sleep 0.03
  done <<'DOG'
        ╭────────────────────────────────╮
        │  goodbye! sorry to see you go  │
        ╰────────────┬───────────────────╯
                     │
              /\___________/\
             /  \         /  \
            / /\ \_______/ /\ \
              |   -     -   |
              |      ▼      |
               \    \_/    /
           ____(")_______(")____
DOG
}

# gone <path...>: delete what exists, adding its size (KB) and a count to the stage's tally
gone() {
  for path in "$@"; do
    [ -e "$path" ] || [ -L "$path" ] || continue
    kb=$(du -sk "$path" 2>/dev/null | awk '{ print $1 }')
    rm -rf "$path"
    echo "${kb:-0}" >>"$tmp/kb"
    echo "$path" >>"$tmp/removed"
  done
}

# stage <n> <label> <function>: a spinner while it runs, then ✓ and what it did
total_stages=4
stage() {
  : >"$tmp/removed"
  : >"$tmp/note"
  label="[$1/$total_stages] $2"
  "$3" >"$tmp/log" 2>&1 &
  job=$!
  tick=0
  while [ "$fancy" = 1 ] && kill -0 "$job" 2>/dev/null; do
    case $tick in 0) spin='|' ;; 1) spin='/' ;; 2) spin='-' ;; *) spin='\' ;; esac
    tick=$(((tick + 1) % 4))
    printf '\r  %s%s%s %s\033[K' "$accent" "$spin" "$reset" "$label"
    sleep 0.08
  done
  if wait "$job"; then mark="${green}✓${reset}"; else mark="${red}✗${reset}"; fi
  job=''
  count=$(wc -l <"$tmp/removed" | tr -d ' ')
  if [ -s "$tmp/note" ]; then
    status=$(cat "$tmp/note")
  elif [ "$count" -gt 0 ]; then
    status="removed $count"
  else
    status="nothing there"
  fi
  [ "$fancy" = 0 ] || printf '\r\033[K'
  printf '  %s %s  %s%s%s\n' "$mark" "$label" "$dim" "$status" "$reset"
  sed 's/^/      /' "$tmp/removed" | sed "s|$HOME|~|" | while IFS= read -r line; do printf '%s%s%s\n' "$dim" "$line" "$reset"; done
}

os=$(uname -s)
bundle=io.github.commandfn.lupo
: >"$tmp/kb"

close_lupo() {
  # Lupo, and any download it left running from its own folder
  found=0
  for pattern in "Lupo.app/Contents/MacOS/lupo" "Application Support/Lupo/tools" "/.config/lupo/tools"; do
    if pkill -f "$pattern" 2>/dev/null; then found=1; fi
  done
  if [ "$os" = Linux ] && pkill -x lupo 2>/dev/null; then found=1; fi
  if [ "$found" = 1 ]; then sleep 1; echo "closed" >"$tmp/note"; else echo "wasn't running" >"$tmp/note"; fi
}

remove_app_mac() {
  lsreg=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  # Every copy macOS knows of (Spotlight), plus the places the installer uses
  {
    mdfind "kMDItemCFBundleIdentifier == '$bundle'" 2>/dev/null || true
    printf '%s\n' "${LUPO_APPLICATIONS:-/Applications}/Lupo.app" "$HOME/Applications/Lupo.app" "${LUPO_DIR:-/nonexistent}/Lupo.app"
  } | sort -u | while IFS= read -r app; do
    case $app in /Volumes/*) continue ;; esac # an open .dmg, which is read-only
    [ -d "$app" ] || continue
    [ ! -x "$lsreg" ] || "$lsreg" -u "$app" 2>/dev/null || true # forget it in "Open With"
    gone "$app" "$(dirname "$app")/.lupo-update"
  done
  # A Lupo kept in the Dock would turn into a question mark: take it out
  dock="$HOME/Library/Preferences/com.apple.dock.plist"
  if [ -f "$dock" ]; then
    i=0 unpinned=0
    while /usr/libexec/PlistBuddy -c "Print :persistent-apps:${i}" "$dock" >/dev/null 2>&1; do
      if [ "$(/usr/libexec/PlistBuddy -c "Print :persistent-apps:${i}:tile-data:bundle-identifier" "$dock" 2>/dev/null)" = "$bundle" ]; then
        /usr/libexec/PlistBuddy -c "Delete :persistent-apps:${i}" "$dock" && unpinned=1 && echo "Lupo in the Dock" >>"$tmp/removed"
      else
        i=$((i + 1))
      fi
    done
    [ "$unpinned" = 0 ] || killall Dock 2>/dev/null || true
  fi
}

remove_app_linux() {
  [ ! -s "$tmp/package" ] || cat "$tmp/package" >>"$tmp/removed"
  gone "$HOME/.local/bin/lupo" "$HOME/.local/bin/.lupo-update"
  [ -z "${LUPO_DIR:-}" ] || gone "$LUPO_DIR/lupo" "$LUPO_DIR/.lupo-update"
  # AppImages kept in the usual places
  for where in "$HOME" "$HOME/Applications" "$HOME/Downloads" "$HOME/Desktop" "$HOME/.local/bin"; do
    for image in "$where"/lupo-linux-*.AppImage; do gone "$image"; done
  done
}

remove_package_linux() {
  # The .deb or .rpm, through the package manager (asks for your password)
  if command -v dpkg >/dev/null 2>&1 && dpkg -s lupo >/dev/null 2>&1; then
    printf '  %sthe lupo package needs your password to remove%s\n' "$dim" "$reset"
    sudo dpkg --purge lupo >/dev/null && echo "/usr/bin/lupo (deb package)" >>"$tmp/package"
  elif command -v rpm >/dev/null 2>&1 && rpm -q lupo >/dev/null 2>&1; then
    printf '  %sthe lupo package needs your password to remove%s\n' "$dim" "$reset"
    sudo rpm -e lupo >/dev/null && echo "/usr/bin/lupo (rpm package)" >>"$tmp/package"
  fi
}

remove_data() {
  if [ "$os" = Darwin ]; then
    gone "$HOME/Library/Application Support/Lupo"
  else
    gone "$HOME/.config/lupo"
  fi
}

remove_traces() {
  # The installer files downloaded from the release page
  for where in "$HOME/Downloads" "$HOME/Desktop"; do
    for file in "$where"/lupo-macos-*.dmg "$where"/lupo-macos-*.tar.gz "$where"/lupo-linux-*.deb \
      "$where"/lupo-linux-*.rpm "$where"/lupo-linux-*.tar.gz; do gone "$file"; done
  done
  tmpdir=${TMPDIR:-/tmp}
  gone "${tmpdir%/}/lupo-thumbs" /tmp/lupo-thumbs
  if [ "$os" = Darwin ]; then
    gone "$HOME/Library/Caches/$bundle" "$HOME/Library/HTTPStorages/$bundle" "$HOME/Library/WebKit/$bundle" \
      "$HOME/Library/Saved Application State/$bundle.savedState" "$HOME/Library/Preferences/$bundle.plist"
    defaults delete "$bundle" >/dev/null 2>&1 || true # also clears the preferences cache
  else
    data="${XDG_DATA_HOME:-$HOME/.local/share}"
    gone "$data/applications/lupo.desktop" "$data/icons/hicolor/256x256/apps/lupo.png" "$HOME/.cache/lupo"
    # Menu entries made for AppImages by AppImageLauncher or appimaged
    for entry in "$data"/applications/appimagekit*lupo*.desktop "$data"/applications/appimagekit*Lupo*.desktop; do gone "$entry"; done
    command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$data/applications" 2>/dev/null || true
    command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q "$data/icons/hicolor" 2>/dev/null || true
  fi
}

banner
case $os in
  Darwin)
    stage 1 "closing Lupo" close_lupo
    stage 2 "removing the app" remove_app_mac
    ;;
  Linux)
    stage 1 "closing Lupo" close_lupo
    # Not in the background: sudo needs the terminal for the password
    remove_package_linux
    stage 2 "removing the app" remove_app_linux
    ;;
  *)
    printf '  %s✗ Lupo has no uninstaller for %s%s\n\n' "$red" "$os" "$reset" >&2
    exit 1
    ;;
esac
stage 3 "removing dependencies and settings" remove_data
stage 4 "clearing installers, caches, shortcuts and system records" remove_traces

freed=$(awk '{ s += $1 } END { if (s < 1024) printf "%d KB", s; else printf "%.1f MB", s / 1024 }' "$tmp/kb")
dog
printf '\n  %sLupo is gone.%s %sFreed %s. Your downloaded videos and music were not touched.%s\n\n' "$bold" "$reset" "$dim" "$freed" "$reset"
