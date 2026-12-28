#!/usr/bin/env bash
# Installs the pinned App Store Connect CLI (asc) for Linux x86-64 runners.
# Usage: scripts/install-asc.sh <install-dir>
# Downloads one exact release asset and refuses to install it unless its SHA-256
# matches the value committed here. To bump: change both values below from the
# release's published asc_<version>_checksums.txt.
set -euo pipefail

ASC_CLI_VERSION='7.22.1'
# SHA-256 of asc_7.22.1_linux_amd64 (release 7.22.1 of rorkai/App-Store-Connect-CLI).
ASC_CLI_SHA256='32396a2564f07308b5e01a7338e2a647bcf6885125dcf910121e87d807b88593'
ASC_CLI_URL="https://github.com/rorkai/App-Store-Connect-CLI/releases/download/${ASC_CLI_VERSION}/asc_${ASC_CLI_VERSION}_linux_amd64"

INSTALL_DIR="${1:?usage: install-asc.sh <install-dir>}"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

curl -fsSL --retry 3 --max-time 120 -o "$WORK_DIR/asc" "$ASC_CLI_URL"
if ! echo "${ASC_CLI_SHA256}  ${WORK_DIR}/asc" | sha256sum -c -; then
  echo "::error::asc CLI checksum mismatch; refusing to install it"
  exit 1
fi
mkdir -p "$INSTALL_DIR"
install -m 0755 "$WORK_DIR/asc" "$INSTALL_DIR/asc"

REPORTED="$("$INSTALL_DIR/asc" --version)"
case "$REPORTED" in
  "$ASC_CLI_VERSION"*) echo "Installed asc $REPORTED" ;;
  *) echo "::error::asc reports '$REPORTED', expected $ASC_CLI_VERSION"; exit 1 ;;
esac
