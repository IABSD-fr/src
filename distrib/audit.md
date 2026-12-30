# Installation Audit

Two fresh installations of IABSD 0.1-current amd64 were done on
2026-12-29 and 2026-12-30 from `install01.iso` (dated 2026-12-26), in
Hyper-V virtual machines.  Both systems boot and run.  Line numbers
refer to commit ccab2f605405.

## Findings

### 1. `/var` is too small for the kernel relink on a 20 GB disk

- [ ] Raise the `/var` minimum, or move the relink directory back to
      `/usr/share/relink`.

With the automatic layout, `/var` gets 844 MB.  The relink needs more
than 1 GB: 365 MB for `kernel.tgz` and 651 MB for `GENERIC.MP` once
extracted.  The installer prints `write failed, file system is full`,
then `failed`, then "CONGRATULATIONS!".

`miniroot/install.sub` line 2935 uses `/var/relink`, while OpenBSD uses
`/usr/share/relink`.  The `alloc_big` table in
`sbin/disklabel/editor.c` line 96 still allows `/var` to be as small as
80 MB.  On a 40 GB disk `/var` gets 3.4 GB and the relink succeeds.

### 2. A failed relink removes `kernel.tgz`

- [ ] Remove `kernel.tgz` only after a successful extraction.

In `miniroot/install.sub`, near line 3035, `set -e` has no effect
because the subshell is followed by `&&` and `||`.  When `tar` fails,
`rm -f $_kernel_dir.tgz` still runs, and `reorder_kernel` has nothing
left to build a kernel from.  OpenBSD has the same code.

### 3. `fsck_ext4fs` is missing from the sets

- [ ] Add `./sbin/fsck_ext4fs` to `sets/lists/base/mi`.
- [ ] Add `./usr/share/man/man8/fsck_ext4fs.8` to `sets/lists/man/mi`.

The program is in `sbin/` and in `sbin/Makefile`, but in neither list.
`mount_ext4fs` is in both.

### 4. `syspatch` does not recognize IABSD

- [ ] Update the pattern in `usr.sbin/syspatch/syspatch.sh` line 331.

`syspatch -c` prints `Unsupported release: IABSD0.1-current`.  The
pattern still starts with `OpenBSD`, and `[1-9][0-9]*` does not accept
a version that starts with 0.  A 0.1 release would be rejected too.
`miniroot/install.sub` already has a pattern that works:

    s/^IABSD \([0-9][0-9]*\.[0-9]\)\([^ ]*\).*/\1 \2/;q

### 5. Remaining OpenBSD names

- [ ] `INSTALL.amd64`: 121 lines name OpenBSD, 4 name IABSD.  Lines
      247, 267 and 1015 to 1024 send the reader to the OpenBSD mirrors
      for the image and the packages.
- [ ] `amd64/common/install.md` line 63: "(O)penBSD area".
- [ ] `sbin/disklabel/editor.c` line 1845: "OpenBSD area: ".
- [ ] `xenodm`: the login screen shows the OpenBSD logo and mascot.
