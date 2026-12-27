#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PORT_DIR="$REPO_ROOT/net-mgmt/unifi11"
MAKEFILE="$PORT_DIR/Makefile"
DISTINFO="$PORT_DIR/distinfo"
PKG_DESCR="$PORT_DIR/pkg-descr"
UNIFI_IN="$PORT_DIR/files/unifi.in"
PKGMESSAGE_IN="$PORT_DIR/files/pkg-message.extdb.in"
LICENSE_FILE="$REPO_ROOT/LICENSE"

fail() {
	echo "FAIL: $1" >&2
	exit 1
}

assert_contains() {
	file="$1"
	pattern="$2"
	msg="$3"
	grep -Eq -- "$pattern" "$file" || fail "$msg (missing '$pattern' in $file)"
}

assert_not_contains() {
	file="$1"
	pattern="$2"
	msg="$3"
	if grep -Eq -- "$pattern" "$file"; then
		fail "$msg (unexpected '$pattern' in $file)"
	fi
}

[ -f "$MAKEFILE" ] || fail "Makefile missing at $MAKEFILE"
[ -f "$DISTINFO" ] || fail "distinfo missing at $DISTINFO"
[ -f "$PKG_DESCR" ] || fail "pkg-descr missing at $PKG_DESCR"
[ -f "$UNIFI_IN" ] || fail "files/unifi.in missing at $UNIFI_IN"
[ -f "$PKGMESSAGE_IN" ] || fail "files/pkg-message.extdb.in missing at $PKGMESSAGE_IN"
[ -f "$LICENSE_FILE" ] || fail "LICENSE missing"
[ -f "$REPO_ROOT/README.md" ] || fail "README.md missing"

# 0. LICENSE integrity
assert_contains "$LICENSE_FILE" '^BSD 2-Clause License$' "LICENSE must declare BSD 2-Clause"
assert_contains "$LICENSE_FILE" '^1\. Redistributions of source code must retain the above copyright notice' "LICENSE clause 1 must be standard BSD 2-Clause"
assert_not_contains "$LICENSE_FILE" 'not allowed to sell' "LICENSE must not contain contradictory non-commercial clause"

# 1. Makefile checks
PORTVERSION=$(awk '/^PORTVERSION=[[:space:]]+/ { print $2; exit }' "$MAKEFILE")
DISTFILE=$(awk '/^_UNIFI_DISTFILE=[[:space:]]+/ { print $2; exit }' "$MAKEFILE")
[ -n "$PORTVERSION" ] || fail "PORTVERSION missing in Makefile"
[ -n "$DISTFILE" ] || fail "_UNIFI_DISTFILE missing in Makefile"

assert_contains "$MAKEFILE" '^PORTNAME=[[:space:]]+unifi11$' "PORTNAME must be unifi11"
assert_contains "$MAKEFILE" '^CONFLICTS_INSTALL=[[:space:]]+unifi9 unifi10$' "CONFLICTS_INSTALL must list unifi9 unifi10"
assert_contains "$MAKEFILE" '^USES=[[:space:]]+cpe java:extract,run$' "USES must declare java:extract,run for jar in post-extract"
assert_contains "$MAKEFILE" '^JAVA_VERSION=[[:space:]]+25$' "JAVA_VERSION must be 25"
assert_contains "$MAKEFILE" '^OPTIONS_DEFINE=[[:space:]]+EXTERNALDB POSTGRESQL$' "OPTIONS_DEFINE must expose EXTERNALDB POSTGRESQL"
assert_contains "$MAKEFILE" 'databases/mongodb70@\$\{MONGODB_FLAVOR\}' "RUN_DEPENDS must use MONGODB_FLAVOR instead of raw FLAVOR"
assert_contains "$MAKEFILE" 'usr/lib/unifi/lib/native' "post-patch must remove Linux native libs"
assert_contains "$MAKEFILE" 'usr/lib/unifi/bin/unifi\.init' "post-patch must remove Linux bash unifi.init"
assert_contains "$MAKEFILE" 'MANIFEST\.MF\.clean' "post-extract must preserve non-loader MANIFEST.MF metadata"
assert_contains "$MAKEFILE" 'ace\.jar.*BOOT-INF/classes' "post-extract must repack BOOT-INF/classes into lib/ace.jar for Tomcat JarScanner"
assert_contains "$MAKEFILE" '\$\{JAR\} -c0fm ace\.jar' "post-extract must use -c0fm store mode for fast packaging and startup"
assert_contains "$MAKEFILE" 'snappy-java-\*\.jar' "post-patch must symlink FreeBSD snappy-java.jar"
assert_contains "$MAKEFILE" '^update-dist:' "Makefile must provide update-dist target"

# 2. distinfo matches Makefile PORTVERSION and _UNIFI_DISTFILE
grep -Fq "SHA256 (unifi11-${PORTVERSION}/${DISTFILE}) = " "$DISTINFO" || fail "distinfo SHA256 entry does not match Makefile"
grep -Fq "SIZE (unifi11-${PORTVERSION}/${DISTFILE}) = " "$DISTINFO" || fail "distinfo SIZE entry does not match Makefile"

