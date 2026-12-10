#!/usr/bin/env bash
# ===================================================================
# Awesome OSINT Arsenal — Termux (Android) installer
# Optimized for ARM64/ARM environments.
#
# Fixes in this revision (round 2, from osint-install-errors.log):
#  - pycares (dep of maigret) failed with "CMake >= 3.5 is required":
#    cmake was never installed. Added cmake + ninja to the toolchain.
#  - psutil (dep of Storm-Breaker) failed with "platform android is
#    not supported": upstream psutil refuses to build on Android.
#    Installed via the Termux-patched `python-psutil` package instead.
#  - python-pandas from the TUR mirror has a broken postinstall that
#    re-builds pandas from source and dies on a re-entrant dpkg call
#    ("Permission denied"). Dropped that package; pandas (needed by
#    sherlock) is built with --no-build-isolation against the PREBUILT
#    Termux numpy, so numpy is not recompiled.
#  - aircrack-ng / hydra / john are not in the enabled repos
#    (tur-hacking is not served by every TUR mirror). hydra and john
#    are now compiled from source; aircrack-ng is best-effort with a
#    note (monitor mode needs root and does not work on stock Android).
#
# Earlier-round fixes kept:
#  - lxml/numpy/cryptography/pillow/greenlet installed as prebuilt
#    Termux packages (pkg), not rebuilt from source by pip.
#  - pip pointed at the TUR PyPI index for prebuilt ARM wheels.
#  - blackbird / gitrecon / metagoofil installed via git (not on PyPI).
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

# Termux package operations must NOT run as root: the app-private files
# under /data/data/com.termux are not executable by root, which yields
# confusing "Permission denied" errors mid-install.
if [ "$(id -u)" = "0" ]; then
  echo -e "${RED}[✗]${NC} Do not run this installer as root (no sudo / tsu)."
  echo "    Run it as the normal Termux user."
  exit 1
fi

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
  if pip show "$p" >/dev/null 2>&1; then
    skip "$p (pip) already installed"
    return
  fi
  # --prefer-binary + the TUR index pull prebuilt ARM wheels instead of
  # compiling on-device (lxml, curl-cffi, cmake, ninja, ...).
  if pip install --break-system-packages --prefer-binary \
       --extra-index-url "$TUR_PYPI" "$p" >>"$LOGFILE" 2>&1; then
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
  if [ -f "$target/requirements.txt" ]; then
    pip install --break-system-packages --prefer-binary --extra-index-url "$TUR_PYPI" \
      -r "$target/requirements.txt" >>"$LOGFILE" 2>&1 \
      && say "  deps for $dst installed" \
      || say "  ${YLW}warning:${NC} some deps for $dst failed (see log)"
  fi
}

# Compile a C project from source into the arsenal dir (hydra, john, ...).
# Args: repo  dst  "<build commands run inside the clone>"  binary-to-check
build_from_source() {
  local repo="$1" dst="$2" build="$3" check="$4"
  mkdir -p "$ARSENAL_DIR"
  local target="$ARSENAL_DIR/$dst"
  if command -v "$check" >/dev/null 2>&1 || [ -x "$target/$check" ]; then
    skip "$dst already built"
    return
  fi
  if [ ! -d "$target" ]; then
    if ! GIT_TERMINAL_PROMPT=0 git clone --depth=1 "$repo" "$target" >>"$LOGFILE" 2>&1; then
      fail "$dst (git clone)"
      return
    fi
  fi
  say "  compiling $dst (this can take several minutes)..."
  if ( cd "$target" && eval "$build" ) >>"$LOGFILE" 2>&1; then
    ok "$dst (source build)"
  else
    fail "$dst (source build)"
  fi
}

# -------------------------------------------------------------------
say "Updating Termux ecosystem repositories..."
pkg update -y >/dev/null 2>&1 || true

