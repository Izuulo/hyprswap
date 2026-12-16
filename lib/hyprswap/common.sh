# hyprswap modules, common: messages, path helpers, the home check, atomic writes, asking a person

die()  { echo "hyprswap: $*" >&2; exit 1; }
warn() { echo "hyprswap: $*" >&2; }
log()  { echo "$(date '+%F %T') $*" >> "$S/history.log" 2>/dev/null || true; }
exists() { [ -e "$1" ] || [ -L "$1" ]; }
under() { [ "$1" = "$2" ] || [[ $1 == "$2"/* ]]; }             # under <path> <dir>: <path> is <dir> or inside it
overlaps() { under "$1" "$2" || under "$2" "$1"; }
tl() { local s=$1; [[ $s == "$H"/* ]] && s="~/${s#"$H"/}"; [[ $s == "$HOME"/* ]] && s="~/${s#"$HOME"/}"; echo "$s"; }
trace() { [ -z "${HYPRSWAP_TRACE:-}" ] || printf '%s\n' "$1" >> "$HYPRSWAP_TRACE"; }   # tests: the plan lines carried out
yes_given() { [ "${HYPRSWAP_YES:-}" = 1 ]; }

home_ok() {  # refuse to run where a mistake would land outside a normal user's home
  [ "$(id -u)" -ne 0 ] || die "don't run hyprswap as root: it would leave root-owned files in your home"
  [[ ${HOME:-} == /?* ]] && [ -d "$HOME" ] || die "HOME ('${HOME:-}') is not a usable home folder"
  H=$(cd "$HOME" && pwd -P)
  [ "$H" != / ] || die "HOME is /; refusing"
}

put() { local t; t=$(mktemp "$1.XXXXXX") && printf '%s\n' "$2" > "$t" && mv -f -- "$t" "$1"; }   # atomic write

ask() {  # ask <question>: yes only from a person at a terminal
  local ans
  [ -t 0 ] || return 1
  read -r -p "$1 [y/N] " ans || return 1
  [[ $ans == [yY] || $ans == [yY][eE][sS] ]]
}
