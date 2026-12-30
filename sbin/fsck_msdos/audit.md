# fsck_msdos Audit

Tested on 2026-12-30 with IABSD 0.1-current amd64.  Line numbers refer
to commit ccab2f605405.

## Finding

### False "Invalid signature in fsinfo block" on a new FAT32 disk

- [ ] Stop checking the second sector in `boot.c`.

`fsck_msdos` prints this warning on a FAT32 disk that IABSD has just
formatted.  `fsck.fat` on Linux accepts the same disk.

`boot.c` line 158 checks the signature of the FSInfo sector, then looks
for another one at offset 0x3fc, in the next sector.  The previous
`newfs_msdos` happened to write a copy of the boot sector there.  The
new one does not.

The "fix" answer writes to that second sector as well.

## What works

- [x] `newfs_msdos` on a 32 GB virtual disk: 0.41 s, against 68.86 s
      for the OpenBSD version built with the same options (medians of
      three runs).
- [x] The result passes `fsck.fat` on Ubuntu, and the files written to
      it can be read back.