say "Installing build toolchain & native libraries..."
# cmake + ninja are REQUIRED here: without them pip tries to build cmake
# itself from source (which fails on Termux with 'iconv is required'),
# and scikit-build packages such as pycares abort with 'CMake is required'.
pkg install -y \
  python python-pip git curl wget openssh nmap perl php \
  clang make cmake ninja binutils pkg-config rust autoconf automake libtool \
  libxml2 libxslt libiconv libffi libjpeg-turbo libcrypt openssl libcurl \
  libssh c-ares desktop-file-utils \
  >>"$LOGFILE" 2>&1 || true
termux-setup-storage 2>/dev/null || true

say "Subscribing to TUR (prebuilt Python packages)..."
install_pkg tur-repo
pkg update -y >>"$LOGFILE" 2>&1 || true

# -------------------------------------------------------------------
say "Installing prebuilt Python native libs (avoids on-device compile)..."
install_pkg python-numpy
install_pkg python-lxml
install_pkg python-cryptography
install_pkg python-pillow
install_pkg python-greenlet
install_pkg python-psutil   # Termux-patched; upstream psutil won't build on Android

# pandas is needed by sherlock-project. The TUR 'python-pandas' package
# has a broken postinstall, so build it with pip WITHOUT build isolation
# so it links against the prebuilt Termux numpy above instead of
# recompiling numpy/cmake/ninja from scratch.
if ! pip show pandas >/dev/null 2>&1; then
  say "Building pandas against prebuilt numpy (slow, one-off)..."
  pip install --break-system-packages --prefer-binary --extra-index-url "$TUR_PYPI" \
    "Cython" "meson-python" "versioneer" "ninja" >>"$LOGFILE" 2>&1 || true
  if pip install --break-system-packages --no-build-isolation --prefer-binary \
       --extra-index-url "$TUR_PYPI" "pandas<3" >>"$LOGFILE" 2>&1; then
    ok "pandas (pip)"
  else
    fail "pandas (pip)"
  fi
else
  skip "pandas (pip) already installed"
fi

# -------------------------------------------------------------------
say "Installing packaged tools..."
install_pkg exiftool
install_pkg nmap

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
say "Installing git-based OSINT tools (not published on PyPI)..."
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
say "Building security tools from source (not in Termux repos)..."
# hydra: standard Termux build. configure autodetects openssl/libssh.
build_from_source https://github.com/vanhauser-thc/thc-hydra.git thc-hydra \
  './configure --prefix="$PREFIX" && make -j"$(nproc)" && make install' hydra
# john (jumbo): build in src/, binaries land in run/.
build_from_source https://github.com/openwall/john.git john \
  'cd src && ./configure && make -j"$(nproc)"' ../john/run/john

# aircrack-ng: optional. Packet capture/injection (monitor mode) requires
# root and a compatible adapter, so it is not functional on stock Android.
# Treat an unavailable package as a skip, not a failure.
say "Checking aircrack-ng (optional; monitor mode needs root)..."
if dpkg -s aircrack-ng >/dev/null 2>&1; then
  skip "aircrack-ng already installed"
elif pkg install -y aircrack-ng >>"$LOGFILE" 2>&1; then
  ok "aircrack-ng (pkg)"
else
  skip "aircrack-ng not in repos (needs tur-hacking/root; monitor mode won't work on stock Android)"
fi

# -------------------------------------------------------------------
echo
echo "============================================="
echo -e "  Installed: ${GRN}$INSTALLED${NC}"
echo -e "  Skipped:   ${YLW}$SKIPPED${NC}"
echo -e "  Failed:    ${RED}$FAILED${NC}"
echo "============================================="
if ((FAILED > 0)); then
  echo -e "${RED}Failed tools:${NC} ${FAILED_TOOLS[*]}"
  echo "Full build errors: $LOGFILE"
fi
echo
echo -e "${YLW}Notes:${NC}"
echo "  - sherlock needs pandas; if pandas failed to build, use maigret"
echo "    (installed) for the same username-OSINT job."
echo "  - aircrack-ng monitor/injection mode needs root + a compatible"
echo "    adapter; it is not functional on a stock (non-rooted) phone."
echo "  - hydra/john are compiled in $ARSENAL_DIR (john binary: john/run/john)."
echo
echo "Tools mapped out to: $ARSENAL_DIR/"
