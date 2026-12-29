# Copyright 2026 kmx.io <contact@kmx.io>

SUDO?= doas

all: check

check:
	/bin/ksh -n ${.CURDIR}/iabsd_install_chroot
	/bin/ksh -n ${.CURDIR}/tests/regress.sh
	/usr/bin/perl -c ${.CURDIR}/tests/httpd.pl

test-downloads: check
	/bin/ksh "${.CURDIR}/tests/regress.sh" "${.CURDIR}" downloads

test: check
	@if [ "$$(id -u)" -ne 0 ]; then \
		exec ${SUDO} /bin/ksh "${.CURDIR}/tests/regress.sh" "${.CURDIR}"; \
	fi; \
	exec /bin/ksh "${.CURDIR}/tests/regress.sh" "${.CURDIR}"

.PHONY: all check test test-downloads
