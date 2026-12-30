# ext4fs Interoperability Audit

Tested on 2026-12-30 with IABSD 0.1-current amd64 in a Hyper-V virtual
machine, against disk images made by Ubuntu 22.04.  Line numbers refer
to commit ccab2f605405.

## What works

- [x] A 1 GB disk written by Ubuntu and cleanly unmounted: 1009 files
      read on IABSD with matching SHA-256 checksums.
- [x] The same disk written by IABSD and taken back to Ubuntu: 1912
      files match, and `e2fsck` reports no error.
- [x] `GENERIC.MP` rebuilt from commit 38ae7ec62fe8 on IABSD 0.1: no
      error, and the new kernel boots.

## Findings

### 1. A disk unplugged from Linux without unmount cannot be mounted

- [ ] Rebuild the superblock totals after a successful journal replay.

The journal replay completes, then the mount fails with EINVAL:

    group and superblock counters differ

The check is `ext4fs_counters_check()`, `ext4fs_vfsops.c` line 397.
Linux does not write the superblock totals on every allocation.  It
recomputes them at mount time.  In the test image the superblock holds
57028 free blocks and the group descriptors add up to 56725.  Linux
mounts the same image and finds its 300 files.

`fsck_ext4fs -fy` repairs the image and keeps the 300 files.  Without
`-f`, it answers "clean" and changes nothing.

To reproduce on Linux, as root:

    truncate -s 256M b.img
    mkfs.ext4 -q b.img
    mkdir -p mnt
    mount -o loop,commit=300 b.img mnt
    mkdir mnt/d
    for i in $(seq 1 300); do echo $i > mnt/d/$i; done
    sync mnt/d/* mnt/d mnt
    cp --sparse=always b.img unplugged.img
    umount mnt

`unplugged.img` is the disk as it was before the unmount.  The image
used for this audit was made the same way, inside an MBR partition.

### 2. Existing files in indexed directories cannot always be opened
       for writing

- [ ] Look the name up before returning EOPNOTSUPP.
- [ ] Document the limit in `mount_ext4fs.8`.

`plan.md` already states that indexed directory mutation is not
supported.  However, `ext4fs_vnops.c` line 4648 rejects every operation
other than LOOKUP before it knows whether the name exists:

    if (indexed && nameiop != LOOKUP)
            return (EOPNOTSUPP);

As a result, `echo x >> file` fails on an existing file that has not
been read yet, and succeeds once the name is in the name cache.  Any
Linux directory with a few hundred files is affected.

Workaround, on Linux, for a new disk:

    mkfs.ext4 -O ^dir_index /dev/sdX1

For an existing, unmounted disk:

    tune2fs -O ^dir_index /dev/sdX1
    e2fsck -fyD /dev/sdX1

### 3. `fsck_ext4fs` is not shipped in 0.1

- [ ] Add it to the distribution sets.  See `distrib/audit.md`.
