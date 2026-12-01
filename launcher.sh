#!/bin/sh
# Interactive menu to install, update or uninstall the Lupo desktop app:
#   curl -fsSL https://raw.githubusercontent.com/commandfn/lupo/main/launcher.sh | sh
# NO_COLOR turns colour off.
set -eu
HOME="${HOME:-$(eval echo ~"$(id -un)")}"

repo="commandfn/lupo"
url="https://github.com/$repo"

# Colour and interactive cursor only on a real terminal with a tty
fancy=0 bold='' dim='' accent='' reset='' old_tty=''
if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ] && (: </dev/tty) 2>/dev/null; then
  fancy=1
  old_tty=$(stty -g </dev/tty 2>/dev/null || true)
  if [ -z "${NO_COLOR:-}" ]; then
    esc=$(printf '\033')
    bold="${esc}[1m" dim="${esc}[2m" accent="${esc}[38;5;208m" reset="${esc}[0m"
  fi
fi

restore_tty() {
  [ -z "$old_tty" ] || stty "$old_tty" </dev/tty 2>/dev/null || true
  [ "$fancy" = 0 ] || printf '\033[?25h'
}
trap restore_tty EXIT
trap 'exit 130' INT TERM

installed_version() {
  if [ -n "${LUPO_INSTALLED_VERSION:-}" ]; then
    printf '%s\n' "$LUPO_INSTALLED_VERSION"
    return 0
  fi
  if [ "$(uname -s)" = Darwin ]; then
    for app in "${LUPO_DIR:-/Applications}/Lupo.app" "/Applications/Lupo.app" "$HOME/Applications/Lupo.app"; do
      [ -d "$app" ] || continue
      v=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist" 2>/dev/null || true)
      if [ -z "$v" ] && [ -x "$app/Contents/MacOS/lupo" ]; then
        v=$("$app/Contents/MacOS/lupo" --version 2>/dev/null | head -n 1 || true)
      fi
      if [ -n "$v" ]; then
        printf '%s\n' "$v"
        return 0
      fi
    done
  else
    for bin in "${LUPO_DIR:-$HOME/.local/bin}/lupo" "$HOME/.local/bin/lupo" "$(command -v lupo 2>/dev/null || true)"; do
      [ -n "$bin" ] && [ -x "$bin" ] || continue
      v=$("$bin" --version 2>/dev/null | head -n 1 || true)
      if [ -n "$v" ]; then
        printf '%s\n' "$v"
        return 0
      fi
    done
  fi
}

latest_version() {
  if [ -n "${LUPO_LATEST_VERSION:-}" ]; then
    printf '%s\n' "$LUPO_LATEST_VERSION"
    return 0
  fi
  eff=$(curl -fsSLI --max-time 3 -o /dev/null -w '%{url_effective}' "$url/releases/latest" 2>/dev/null || true)
  case $eff in
    */tag/desktop-v*) printf '%s\n' "${eff##*/tag/desktop-v}" ;;
  esac
}

newer() {
  [ -n "$1" ] && [ -n "$2" ] || return 1
  awk -v a="$1" -v b="$2" 'BEGIN {
    if (a !~ /^[0-9]+\.[0-9]+\.[0-9]+$/ || b !~ /^[0-9]+\.[0-9]+\.[0-9]+$/) exit 1
    split(a, x, "."); split(b, y, ".")
    for (i = 1; i <= 3; i++) {
      if (x[i] + 0 > y[i] + 0) exit 0
      if (x[i] + 0 < y[i] + 0) exit 1
    }
    exit 1
  }'
}

installed=$(installed_version || true)
latest=$(latest_version || true)
has_update=0
if newer "$latest" "$installed"; then has_update=1; fi

sel=1
note=''

