#!/bin/sh
# Installs the Lupo desktop app on macOS or Linux:
#   curl -fsSL https://raw.githubusercontent.com/marcusccp/lupo/main/install.sh | sh
# Running it again updates Lupo, then opens it (LUPO_NO_OPEN=1 doesn't).
# LUPO_DIR overrides where it goes, NO_COLOR turns colour off.
# LUPO_ARCHIVE installs a local .tar.gz instead of downloading one.
set -eu
HOME="${HOME:-$(eval echo ~"$(id -un)")}"

repo="marcusccp/lupo"

# Colour and animation only on a real terminal, so logs stay plain
fancy=0 bold='' dim='' red='' accent='' reset=''
if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ]; then
  fancy=1
  if [ -z "${NO_COLOR:-}" ]; then
    esc=$(printf '\033')
    bold="${esc}[1m" dim="${esc}[2m" red="${esc}[31m" accent="${esc}[38;5;208m" reset="${esc}[0m"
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

ico_prompt='>'
if has_nerd_font; then ico_prompt=$(printf '\357\201\224'); fi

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
╷  ╷ ╷╭─╮╭─╮   ╷╭╮╷╭─╮╶┬╴╭─╮╷  ╷  ╭─╴╭─╮
│  │ │├─╯│ │   ││╰┤╰─╮ │ ├─┤│  │  ├╴ ├┬╯
╰─╴╰─╯╵  ╰─╯   ╵╵ ╵╰─╯ ╵ ╵ ╵╰─╴╰─╴╰─╴╵╰╴
ART
  printf '\n  %sbootstrapper by Nam Nguyen%s\n\n' "$dim" "$reset"
  [ "$fancy" = 0 ] || { printf '\033[?25l'; sleep 1.1; printf '\033[2J\033[3J\033[H\n'; }
}

# Classic VT100 dogs.vt animation once everything is installed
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
    printf '\033[?2026h\r\033[%dA' "$((9 + vt_below))"
    n=0
    vt_dog_frame "$1" | while IFS= read -r line; do
      n=$((n + 1))
      if [ "$n" -lt 10 ]; then
        printf '  %s%s%s\033[K\n' "$bold" "$line" "$reset"
      else
        printf '  %s%s%s\033[K' "$bold" "$line" "$reset"
      fi
    done
    printf '\r\033[%dB\033[?2026l' "$vt_below"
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
    if [ "$opened" = 1 ]; then
      printf '\n  %sLupo is open.%s %sThe first start takes a minute while it gets its dependencies.%s\n\n' "$bold" "$reset" "$dim" "$reset"
    else
      printf '\n  %sLupo is ready.%s Start it with:\n\n  %s%s%s\n\n' "$bold" "$reset" "$accent" "$launch" "$reset"
    fi
    return 0
  fi

  vt_dog_frame f0 | while IFS= read -r line; do
    printf '  %s%s%s\033[K\n' "$bold" "$line" "$reset"
  done
  if [ "$opened" = 1 ]; then
    printf '\n  %sLupo is open.%s %sThe first start takes a minute while it gets its dependencies.%s\n' "$bold" "$reset" "$dim" "$reset"
    vt_below=4
  else
    printf '\n  %sLupo is ready.%s Start it with:\n\n  %s%s%s\n' "$bold" "$reset" "$accent" "$launch" "$reset"
    vt_below=6
  fi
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

