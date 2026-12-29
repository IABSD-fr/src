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

if [[ $(id -u) != 0 ]]; then
	print -u2 'regress.sh: root is required to run all regression tests'
	exit 1
fi

PROJECT=$(cd "$1" && pwd)
PROG=$PROJECT/iabsd_install_chroot
WORK=$(mktemp -d /tmp/iabsd_install_chroot-test.XXXXXXXXXX)
trap 'rm -rf -- "$WORK"' EXIT
trap 'exit 1' HUP INT TERM
SOURCE=$WORK/sets
DEST=$WORK/target
PUBKEY=$WORK/test-base.pub
ARCH=$(machine)

fail() {
	print -u2 -r -- "FAIL: $*"
	exit 1
}

verify() {
	/bin/ksh "$PROG" -n -p "$PUBKEY" "$@" "$SOURCE" "$DEST"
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
	sha256 "INSTALL.$ARCH" BUILDINFO base01.tgz man01.tgz xbase01.tgz >SHA256
	signify -S -e -s "$WORK/test-base.sec" -m SHA256 -x SHA256.sig
)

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
tar -czf "$SOURCE/base01.tgz" -C "$WORK/base" .
tar -czf "$SOURCE/xbase01.tgz" -C "$WORK/xbase" .
tar -czf "$SOURCE/man01.tgz" -C "$WORK/man" .
print -r -- "Test sets for $ARCH" >"$SOURCE/INSTALL.$ARCH"
print 'chroot regression fixture' >"$SOURCE/BUILDINFO"
signify -G -n -p "$PUBKEY" -s "$WORK/test-base.sec"
sign_sets
cp "$SOURCE/base01.tgz" "$WORK/base.original"

verify >"$WORK/log"
[[ ! -e $DEST ]] || fail 'verification created the destination'
grep -qx 'Sets: base01.tgz' "$WORK/log" || fail 'base was not the default'
print 'ok: signed base verification leaves destination absent'

verify -s "$(printf 'xbase\tbase\nman base')" >"$WORK/log"
grep -qx 'Sets: base01.tgz man01.tgz xbase01.tgz' "$WORK/log" ||
    fail 'set ordering or whitespace handling'
print 'ok: optional sets, ordering, duplicate names, and whitespace'

reject 'the base set is required' verify -s man
reject 'unknown set:' verify -s 'base ../bad'
reject 'invalid release:' verify -r '../0.1'
reject 'invalid destination' /bin/ksh "$PROG" -n "$SOURCE" /

mkdir "$DEST"
print keep >"$DEST/.keep"
reject 'destination must be empty' verify
[[ $(cat "$DEST/.keep") == keep ]] || fail 'existing file changed'
mv "$DEST" "$WORK/existing"
ln -s "$WORK/existing" "$DEST"
reject 'destination must not be a symbolic link' verify
reject 'destination must not be a symbolic link' \
    /bin/ksh "$PROG" -n "$SOURCE" "$DEST/"
rm "$DEST"

mv "$SOURCE/INSTALL.$ARCH" "$WORK/INSTALL"
reject "missing INSTALL.$ARCH" verify
mv "$WORK/INSTALL" "$SOURCE/INSTALL.$ARCH"
mv "$SOURCE/SHA256.sig" "$WORK/signature"
reject 'missing SHA256.sig' verify
mv "$WORK/signature" "$SOURCE/SHA256.sig"

print corrupt >>"$SOURCE/base01.tgz"
reject 'set verification failed' verify
[[ ! -e $DEST ]] || fail 'failed verification created the destination'
cp "$WORK/base.original" "$SOURCE/base01.tgz"

signify -G -n -p "$WORK/other-base.pub" -s "$WORK/other-base.sec"
reject 'set verification failed' /bin/ksh "$PROG" -n \
    -p "$WORK/other-base.pub" "$SOURCE" "$DEST"

cp "$SOURCE/base01.tgz" "$SOURCE/base02.tgz"
reject 'specify -r' verify
verify -r 0.1 >"$WORK/log"
print 'ok: explicit release selection'
rm "$SOURCE/base02.tgz"

tar -czf "$SOURCE/base01.tgz" -C "$WORK/base" bin
sign_sets
reject 'base set is missing var/sysmerge/etc.tgz' verify
cp "$WORK/base.original" "$SOURCE/base01.tgz"
sign_sets

(
	cd "$WORK"
	/bin/ksh "$PROG" -n -p test-base.pub sets 'relative root' >log
)
[[ ! -e $WORK/'relative root' ]] || fail 'relative verification wrote target'
print 'ok: relative paths and destination containing spaces'

printf '%s\n' "$SOURCE" "$DEST" base |
    /bin/ksh "$PROG" -n -p "$PUBKEY" >"$WORK/log"
grep -q 'Sets verified.' "$WORK/log" || fail 'interactive verification'
[[ ! -e $DEST ]] || fail 'interactive verification wrote target'
print 'ok: interactive source, destination, and set prompts'

print 'not a tar archive' >"$SOURCE/base01.tgz"
sign_sets
reject 'tar:' verify
[[ ! -e $DEST ]] || fail 'invalid archive wrote target'
cp "$WORK/base.original" "$SOURCE/base01.tgz"
sign_sets

# The unsigned SHA256 must not override the authenticated checksum list.
cp "$SOURCE/SHA256" "$WORK/signed-checksums"
print untrusted >"$SOURCE/SHA256"
/bin/ksh "$PROG" -p "$PUBKEY" -s 'xbase man base' \
    "$SOURCE" "$DEST" >"$WORK/log" 2>&1 || { cat "$WORK/log"; fail install; }
[[ $(cat "$DEST/etc/chroot-test") == fixture ]] || fail 'etc.tgz extraction'
[[ $(cat "$DEST/etc/X11/chroot-test") == xfixture ]] || fail 'xetc.tgz extraction'
[[ -f $DEST/usr/share/man/chroot-test ]] || fail 'optional set extraction'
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
print 'ok: extraction, configuration, metadata, device nodes, and real chroot'

mkdir "$WORK/base only"
/bin/ksh "$PROG" -p "$PUBKEY" "$SOURCE" "$WORK/base only" \
    >"$WORK/log" 2>&1 || { cat "$WORK/log"; fail 'base-only install'; }
[[ ! -e $WORK/'base only'/etc/X11 ]] || fail 'unselected xbase installed'
[[ ! -e $WORK/'base only'/usr/share/man/chroot-test ]] || fail 'unselected man installed'
chroot "$WORK/base only" /bin/ksh -c '[[ -r /etc/passwd ]]' ||
    fail 'base-only chroot shell cannot read the password file'
print 'ok: base-only installation into an existing empty directory'
print 'All regression tests passed.'
