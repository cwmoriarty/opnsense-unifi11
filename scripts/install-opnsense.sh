#!/bin/sh
set -eu

# Fast, zero-ports-tree installer for UniFi Network Application 11.x on FreeBSD / OPNsense.
# Fetches Ubiquiti's official .deb directly from fw-download.ubnt.com and verifies its
# SHA-256 against net-mgmt/unifi11/distinfo before installing.

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PORT_DIR="$REPO_ROOT/net-mgmt/unifi11"
MAKEFILE="$PORT_DIR/Makefile"
DISTINFO="$PORT_DIR/distinfo"
UNIFI_IN="$PORT_DIR/files/unifi.in"

PREFIX="/usr/local"
JAVASHAREDIR="${PREFIX}/share/java"
JAVA_HOME="${PREFIX}/openjdk25"
JAVAJARDIR="${JAVASHAREDIR}/classes"
UNIFI_DIR="${JAVASHAREDIR}/unifi"
UNIFI_USER="unifi"
UNIFI_GROUP="unifi"
DB_MODE="mongo"
EXTERNAL_DB=0
SKIP_BACKUP=0
NO_START=0
DRY_RUN=0

usage() {
	cat >&2 << EOF
Usage: $0 [options]
  --db-mode <mongo|postgresql>  Database backend (default: mongo)
  --external-db                 Skip local mongodb70 install and bin/mongod symlink
  --skip-backup                 Skip backing up ${UNIFI_DIR}/data before install
  --no-start                    Install without starting service unifi
  --dry-run                     Print resolved version, URL, SHA256, and planned steps without modifying the system
EOF
	exit 1
}

while [ "$#" -gt 0 ]; do
	case "$1" in
		--db-mode)
			[ "$#" -ge 2 ] || usage
			case "$2" in
				mongo|postgresql) DB_MODE="$2" ;;
				*) echo "Error: --db-mode must be 'mongo' or 'postgresql'" >&2; exit 1 ;;
			esac
			shift 2
			;;
		--external-db)
			EXTERNAL_DB=1
			shift
			;;
		--skip-backup)
			SKIP_BACKUP=1
			shift
			;;
		--no-start)
			NO_START=1
			shift
			;;
		--dry-run)
			DRY_RUN=1
			shift
			;;
		-h|--help)
			usage
			;;
		*)
			usage
			;;
	esac
done

PORTVERSION=$(awk '/^PORTVERSION=[[:space:]]+/ { print $2; exit }' "$MAKEFILE")
MASTER_SITES=$(awk '/^MASTER_SITES=[[:space:]]+/ { print $2; exit }' "$MAKEFILE")
DISTFILE=$(awk '/^_UNIFI_DISTFILE=[[:space:]]+/ { print $2; exit }' "$MAKEFILE")

if [ -z "$PORTVERSION" ] || [ -z "$MASTER_SITES" ] || [ -z "$DISTFILE" ]; then
	echo "Error: failed to parse PORTVERSION, MASTER_SITES, or _UNIFI_DISTFILE from $MAKEFILE" >&2
	exit 1
fi

EXPECTED_SHA=$(awk -v key="SHA256 (unifi11-${PORTVERSION}/${DISTFILE}) =" 'index($0, key) == 1 { print $NF; exit }' "$DISTINFO")
if [ -z "$EXPECTED_SHA" ]; then
	echo "Error: SHA256 entry for unifi11-${PORTVERSION}/${DISTFILE} not found in $DISTINFO" >&2
	exit 1
fi

DOWNLOAD_URL="${MASTER_SITES}${DISTFILE}"

echo "UniFi Network Application: ${PORTVERSION}"
echo "Distfile:                  ${DISTFILE}"
echo "Download URL:              ${DOWNLOAD_URL}"
echo "Expected SHA256:           ${EXPECTED_SHA}"
echo "Database mode:             ${DB_MODE} (external_db=${EXTERNAL_DB})"

if [ "$DRY_RUN" -eq 1 ]; then
	echo "Dry run complete. No changes made."
	exit 0
fi

if [ "$(uname -s)" != "FreeBSD" ]; then
	echo "Error: this installer must be run on FreeBSD or OPNsense." >&2
	exit 1
fi

if [ "$(id -u)" -ne 0 ]; then
	echo "Error: please run as root." >&2
	exit 1
fi

echo "==> Installing runtime dependencies"
pkg install -y -A openjdk25 snappyjava
if [ "$DB_MODE" = "mongo" ] && [ "$EXTERNAL_DB" -eq 0 ]; then
	if ! pkg info -e mongodb70 >/dev/null 2>&1; then
		if ! pkg install -y -A mongodb70; then
			echo "==> Retrying mongodb70 install for OPNsense 27.1 openssl35 rename"
			pkg install -y -A curl cyrus-sasl libunwind snappy snowballstemmer yaml-cpp zstd
			TMP_MONGO_DIR=$(mktemp -d)
			pkg fetch -y -o "$TMP_MONGO_DIR" mongodb70
			pkg add -A -M "$TMP_MONGO_DIR"/All/mongodb70-*.pkg
			rm -rf "$TMP_MONGO_DIR"
		fi
	fi
fi

