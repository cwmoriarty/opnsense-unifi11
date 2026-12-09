#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
UPDATER="$REPO_ROOT/scripts/update-version.sh"
MAKEFILE="$REPO_ROOT/net-mgmt/unifi11/Makefile"

fail() {
	echo "FAIL: $1" >&2
	exit 1
}

[ -x "$UPDATER" ] || fail "Updater script missing or not executable at $UPDATER"

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

# 1. Fixture test: ensure 10.6.x and arm64 are ignored, and highest 11.x amd64 release is chosen without modifying Makefile in --check mode
cat > "$TMP_DIR/fixture.json" << 'JSON'
{
  "_embedded": {
    "firmware": [
      {
        "version": "v10.6.109-36013-1",
        "channel": "release",
        "platform": "uos-deb11-amd64",
        "_links": { "data": { "href": "https://fw-download.ubnt.com/data/unifi/aaaa-uos-deb11-amd64-10.6.109-36013-1-1111.deb" } }
      },
      {
        "version": "v11.1.99-39000-1",
        "channel": "release",
        "platform": "uos-deb13-arm64",
        "_links": { "data": { "href": "https://fw-download.ubnt.com/data/unifi/bbbb-uos-deb13-arm64-11.1.99-39000-1-2222.deb" } }
      },
      {
        "version": "v11.1.61-38169-1",
        "channel": "release",
        "platform": "uos-deb13-amd64",
        "_links": { "data": { "href": "https://fw-download.ubnt.com/data/unifi/80d2-uos-deb13-amd64-11.1.61-38169-1-8703feb2-9c14-5685-8c5f-6e306d29d752.deb" } }
      },
      {
        "version": "v11.1.99-39000-1",
        "channel": "release",
        "platform": "uos-deb13-amd64",
        "_links": { "data": { "href": "https://fw-download.ubnt.com/data/unifi/cccc-uos-deb13-amd64-11.1.99-39000-1-3333.deb" } }
      },
      {
        "version": "v11.2.0-40000-1",
        "channel": "beta-public",
        "platform": "uos-deb13-amd64",
        "_links": { "data": { "href": "https://fw-download.ubnt.com/data/unifi/dddd-uos-deb13-amd64-11.2.0-40000-1-4444.deb" } }
      }
    ]
  }
}
JSON

BEFORE_SHA=$(shasum -a 256 "$MAKEFILE" | awk '{print $1}')
OUT=$("$UPDATER" --check --api-json "$TMP_DIR/fixture.json")
AFTER_SHA=$(shasum -a 256 "$MAKEFILE" | awk '{print $1}')

[ "$BEFORE_SHA" = "$AFTER_SHA" ] || fail "--check modified Makefile"

case "$OUT" in
	*"Latest:  11.1.99"*"cccc-uos-deb13-amd64-11.1.99-39000-1-3333.deb"*) ;;
	*) fail "Fixture selection failed; got: $OUT" ;;
esac

# 2. Live Ubiquiti API check: verify current 11.x release resolves cleanly
LIVE_OUT=$("$UPDATER" --check)
case "$LIVE_OUT" in
	*"Already up to date (11.1.61)"*|*"Latest:  11."*) ;;
	*) fail "Live API check failed; got: $LIVE_OUT" ;;
esac

echo "PASS: All update-version.sh assertions passed"