# One bar for the whole install, with the walking dog and stage heading above it
pct=0 frame=0 walk_acc=0 steps=0 drawn=0 state='' detail=''
ground='--_-__-____----_-___-____'
advance() {
  walk_acc=$((walk_acc + $1))
  while [ "$walk_acc" -ge 4 ]; do
    walk_acc=$((walk_acc - 4))
    frame=$(((frame + 1) % 4))
    steps=$((steps + 1))
    c=${ground#?}; ground="${c}${ground%"$c"}"
    c=${ground#?}; ground="${c}${ground%"$c"}"
  done
}

draw() {
  [ "$fancy" = 1 ] || return 0
  case $frame in
    0) t0='   _'; t1='  //                ____'; legs='  \  /           /   \ ' ;;
    1) t0='  _ '; t1='  |/                ____'; legs='   ||             | |  ' ;;
    2) t0='   _'; t1='  //                ____'; legs=' /   \            \  / ' ;;
    *) t0='  _ '; t1='  |/                ____'; legs='  | |             ||   ' ;;
  esac
  if [ $((steps % 16)) -eq 15 ]; then eye='-'; else eye='e'; fi
  case $state in
    finding* | looking*) heading='LOOKING FOR LUPO' ;;
    downloading* | copying*) heading='DOWNLOADING' ;;
    checking*) heading='CHECKING FILES' ;;
    unpacking*) heading='UNPACKING' ;;
    installing*) heading='INSTALLING' ;;
    opening*) heading='OPENING LUPO' ;;
    ready) heading='READY' ;;
    *) heading='GETTING READY' ;;
  esac
  filled=$((pct * 32 / 100)) i=0 done_part='' todo_part=''
  while [ "$i" -lt 32 ]; do
    if [ "$i" -lt "$filled" ]; then done_part="${done_part}█"; else todo_part="${todo_part}░"; fi
    i=$((i + 1))
  done
  move=''
  [ "$drawn" = 0 ] || move=$(printf '\r\033[9A')
  drawn=1
  printf '\033[?2026h%s  %s%s%s\033[K\n  %s%s%s\033[K\n  %s //________________( ( %s\\____o%s\033[K\n  %s(                       ____/%s\033[K\n  %s \\___________________/%s\033[K\n  %s%s%s\033[K\n  %s%s%s\033[K\n\033[K\n  %s%s%s %s%-16s%s%s%20s%s\033[K\n  %s%s%s%s%s%s  %3d%%\033[K\033[?2026l' \
    "$move" \
    "$bold" "$t0" "$reset" \
    "$bold" "$t1" "$reset" \
    "$bold" "$eye" "$reset" \
    "$bold" "$reset" \
    "$bold" "$reset" \
    "$bold" "$legs" "$reset" \
    "$dim" "$ground" "$reset" \
    "$bold" "$ico_prompt" "$reset" "$accent" "$heading" "$reset" "$dim" "$detail" "$reset" \
    "$accent" "$done_part" "$reset" "$dim" "$todo_part" "$reset" "$pct"
}

# say <state>: plain output gets one line per state
say() {
  state=$1
  detail=''
  if [ "$fancy" = 1 ]; then draw; else printf '  %s\n' "$state"; fi
}

# fill <percent>: slide the bar forward
fill() {
  while [ "$fancy" = 1 ] && [ "$pct" -lt "$1" ]; do
    pct=$((pct + 2))
    [ "$pct" -le "$1" ] || pct=$1
    advance 1
    draw
    sleep 0.015
  done
  pct=$1
  draw
}

die() {
  [ "$drawn" = 0 ] || printf '\n'
  printf '  %s✗ %s%s\n' "$red" "$1" "$reset" >&2
  [ ! -s "$tmp/log" ] || sed 's/^/    /' "$tmp/log" >&2
  printf '\n' >&2
  exit 1
}

# step <state> <percent when done> <command...>
step() {
  say "$1"
  target=$2
  shift 2
  "$@" >"$tmp/log" 2>&1 &
  job=$!
  while [ "$fancy" = 1 ] && kill -0 "$job" 2>/dev/null; do
    advance 4
    draw
    sleep 0.08
  done
  wait "$job" || die "couldn't finish: $state"
  job=''
  : >"$tmp/log"
  fill "$target"
}