echo "==> Ensuring ${UNIFI_USER}:${UNIFI_GROUP} user and group exist"
pw groupshow "$UNIFI_GROUP" >/dev/null 2>&1 || pw groupadd "$UNIFI_GROUP" -g 975 >/dev/null 2>&1 || pw groupadd "$UNIFI_GROUP"
pw usershow "$UNIFI_USER" >/dev/null 2>&1 || pw useradd "$UNIFI_USER" -u 975 -g "$UNIFI_GROUP" -d /nonexistent -s /usr/sbin/nologin -c "UniFi Controller" >/dev/null 2>&1 || pw useradd "$UNIFI_USER" -g "$UNIFI_GROUP" -d /nonexistent -s /usr/sbin/nologin -c "UniFi Controller"

if [ -x "${PREFIX}/etc/rc.d/unifi" ]; then
	echo "==> Stopping existing unifi service"
	service unifi stop 2>/dev/null || true
fi

if [ "$SKIP_BACKUP" -eq 0 ] && [ -d "${UNIFI_DIR}/data" ]; then
	BACKUP_PATH="/root/unifi-data-backup-$(date +%Y%m%d-%H%M%S).tar.gz"
	echo "==> Backing up ${UNIFI_DIR}/data to ${BACKUP_PATH}"
	tar -czf "$BACKUP_PATH" -C "$UNIFI_DIR" data
fi

WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT

DEB_PATH="${WORK_DIR}/${DISTFILE}"
echo "==> Downloading ${DOWNLOAD_URL}"
if command -v fetch >/dev/null 2>&1; then
	fetch -o "$DEB_PATH" "$DOWNLOAD_URL"
else
	curl -fL "$DOWNLOAD_URL" -o "$DEB_PATH"
fi

ACTUAL_SHA=$(sha256 -q "$DEB_PATH")
if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
	echo "Error: SHA256 mismatch!" >&2
	echo "  Expected: ${EXPECTED_SHA}" >&2
	echo "  Actual:   ${ACTUAL_SHA}" >&2
	exit 1
fi
echo "==> SHA256 verified OK"

echo "==> Extracting and repacking UniFi ${PORTVERSION} (store mode)"
mkdir -p "${WORK_DIR}/stage"
ar -p "$DEB_PATH" data.tar.xz | tar -C "${WORK_DIR}/stage" -xf -

STAGE_UNIFI="${WORK_DIR}/stage/usr/lib/unifi"
(
	cd "${STAGE_UNIFI}/lib"
	tar -xf ace.jar BOOT-INF META-INF/MANIFEST.MF
	mv BOOT-INF/lib/*.jar .
	grep -Ev '^(Main-Class|Start-Class|Spring-Boot-Classes|Spring-Boot-Lib):' META-INF/MANIFEST.MF > MANIFEST.MF.clean
	rm -f ace.jar
	"${JAVA_HOME}/bin/jar" -c0fm ace.jar MANIFEST.MF.clean -C BOOT-INF/classes .
	rm -rf BOOT-INF META-INF MANIFEST.MF.clean
	set -- snappy-java-*.jar
	[ "$#" -eq 1 ] && [ -e "$1" ]
	ln -h -f -s "${JAVAJARDIR}/snappy-java.jar" "$1"
)
rm -rf "${STAGE_UNIFI}/lib/native" "${STAGE_UNIFI}/bin/unifi.init"

echo "==> Installing application files into ${UNIFI_DIR}"
mkdir -p "$UNIFI_DIR"
rm -rf "${UNIFI_DIR}/lib" "${UNIFI_DIR}/webapps" "${UNIFI_DIR}/dl" "${UNIFI_DIR}/bin"
(cd "$STAGE_UNIFI" && tar -cf - .) | tar -C "$UNIFI_DIR" -xf -

for dir in conf data logs run work; do
	mkdir -p "${UNIFI_DIR}/${dir}"
	chown "${UNIFI_USER}:wheel" "${UNIFI_DIR}/${dir}"
done

if [ "$DB_MODE" = "mongo" ] && [ "$EXTERNAL_DB" -eq 0 ]; then
	mkdir -p "${UNIFI_DIR}/bin"
	ln -sf "${PREFIX}/bin/mongod" "${UNIFI_DIR}/bin/mongod"
fi

echo "==> Installing rc.d script at ${PREFIX}/etc/rc.d/unifi"
sed \
	-e "s|%%USERS%%|${UNIFI_USER}|g" \
	-e "s|%%GROUPS%%|${UNIFI_GROUP}|g" \
	-e "s|%%PREFIX%%|${PREFIX}|g" \
	-e "s|%%JAVASHAREDIR%%|${JAVASHAREDIR}|g" \
	-e "s|%%JAVA_HOME%%|${JAVA_HOME}|g" \
	-e "s|%%DEFAULT_DB_MODE%%|${DB_MODE}|g" \
	"$UNIFI_IN" > "${PREFIX}/etc/rc.d/unifi"
chmod 0555 "${PREFIX}/etc/rc.d/unifi"

sysrc unifi_enable="YES" >/dev/null
sysrc unifi_db_mode="${DB_MODE}" >/dev/null

if [ "$NO_START" -eq 1 ]; then
	echo "==> Installed UniFi ${PORTVERSION}. Start with: service unifi start"
	exit 0
fi

echo "==> Starting UniFi ${PORTVERSION}"
service unifi start

echo "==> Waiting for UniFi health check (up to 120s)..."
i=0
while [ "$i" -lt 24 ]; do
	if service unifi health >/dev/null 2>&1; then
		echo "==> UniFi ${PORTVERSION} is UP:"
		service unifi health
		exit 0
	fi
	sleep 5
	i=$((i + 1))
done

echo "Warning: UniFi did not report up:true within 120s. Check ${UNIFI_DIR}/logs/server.log" >&2
exit 1
