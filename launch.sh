#!/usr/bin/env bash
# ===================================================================
# Awesome OSINT Arsenal — Launcher (single entry point)
# Interactive menu to run the tools installed by termux.sh, whether
# they are Termux packages (pkg), pip console scripts, or git clones
# in ~/osint-arsenal. Works on Termux; harmless on desktop Linux.
#
#   bash launch.sh            # open the menu
#   bash launch.sh maigret    # jump straight to a tool by name
# ===================================================================
set -uo pipefail

RED="\033[0;31m"; GRN="\033[0;32m"; YLW="\033[1;33m"
BLU="\033[0;34m"; CYN="\033[0;36m"; DIM="\033[2m"; NC="\033[0m"

ARSENAL_DIR="${ARSENAL_DIR:-$HOME/osint-arsenal}"
PYTHON="$(command -v python || command -v python3 || echo python)"

# Tool registry. One line per tool:
#   category | Display name | kind | target | hint
# kind:
#   cmd  -> target is a command expected on PATH
#   path -> target is an explicit executable path (eval'd for $HOME etc.)
#   git  -> target is a directory name under $ARSENAL_DIR; the entry
#           point is auto-detected (hint is tried first if given)
TOOLS=(
  "People/Username|maigret|cmd|maigret|"
  "People/Username|sherlock|cmd|sherlock|"
  "People/Username|blackbird|git|blackbird|blackbird.py"
  "People/Username|userrecon|git|userrecon|userrecon.sh"

  "Email|holehe|cmd|holehe|"
  "Email|h8mail|cmd|h8mail|"

  "Domain/IP/DNS|dnsrecon|cmd|dnsrecon|"
  "Domain/IP/DNS|dnstwist|cmd|dnstwist|"
  "Domain/IP/DNS|sublist3r|cmd|sublist3r|"
  "Domain/IP/DNS|theHarvester|cmd|theHarvester|theHarvester"
  "Domain/IP/DNS|IPGeoLocation|git|IPGeoLocation|ipgeolocation.py"

  "Social/Web/Metadata|social-analyzer|cmd|social-analyzer|"
  "Social/Web/Metadata|instaloader|cmd|instaloader|"
  "Social/Web/Metadata|snscrape|cmd|snscrape|"
  "Social/Web/Metadata|exiftool|cmd|exiftool|"
  "Social/Web/Metadata|metagoofil|git|metagoofil|metagoofil.py"
  "Social/Web/Metadata|gitrecon|git|gitrecon|gitrecon.py"
  "Social/Web/Metadata|Orbit|git|Orbit|orbit.py"

  "API keys/Search|shodan|cmd|shodan|"
  "API keys/Search|censys|cmd|censys|"

  "Network|nmap|cmd|nmap|"

  "Offensive (authorized use only)|hydra|cmd|hydra|"
  "Offensive (authorized use only)|john|path|$ARSENAL_DIR/john/run/john|"
  "Offensive (authorized use only)|aircrack-ng|cmd|aircrack-ng|"
  "Offensive (authorized use only)|fsociety|git|fsociety|fsociety.py"
  "Offensive (authorized use only)|nexphisher|git|nexphisher|nexphisher"
  "Offensive (authorized use only)|zphisher|git|zphisher|zphisher.sh"
  "Offensive (authorized use only)|Storm-Breaker|git|Storm-Breaker|st.py"
  "Offensive (authorized use only)|PhoneSploit|git|PhoneSploit|phonesploit.py"
)

# ---- helpers ------------------------------------------------------

