PORTNAME=	unifi11
PORTVERSION=	11.1.65
CATEGORIES=	net-mgmt java
MASTER_SITES=	https://fw-download.ubnt.com/data/unifi/
_UNIFI_DISTFILE=	f54e-uos-deb13-amd64-11.1.65-38186-1-76e5c83b-dcac-5255-be01-0e16d55e8c30.deb
DISTFILES=	${_UNIFI_DISTFILE}
DIST_SUBDIR=	${PORTNAME}-${PORTVERSION}

MAINTAINER=	cwm@cwmoriarty.com
COMMENT=	UniFi Network Application v11 (standalone FreeBSD port)
WWW=		https://ui.com/

RUN_DEPENDS=	snappyjava>0:archivers/snappy-java

FLAVORS=	default armv80a externaldb
FLAVOR?=	${FLAVORS:[1]}

armv80a_PKGNAMESUFFIX=		-armv80a
externaldb_PKGNAMESUFFIX=	-externaldb

USES=		cpe java:extract,run
CPE_VENDOR=	ui
CPE_PRODUCT=	unifi_controller
JAVA_VERSION=	25
USE_RC_SUBR=	unifi

CONFLICTS_INSTALL=	unifi9 unifi10

EXTRACT_CMD=		${AR}
EXTRACT_BEFORE_ARGS=	-p
EXTRACT_AFTER_ARGS=	data.tar.xz | ${TAR} -xf -

NO_ARCH=	yes
NO_BUILD=	yes
NO_WRKSUBDIR=	yes

USERS=		unifi
GROUPS=		unifi

SUB_LIST+=	GROUPS=${GROUPS} \
		JAVA=${JAVA} \
		JAVA_HOME=${JAVA_HOME} \
		JAVASHAREDIR=${JAVASHAREDIR} \
		USERS=${USERS}

OPTIONS_DEFINE=	EXTERNALDB POSTGRESQL

.if ${FLAVOR:U} == armv80a
MONGODB_PKGNAMESUFFIX=	-${FLAVOR}
MONGODB_FLAVOR=		${FLAVOR}
.else
MONGODB_FLAVOR=		default
.endif
.if ${FLAVOR:U} == externaldb
OPTIONS_DEFAULT+=	EXTERNALDB
.endif

EXTERNALDB_DESC=	Use external MongoDB server
POSTGRESQL_DESC=	Use PostgreSQL mode instead of local MongoDB

POSTGRESQL_VARS=	SUB_LIST+=DEFAULT_DB_MODE=postgresql
POSTGRESQL_VARS_OFF=	SUB_LIST+=DEFAULT_DB_MODE=mongo

.include <bsd.port.options.mk>

.if ${PORT_OPTIONS:MEXTERNALDB} || ${PORT_OPTIONS:MPOSTGRESQL}
PKGMESSAGE+=	${WRKDIR}/pkg-message.extdb
SUB_FILES+=	pkg-message.extdb
.else
RUN_DEPENDS+=	mongodb70${MONGODB_PKGNAMESUFFIX}>0:databases/mongodb70@${MONGODB_FLAVOR}
.endif

_DIR_LIST=	conf data logs run work

post-extract:
	(cd ${WRKSRC}/usr/lib/unifi/lib && \
		${TAR} -xf ace.jar BOOT-INF META-INF/MANIFEST.MF && \
		${MV} BOOT-INF/lib/*.jar . && \
		${GREP} -Ev '^(Main-Class|Start-Class|Spring-Boot-Classes|Spring-Boot-Lib):' META-INF/MANIFEST.MF > MANIFEST.MF.clean && \
		${RM} ace.jar && \
		${JAR} -c0fm ace.jar MANIFEST.MF.clean -C BOOT-INF/classes . && \
		${RM} -r BOOT-INF META-INF MANIFEST.MF.clean)

post-patch:
	(cd ${WRKSRC}/usr/lib/unifi/lib && \
		set -- snappy-java-*.jar && \
		[ "$$#" -eq 1 ] && [ -e "$$1" ] && \
		${LN} -v -h -f -s ${JAVAJARDIR}/snappy-java.jar "$$1")
	${RM} -rf ${WRKSRC}/usr/lib/unifi/lib/native \
		${WRKSRC}/usr/lib/unifi/bin/unifi.init

do-install:
	${MKDIR} ${STAGEDIR}${JAVASHAREDIR}/unifi
	(cd ${WRKSRC}/usr/lib/unifi && \
		${COPYTREE_SHARE} . ${STAGEDIR}${JAVASHAREDIR}/unifi)
.for dir in ${_DIR_LIST}
	${MKDIR} ${STAGEDIR}${JAVASHAREDIR}/unifi/${dir}
.endfor
.if !${PORT_OPTIONS:MEXTERNALDB} && !${PORT_OPTIONS:MPOSTGRESQL}
	${MKDIR} ${STAGEDIR}${JAVASHAREDIR}/unifi/bin
	${LN} -sf ${PREFIX}/bin/mongod ${STAGEDIR}${JAVASHAREDIR}/unifi/bin/mongod
.endif

post-install:
	@${FIND} -s ${STAGEDIR}${JAVASHAREDIR}/unifi -not -type d | \
		${SORT} | ${SED} -e 's#^${STAGEDIR}${PREFIX}/##' >> ${TMPPLIST}
.for dir in ${_DIR_LIST}
	@${ECHO} "@dir(unifi,wheel,) ${JAVASHAREDIR}/unifi/${dir}" >> ${TMPPLIST}
.endfor

update-dist:
	${SH} ${.CURDIR}/../../scripts/update-version.sh

.include <bsd.port.mk>
