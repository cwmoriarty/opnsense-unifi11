#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PORT_DIR="$REPO_ROOT/net-mgmt/unifi11"
MAKEFILE="$PORT_DIR/Makefile"
DISTINFO="$PORT_DIR/distinfo"
API_URL="https://fw-update.ubnt.com/api/firmware-latest?filter=eq~~product~~unifi"
MASTER_SITE_PREFIX="https://fw-download.ubnt.com/data/unifi/"

CHECK_ONLY=0
CHANNEL="release"
API_JSON_FILE=""

usage() {
	echo "Usage: $0 [--check] [--channel <channel>] [--api-json <file>]" >&2
	exit 1
}

while [ "$#" -gt 0 ]; do
	case "$1" in
		--check)
			CHECK_ONLY=1
			shift
			;;
		--channel)
			[ "$#" -ge 2 ] || usage
			CHANNEL="$2"
			shift 2
			;;
		--api-json)
			[ "$#" -ge 2 ] || usage
			API_JSON_FILE="$2"
			shift 2
			;;
		*)
			usage
			;;
	esac
done

REQUIRED_CMDS="jq awk sed"
if [ -z "$API_JSON_FILE" ] || [ "$CHECK_ONLY" -eq 0 ]; then
	REQUIRED_CMDS="$REQUIRED_CMDS curl"
fi

for cmd in $REQUIRED_CMDS; do
	command -v "$cmd" >/dev/null 2>&1 || {
		echo "Error: required command '$cmd' not found" >&2
		exit 1
	}
done

CURRENT_VER=$(awk '/^PORTVERSION=[[:space:]]+/ { print $2; exit }' "$MAKEFILE")
CURRENT_DIST=$(awk '/^_UNIFI_DISTFILE=[[:space:]]+/ { print $2; exit }' "$MAKEFILE")

if [ -z "$CURRENT_VER" ] || [ -z "$CURRENT_DIST" ]; then
	echo "Error: failed to parse PORTVERSION or _UNIFI_DISTFILE from $MAKEFILE" >&2
	exit 1
fi

if [ -n "$API_JSON_FILE" ]; then
	JSON_PAYLOAD=$(cat "$API_JSON_FILE")
else
	JSON_PAYLOAD=$(curl -fsSL "$API_URL")
fi

PARSED=$(printf '%s\n' "$JSON_PAYLOAD" | jq -r --arg ch "$CHANNEL" '
	[
		(._embedded.firmware // [])[]
		| select((.channel // "") == $ch)
		| select((.version // "") | test("^v11\\."))
		| select((.platform // "") | test("^uos-deb[0-9]+-amd64$"))
		| select((._links.data.href // null) | type == "string")
		| {
			clean_ver: (.version | sub("^v"; "") | split("-")[0]),
			sort_key: [(.version | sub("^v"; "") | scan("[0-9]+") | tonumber)],
			href: ._links.data.href
		}
	]
	| sort_by(.sort_key)
	| last
	| if . == null then "" else "\(.clean_ver)\t\(.href)" end
')

if [ -z "$PARSED" ]; then
	echo "Error: no matching UniFi 11.x amd64 release found on channel '$CHANNEL'" >&2
	exit 1
fi

LATEST_VER=$(printf '%s\n' "$PARSED" | awk -F '\t' '{print $1}')
LATEST_URL=$(printf '%s\n' "$PARSED" | awk -F '\t' '{print $2}')

case "$LATEST_URL" in
	"${MASTER_SITE_PREFIX}"*) ;;
	*)
		echo "Error: unexpected download base URL (expected ${MASTER_SITE_PREFIX}*): $LATEST_URL" >&2
		exit 1
		;;
esac

LATEST_DIST=$(basename "${LATEST_URL%%\?*}")

echo "Current: $CURRENT_VER ($CURRENT_DIST)"
echo "Latest:  $LATEST_VER ($LATEST_DIST)"
echo "URL:     $LATEST_URL"

if [ "$CURRENT_VER" = "$LATEST_VER" ] && [ "$CURRENT_DIST" = "$LATEST_DIST" ]; then
	echo "Already up to date ($CURRENT_VER)"
	exit 0
fi

if [ "$CHECK_ONLY" -eq 1 ]; then
	echo "Update available: $CURRENT_VER -> $LATEST_VER"
	exit 0
fi

TMP_DEB=""
TMP_MK=""
TMP_DIST=""
cleanup() {
	rm -f "$TMP_DEB" "$TMP_MK" "$TMP_DIST"
}
trap cleanup EXIT

TMP_DEB=$(mktemp)
echo "Downloading $LATEST_URL to compute SHA256..."
curl -fL "$LATEST_URL" -o "$TMP_DEB"

if command -v sha256 >/dev/null 2>&1; then
	SHA=$(sha256 -q "$TMP_DEB")
elif command -v sha256sum >/dev/null 2>&1; then
	SHA=$(sha256sum "$TMP_DEB" | awk '{print $1}')
elif command -v shasum >/dev/null 2>&1; then
	SHA=$(shasum -a 256 "$TMP_DEB" | awk '{print $1}')
else
	echo "Error: no SHA-256 utility found (tried sha256, sha256sum, shasum)" >&2
	exit 1
fi

SIZE=$(wc -c < "$TMP_DEB" | tr -d ' ')
TS=$(date +%s)

TAB=$(printf '\t')
TMP_MK=$(mktemp "$PORT_DIR/.Makefile.XXXXXX")
sed \
	-e "s|^PORTVERSION=.*|PORTVERSION=${TAB}${LATEST_VER}|" \
	-e "s|^_UNIFI_DISTFILE=.*|_UNIFI_DISTFILE=${TAB}${LATEST_DIST}|" \
	-e "/^PORTREVISION=/d" \
	"$MAKEFILE" > "$TMP_MK"
chmod 0644 "$TMP_MK"

TMP_DIST=$(mktemp "$PORT_DIR/.distinfo.XXXXXX")
cat > "$TMP_DIST" << EOF
TIMESTAMP = $TS
SHA256 (unifi11-${LATEST_VER}/${LATEST_DIST}) = $SHA
SIZE (unifi11-${LATEST_VER}/${LATEST_DIST}) = $SIZE
EOF
chmod 0644 "$TMP_DIST"

mv "$TMP_MK" "$MAKEFILE"
mv "$TMP_DIST" "$DISTINFO"

echo "Updated net-mgmt/unifi11 to $LATEST_VER"