# download <url> <file>: the bar follows the size of the file so far (5% to 85%)
download() {
  say "looking for the newest Lupo"
  total=0
  if [ "$fancy" = 1 ]; then
    total=$(curl -fsSIL "$1" 2>/dev/null | tr -d '\r' | awk 'tolower($1) == "content-length:" { n = $2 } END { print n + 0 }')
  fi
  fill 5
  say "downloading Lupo"
  curl -fsSL "$1" -o "$2" 2>"$tmp/log" &
  job=$!
  while [ "$fancy" = 1 ] && kill -0 "$job" 2>/dev/null; do
    if [ "$total" -gt 0 ] && [ -f "$2" ]; then
      have=$(($(wc -c <"$2")))
      detail=$(awk -v h="$have" -v t="$total" 'BEGIN { printf "%.1f / %.1f MB", h / 1048576, t / 1048576 }')
      pct=$((5 + have * 80 / total))
      [ "$pct" -le 85 ] || pct=85
    fi
    advance 4
    draw
    sleep 0.1
  done
  wait "$job" || die "download failed: $1"
  job=''
  : >"$tmp/log"
  [ "$total" -le 0 ] || detail=$(awk -v t="$total" 'BEGIN { printf "%.1f / %.1f MB", t / 1048576, t / 1048576 }')
  fill 85
}

# verify <base_url> <asset_file> <local_file>: check the archive against SHA256SUMS
verify() {
  curl -fsSL "$1/SHA256SUMS" -o "$tmp/SHA256SUMS"
  want=$(awk -v f="$2" '$2 == f || $2 == "*" f { print tolower($1) }' "$tmp/SHA256SUMS")
  [ -n "$want" ] || { echo "missing $2 in SHA256SUMS" >&2; return 1; }
  if command -v sha256sum >/dev/null 2>&1; then
    got=$(sha256sum "$3" | awk '{ print tolower($1) }')
  elif command -v shasum >/dev/null 2>&1; then
    got=$(shasum -a 256 "$3" | awk '{ print tolower($1) }')
  else
    got=$(openssl dgst -sha256 "$3" | awk '{ print tolower($NF) }')
  fi
  [ "$got" = "$want" ] || { echo "SHA-256 mismatch for $2: expected $want, got $got" >&2; return 1; }
}

banner
say "getting ready"

case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) asset=lupo-macos-arm64 ;;
  Darwin-x86_64) asset=lupo-macos-x64 ;;
  Linux-x86_64 | Linux-amd64) asset=lupo-linux-x64 ;;
  Linux-aarch64 | Linux-arm64) asset=lupo-linux-arm64 ;;
  *) die "no build for $(uname -s) $(uname -m) yet" ;;
esac

if [ -n "${LUPO_ARCHIVE:-}" ]; then
  step "copying the local build" 88 cp "$LUPO_ARCHIVE" "$tmp/lupo.tar.gz" # for testing this script
else
  base="${LUPO_RELEASE_URL:-https://github.com/$repo/releases/latest/download}"
  download "$base/$asset.tar.gz" "$tmp/lupo.tar.gz"
  step "checking files" 88 verify "$base" "$asset.tar.gz" "$tmp/lupo.tar.gz"
fi
step "unpacking" 92 tar -xzf "$tmp/lupo.tar.gz" -C "$tmp"

