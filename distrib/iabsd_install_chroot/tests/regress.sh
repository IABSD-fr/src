#!/bin/ksh
#
# Copyright (c) 2026 kmx.io <contact@kmx.io>
#
# Permission to use, copy, modify, and distribute this software for any
# purpose with or without fee is hereby granted, provided that the above
# copyright notice and this permission notice appear in all copies.
#
# THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
# WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
# MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
# ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
# WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
# ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
# OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.

set -eu
set -o pipefail
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
unset http_proxy https_proxy ftp_proxy HTTP_PROXY HTTPS_PROXY FTP_PROXY

DOWNLOADS_ONLY=false
case ${2:-all} in
all) ;;
downloads) DOWNLOADS_ONLY=true;;
*) print -u2 "usage: $0 project-directory [all|downloads]"; exit 1;;
esac

if ! $DOWNLOADS_ONLY && [[ $(id -u) != 0 ]]; then
	print -u2 'regress.sh: root is required to run all regression tests'
	exit 1
fi

PROJECT=$(cd "$1" && pwd)
PROG=$PROJECT/iabsd_install_chroot
WORK=$(mktemp -d /tmp/iabsd_install_chroot-test.XXXXXXXXXX)
HTTP_PID=
cleanup() {
	if [[ -n $HTTP_PID ]]; then
		kill "$HTTP_PID" 2>/dev/null || true
		wait "$HTTP_PID" 2>/dev/null || true
	fi
	rm -rf -- "$WORK"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
SOURCE=$WORK/sets
DEST=$WORK/target
PUBKEY=$WORK/test-base.pub
ARCH=$(machine)
SET_FILES='base801.tgz comp801.tgz man801.tgz game801.tgz xbase801.tgz xshare801.tgz xfont801.tgz xserv801.tgz'

fail() {
	print -u2 -r -- "FAIL: $*"
	exit 1
}

verify() {
	/bin/ksh "$PROG" -n -p "$PUBKEY" -s "$SOURCE" -d "$DEST" "$@"
}

reject() {
	local _message=$1
	shift
	if "$@" >"$WORK/log" 2>&1; then
		fail "unexpected success: $_message"
	fi
	grep -Fq -- "$_message" "$WORK/log" || {
		cat "$WORK/log"
		fail "expected error: $_message"
	}
	print -r -- "ok: $_message"
}

sign_sets() (
	cd "$SOURCE"
	sha256 "INSTALL.$ARCH" BUILDINFO $SET_FILES >SHA256
	signify -S -e -s "$WORK/test-base.sec" -m SHA256 -x SHA256.sig
)

http_verify() {
	/bin/ksh "$PROG" -n -p "$PUBKEY" -u "$HTTP_URL" -d "$DEST" "$@"
}

requests_are() {
	printf '%s\n' "$@" >"$WORK/expected-requests"
	cmp "$WORK/expected-requests" "$WORK/requests" || fail 'HTTP request sequence'
}

download_tests() {
	local _tries=0
	perl "$PROJECT/tests/httpd.pl" "$SOURCE" "$WORK/port" "$WORK/requests" \
	    >"$WORK/httpd.log" 2>&1 &
	HTTP_PID=$!
	while [[ ! -s $WORK/port ]]; do
		if ! kill -0 "$HTTP_PID" 2>/dev/null || (( _tries >= 10 )); then
			cat "$WORK/httpd.log"
			fail 'HTTP fixture server did not start'
		fi
		_tries=$((_tries + 1))
		sleep 1
	done
	HTTP_URL=http://127.0.0.1:$(cat "$WORK/port")/sets

	http_verify >"$WORK/log" 2>&1 || { cat "$WORK/log"; fail 'HTTP verification'; }
	requests_are SHA256.sig "INSTALL.$ARCH" $SET_FILES BUILDINFO
	[[ ! -e $DEST ]] || fail 'HTTP verification created the destination'
	print 'ok: HTTP downloads signed metadata before all default sets'

	http_verify -S base -s "$WORK/downloaded sets" >"$WORK/log" 2>&1 || {
		cat "$WORK/log"; fail 'HTTP download directory';
	}
	for _file in SHA256.sig SHA256 "INSTALL.$ARCH" base801.tgz BUILDINFO; do
		cmp "$SOURCE/$_file" "$WORK/downloaded sets/$_file" || fail "saved $_file"
	done
	[[ ! -e $WORK/'downloaded sets'/man801.tgz ]] || fail 'saved unselected set'
	/bin/ksh "$PROG" -n -p "$PUBKEY" -S base -s "$WORK/downloaded sets" -d "$DEST" \
	    >"$WORK/log" 2>&1 || { cat "$WORK/log"; fail 'offline reuse of downloaded sets'; }
	/bin/ksh "$PROG" -n -p "$PUBKEY" -S base -s "$WORK/downloaded sets" -u "$HTTP_URL" -d "$DEST" \
	    >"$WORK/log" 2>&1 || { cat "$WORK/log"; fail 'source option order'; }
	[[ ! -e $DEST ]] || fail 'saving downloads created the destination'
	print 'ok: combined source options save verified sets for offline reuse'
	reject 'sets directory must be outside the destination' http_verify -s "$DEST"
	[[ ! -e $DEST ]] || fail 'overlapping sets directory created the destination'

	: >"$WORK/requests"
	http_verify -r 80.1 -S 'xbase man base' >"$WORK/log" 2>&1 || {
		cat "$WORK/log"; fail 'HTTP optional sets';
	}
	requests_are SHA256.sig "INSTALL.$ARCH" base801.tgz man801.tgz xbase801.tgz BUILDINFO
	print 'ok: HTTP optional sets and explicit release'

	grep -vF 'SHA256 (comp801.tgz) = ' "$SOURCE/SHA256" >"$WORK/manifest"
	signify -S -e -s "$WORK/test-base.sec" -m "$WORK/manifest" -x "$SOURCE/SHA256.sig"
	: >"$WORK/requests"
	reject 'missing comp801.tgz in signed checksum list' http_verify
	requests_are SHA256.sig
	sign_sets

	cp "$SOURCE/SHA256.sig" "$WORK/signature.original"
	print corrupt >>"$SOURCE/SHA256.sig"
	: >"$WORK/requests"
	reject 'set verification failed (SHA256.sig)' http_verify
	requests_are SHA256.sig
	cp "$WORK/signature.original" "$SOURCE/SHA256.sig"
	print 'ok: invalid signatures stop before archive downloads'

	print corrupt >>"$SOURCE/base801.tgz"
	reject 'set verification failed' http_verify -s "$WORK/downloaded sets"
	cmp "$WORK/base.original" "$WORK/downloaded sets/base801.tgz" ||
	    fail 'corrupt download replaced saved set'
	[[ ! -e $DEST ]] || fail 'corrupt HTTP set wrote the destination'
	cp "$WORK/base.original" "$SOURCE/base801.tgz"

	mv "$SOURCE/BUILDINFO" "$WORK/BUILDINFO.original"
	reject 'download failed: BUILDINFO' http_verify
	mv "$WORK/BUILDINFO.original" "$SOURCE/BUILDINFO"

	grep -vF "SHA256 (INSTALL.$ARCH) = " "$SOURCE/SHA256" >"$WORK/manifest"
	signify -S -e -s "$WORK/test-base.sec" -m "$WORK/manifest" -x "$SOURCE/SHA256.sig"
	: >"$WORK/requests"
	reject "missing INSTALL.$ARCH in signed checksum list" http_verify
	requests_are SHA256.sig
	sign_sets

	grep -vF 'SHA256 (BUILDINFO) = ' "$SOURCE/SHA256" >"$WORK/manifest"
	signify -S -e -s "$WORK/test-base.sec" -m "$WORK/manifest" -x "$SOURCE/SHA256.sig"
	: >"$WORK/requests"
	http_verify >"$WORK/log" 2>&1 || { cat "$WORK/log"; fail 'HTTP without BUILDINFO'; }
	requests_are SHA256.sig "INSTALL.$ARCH" $SET_FILES
	sign_sets
	print 'ok: optional remote BUILDINFO follows the signed manifest'

	cp "$SOURCE/base801.tgz" "$SOURCE/base802.tgz"
	(cd "$SOURCE"; sha256 base802.tgz) >>"$SOURCE/SHA256"
	signify -S -e -s "$WORK/test-base.sec" -m "$SOURCE/SHA256" -x "$SOURCE/SHA256.sig"
	: >"$WORK/requests"
	reject 'specify -r' http_verify
	requests_are SHA256.sig
	http_verify -r 80.1 >"$WORK/log" 2>&1 || { cat "$WORK/log"; fail 'HTTP release selection'; }
	rm "$SOURCE/base802.tgz"
	sign_sets
	print 'ok: HTTP ambiguous releases require explicit selection'

	reject 'download failed: SHA256.sig' /bin/ksh "$PROG" -n -p "$PUBKEY" \
	    -u "${HTTP_URL%/sets}/missing" -d "$DEST"
	reject 'download failed: base801.tgz' /bin/ksh "$PROG" -n -p "$PUBKEY" \
	    -u "${HTTP_URL%/sets}/truncated" -d "$DEST"
	[[ ! -e $DEST ]] || fail 'failed HTTP transfer wrote the destination'
	print 'ok: missing and interrupted downloads leave the destination untouched'
}

mkdir -p "$SOURCE" "$WORK/base/bin" "$WORK/base/sbin" \
    "$WORK/base/dev" "$WORK/base/usr/lib" "$WORK/base/var/sysmerge" \
    "$WORK/config/etc" "$WORK/config/root" \
    "$WORK/xbase/var/sysmerge" "$WORK/xconfig/etc/X11" \
    "$WORK/man/usr/share/man"
# Native static binaries let the root tests exercise a real chroot.
cp /bin/ksh "$WORK/base/bin/ksh"
cp /sbin/ldconfig "$WORK/base/sbin/ldconfig"
cp /dev/MAKEDEV "$WORK/base/dev/MAKEDEV"
print 'root:*:0:0::0:0:Test root:/root:/bin/ksh' >"$WORK/config/etc/master.passwd"
chmod 600 "$WORK/config/etc/master.passwd"
print 'wheel:*:0:root' >"$WORK/config/etc/group"
print fixture >"$WORK/config/etc/chroot-test"
print xfixture >"$WORK/xconfig/etc/X11/chroot-test"
print manual >"$WORK/man/usr/share/man/chroot-test"
tar -czf "$WORK/base/var/sysmerge/etc.tgz" -C "$WORK/config" .
tar -czf "$WORK/xbase/var/sysmerge/xetc.tgz" -C "$WORK/xconfig" .
tar -czf "$SOURCE/base801.tgz" -C "$WORK/base" .
tar -czf "$SOURCE/xbase801.tgz" -C "$WORK/xbase" .
tar -czf "$SOURCE/man801.tgz" -C "$WORK/man" .
for _set in comp game xshare xfont xserv; do
	mkdir -p "$WORK/$_set/usr/share/chroot-test"
	print -r -- "$_set" >"$WORK/$_set/usr/share/chroot-test/$_set"
	tar -czf "$SOURCE/${_set}801.tgz" -C "$WORK/$_set" .
done
print -r -- "Test sets for $ARCH" >"$SOURCE/INSTALL.$ARCH"
print 'chroot regression fixture' >"$SOURCE/BUILDINFO"
signify -G -n -p "$PUBKEY" -s "$WORK/test-base.sec"
sign_sets
cp "$SOURCE/base801.tgz" "$WORK/base.original"

reject 'invalid destination' /bin/ksh "$PROG" -n -d /
reject 'invalid destination' /bin/ksh "$PROG" -n -d ''
reject 'usage:' /bin/ksh "$PROG" -n -u
reject 'usage:' /bin/ksh "$PROG" -n -d
reject 'usage:' /bin/ksh "$PROG" -n -s
reject 'usage:' /bin/ksh "$PROG" -n -S
reject 'usage:' /bin/ksh "$PROG" -n "$DEST"
reject 'usage:' /bin/ksh "$PROG" -n -s "$SOURCE" -d "$DEST" extra
reject '-u requires an HTTP(S) URL' /bin/ksh "$PROG" -n -u "$SOURCE" -d "$DEST"
reject '-s requires a local sets directory' /bin/ksh "$PROG" -n \
    -s https://example.invalid/sets -d "$DEST"
verify >"$WORK/log"
[[ ! -e $DEST ]] || fail 'verification created the destination'
grep -Fqx "Sets: $SET_FILES" "$WORK/log" || fail 'all sets were not selected by default'
print 'ok: local source and destination options default to all sets'

printf '%s\n' "$DEST" '' |
    /bin/ksh "$PROG" -n -p "$PUBKEY" -s "$SOURCE" >"$WORK/log"
grep -q 'Sets verified.' "$WORK/log" || fail 'interactive destination with source option'
grep -Fqx "Sets: $SET_FILES" "$WORK/log" || fail 'interactive default sets'
[[ ! -e $DEST ]] || fail 'interactive verification wrote target'
print 'ok: source option with interactive destination'

download_tests
if $DOWNLOADS_ONLY; then
	print 'All download regression tests passed.'
	exit 0
fi

verify -S "$(printf 'xbase\tbase\nman base')" >"$WORK/log"
grep -qx 'Sets: base801.tgz man801.tgz xbase801.tgz' "$WORK/log" ||
    fail 'set ordering or whitespace handling'
print 'ok: optional sets, ordering, duplicate names, and whitespace'

reject 'the base set is required' verify -S man
reject 'unknown set:' verify -S 'base ../bad'
reject 'invalid release:' verify -r '../80.1'

mkdir "$DEST"
print keep >"$DEST/.keep"
reject 'destination must be empty' verify
[[ $(cat "$DEST/.keep") == keep ]] || fail 'existing file changed'
mv "$DEST" "$WORK/existing"
ln -s "$WORK/existing" "$DEST"
reject 'destination must not be a symbolic link' verify
reject 'destination must not be a symbolic link' \
    /bin/ksh "$PROG" -n -s "$SOURCE" -d "$DEST/"
rm "$DEST"

mv "$SOURCE/INSTALL.$ARCH" "$WORK/INSTALL"
reject "missing INSTALL.$ARCH" verify
mv "$WORK/INSTALL" "$SOURCE/INSTALL.$ARCH"
mv "$SOURCE/SHA256.sig" "$WORK/signature"
reject 'missing SHA256.sig' verify
mv "$WORK/signature" "$SOURCE/SHA256.sig"

print corrupt >>"$SOURCE/base801.tgz"
reject 'set verification failed' verify
[[ ! -e $DEST ]] || fail 'failed verification created the destination'
cp "$WORK/base.original" "$SOURCE/base801.tgz"

signify -G -n -p "$WORK/other-base.pub" -s "$WORK/other-base.sec"
reject 'set verification failed' /bin/ksh "$PROG" -n \
    -p "$WORK/other-base.pub" -s "$SOURCE" -d "$DEST"

cp "$SOURCE/base801.tgz" "$SOURCE/base802.tgz"
reject 'specify -r' verify
verify -r 80.1 >"$WORK/log"
print 'ok: explicit release selection'
rm "$SOURCE/base802.tgz"

tar -czf "$SOURCE/base801.tgz" -C "$WORK/base" bin
sign_sets
reject 'base set is missing var/sysmerge/etc.tgz' verify
cp "$WORK/base.original" "$SOURCE/base801.tgz"
sign_sets

(
	cd "$WORK"
	/bin/ksh "$PROG" -n -p test-base.pub -s sets -d 'relative root' >log
)
[[ ! -e $WORK/'relative root' ]] || fail 'relative verification wrote target'
print 'ok: relative paths and destination containing spaces'

printf '%s\n' "$SOURCE" "$DEST" base |
    /bin/ksh "$PROG" -n -p "$PUBKEY" >"$WORK/log"
grep -q 'Sets verified.' "$WORK/log" || fail 'interactive verification'
[[ ! -e $DEST ]] || fail 'interactive verification wrote target'
print 'ok: interactive source, destination, and set prompts'

print 'not a tar archive' >"$SOURCE/base801.tgz"
sign_sets
reject 'tar:' verify
[[ ! -e $DEST ]] || fail 'invalid archive wrote target'
cp "$WORK/base.original" "$SOURCE/base801.tgz"
sign_sets

# The unsigned SHA256 must not override the authenticated checksum list.
cp "$SOURCE/SHA256" "$WORK/signed-checksums"
print untrusted >"$SOURCE/SHA256"
/bin/ksh "$PROG" -p "$PUBKEY" \
    -s "$SOURCE" -d "$DEST" >"$WORK/log" 2>&1 || { cat "$WORK/log"; fail install; }
[[ $(cat "$DEST/etc/chroot-test") == fixture ]] || fail 'etc.tgz extraction'
[[ $(cat "$DEST/etc/X11/chroot-test") == xfixture ]] || fail 'xetc.tgz extraction'
[[ -f $DEST/usr/share/man/chroot-test ]] || fail 'optional set extraction'
for _set in comp game xshare xfont xserv; do
	[[ $(cat "$DEST/usr/share/chroot-test/$_set") == "$_set" ]] || fail "$_set extraction"
done
[[ -s $DEST/etc/pwd.db && -s $DEST/etc/spwd.db ]] || fail 'password databases'
_mode=$(stat -f %OMp%03OLp "$DEST/etc/master.passwd")
[[ $_mode == 0600 ]] || fail "password mode: expected 0600, got $_mode"
_mode=$(stat -f %OMp%03OLp "$DEST/tmp")
[[ $_mode == 1777 ]] || fail "temporary directory mode: expected 1777, got $_mode"
[[ -c $DEST/dev/null && -c $DEST/dev/random && -c $DEST/dev/ptm ]] || fail 'devices'
[[ ! -e $DEST/dev/sd0a ]] || fail 'unexpected disk device'
[[ -s $DEST/var/run/ld.so.hints ]] || fail 'runtime linker cache'
cmp "$WORK/signed-checksums" "$DEST/var/db/installed.SHA256" ||
    fail 'installed checksum metadata'
cmp "$SOURCE/BUILDINFO" "$DEST/var/db/installed.BUILDINFO" ||
    fail 'installed build metadata'
[[ ! -f /etc/resolv.conf ]] || cmp /etc/resolv.conf "$DEST/etc/resolv.conf" ||
    fail 'resolver configuration'
chroot "$DEST" /bin/ksh -c '[[ $(</etc/chroot-test) == fixture ]]' ||
    fail 'chroot shell cannot read the installed fixture'
print 'ok: all default sets, configuration, metadata, device nodes, and real chroot'

mkdir "$WORK/base only"
/bin/ksh "$PROG" -p "$PUBKEY" -S base -s "$WORK/install sets" -u "$HTTP_URL" -d "$WORK/base only" \
    >"$WORK/log" 2>&1 || { cat "$WORK/log"; fail 'base-only install'; }
[[ ! -e $WORK/'base only'/etc/X11 ]] || fail 'unselected xbase installed'
[[ ! -e $WORK/'base only'/usr/share/man/chroot-test ]] || fail 'unselected man installed'
chroot "$WORK/base only" /bin/ksh -c '[[ -r /etc/passwd ]]' ||
    fail 'base-only chroot shell cannot read the password file'
print 'ok: downloaded base-only installation into an existing empty directory'
print 'All regression tests passed.'