render() {
  [ "$fancy" = 0 ] || printf '\033[H\033[J'
  printf '\n'
  printf '  %s╷  ╷ ╷╭─╮╭─╮%s\n' "$accent" "$reset"
  printf '  %s│  │ │├─╯│ │%s   Paste a link, get the file, move on.\n' "$accent" "$reset"
  printf '  %s╰─╴╰─╯╵  ╰─╯%s   %s%s%s\n' "$accent" "$reset" "$dim" "$url" "$reset"
  printf '\n'
  if [ "$has_update" = 1 ]; then
    printf '  %sUpdate %s available%s %s(you have %s):%s %sopen Lupo to update, or pick Install%s\n\n' \
      "$bold" "$latest" "$reset" "$dim" "$installed" "$reset" "$accent" "$reset"
  elif [ -n "$note" ]; then
    printf '  %s%s%s\n\n' "$dim" "$note" "$reset"
  fi
  if [ "$sel" = 1 ]; then
    p1="${accent}▸${reset}" c1="${accent}${bold}" d1=""
    p2=" " c2="" d2="$dim"
  else
    p1=" " c1="" d1="$dim"
    p2="${accent}▸${reset}" c2="${accent}${bold}" d2=""
  fi
  printf '  ╭─────────────────────────────────────────────────╮\n'
  printf '  │  %s %s1. Install%s     %sGet or update Lupo%s            │\n' "$p1" "$c1" "$reset" "$d1" "$reset"
  printf '  │  %s %s2. Uninstall%s   %sRemove Lupo completely%s        │\n' "$p2" "$c2" "$reset" "$d2" "$reset"
  printf '  ╰─────────────────────────────────────────────────╯\n'
  printf '\n'
  if [ "$fancy" = 1 ]; then
    printf '  %s↑↓  |  1-2  |  Enter  |  G GitHub  |  V Version  |  Q Quit%s\n' "$dim" "$reset"
  fi
}

if [ "$fancy" = 1 ]; then
  printf '\033[2J\033[3J\033[H\033[?25l'
  stty -icanon -echo min 1 time 0 </dev/tty
  esc_ch=$(printf '\033')
  cr_ch=$(printf '\r')
  etx_ch=$(printf '\003')
  while :; do
    render
    k=$(dd bs=1 count=1 </dev/tty 2>/dev/null || true)
    case "$k" in
      1) sel=1; break ;;
      2) sel=2; break ;;
      "" | "$cr_ch") break ;;
      q | Q) sel=0; break ;;
      "$etx_ch") exit 130 ;;
      k | K | j | J) sel=$((3 - sel)) ;;
      g | G)
        if [ "$(uname -s)" = Darwin ]; then
          open "$url" >/dev/null 2>&1 &
        elif command -v xdg-open >/dev/null 2>&1; then
          xdg-open "$url" >/dev/null 2>&1 &
        fi
        note="Opened $url"
        ;;
      v | V)
        note="Installed: ${installed:-not installed}  |  Latest: ${latest:-unknown}"
        ;;
      "$esc_ch")
        stty -icanon -echo min 0 time 1 </dev/tty
        k2=$(dd bs=1 count=2 </dev/tty 2>/dev/null || true)
        stty -icanon -echo min 1 time 0 </dev/tty
        case "$k2" in
          "[A" | "[B" | "OA" | "OB") sel=$((3 - sel)) ;;
          "") sel=0; break ;;
        esac
        ;;
    esac
  done
else
  render
  printf '  Choose [1/2/q]: '
  IFS= read -r choice || choice='q'
  case "$choice" in
    1) sel=1 ;;
    2) sel=2 ;;
    *) sel=0 ;;
  esac
fi

if [ "$sel" = 0 ]; then
  [ "$fancy" = 0 ] || printf '\n'
  exit 0
fi

restore_tty
old_tty=''

if [ "$sel" = 1 ]; then target=install.sh; else target=uninstall.sh; fi
case "$0" in
  */*)
    here=$(dirname "$0")
    if [ -z "${LUPO_REMOTE_SCRIPTS:-}" ] && [ -f "$here/$target" ]; then
      exec sh "$here/$target"
    fi
    ;;
esac
curl -fsSL "https://raw.githubusercontent.com/$repo/main/$target" | sh