# 3. Render files/unifi.in and validate POSIX sh syntax + mandatory flag precedence
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

sed \
	-e 's|%%USERS%%|unifi|g' \
	-e 's|%%GROUPS%%|unifi|g' \
	-e 's|%%PREFIX%%|/usr/local|g' \
	-e 's|%%JAVASHAREDIR%%|/usr/local/share/java|g' \
	-e 's|%%JAVA_HOME%%|/usr/local/openjdk25|g' \
	-e 's|%%DEFAULT_DB_MODE%%|mongo|g' \
	"$UNIFI_IN" > "$TMP_DIR/unifi.rc"

sh -n "$TMP_DIR/unifi.rc" || fail "Rendered unifi.rc failed POSIX sh -n syntax check"

cat > "$TMP_DIR/rc.subr" << 'RCSUBR'
load_rc_config() { :; }
run_rc_command() {
	printf 'ARGS=%s\n' "$command_args"
}
RCSUBR

sed "s|\. /etc/rc.subr|. \"$TMP_DIR/rc.subr\"|" "$TMP_DIR/unifi.rc" > "$TMP_DIR/unifi.harness"
CMD_ARGS=$(unifi_javaflags="-Xmx2048M -Dunifi.core.enabled=true" sh "$TMP_DIR/unifi.harness" start)

case "$CMD_ARGS" in
	*'-cp /usr/local/share/java/unifi/lib/\*'*) ;;
	*) fail "rc.d script must escape wildcard in -cp /usr/local/share/java/unifi/lib/\\* for rc.subr eval: $CMD_ARGS" ;;
esac
case "$CMD_ARGS" in
	*"-Xmx2048M -Dunifi.core.enabled=true"*"-Dunifi.core.enabled=false"*) ;;
	*) fail "Mandatory flags must appear after unifi_javaflags so they take precedence: $CMD_ARGS" ;;
esac
case "$CMD_ARGS" in
	*"-Dunifi.mongodb.service.enabled=false"*) ;;
	*) fail "Custom unifi_javaflags dropped -Dunifi.mongodb.service.enabled=false: $CMD_ARGS" ;;
esac
case "$CMD_ARGS" in
	*"-Dunifi.rmq.enabled=false"*) ;;
	*) fail "Custom unifi_javaflags dropped -Dunifi.rmq.enabled=false: $CMD_ARGS" ;;
esac
case "$CMD_ARGS" in
	*"-Dunifi.active.db.mode=mongo"*) ;;
	*) fail "Custom unifi_javaflags dropped -Dunifi.active.db.mode=mongo: $CMD_ARGS" ;;
esac
case "$CMD_ARGS" in
	*"-Dorg.xerial.snappy.lib.path=/usr/local/lib"*) ;;
	*) fail "Custom unifi_javaflags dropped snappy lib.path: $CMD_ARGS" ;;
esac
case "$CMD_ARGS" in
	*"-Dorg.xerial.snappy.lib.name=libsnappyjava.so"*) ;;
	*) fail "Custom unifi_javaflags dropped snappy lib.name: $CMD_ARGS" ;;
esac
case "$CMD_ARGS" in
	*"com.ubnt.ace.Launcher start"*) ;;
	*) fail "Mongo mode must launch com.ubnt.ace.Launcher start: $CMD_ARGS" ;;
esac

# Verify stop_postcmd passes hyphenated signal to kill and health command exists
assert_contains "$UNIFI_IN" 'kill -\$\{sig_stop:-TERM\}' "stop_postcmd must pass -TERM (with leading hyphen) to kill"
assert_contains "$UNIFI_IN" '^extra_commands="health"$' "rc.d script must expose extra_commands=\"health\""
assert_contains "$UNIFI_IN" '^unifi_health_cmd\(\)$' "rc.d script must define unifi_health_cmd()"
assert_contains "$UNIFI_IN" '--no-verify-peer --no-verify-hostname' "unifi_health_cmd must pass --no-verify-hostname to fetch for self-signed cert"

# Also verify POSTGRESQL default mode substitution
sed \
	-e 's|%%USERS%%|unifi|g' \
	-e 's|%%GROUPS%%|unifi|g' \
	-e 's|%%PREFIX%%|/usr/local|g' \
	-e 's|%%JAVASHAREDIR%%|/usr/local/share/java|g' \
	-e 's|%%JAVA_HOME%%|/usr/local/openjdk25|g' \
	-e 's|%%DEFAULT_DB_MODE%%|postgresql|g' \
	-e "s|\. /etc/rc.subr|. \"$TMP_DIR/rc.subr\"|" \
	"$UNIFI_IN" > "$TMP_DIR/unifi.pg.harness"

PG_ARGS=$(sh "$TMP_DIR/unifi.pg.harness" start)
case "$PG_ARGS" in
	*"-Dunifi.active.db.mode=postgresql"*"com.ubnt.ace.BootLauncher"*) ;;
	*) fail "POSTGRESQL build did not default unifi_db_mode to postgresql BootLauncher: $PG_ARGS" ;;
esac

echo "PASS: All port file assertions passed"