normalize_dir() {
  d=$1
  while [ "$d" != / ] && [ "${d%/}" != "$d" ]; do d=${d%/}; done
  case $d in
    /*) ;;
    .) d=$(pwd) ;;
    *) d="$(pwd)/${d#./}" ;;
  esac
  if [ -d "$d" ]; then
    (CDPATH='' cd -- "$d" && pwd)
  elif [ -d "$(dirname "$d")" ]; then
    printf '%s/%s\n' "$(CDPATH='' cd -- "$(dirname "$d")" && pwd)" "$(basename "$d")"
  else
    printf '%s\n' "$d"
  fi
}

# yours <folder> <name>: this user can write the folder and owns any old copy in it
yours() {
  [ -d "$1" ] || mkdir -p "$1" 2>/dev/null || return 1
  [ -w "$1" ] || return 1
  [ -e "$1/$2" ] || [ -L "$1/$2" ] || return 0
  : >"$tmp/find.err"
  bad=$(find "$1/$2" ! -user "$(id -u)" 2>"$tmp/find.err" | head -n 1)
  [ -z "$bad" ] && [ ! -s "$tmp/find.err" ]
}

# ask_password <what>: pause the bar, let the user type their password, then carry on.
# Fails if they can't or won't (no sudo, wrong password three times, Ctrl+C at the prompt).
root=''
ask_password() {
  [ -t 0 ] || [ -t 1 ] || [ -t 2 ] || return 1
  command -v sudo >/dev/null 2>&1 && (: </dev/tty) 2>/dev/null || return 1
  if [ "$fancy" = 1 ]; then
    [ "$drawn" = 0 ] || printf '\n\n'
    drawn=0
    printf '\033[?25h'
  fi
  printf '  %s%s needs your password%s\n' "$bold" "$1" "$reset"
  if sudo -v </dev/tty; then
    root='sudo -n'
    [ "$fancy" = 0 ] || printf '\033[?25l'
    return 0
  fi
  [ "$fancy" = 0 ] || printf '\033[?25l'
  return 1
}

stop_running() {
  for target_bin in "$@"; do
    [ -n "$target_bin" ] || continue
    if [ "$(uname -s)" = Darwin ]; then
      ps_out=$(ps -axww -o pid=,args= 2>/dev/null || true)
    else
      ps_out=$(ps -eo pid=,args= 2>/dev/null || true)
    fi
    pids=$(printf '%s\n' "$ps_out" | TARGET_BIN="$target_bin" SELF="$$" awk '
      BEGIN { t = ENVIRON["TARGET_BIN"]; l = length(t); self = ENVIRON["SELF"] + 0 }
      {
        pid = $1 + 0
        if (pid <= 0 || pid == self) next
        sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "")
        rest = $0
        if (rest ~ /^(\/[^[:space:]]*\/)?(ba|da)?sh[[:space:]]+/) sub(/^(\/[^[:space:]]*\/)?(ba|da)?sh[[:space:]]+/, "", rest)
        if (rest == t || substr(rest, 1, l + 1) == t " ") print pid
      }
    ')
    [ -n "$pids" ] || continue
    kill $pids 2>/dev/null || { [ -n "$root" ] && $root kill $pids 2>/dev/null; } || true
    i=0
    while [ "$i" -lt 25 ]; do
      alive=0
      for p in $pids; do kill -0 "$p" 2>/dev/null && alive=1; done
      [ "$alive" = 1 ] || break
      sleep 0.2
      i=$((i + 1))
    done
    [ "$alive" = 0 ] || kill -9 $pids 2>/dev/null || { [ -n "$root" ] && $root kill -9 $pids 2>/dev/null; } || true
  done
}

install_mac() {
  [ -d "$tmp/Lupo.app" ] || { echo "archive missing Lupo.app" >&2; return 1; }
  $root mkdir -p "$dest"
  work="$dest/.lupo-update"
  $root rm -rf "$work"
  $root mkdir -p "$work"
  $root mv "$tmp/Lupo.app" "$work/Lupo.app"
  # Owned by this user even when installed with the password, so Lupo can update itself
  [ -z "$root" ] || $root chown -R "$(id -u):$(id -g)" "$work/Lupo.app"
  # Lupo isn't notarized: clear every extended attribute (the "downloaded from the internet"
  # flag included) so macOS opens it without the Privacy & Security detour, then sign it again
  # on this Mac (codesign refuses a bundle that still has attributes).
  xattr -cr "$work/Lupo.app" 2>/dev/null || true
  if ! codesign --force --deep --sign - "$work/Lupo.app"; then
    $root rm -rf "$work" 2>/dev/null || true
    return 1
  fi
  # Close a running copy so the new one is what opens
  phys_dest=$(CDPATH='' cd -- "$dest" && pwd -P)
  if [ "$phys_dest" != "$dest" ]; then
    stop_running "$dest/Lupo.app/Contents/MacOS/lupo" "$phys_dest/Lupo.app/Contents/MacOS/lupo"
  else
    stop_running "$dest/Lupo.app/Contents/MacOS/lupo"
  fi
  if [ -e "$dest/Lupo.app" ] || [ -L "$dest/Lupo.app" ]; then
    $root mv "$dest/Lupo.app" "$work/old.app"
  fi
  if ! $root mv "$work/Lupo.app" "$dest/Lupo.app"; then
    [ ! -e "$work/old.app" ] && [ ! -L "$work/old.app" ] || $root mv "$work/old.app" "$dest/Lupo.app" 2>/dev/null || true
    $root rm -rf "$work" 2>/dev/null || true
    return 1
  fi
  $root rm -rf "$work"
}

install_linux() {
  [ -f "$tmp/lupo" ] || { echo "archive missing lupo binary" >&2; return 1; }
  $root mkdir -p "$dest"
  phys_dest=$(CDPATH='' cd -- "$dest" && pwd -P)
  if [ "$phys_dest" != "$dest" ]; then
    stop_running "$dest/lupo" "$phys_dest/lupo"
  else
    stop_running "$dest/lupo"
  fi
  $root install -m 755 "$tmp/lupo" "$dest/.lupo-update"
  $root mv -f "$dest/.lupo-update" "$dest/lupo"
  data="${XDG_DATA_HOME:-$HOME/.local/share}"
  mkdir -p "$data/icons/hicolor/256x256/apps" "$data/applications"
  cp "$tmp/icon-256.png" "$data/icons/hicolor/256x256/apps/lupo.png"
  escaped=$(printf '%s' "$dest/lupo" | sed 's/\\/\\\\/g; s/"/\\"/g')
  cat >"$data/applications/lupo.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Lupo
Comment=Download videos and audio
Exec="$escaped"
Icon=lupo
Terminal=false
Categories=AudioVideo;Network;
EOF
}

should_open=1
case "${LUPO_NO_OPEN:-}" in '' | 0 | [Ff][Aa][Ll][Ss][Ee] | [Nn][Oo]) ;; *) should_open=0 ;; esac

opened=0
if [ "$(uname -s)" = Darwin ]; then
  # /Applications needs no password for most accounts; fall back to the user's own folder
  dest=$(normalize_dir "${LUPO_DIR:-/Applications}")
  [ ! -e "$dest" ] && [ ! -L "$dest" ] || [ -d "$dest" ] || die "can't write to $dest"
  if ! yours "$dest" Lupo.app && ! ask_password "installing into $dest"; then
    # No password: the user's own Applications folder works just as well
    [ -z "${LUPO_DIR:-}" ] || die "can't write to $dest"
    dest=$(normalize_dir "$HOME/Applications")
    [ ! -e "$dest" ] && [ ! -L "$dest" ] || [ -d "$dest" ] || die "can't write to $dest"
    yours "$dest" Lupo.app || ask_password "installing into $dest" || die "can't write to $dest"
  fi
  step "installing" 97 install_mac
  launch="open \"$dest/Lupo.app\""
  say "opening Lupo"
  if [ "$should_open" = 1 ] && open "$dest/Lupo.app" 2>/dev/null; then opened=1; fi
else
  dest=$(normalize_dir "${LUPO_DIR:-$HOME/.local/bin}")
  [ ! -e "$dest" ] && [ ! -L "$dest" ] || [ -d "$dest" ] || die "can't write to $dest"
  if ! yours "$dest" lupo && ! ask_password "installing into $dest"; then
    die "can't write to $dest"
  fi
  step "installing" 97 install_linux
  launch="$dest/lupo"
  say "opening Lupo"
  # Only with a desktop session (not over plain SSH)
  if [ "$should_open" = 1 ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    nohup "$dest/lupo" >/dev/null 2>&1 </dev/null &
    opened=1
  fi
fi
state="ready"
fill 100
# Walk a final moment at 100%, then clear to the resting dog
if [ "$fancy" = 1 ]; then
  j=0
  while [ "$j" -lt 6 ]; do
    advance 4
    draw
    sleep 0.1
    j=$((j + 1))
  done
  printf '\033[2J\033[H'
fi
dog
