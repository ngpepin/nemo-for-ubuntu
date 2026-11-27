#!/usr/bin/env bash
set -Eeuo pipefail

# apt-install-fixed-nemo.sh
#
# Downloads the Pop/Ubuntu nemo .deb, removes the xapp dependency from the
# package metadata, rebuilds the .deb, and installs it with dpkg.
#
# This is a local workaround for systems where xapp/libxapp1 versions are
# mismatched and apt refuses to install nemo.
#
# Usage:
#   chmod +x apt-install-fixed-nemo.sh
#   ./apt-install-fixed-nemo.sh
#
# Optional env vars:
#   WORKDIR=/path/to/workdir   # default: ./nemo-fix-work
#   KEEP_WORK=1                # keep temporary extracted files

PACKAGE_NAME="nemo"
WORKDIR="${WORKDIR:-$PWD/nemo-fix-work}"
KEEP_WORK="${KEEP_WORK:-0}"

log() {
  printf '\n[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

die() {
  printf '\nERROR: %s\n' "$*" >&2
  exit 1
}

cleanup() {
  if [[ "${KEEP_WORK}" == "1" ]]; then
    log "Keeping workdir: ${WORKDIR}"
    return
  fi

  if [[ -d "${WORKDIR}/extract" ]]; then
    rm -rf "${WORKDIR}/extract"
  fi
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

require_cmd apt
require_cmd apt-cache
require_cmd apt-get
require_cmd dpkg
require_cmd dpkg-deb
require_cmd sed
require_cmd awk
require_cmd grep
require_cmd mktemp

log "Refreshing APT package lists"
sudo apt-get -o APT::Update::Error-Mode=any update || die "Could not refresh APT package lists"

log "Checking package candidates"
POLICY="$(LC_ALL=C apt-cache policy "${PACKAGE_NAME}")" || die "Could not query apt policy for ${PACKAGE_NAME}"
printf '%s\n' "${POLICY}"

INSTALLED_VERSION="$(awk '$1 == "Installed:" {print $2}' <<< "${POLICY}")"
CANDIDATE_VERSION="$(awk '$1 == "Candidate:" {print $2}' <<< "${POLICY}")"

[[ -n "${INSTALLED_VERSION}" ]] || die "Could not determine installed version of ${PACKAGE_NAME}"
[[ -n "${CANDIDATE_VERSION}" && "${CANDIDATE_VERSION}" != "(none)" ]] || die "No APT candidate available for ${PACKAGE_NAME}"

if [[ "${INSTALLED_VERSION}" == "(none)" ]]; then
  log "${PACKAGE_NAME} is not installed. Installing ${CANDIDATE_VERSION}."
elif dpkg --compare-versions "${CANDIDATE_VERSION}" gt "${INSTALLED_VERSION}"; then
  log "New version available: ${INSTALLED_VERSION} -> ${CANDIDATE_VERSION}"
else
  log "No newer version of ${PACKAGE_NAME} available. Installed: ${INSTALLED_VERSION}; candidate: ${CANDIDATE_VERSION}. Nothing to do."
  exit 0
fi

mkdir -p "${WORKDIR}"
cd "${WORKDIR}"
trap cleanup EXIT

log "Downloading ${PACKAGE_NAME} package"
rm -f ./"${PACKAGE_NAME}"_*.deb
apt download "${PACKAGE_NAME}=${CANDIDATE_VERSION}"

DEB_FILE="$(find . -maxdepth 1 -type f -name "${PACKAGE_NAME}_*.deb" | head -n1)"
[[ -n "${DEB_FILE}" ]] || die "Downloaded .deb for ${PACKAGE_NAME} not found"

log "Downloaded: ${DEB_FILE}"
rm -rf extract
mkdir -p extract

log "Extracting package"
dpkg-deb -R "${DEB_FILE}" extract

CONTROL_FILE="extract/DEBIAN/control"
[[ -f "${CONTROL_FILE}" ]] || die "Control file not found: ${CONTROL_FILE}"

log "Original dependency line:"
awk '
  BEGIN {show=0}
  /^Depends:/ {show=1}
  show {print}
  show && /^[A-Z][A-Za-z-]*:/ && !/^Depends:/ {exit}
' "${CONTROL_FILE}" | sed '$d' || true

log "Removing xapp from Depends:"
python3 - <<'PY'
from pathlib import Path
import re
import sys

control_path = Path("extract/DEBIAN/control")
text = control_path.read_text()

m = re.search(r'(?ms)^Depends:\s*(.+?)(?=^[A-Z][A-Za-z-]*:\s|\Z)', text)
if not m:
    print("Could not find Depends field", file=sys.stderr)
    sys.exit(1)

raw_block = m.group(1)
single_line = " ".join(line.strip() for line in raw_block.splitlines())
deps = [d.strip() for d in single_line.split(",") if d.strip()]

filtered = []
removed = []
for dep in deps:
    # remove exactly xapp or xapp with version/arch qualifiers
    if re.match(r'^xapp(?:\s*\(.*\))?(?::\S+)?$', dep):
        removed.append(dep)
    else:
        filtered.append(dep)

if not removed:
    print("WARNING: no xapp dependency found to remove", file=sys.stderr)

new_depends = "Depends: " + ", ".join(filtered)
new_text = text[:m.start()] + new_depends + "\n" + text[m.end():]
control_path.write_text(new_text)

print("Removed dependencies:", ", ".join(removed) if removed else "(none)")
PY

log "Patched dependency line:"
awk '
  BEGIN {show=0}
  /^Depends:/ {show=1}
  show {print}
  show && /^[A-Z][A-Za-z-]*:/ && !/^Depends:/ {exit}
' "${CONTROL_FILE}" | sed '$d' || true

if grep -E '^Depends:.*(^|, )xapp([,: ]|\(|$)' "${CONTROL_FILE}" >/dev/null 2>&1; then
  die "xapp still appears in Depends after patch"
fi

VERSION="$(dpkg-deb -f "${DEB_FILE}" Version)"
ARCH="$(dpkg-deb -f "${DEB_FILE}" Architecture)"
FIXED_DEB="./${PACKAGE_NAME}_${VERSION}+localfix_${ARCH}.deb"

log "Rebuilding package: ${FIXED_DEB}"
dpkg-deb -b extract "${FIXED_DEB}"

log "Verifying rebuilt package metadata"
dpkg-deb -I "${FIXED_DEB}" | sed -n '/^ Depends:/,/^[A-Z]/p'

if dpkg-deb -I "${FIXED_DEB}" | sed -n '/^ Depends:/,/^[A-Z]/p' | grep -q '\bxapp\b'; then
  die "xapp still present in rebuilt package metadata"
fi

sudo apt-mark unhold nemo

log "Installing rebuilt package with dpkg"
sudo dpkg -i "${FIXED_DEB}" || true

log "Attempting dependency fixup"
sudo apt-get -f install -y

log "Checking whether ${PACKAGE_NAME} is already on hold"
if apt-mark showhold | grep -Fxq "${PACKAGE_NAME}"; then
  log "${PACKAGE_NAME} is already on hold"
else
  log "Placing ${PACKAGE_NAME} on hold"
  sudo apt-mark hold "${PACKAGE_NAME}"
fi

cat <<EOF

Done.

Rebuilt package:
  ${WORKDIR}/${PACKAGE_NAME}_${VERSION}+localfix_${ARCH}.deb

Hold status:
  $(apt-mark showhold | grep -Fx "${PACKAGE_NAME}" >/dev/null && echo "${PACKAGE_NAME} is held" || echo "${PACKAGE_NAME} is not held")

Notes:
- This only patches the local nemo package metadata.
- The script now places ${PACKAGE_NAME} on hold if it is not already held.
- If installation still fails, your system may also have broader repo/version skew
  (for example the kelebek mint-tools PPA vs Pop/Ubuntu packages).

EOF
