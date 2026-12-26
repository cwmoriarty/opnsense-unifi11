# opnsense-unifi11 (`net-mgmt/unifi11`)

FreeBSD and OPNsense port (`net-mgmt/unifi11`) and zero-ports-tree installer for standalone UniFi Network Application `11.x` (`11.1.65`).

## Fast Install on OPNsense / FreeBSD (No Ports Tree)

Run directly on your OPNsense or FreeBSD host as `root`. The script downloads Ubiquiti's official `.deb` directly from `fw-download.ubnt.com`, verifies the exact SHA-256 against `net-mgmt/unifi11/distinfo`, backs up `/usr/local/share/java/unifi/data`, installs runtime dependencies, repacks `ace.jar` in store mode (`-0`), starts the service, and waits for `service unifi health`:

```sh
git clone https://github.com/cwmoriarty/opnsense-unifi11.git
cd opnsense-unifi11
./scripts/install-opnsense.sh --dry-run   # Inspect version, URL, and SHA-256 first
./scripts/install-opnsense.sh             # Install or upgrade in place
```

Options: `--db-mode postgresql`, `--external-db`, `--skip-backup`, `--no-start`, `--dry-run`.

## Build and Install from the FreeBSD Ports Tree

1. Install runtime dependencies from binary packages first (avoids compiling OpenJDK 25 or MongoDB 7.0 from source):
   ```sh
   pkg install -y -A openjdk25 snappyjava mongodb70
   ```
   > **OPNsense 27.1 note:** If `mongodb70` from the `mimugmail` 26.7 repository reports an `openssl35` conflict against OPNsense 27.1's `openssl-3.5.x` (both provide `libssl.so.17` / `libcrypto.so.17`), fetch and add `mongodb70` ignoring the renamed package entry:
   > ```sh
   > pkg install -y -A curl cyrus-sasl libunwind snappy snowballstemmer yaml-cpp zstd
   > pkg fetch -y -o /tmp mongodb70
   > pkg add -A -M /tmp/All/mongodb70-*.pkg
   > ```

2. Copy `net-mgmt/unifi11` into your FreeBSD ports tree (e.g. `/usr/ports/net-mgmt/unifi11` or `/root/ports/ports/net-mgmt/unifi11`) and build the package:
   ```sh
   cd /usr/ports/net-mgmt/unifi11
   make -DBATCH package
   ```
   > **Speed tip:** Pass `PKG_COMPRESSION_LEVEL=0` (`make -DBATCH PKG_COMPRESSION_LEVEL=0 package`) to skip zstd re-compression of already-compressed JARs during local builds.

3. Install (or upgrade in place from `unifi10`, preserving `os-unifi-maxit` on OPNsense):
   ```sh
   service unifi stop
   tar -czf /root/unifi-data-backup.tar.gz -C /usr/local/share/java/unifi data
   pkg delete -f -y unifi10 2>/dev/null || true
   pkg add ./work-default/pkg/unifi11-*.pkg
   sysrc unifi_enable="YES"
   service unifi start
   ```

4. Verify controller health:
   ```sh
   service unifi health
   ```

## How It Works

Starting with UniFi Network Application `11.0`, Ubiquiti stopped publishing `unifi_sysvinit_all.deb` under `dl.ui.com/unifi/<version>/` and moved `11.x` distribution to its `uos-deb13` release channel (`fw-download.ubnt.com/data/unifi/`).

Inside the `11.x` `Architecture: all` `.deb`, `/usr/lib/unifi/lib/ace.jar` is a self-contained Java 25 Spring Boot fat JAR that still includes:
- Standalone embedded HTTPS UI and API (`-Dunifi.core.enabled=false` on `:8443` and `:8080`).
- Local MongoDB support (`-Dunifi.active.db.mode=mongo`, with in-place migration from `unifi9` and `unifi10` `10.6.x`).
- Optional PostgreSQL support (`-Dunifi.active.db.mode=postgresql`).

`net-mgmt/unifi11` extracts `/usr/lib/unifi` from Ubiquiti's official `11.x` `.deb`, unpacks `BOOT-INF/lib/*.jar` onto a flat `lib/*` classpath while repacking `BOOT-INF/classes` and clean manifest metadata into `lib/ace.jar` with store mode (`-0`) so Tomcat's `StandardJarScanFilter` discovers Spring's `WebApplicationInitializer`, strips Linux-only files (`lib/native` and `bin/unifi.init`), wires FreeBSD's native `libsnappyjava.so` (`archivers/snappy-java`), and installs `/usr/local/etc/rc.d/unifi` launching `com.ubnt.ace.Launcher start` (or `com.ubnt.ace.BootLauncher` in PostgreSQL mode).

## Flavors, Port Options & `rc.conf` Variables

- **Flavors**: `default`, `armv80a` (ARM64 `mongodb70-armv80a`), `externaldb` (defaults `EXTERNALDB` on).
- **Port options**:
  - `EXTERNALDB`: Skip local `mongodb70` dependency for external MongoDB setups.
  - `POSTGRESQL`: Skip local `mongodb70` dependency and default `unifi_db_mode` to `postgresql`.
- **`rc.conf` overrides**:
  - `unifi_enable="YES"`
  - `unifi_javaflags="-Xmx1024M -XX:+UseParallelGC"` (placed before mandatory standalone and `snappy-java` flags so required flags always take precedence)
  - `unifi_db_mode="mongo"` (`mongo` or `postgresql`)
  - `unifi_https_port="8443"` (HTTPS port checked by `service unifi health`)

## Updating to Newer `11.x` Releases

From a checkout of this repository, query Ubiquiti's release API for the newest `11.x` `.deb` URL and refresh `Makefile` + `distinfo`:

```sh
./scripts/update-version.sh --check                    # Check latest upstream 11.x version
./scripts/update-version.sh                            # Update Makefile and distinfo
./scripts/update-version.sh --channel beta-public      # Check or update from another channel
```

A scheduled GitHub Actions workflow (`.github/workflows/check-upstream.yml`) also checks daily and opens an automated PR when Ubiquiti publishes a new `11.x` build.

## Notice

This repository contains FreeBSD port build metadata and scripts only, licensed under the [BSD 2-Clause License](LICENSE). It does not redistribute Ubiquiti software. Building or installing downloads Ubiquiti's official UniFi Network Application `.deb` directly from Ubiquiti's servers, subject to Ubiquiti's license terms. This project is not affiliated with or endorsed by Ubiquiti Inc.
