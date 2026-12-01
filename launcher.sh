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
  [ "$fancy" = 0 ] || printf '\033[?2026l\033[?25h'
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

nerd=0
ico_ptr='▸' ico_dl='' ico_up='' ico_re='' ico_rm='' ico_gh='' ico_ok=''
if has_nerd_font; then
  nerd=1
  ico_ptr=$(printf '\357\201\224')
  ico_dl=$(printf '\357\200\231 ')
  ico_up=$(printf '\357\202\252 ')
  ico_re=$(printf '\357\200\241 ')
  ico_rm=$(printf '\357\207\270 ')
  ico_gh=$(printf '\357\202\233 ')
  ico_ok=$(printf '\357\200\214 ')
fi

installed=$(installed_version || true)
latest=$(latest_version || true)
has_update=0
if newer "$latest" "$installed"; then has_update=1; fi

if [ "$has_update" = 1 ]; then
  badge="${accent}${ico_up}v$installed -> v$latest${reset}"
  lbl1="${ico_up}1. Update"
  desc1="Upgrade Lupo $installed -> $latest"
elif [ -n "$installed" ]; then
  badge="${dim}${ico_ok}v$installed · installed${reset}"
  lbl1="${ico_re}1. Reinstall"
  desc1="Reinstall Lupo v$installed"
else
  badge="${latest:+${dim}v$latest${reset}}"
  lbl1="${ico_dl}1. Install"
  desc1="Get Lupo for your computer"
fi
lbl2="${ico_rm}2. Uninstall"
desc2="Remove Lupo completely"

if [ "$nerd" = 1 ]; then
  # Icon + trailing space occupies 2 columns, so pad to 12+2=14 visual columns
  lbl1_pad="${ico_up}${ico_re}${ico_dl}"
  case "$has_update:$installed" in
    1:*) lbl1_pad="${ico_up}$(printf '%-12s' '1. Update')" ;;
    0:?*) lbl1_pad="${ico_re}$(printf '%-12s' '1. Reinstall')" ;;
    *) lbl1_pad="${ico_dl}$(printf '%-12s' '1. Install')" ;;
  esac
  lbl2_pad="${ico_rm}$(printf '%-12s' '2. Uninstall')"
  rcol=$(printf '\033[60G')
else
  lbl1_pad=$(printf '%-14s' "$lbl1")
  lbl2_pad=$(printf '%-14s' "$lbl2")
  rcol=''
fi
desc1_pad=$(printf '%-38s' "$desc1")
desc2_pad=$(printf '%-38s' "$desc2")

sel=1
note=''

render() {
  if [ "$sel" = 1 ]; then
    p1="${accent}${ico_ptr}${reset}" c1="${accent}${bold}" d1=""
    p2=" " c2="" d2="$dim"
  else
    p1=" " c1="" d1="$dim"
    p2="${accent}${ico_ptr}${reset}" c2="${accent}${bold}" d2=""
  fi
  frame=$(
    [ "$fancy" = 0 ] || printf '\033[?2026h\033[H\033[J'
    printf '\n'
    printf '  %s╷  ╷ ╷╭─╮╭─╮%s%s\n' "$accent" "$reset" "${badge:+   $badge}"
    printf '  %s│  │ │├─╯│ │%s   Paste a link, get the file, move on.\n' "$accent" "$reset"
    printf '  %s╰─╴╰─╯╵  ╰─╯%s   %s%s%s%s\n' "$accent" "$reset" "$dim" "$ico_gh" "$url" "$reset"
    printf '\n'
    if [ "$has_update" = 1 ]; then
      printf '  %sUpdate %s available:%s %sopen Lupo to update, or pick 1%s\n\n' "$bold" "$latest" "$reset" "$accent" "$reset"
    elif [ -n "$note" ]; then
      printf '  %s%s%s\n\n' "$dim" "$note" "$reset"
    fi
    printf '  %s╭────────────────────────────────────────────────────────╮%s\n' "$dim" "$reset"
    printf '  %s│%s  %s %s%s%s%s%s%s%s│%s\n' "$dim" "$reset" "$p1" "$c1" "$lbl1_pad" "$reset" "$d1" "$desc1_pad" "$rcol" "$dim" "$reset"
    printf '  %s│%s  %s %s%s%s%s%s%s%s│%s\n' "$dim" "$reset" "$p2" "$c2" "$lbl2_pad" "$reset" "$d2" "$desc2_pad" "$rcol" "$dim" "$reset"
    printf '  %s╰────────────────────────────────────────────────────────╯%s\n' "$dim" "$reset"
    printf '\n'
    if [ "$fancy" = 1 ]; then
      printf '  ↑↓%s  │  %s1-2%s  │  %sEnter%s  │  %sG%s GitHub  │  %sV%s Version  │  %sQ%s Quit%s\n' \
        "$dim" "$reset" "$dim" "$reset" "$dim" "$reset" "$dim" "$reset" "$dim" "$reset" "$dim" "$reset"
      printf '\033[?2026l'
    fi
  )
  printf '%s' "$frame"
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
      k | K | j | J | w | W | s | S) sel=$((3 - sel)) ;;
      g | G)
        if [ "$(uname -s)" = Darwin ]; then
          open "$url" >/dev/null 2>&1 &
        elif command -v xdg-open >/dev/null 2>&1; then
          xdg-open "$url" >/dev/null 2>&1 &
        fi
        note="Opened $url"
        ;;
      v | V)
        case "$note" in
          Installed:*) note='' ;;
          *) note="Installed: ${installed:-not installed}  |  Latest: ${latest:-unknown}" ;;
        esac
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
      LUPO_FROM_LAUNCHER=1 LUPO_NERD_FONT="$nerd" exec sh "$here/$target"
    fi
    ;;
esac
curl -fsSL "https://raw.githubusercontent.com/$repo/main/$target" | LUPO_FROM_LAUNCHER=1 LUPO_NERD_FONT="$nerd" sh
