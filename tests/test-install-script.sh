#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
INSTALLER="$REPO_ROOT/scripts/install-opnsense.sh"
MAKEFILE="$REPO_ROOT/net-mgmt/unifi11/Makefile"
DISTINFO="$REPO_ROOT/net-mgmt/unifi11/distinfo"

fail() {
	echo "FAIL: $1" >&2
	exit 1
}

[ -x "$INSTALLER" ] || fail "Installer missing or not executable at $INSTALLER"
sh -n "$INSTALLER" || fail "Installer failed POSIX sh -n syntax check"

PORTVERSION=$(awk '/^PORTVERSION=[[:space:]]+/ { print $2; exit }' "$MAKEFILE")
DISTFILE=$(awk '/^_UNIFI_DISTFILE=[[:space:]]+/ { print $2; exit }' "$MAKEFILE")
EXPECTED_SHA=$(awk -v key="SHA256 (unifi11-${PORTVERSION}/${DISTFILE}) =" 'index($0, key) == 1 { print $NF; exit }' "$DISTINFO")

# 1. Dry-run default mode
OUT=$("$INSTALLER" --dry-run)
case "$OUT" in
	*"UniFi Network Application: ${PORTVERSION}"*"Expected SHA256:           ${EXPECTED_SHA}"*"Database mode:             mongo (external_db=0)"*) ;;
	*) fail "Dry-run output mismatch: $OUT" ;;
esac

# 2. Dry-run postgresql + external-db mode
PG_OUT=$("$INSTALLER" --dry-run --db-mode postgresql --external-db)
case "$PG_OUT" in
	*"Database mode:             postgresql (external_db=1)"*) ;;
	*) fail "Dry-run postgresql output mismatch: $PG_OUT" ;;
esac

# 3. Invalid --db-mode must fail cleanly
if "$INSTALLER" --dry-run --db-mode sqlite >/dev/null 2>&1; then
	fail "Invalid --db-mode should exit non-zero"
fi

# 4. Missing --db-mode argument must fail cleanly
if "$INSTALLER" --db-mode >/dev/null 2>&1; then
	fail "Missing --db-mode argument should exit non-zero"
fi

echo "PASS: All install-opnsense.sh assertions passed"
