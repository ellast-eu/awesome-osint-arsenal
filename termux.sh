#!/usr/bin/env bash
# ===================================================================
# Awesome OSINT Arsenal — Termux (Android) installer
# Optimized for ARM64/ARM environments.
#
# Key fixes vs. previous version:
#  - Compiled Python libs (lxml, numpy, pandas, cryptography, pillow)
#    are installed as PREBUILT Termux packages via `pkg`, instead of
#    being rebuilt from source by pip (which failed: missing libxml2/
#    libxslt headers, and the meson->ninja->cmake chain for numpy/pandas).
#  - pip is pointed at the TUR PyPI index as an extra index, so any
#    remaining compiled wheels are pulled prebuilt instead of compiled.
#  - Tools that are NOT on PyPI (blackbird, gitrecon, metagoofil) are
#    installed via git clone, not `pip install` (which gave
#    "No matching distribution found").
#  - hydra / john / aircrack-ng are not in the main Termux repo; they
#    live in TUR's `tur-hacking` component (on-device build), which is
#    subscribed to explicitly here.
# ===================================================================
set -uo pipefail

RED="\033[0;31m"
GRN="\033[0;32m"
YLW="\033[1;33m"
BLU="\033[0;34m"
NC="\033[0m"
LOGFILE="$HOME/osint-install-errors.log"
: >"$LOGFILE"
INSTALLED=0
SKIPPED=0
FAILED=0
declare -a FAILED_TOOLS=()

ARSENAL_DIR="$HOME/osint-arsenal"
TUR_PYPI="https://termux-user-repository.github.io/pypi/"

say() { echo -e "${BLU}[*]${NC} $*"; }
ok() {
  echo -e "${GRN}[✓]${NC} $*"
  INSTALLED=$((INSTALLED + 1))
}
skip() {
  echo -e "${YLW}[~]${NC} $*"
  SKIPPED=$((SKIPPED + 1))
}
fail() {
  echo -e "${RED}[✗]${NC} $*"
  FAILED=$((FAILED + 1))
  FAILED_TOOLS+=("$1")
  echo "FAIL: $*" >>"$LOGFILE"
}

install_pkg() {
  local p="$1"
  if dpkg -s "$p" >/dev/null 2>&1; then
    skip "$p already installed"
    return
  fi
  if pkg install -y "$p" >>"$LOGFILE" 2>&1; then ok "$p (pkg)"; else fail "$p (pkg)"; fi
}

install_pip() {
  local p="$1"
  # pip module name can differ from the dist name; test import-safe name too
  if pip show "$p" >/dev/null 2>&1; then
    skip "$p (pip) already installed"
    return
  fi
  # --extra-index-url pulls prebuilt ARM wheels from TUR when a sdist
  # would otherwise force an on-device compile (lxml, curl-cffi, ...).
  if pip install --break-system-packages --extra-index-url "$TUR_PYPI" "$p" >>"$LOGFILE" 2>&1; then
    ok "$p (pip)"
  else
    fail "$p (pip)"
  fi
}

# git clone + install the project's own requirements (for tools not on PyPI)
install_git() {
  local repo="$1" dst="$2"
  mkdir -p "$ARSENAL_DIR"
  local target="$ARSENAL_DIR/$dst"
  if [ -d "$target" ]; then
    skip "$dst already cloned"
  else
    if GIT_TERMINAL_PROMPT=0 git clone --depth=1 "$repo" "$target" >>"$LOGFILE" 2>&1; then
      ok "$dst (git)"
    else
      fail "$dst (git)"
      return
    fi
  fi
  # Install Python requirements if the project ships them
  if [ -f "$target/requirements.txt" ]; then
    pip install --break-system-packages --extra-index-url "$TUR_PYPI" \
      -r "$target/requirements.txt" >>"$LOGFILE" 2>&1 \
      && say "  deps for $dst installed" \
      || say "  ${YLW}warning:${NC} some deps for $dst failed (see log)"
  fi
}

# -------------------------------------------------------------------
say "Updating Termux ecosystem repositories..."
pkg update -y >/dev/null 2>&1 || true

