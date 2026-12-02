#!/bin/sh
# Removes the Lupo desktop app from macOS or Linux, with everything it left behind:
#   curl -fsSL https://raw.githubusercontent.com/marcusccp/lupo/main/uninstall.sh | sh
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
job='' old_tty=''
cleanup() {
  if [ -n "$job" ]; then
    pkill -P "$job" 2>/dev/null || true
    kill "$job" 2>/dev/null || true
    wait "$job" 2>/dev/null || true
  fi
  if [ -n "$old_tty" ]; then
    printf '\r\033[K\n'
    stty "$old_tty" </dev/tty 2>/dev/null || true
  fi
  [ "$fancy" = 0 ] || printf '\033[?2026l\033[?25h' # show the cursor again
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

has_nerd_font() {
  [ "$fancy" = 1 ] || return 1
  case "${LUPO_NERD_FONT:-}" in
    0 | [Ff][Aa][Ll][Ss][Ee] | [Nn][Oo]) return 1 ;;
    1 | [Tt][Rr][Uu][Ee] | [Yy][Ee][Ss]) return 0 ;;
  esac
  [ -z "${GHOSTTY_RESOURCES_DIR:-}" ] && [ -z "${WEZTERM_EXECUTABLE:-}" ] || return 0
  case "${TERM_PROGRAM:-}" in
    ghostty | WezTerm) return 0 ;;
    Apple_Terminal) return 1 ;;
  esac
  if [ "$(uname -s)" = Linux ]; then
    if command -v fc-list >/dev/null 2>&1 && fc-list : family 2>/dev/null | grep -iqE 'nerd|symbols nerd'; then
      return 0
    fi
    [ -n "$(find "$HOME/.local/share/fonts" "$HOME/.fonts" /usr/share/fonts /usr/local/share/fonts -iname '*nerd*' -print -quit 2>/dev/null || true)" ] && return 0
    return 1
  fi
  ls "$HOME/Library/Fonts" /Library/Fonts 2>/dev/null | grep -iqE 'nerd|NF-' && return 0
  return 1
}

ico_prompt='>' ico_ok='✓'
if has_nerd_font; then
  ico_prompt=$(printf '\357\201\224')
  ico_ok=$(printf '\357\200\214')
fi

banner() {
  if [ -n "${LUPO_FROM_LAUNCHER:-}" ] && [ "$fancy" = 1 ]; then
    printf '\033[2J\033[3J\033[H\033[?25l\n'
    return 0
  fi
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
  [ "$fancy" = 0 ] || { printf '\033[?25l'; sleep 1.1; printf '\033[2J\033[3J\033[H\n'; }
}

# Classic VT100 dogs.vt animation once everything is removed
vt_dog_frame() {
  case $1 in
    f0)
      cat <<'EOF'
          __
        _/ o\__,
       /   ____/
      /   /
    _-   /\\   __
 \_/   /---\\-/ o\__
    \ |=  ___  ____/
    | /| /   ||
    ||_||    ||_
 ~~~~~~~~~~~~~~~~~~~~~~~~~
EOF
      ;;
    in)
      cat <<'EOF'
          __
        _/ -\__,
       /   ____/
      /   /
     /   /\\   __
  \_/   /--\\-/ O\__
    |  /  ___  ____/
    | /| /   ||
    ||_||    ||_
 ~~~~~~~~~~~~~~~~~~~~~~~~~
EOF
      ;;
    out)
      cat <<'EOF'
          __
        _/ -\__,
       /   ____/
      /   /
    _-   /\\   __
  _/   /---\\-/ o\__
 /  \ |=  ___  ____/
    | /| /   ||
    ||_||    ||_
 ~~~~~~~~~~~~~~~~~~~~~~~~~
EOF
      ;;
    wag_dn)
      cat <<'EOF'
          __
        _/ .\__,  Arrrgh
       /   ____/    _/
      /   /
     /   /\\   __
   _/   /--\\-/ *\__  Woof.
  / |  /  ___  ____/  _/
    | /| /   ||
    ||_||    ||_
 ~~~~~~~~~~~~~~~~~~~~~~~~~
EOF
      ;;
    *)
      cat <<'EOF'
          __
        _/ .\__,  Arrrgh
       /   ____/    _/
      /   /
     /   /\\   __
  \_/   /--\\-/ *\__  Woof.
    |  /  ___  ____/  _/
    | /| /   ||
    ||_||    ||_
 ~~~~~~~~~~~~~~~~~~~~~~~~~
EOF
      ;;
  esac
}

