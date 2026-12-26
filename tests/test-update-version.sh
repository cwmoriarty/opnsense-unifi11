#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
UPDATER="$REPO_ROOT/scripts/update-version.sh"
MAKEFILE="$REPO_ROOT/net-mgmt/unifi11/Makefile"

fail() {
	echo "FAIL: $1" >&2
	exit 1
}

file_sha256() {
	if command -v sha256 >/dev/null 2>&1; then
		sha256 -q "$1"
	elif command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | awk '{print $1}'
	else
		shasum -a 256 "$1" | awk '{print $1}'
	fi
}

[ -x "$UPDATER" ] || fail "Updater script missing or not executable at $UPDATER"
sh -n "$UPDATER" || fail "Updater script failed POSIX sh -n syntax check"

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

# 1. Fixture test: numeric sort (11.1.9 vs 11.1.10), ignore 10.6.x and arm64, ignore null fields, do not modify Makefile in --check mode
cat > "$TMP_DIR/fixture.json" << 'JSON'
{
  "_embedded": {
    "firmware": [
      {
        "version": null,
        "channel": "release",
        "platform": "uos-deb13-amd64"
      },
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
        "version": "v11.1.9-38000-1",
        "channel": "release",
        "platform": "uos-deb13-amd64",
        "_links": { "data": { "href": "https://fw-download.ubnt.com/data/unifi/1111-uos-deb13-amd64-11.1.9-38000-1-aaaa.deb" } }
      },
      {
        "version": "v11.1.10-38100-1",
        "channel": "release",
        "platform": "uos-deb13-amd64",
        "_links": { "data": { "href": "https://fw-download.ubnt.com/data/unifi/2222-uos-deb13-amd64-11.1.10-38100-1-bbbb.deb" } }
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

BEFORE_SHA=$(file_sha256 "$MAKEFILE")
OUT=$("$UPDATER" --check --api-json "$TMP_DIR/fixture.json")
AFTER_SHA=$(file_sha256 "$MAKEFILE")

[ "$BEFORE_SHA" = "$AFTER_SHA" ] || fail "--check modified Makefile"

case "$OUT" in
	*"Latest:  11.1.10"*"2222-uos-deb13-amd64-11.1.10-38100-1-bbbb.deb"*) ;;
	*) fail "Numeric version sort or fixture selection failed; got: $OUT" ;;
esac

# 2. Channel selection test
BETA_OUT=$("$UPDATER" --check --channel beta-public --api-json "$TMP_DIR/fixture.json")
case "$BETA_OUT" in
	*"Latest:  11.2.0"*"dddd-uos-deb13-amd64-11.2.0-40000-1-4444.deb"*) ;;
	*) fail "--channel beta-public selection failed; got: $BETA_OUT" ;;
esac

# 3. Missing flag argument must exit non-zero cleanly
if "$UPDATER" --channel >/dev/null 2>&1; then
	fail "--channel without argument should fail"
fi

# 4. Unexpected download host must be rejected
cat > "$TMP_DIR/bad-host.json" << 'JSON'
{
  "_embedded": {
    "firmware": [
      {
        "version": "v11.9.9-99999-1",
        "channel": "release",
        "platform": "uos-deb13-amd64",
        "_links": { "data": { "href": "https://evil.example.com/unifi/bad.deb" } }
      }
    ]
  }
}
JSON

if "$UPDATER" --check --api-json "$TMP_DIR/bad-host.json" >/dev/null 2>&1; then
	fail "Unexpected download host should be rejected"
fi

# 5. Optional live Ubiquiti API check (opt-in via RUN_LIVE_TESTS=1)
if [ "${RUN_LIVE_TESTS:-0}" = "1" ]; then
	LIVE_OUT=$("$UPDATER" --check)
	case "$LIVE_OUT" in
		*"Already up to date (11."* | *"Latest:  11."*) ;;
		*) fail "Live API check failed; got: $LIVE_OUT" ;;
	esac
fi

echo "PASS: All update-version.sh assertions passed"
