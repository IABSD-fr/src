# iabsd_install_chroot

Install a fresh OpenBSD or iabsd base system into a local directory, using
the same release sets and bundled `etc.tgz`/`xetc.tgz` configuration as the
`bsd.rd` installer. Uses only base-system tools and runs natively on every
supported architecture. The host kernel must support the installed userland.

Select the destination with `-d`:

```sh
doas /bin/ksh distrib/iabsd_install_chroot/iabsd_install_chroot -d /mnt
```

`iabsd_install_chroot -d /mnt` uses the iabsd snapshot sets for the host
architecture at `https://ftp.iabsd.fr/pub/IABSD/snapshots/$(machine)`.
Omit `-d` to run interactively, with `/mnt` as the default destination.
Positional arguments are not accepted:

```sh
doas /bin/ksh distrib/iabsd_install_chroot/iabsd_install_chroot
```

Use `-u` to select an HTTP(S) sets URL:

```sh
doas /bin/ksh distrib/iabsd_install_chroot/iabsd_install_chroot \
    -p /usr/src/etc/signify/iabsd-801-base.pub \
    -u "https://ftp.iabsd.fr/pub/IABSD/snapshots/$(machine)" -d /path/to/chroot
```

The URL must point to the directory containing the sets for the host
architecture. Use `-s` without `-u` to install from a local sets directory:

```sh
doas /bin/ksh distrib/iabsd_install_chroot/iabsd_install_chroot \
    -p /usr/src/etc/signify/iabsd-801-base.pub \
    -s /home/release -d /path/to/chroot
```

Use both options to download and save the verified sets before installation:

```sh
doas /bin/ksh distrib/iabsd_install_chroot/iabsd_install_chroot \
    -p /usr/src/etc/signify/iabsd-801-base.pub \
    -s /home/release -u "https://ftp.iabsd.fr/pub/IABSD/snapshots/$(machine)" -d /mnt
```

The download directory is created if needed; its parent must exist. It must
be outside the installation destination. Verified sets and metadata replace
files with matching names there and remain available for later use with
`-s` without `-u`. Downloads that fail verification do not replace saved files.
The order of `-s` and `-u` does not matter.

Use the trusted public key matching your release. Without `-p`, `signify`
selects a base key from `/etc/signify`. Official OpenBSD sets work the same
way. Public keys are never downloaded from the sets server. The source must
contain `SHA256.sig`, `INSTALL.<machine>`, and the selected sets. For a remote
source, the installer authenticates `SHA256.sig` before downloading the
selected sets, then verifies their checksums before writing the destination.
`BUILDINFO` is also downloaded, verified, and retained when listed in the
signed manifest; local installations verify and retain it when present.

The destination must be new or empty, and its parent must exist. The release
is inferred from `baseXX.tgz` in the local directory or authenticated remote
manifest; use `-r 80.1`, for example, when the source has several releases.
All sets are selected by default: `base comp man game xbase xshare xfont xserv`.
Use `-S` to select a subset, for example a base-only installation:

```sh
doas /bin/ksh distrib/iabsd_install_chroot/iabsd_install_chroot \
    -S base \
    -s /path/to/sets -d /path/to/chroot
```

Use `-n` to download or copy and verify the selected sets and check the
destination without installing or requiring root. There is no option to
bypass signature verification. Sets are cached in a private temporary
directory and removed on exit. With both `-s` and `-u`, `-n` also saves the
verified sets in the specified sets directory while leaving the installation
destination unchanged. Set `TMPDIR` to a directory with enough free space
for the selected archives if `/tmp` is too small.

After installation:

```sh
doas chroot /path/to/chroot /bin/ksh -l
```

The installer creates password databases and standard, random, and
pseudo-terminal devices, copies the host resolver configuration, initializes
the runtime linker cache, and checks that a shell can run inside the chroot.
Use a filesystem permitting execution and device access for a fully
functional chroot; host mount options are left unchanged. A chroot shares
the host kernel and network.

This first version prepares userland. It does not partition disks, install
a kernel or bootloader, or start services. Failed installations leave the
partial directory for inspection; retry with a new or empty destination.

Run `make test` in this directory to run all regression tests, including
HTTP downloads, signature and checksum verification, extraction,
configuration, device creation, and execution inside a chroot. Tests use
small signed fixture sets and a local HTTP server; no external mirror is
needed. The target uses `doas` when invoked by a non-root user; root runs the
suite directly. To use another configured privilege command, set `SUDO`,
for example `make test SUDO=sudo`.

Root access is required for the complete suite. If it is unavailable,
`make test` fails instead of skipping tests. `make test-downloads` runs only
the download and verification regressions without root. `make check`
performs shell and Perl syntax checks without requiring root.