draw_vt_dog() {
  buf=$(
    printf '\033[?2026h\r\033[13A'
    n=0
    vt_dog_frame "$1" | while IFS= read -r line; do
      n=$((n + 1))
      if [ "$n" -lt 10 ]; then
        printf '  %s%s%s\033[K\n' "$bold" "$line" "$reset"
      else
        printf '  %s%s%s\033[K' "$bold" "$line" "$reset"
      fi
    done
    printf '\r\033[4B\033[?2026l'
  )
  printf '%s' "$buf"
}

vt_key_pressed() {
  [ "$vt_has_tty" = 1 ] || return 1
  [ "$(dd bs=1 count=1 </dev/tty 2>/dev/null | wc -c)" -gt 0 ]
}

vt_step() {
  vt_key_pressed && return 1
  draw_vt_dog "$1"
  sleep "$2"
  vt_key_pressed && return 1
  return 0
}

dog() {
  printf '\n'
  if [ "$fancy" = 0 ]; then
    vt_dog_frame wag_up | while IFS= read -r line; do
      printf '  %s%s%s\n' "$bold" "$line" "$reset"
    done
    printf '\n  %sLupo is gone.%s %sFreed %s. Your downloaded videos and music were not touched.%s\n\n' "$bold" "$reset" "$dim" "$freed" "$reset"
    return 0
  fi

  vt_dog_frame f0 | while IFS= read -r line; do
    printf '  %s%s%s\033[K\n' "$bold" "$line" "$reset"
  done
  printf '\n  %sLupo is gone.%s %sFreed %s. Your downloaded videos and music were not touched.%s\n' "$bold" "$reset" "$dim" "$freed" "$reset"
  printf '\n  %sPress any key or Ctrl+C to exit%s' "$dim" "$reset"

  vt_has_tty=0
  if (: </dev/tty) 2>/dev/null; then
    old_tty=$(stty -g </dev/tty 2>/dev/null || true)
    stty -icanon -echo min 0 time 0 </dev/tty 2>/dev/null || true
    vt_has_tty=1
  fi

  while :; do
    vt_step f0 0.35 || break
    k=0
    while [ "$k" -lt 10 ]; do
      vt_step in 0.14 || break 2
      vt_step out 0.14 || break 2
      k=$((k + 1))
    done
    sleep 0.20
    vt_step wag_up 0.12 || break
    k=0
    while [ "$k" -lt 20 ]; do
      vt_step wag_dn 0.06 || break 2
      vt_step wag_up 0.06 || break 2
      k=$((k + 1))
    done
    [ "$vt_has_tty" = 1 ] || break
  done
  if [ -n "$old_tty" ]; then
    stty "$old_tty" </dev/tty 2>/dev/null || true
    old_tty=''
  fi
  printf '\r\033[K\n'
}

# removable <path>: this user can delete it without a password
removable() {
  [ -w "$(dirname "$1")" ] && [ -z "$(find "$1" ! -user "$(id -u)" 2>/dev/null | head -n 1)" ]
}

# ask_password <what>: let the user type their password, then carry on.
# Fails if they can't or won't (no sudo, wrong password three times, Ctrl+C at the prompt).
root=''
ask_password() {
  [ -z "$root" ] || return 0
  [ -t 0 ] || [ -t 1 ] || [ -t 2 ] || return 1
  command -v sudo >/dev/null 2>&1 && (: </dev/tty) 2>/dev/null || return 1
  if [ "$fancy" = 1 ]; then
    clear_walk
    printf '\033[?25h'
  fi
  printf '  %s%s needs your password%s\n' "$bold" "$1" "$reset"
  ok=1
  sudo -v </dev/tty || ok=0
  [ "$fancy" = 0 ] || printf '\033[?25l'
  [ "$ok" = 1 ] && root='sudo -n'
}

# gone <path...>: delete what exists, adding its size (KB) and a count to the stage's tally
gone() {
  for path in "$@"; do
    [ -e "$path" ] || [ -L "$path" ] || continue
    kb=$(du -sk "$path" 2>/dev/null | awk '{ print $1 }')
    if ! rm -rf "$path" 2>/dev/null && ! { [ -n "$root" ] && $root rm -rf "$path"; }; then
      echo "$path" >>"$tmp/kept"
      continue
    fi
    echo "${kb:-0}" >>"$tmp/kb"
    echo "$path" >>"$tmp/removed"
  done
}

