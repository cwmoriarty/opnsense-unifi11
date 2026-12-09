#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PORT_DIR="$REPO_ROOT/net-mgmt/unifi11"
MAKEFILE="$PORT_DIR/Makefile"
DISTINFO="$PORT_DIR/distinfo"
PKG_DESCR="$PORT_DIR/pkg-descr"
UNIFI_IN="$PORT_DIR/files/unifi.in"
PKGMESSAGE_IN="$PORT_DIR/files/pkg-message.extdb.in"

fail() {
	echo "FAIL: $1" >&2
	exit 1
}

assert_contains() {
	file="$1"
	pattern="$2"
	msg="$3"
	grep -Eq "$pattern" "$file" || fail "$msg (missing '$pattern' in $file)"
}

[ -f "$MAKEFILE" ] || fail "Makefile missing at $MAKEFILE"
[ -f "$DISTINFO" ] || fail "distinfo missing at $DISTINFO"
[ -f "$PKG_DESCR" ] || fail "pkg-descr missing at $PKG_DESCR"
[ -f "$UNIFI_IN" ] || fail "files/unifi.in missing at $UNIFI_IN"
[ -f "$PKGMESSAGE_IN" ] || fail "files/pkg-message.extdb.in missing at $PKGMESSAGE_IN"
[ -f "$REPO_ROOT/LICENSE" ] || fail "LICENSE missing"
[ -f "$REPO_ROOT/README.md" ] || fail "README.md missing"

# 1. Makefile checks
assert_contains "$MAKEFILE" '^PORTNAME=[[:space:]]+unifi11$' "PORTNAME must be unifi11"
assert_contains "$MAKEFILE" '^PORTVERSION=[[:space:]]+11\.1\.61$' "PORTVERSION must be 11.1.61"
assert_contains "$MAKEFILE" '^_UNIFI_DISTFILE=[[:space:]]+80d2-uos-deb13-amd64-11\.1\.61-38169-1-8703feb2-9c14-5685-8c5f-6e306d29d752\.deb$' "_UNIFI_DISTFILE mismatch"
assert_contains "$MAKEFILE" '^CONFLICTS_INSTALL=[[:space:]]+unifi9 unifi10$' "CONFLICTS_INSTALL must list unifi9 unifi10"
assert_contains "$MAKEFILE" '^JAVA_VERSION=[[:space:]]+25$' "JAVA_VERSION must be 25"
assert_contains "$MAKEFILE" '^OPTIONS_DEFINE=[[:space:]]+EXTERNALDB POSTGRESQL$' "OPTIONS_DEFINE must expose EXTERNALDB POSTGRESQL"
assert_contains "$MAKEFILE" 'usr/lib/unifi/lib/native' "post-patch must remove Linux native libs"
assert_contains "$MAKEFILE" 'usr/lib/unifi/bin/unifi\.init' "post-patch must remove Linux bash unifi.init"
assert_contains "$MAKEFILE" 'ace\.jar.*BOOT-INF/classes' "post-extract must repack BOOT-INF/classes into lib/ace.jar for Tomcat JarScanner"
assert_contains "$MAKEFILE" 'snappy-java-\*\.jar' "post-patch must symlink FreeBSD snappy-java.jar"
assert_contains "$MAKEFILE" '^update-dist:' "Makefile must provide update-dist target"

# 2. distinfo checks
assert_contains "$DISTINFO" 'SHA256 \(unifi11-11\.1\.61/80d2-uos-deb13-amd64-11\.1\.61-38169-1-8703feb2-9c14-5685-8c5f-6e306d29d752\.deb\) = 3f83b641128fac9f8ef7516ad2d42cb7d329a5b88ce7cba7689bb0fd733ba1c2' "distinfo SHA256 mismatch"
assert_contains "$DISTINFO" 'SIZE \(unifi11-11\.1\.61/80d2-uos-deb13-amd64-11\.1\.61-38169-1-8703feb2-9c14-5685-8c5f-6e306d29d752\.deb\) = 158918840' "distinfo SIZE mismatch"

# 3. Render files/unifi.in and validate POSIX sh syntax + mandatory flag preservation under custom unifi_javaflags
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

# Stub /etc/rc.subr in an isolated subshell and verify custom unifi_javaflags preserves required flags
cat > "$TMP_DIR/rc.subr" << 'RCSUBR'
load_rc_config() { :; }
run_rc_command() {
	printf 'CLASSPATH=%s\nARGS=%s\n' "${CLASSPATH:-}" "$command_args"
}
RCSUBR

sed "s|\. /etc/rc.subr|. \"$TMP_DIR/rc.subr\"|" "$TMP_DIR/unifi.rc" > "$TMP_DIR/unifi.harness"
CMD_ARGS=$(unifi_javaflags="-Xmx2048M -Dunifi.db.extraargs=--quiet" sh "$TMP_DIR/unifi.harness" start)

case "$CMD_ARGS" in
	*"CLASSPATH=/usr/local/share/java/unifi/lib/*"*) ;;
	*) fail "rc.d script must export flat CLASSPATH for lib/* (including ace.jar): $CMD_ARGS" ;;
esac
case "$CMD_ARGS" in
	*"-Dunifi.core.enabled=false"*) ;;
	*) fail "Custom unifi_javaflags dropped -Dunifi.core.enabled=false: $CMD_ARGS" ;;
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
	*"-Xmx2048M"*) ;;
	*) fail "Custom unifi_javaflags override not honored: $CMD_ARGS" ;;
esac
case "$CMD_ARGS" in
	*"com.ubnt.ace.Launcher start"*) ;;
	*) fail "Mongo mode must launch com.ubnt.ace.Launcher start on flat classpath: $CMD_ARGS" ;;
esac

# Verify stop_postcmd passes hyphenated signal to kill
assert_contains "$UNIFI_IN" 'kill -\$\{sig_stop:-TERM\}' "stop_postcmd must pass -TERM (with leading hyphen) to kill"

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