say "Installing build toolchain & native libraries..."
# These headers/tools are what pip was missing when it tried to build
# lxml (libxml2/libxslt) and the numpy/pandas stack (clang/make/cmake...).
pkg install -y \
  python python-pip git curl wget openssh nmap perl php \
  clang make binutils pkg-config rust \
  libxml2 libxslt libiconv libffi libjpeg-turbo libcrypt openssl libcurl \
  >>"$LOGFILE" 2>&1 || true
termux-setup-storage 2>/dev/null || true

# -------------------------------------------------------------------
say "Subscribing to TUR (Termux User Repository)..."
# Provides prebuilt python-* wheels and the tur-hacking component below.
install_pkg tur-repo

say "Enabling tur-hacking component (hydra / john / aircrack-ng)..."
# tur-hacking is NOT subscribed by default; add the component then update.
TUR_LIST="$PREFIX/etc/apt/sources.list.d/tur.list"
if [ -f "$TUR_LIST" ] && ! grep -q 'tur-hacking' "$TUR_LIST"; then
  # Mirror the existing tur line but swap the component to tur-hacking.
  sed -n '1p' "$TUR_LIST" | sed 's/ tur$/ tur-hacking/' >>"$TUR_LIST" 2>/dev/null || true
  pkg update -y >>"$LOGFILE" 2>&1 || true
fi

# -------------------------------------------------------------------
say "Installing prebuilt Python native libs (avoids on-device compile)..."
# Installing these via pkg means pip won't try (and fail) to build them.
install_pkg python-lxml
install_pkg python-numpy
install_pkg python-pandas
install_pkg python-cryptography
install_pkg python-pillow
install_pkg python-greenlet

# -------------------------------------------------------------------
say "Installing packaged tools..."
install_pkg exiftool
install_pkg nmap
# Hacking tools: on-device build from tur-hacking; slow, may need time.
install_pkg aircrack-ng
install_pkg hydra
install_pkg john

# -------------------------------------------------------------------
say "Installing PyPI tools..."
install_pip censys
install_pip dnsrecon
install_pip dnstwist
install_pip h8mail
install_pip holehe
install_pip instaloader
install_pip maigret
install_pip sherlock-project
install_pip shodan
install_pip snoop
install_pip snscrape
install_pip social-analyzer
install_pip sublist3r
install_pip theHarvester

# -------------------------------------------------------------------
say "Installing git-based tools (not published on PyPI)..."
# These three failed earlier as `pip install` — they are git projects.
install_git https://github.com/p1ngul1n0/blackbird.git blackbird
install_git https://github.com/GONZOsint/gitrecon.git gitrecon
install_git https://github.com/opsdisk/metagoofil.git metagoofil

install_git https://github.com/Manisso/fsociety.git fsociety
install_git https://github.com/maldevel/IPGeoLocation.git IPGeoLocation
install_git https://github.com/htr-tech/nexphisher.git nexphisher
install_git https://github.com/s0md3v/Orbit.git Orbit
install_git https://github.com/aerosol-can/PhoneSploit.git PhoneSploit
install_git https://github.com/ultrasecurity/Storm-Breaker.git Storm-Breaker
install_git https://github.com/wishihab/userrecon.git userrecon
install_git https://github.com/htr-tech/zphisher.git zphisher

# -------------------------------------------------------------------
echo
echo "============================================="
echo -e "  Installed: ${GRN}$INSTALLED${NC}"
echo -e "  Skipped:   ${YLW}$SKIPPED${NC}"
echo -e "  Failed:    ${RED}$FAILED${NC}"
echo "============================================="
if ((FAILED > 0)); then
  echo -e "${RED}Failed tools:${NC} ${FAILED_TOOLS[*]}"
  echo "Review comprehensive build errors here: $LOGFILE"
  echo
  echo -e "${YLW}Note:${NC} if aircrack-ng/hydra/john failed, run 'pkg update' once"
  echo "more then retry — tur-hacking builds them on-device and the first"
  echo "repo sync can lag behind the component being added."
fi
echo
echo "Tools mapped out to: $ARSENAL_DIR/"