# Walking dog + 40-column bar fixed at the top; completed stages print below it
pct=0 frame=0 walk_acc=0 steps=0 drawn=0 below=0
ground='--_-__-____----_-___-____'
advance() {
  walk_acc=$((walk_acc + $1))
  while [ "$walk_acc" -ge 4 ]; do
    walk_acc=$((walk_acc - 4))
    frame=$(((frame + 1) % 4))
    steps=$((steps + 1))
    c=${ground%?}; ground="${ground#"$c"}${c}"
    c=${ground%?}; ground="${ground#"$c"}${c}"
  done
}

draw() {
  [ "$fancy" = 1 ] || return 0
  case $frame in
    0) t0='                            _   '; t1='        ____                \\  '; legs='          /   \           \  /  ' ;;
    1) t0='                             _  '; t1='        ____                \|  '; legs='           | |             ||   ' ;;
    2) t0='                            _   '; t1='        ____                \\  '; legs='          \  /            /   \ ' ;;
    *) t0='                             _  '; t1='        ____                \|  '; legs='            ||             | |  ' ;;
  esac
  if [ $((steps % 16)) -eq 15 ]; then eye='-'; else eye='e'; fi
  filled=$((pct * 32 / 100)) i=0 done_part='' todo_part=''
  while [ "$i" -lt 32 ]; do
    if [ "$i" -lt "$filled" ]; then done_part="${done_part}█"; else todo_part="${todo_part}░"; fi
    i=$((i + 1))
  done
  move=''
  if [ "$drawn" = 1 ]; then
    up=$((9 + below))
    move=$(printf '\r\033[%dA' "$up")
  fi
  drawn=1
  back=''
  [ "$below" -eq 0 ] || back=$(printf '\r\033[%dB' "$below")
  printf '\033[?2026h%s  %s%s%s\033[K\n  %s%s%s\033[K\n  %s  o____/%s ) )________________\\\\%s\033[K\n  %s   \\____                       )%s\033[K\n  %s          \\___________________/%s\033[K\n  %s%s%s\033[K\n  %s  %s%s\033[K\n\033[K\n  %s%s%s %s%-16s%s%s%20s%s\033[K\n  %s%s%s%s%s%s  %3d%%\033[K%s\033[?2026l' \
    "$move" \
    "$bold" "$t0" "$reset" \
    "$bold" "$t1" "$reset" \
    "$bold" "$eye" "$reset" \
    "$bold" "$reset" \
    "$bold" "$reset" \
    "$bold" "$legs" "$reset" \
    "$dim" "$ground" "$reset" \
    "$bold" "$ico_prompt" "$reset" "$accent" "$1" "$reset" "$dim" "$2" "$reset" \
    "$accent" "$done_part" "$reset" "$dim" "$todo_part" "$reset" "$pct" \
    "$back"
}

clear_walk() {
  [ "$fancy" = 1 ] && [ "$drawn" = 1 ] || return 0
  printf '\n'
  drawn=0
  below=0
}

fill() {
  while [ "$fancy" = 1 ] && [ "$pct" -lt "$1" ]; do
    pct=$((pct + 2))
    [ "$pct" -le "$1" ] || pct=$1
    advance 1
    draw "$2" "$3"
    sleep 0.015
  done
  pct=$1
  draw "$2" "$3"
}

# stage <n> <label> <function>: animate the walking dog at the top, append removed parts below
total_stages=4
messy='' # set when something failed or stayed, so the list stays on screen
found='' # set when there was anything of Lupo to remove
stage() {
  : >"$tmp/removed"
  : >"$tmp/kept"
  : >"$tmp/note"
  label="[$1/$total_stages] $2"
  case $1 in
    1) heading='CLOSING LUPO' ;;
    2) heading='REMOVING APP' ;;
    3) heading='REMOVING DATA' ;;
    *) heading='CLEANING UP' ;;
  esac
  step_tag="$1/$total_stages"
  draw "$heading" "$step_tag"
  "$3" >"$tmp/log" 2>&1 &
  job=$!
  while [ "$fancy" = 1 ] && kill -0 "$job" 2>/dev/null; do
    advance 4
    draw "$heading" "$step_tag"
    sleep 0.08
  done
  if wait "$job"; then mark="${green}${ico_ok}${reset}"; else mark="${red}✗${reset}" messy=1; fi
  job=''
  count=$(wc -l <"$tmp/removed" | tr -d ' ')
  kept=$(wc -l <"$tmp/kept" | tr -d ' ')
  [ "$kept" = 0 ] || messy=1
  [ "$count" = 0 ] && [ "$kept" = 0 ] || found=1
  if [ -s "$tmp/note" ]; then
    status=$(cat "$tmp/note")
  elif [ "$count" -gt 0 ] || [ "$kept" -gt 0 ]; then
    status="removed $count"
    [ "$kept" = 0 ] || status="$status, kept $kept (no password)"
  else
    status="nothing there"
  fi
  if [ "$fancy" = 1 ] && [ "$below" -eq 0 ]; then
    printf '\n\n'
    below=2
  fi
  printf '  %s %s  %s%s%s\n' "$mark" "$label" "$dim" "$status" "$reset"
  below=$((below + 1))
  { sed 's/^/      /' "$tmp/removed"; sed 's/^/      kept /' "$tmp/kept"; } | sed "s|$HOME|~|" >"$tmp/lines"
  while IFS= read -r line; do
    printf '%s%s%s\n' "$dim" "$line" "$reset"
    below=$((below + 1))
  done <"$tmp/lines"
  fill $((25 * $1)) "$heading" "$step_tag"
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