# Resolve the entry point of a git-cloned tool.
# Sets RUN_DIR and RUN_CMD (an array) on success; returns 1 if not found.
resolve_git_entry() {
  local dir="$1" hint="$2"
  RUN_DIR="$ARSENAL_DIR/$dir"
  RUN_CMD=()
  [ -d "$RUN_DIR" ] || return 1

  local lname; lname="$(printf '%s' "$dir" | tr '[:upper:]' '[:lower:]')"
  local f
  # 1) explicit hint, 2) name-matched .sh / .py, 3) common fallbacks
  local candidates=(
    "$hint"
    "$dir.sh" "$lname.sh"
    "$dir.py" "$lname.py"
    "$dir" "$lname"
    "main.py" "__main__.py" "run.py" "st.py"
  )
  for f in "${candidates[@]}"; do
    [ -n "$f" ] && [ -f "$RUN_DIR/$f" ] || continue
    case "$f" in
      *.sh) RUN_CMD=(bash "$f") ;;
      *.py) RUN_CMD=("$PYTHON" "$f") ;;
      # extension-less launcher (e.g. nexphisher): pick interpreter by shebang
      *) if head -n1 "$RUN_DIR/$f" 2>/dev/null | grep -qi python; then
           RUN_CMD=("$PYTHON" "$f")
         else
           RUN_CMD=(bash "$f")
         fi ;;
    esac
    return 0
  done
  # 4) last resort: a single *.py or *.sh at the top level
  local matches
  for ext in py sh; do
    mapfile -t matches < <(cd "$RUN_DIR" && ls -1 ./*."$ext" 2>/dev/null)
    if [ "${#matches[@]}" -eq 1 ]; then
      f="${matches[0]#./}"
      [ "$ext" = sh ] && RUN_CMD=(bash "$f") || RUN_CMD=("$PYTHON" "$f")
      return 0
    fi
  done
  return 1
}

# Is a tool available? Echoes nothing; returns 0/1.
tool_available() {
  local kind="$1" target="$2" hint="$3"
  case "$kind" in
    cmd)  command -v "$target" >/dev/null 2>&1 && return 0
          # fallback: a pip tool installed as a module but with no PATH script
          [ -n "$hint" ] && "$PYTHON" -c "import $hint" >/dev/null 2>&1 ;;
    path) local p; p="$(eval echo "$target")"; [ -x "$p" ] ;;
    git)  resolve_git_entry "$target" "$hint" >/dev/null 2>&1 ;;
    *)    return 1 ;;
  esac
}

# Run a tool, passing through any extra arguments.
run_tool() {
  local kind="$1" target="$2" hint="$3"; shift 3
  case "$kind" in
    cmd)
      if command -v "$target" >/dev/null 2>&1; then
        "$target" "$@"
      elif [ -n "$hint" ] && "$PYTHON" -c "import $hint" >/dev/null 2>&1; then
        "$PYTHON" -m "$hint" "$@"
      else
        echo -e "${RED}'$target' introuvable. Lance d'abord: bash termux.sh${NC}"; return 1
      fi
      ;;
    path)
      local p; p="$(eval echo "$target")"
      [ -x "$p" ] || { echo -e "${RED}'$target' non compilé. Lance d'abord: bash termux.sh${NC}"; return 1; }
      "$p" "$@"
      ;;
    git)
      if ! resolve_git_entry "$target" "$hint"; then
        echo -e "${RED}Point d'entrée introuvable dans $ARSENAL_DIR/$target.${NC}"
        echo -e "${DIM}Contenu:${NC}"; ls -1 "$ARSENAL_DIR/$target" 2>/dev/null | head
        return 1
      fi
      # Run from the tool's own directory (relative configs/paths).
      ( cd "$RUN_DIR" && "${RUN_CMD[@]}" "$@" )
      ;;
  esac
}

# Find a tool index by (case-insensitive) name. Echoes the index or -1.
find_tool() {
  local q; q="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  local i name
  for i in "${!TOOLS[@]}"; do
    IFS='|' read -r _ name _ _ _ <<<"${TOOLS[$i]}"
    [ "$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')" = "$q" ] && { echo "$i"; return; }
  done
  echo "-1"
}

launch_index() {
  local idx="$1"; shift
  local cat name kind target hint
  IFS='|' read -r cat name kind target hint <<<"${TOOLS[$idx]}"
  echo -e "${CYN}▶ $name${NC}  ${DIM}($kind)${NC}"
  run_tool "$kind" "$target" "$hint" "$@"
  local rc=$?
  echo
  [ $rc -ne 0 ] && echo -e "${YLW}(code de sortie $rc)${NC}"
  return $rc
}

print_menu() {
  local i cat name kind target hint last=""
  echo
  echo -e "${GRN}╔══════════════════════════════════════════╗${NC}"
  echo -e "${GRN}║      Awesome OSINT Arsenal — Launcher     ║${NC}"
  echo -e "${GRN}╚══════════════════════════════════════════╝${NC}"
  for i in "${!TOOLS[@]}"; do
    IFS='|' read -r cat name kind target hint <<<"${TOOLS[$i]}"
    if [ "$cat" != "$last" ]; then
      echo; echo -e "${BLU}── $cat ──${NC}"; last="$cat"
    fi
    if tool_available "$kind" "$target" "$hint"; then
      printf "  ${GRN}%2d${NC}) %s\n" "$i" "$name"
    else
      printf "  ${DIM}%2d) %s (non installé)${NC}\n" "$i" "$name"
    fi
  done
  echo
  echo -e "  ${DIM}Numéro = lancer · 'q' = quitter · 'r' = rafraîchir${NC}"
}

# ---- direct mode: `launch.sh <toolname> [args...]` ----------------
if [ $# -ge 1 ]; then
  idx="$(find_tool "$1")"
  if [ "$idx" = "-1" ]; then
    echo -e "${RED}Outil inconnu: $1${NC}  (lance 'bash launch.sh' pour le menu)"
    exit 1
  fi
  shift
  launch_index "$idx" "$@"
  exit $?
fi

# ---- interactive menu --------------------------------------------
while true; do
  print_menu
  printf "\n%b> %b" "$CYN" "$NC"
  read -r choice || break
  case "$choice" in
    q|Q|quit|exit) echo "Bye."; break ;;
    r|R|"") continue ;;
    *[!0-9]*) echo -e "${YLW}Entrée invalide.${NC}" ;;
    *)
      if [ "$choice" -ge 0 ] && [ "$choice" -lt "${#TOOLS[@]}" ]; then
        IFS='|' read -r _ name kind target hint <<<"${TOOLS[$choice]}"
        if ! tool_available "$kind" "$target" "$hint"; then
          echo -e "${YLW}$name n'est pas installé. Lance: bash termux.sh${NC}"
          continue
        fi
        printf "%bArguments pour %s (vide = aide/interactif): %b" "$DIM" "$name" "$NC"
        read -r argline || argline=""
        read -ra args <<<"$argline"
        echo
        launch_index "$choice" "${args[@]}"
        printf "%b[Entrée] pour revenir au menu...%b" "$DIM" "$NC"; read -r _
      else
        echo -e "${YLW}Numéro hors plage.${NC}"
      fi
      ;;
  esac
done