# Every copy of the app: on macOS what Spotlight knows of plus the installer's places,
# skipping open .dmg files (read-only). Listed before the stages, to ask for a password first.
find_apps() {
  if [ "$os" = Darwin ]; then
    {
      mdfind "kMDItemCFBundleIdentifier == '$bundle'" 2>/dev/null || true
      printf '%s\n' "${LUPO_APPLICATIONS:-/Applications}/Lupo.app" "$HOME/Applications/Lupo.app" "${LUPO_DIR:-/nonexistent}/Lupo.app"
    } | sort -u | while IFS= read -r app; do
      case $app in /Volumes/*) continue ;; esac
      [ ! -d "$app" ] || echo "$app"
    done
  else
    for bin in "$HOME/.local/bin/lupo" "${LUPO_DIR:-/nonexistent}/lupo"; do [ ! -e "$bin" ] || echo "$bin"; done
  fi
}

remove_app_mac() {
  lsreg=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  while IFS= read -r app; do
    [ ! -x "$lsreg" ] || "$lsreg" -u "$app" 2>/dev/null || true # forget it in "Open With"
    gone "$app" "$(dirname "$app")/.lupo-update"
  done <"$tmp/apps"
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
  while IFS= read -r bin; do gone "$bin" "$(dirname "$bin")/.lupo-update"; done <"$tmp/apps"
  # AppImages kept in the usual places
  for where in "$HOME" "$HOME/Applications" "$HOME/Downloads" "$HOME/Desktop" "$HOME/.local/bin"; do
    for image in "$where"/lupo-linux-*.AppImage; do gone "$image"; done
  done
}

remove_package_linux() {
  # The .deb or .rpm, through the package manager (asks for your password)
  if command -v dpkg >/dev/null 2>&1 && dpkg -s lupo >/dev/null 2>&1; then
    ask_password "removing the lupo package" && $root dpkg --purge lupo >/dev/null && echo "/usr/bin/lupo (deb package)" >>"$tmp/package"
  elif command -v rpm >/dev/null 2>&1 && rpm -q lupo >/dev/null 2>&1; then
    ask_password "removing the lupo package" && $root rpm -e lupo >/dev/null && echo "/usr/bin/lupo (rpm package)" >>"$tmp/package"
  fi
  return 0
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
case $os in Darwin | Linux) ;; *)
  printf '  %s✗ Lupo has no uninstaller for %s%s\n\n' "$red" "$os" "$reset" >&2
  exit 1
  ;;
esac
# Ask for the password once, up front, if any copy belongs to another account or sits
# in a folder this user can't change (it carries on without those if they say no)
find_apps >"$tmp/apps"
while IFS= read -r app; do
  removable "$app" || { ask_password "removing $app" || true; break; }
done <"$tmp/apps"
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
# Nothing of Lupo anywhere: no goodbye for something that wasn't there
if [ -z "$found$messy" ]; then
  [ "$fancy" = 0 ] || printf '\033[2J\033[H'
  printf '\n  %sLupo isn'"'"'t installed.%s %sNothing to remove.%s\n\n' "$bold" "$reset" "$dim" "$reset"
  exit 0
fi
# Hold the completed list briefly with the dog at 100%, then clear to the goodbye dog
if [ "$fancy" = 1 ]; then
  if [ -z "$messy" ]; then
    j=0
    while [ "$j" -lt 12 ]; do
      advance 4
      draw 'DONE' '4/4'
      sleep 0.1
      j=$((j + 1))
    done
    printf '\033[2J\033[H'
  else
    clear_walk
  fi
fi
dog
