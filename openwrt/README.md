# The router's `dropbear`

`dropbear-2026.95-r99.apk` for `aarch64_cortex-a53`, built from this fork's
patch, is what lets the router accept the estate's `ML-DSA` login key.

```sh
./openwrt/apply-to-openwrt.sh ~/src/openwrt
cd ~/src/openwrt && make package/network/services/dropbear/{clean,compile} V=s
# bin/targets/airoha/an7581/packages/dropbear-2026.95-r99.apk
```

This directory holds the recipe, not the artefact, which is `w1700k-mt76`'s
convention next door. The build tree and the `.apk` live on disk.

## No cross-compile in CI, and that is deliberate

`airoha` is a snapshot-only target, so a published `SDK` rotates out within
weeks. On 2026-12-19 the router ran `r38521-0e66e1c745` while
`downloads.openwrt.org` offered only `r39513-43b980141c`, with nothing
archived in between. A `CI` job that fetched an `SDK` would go red for reasons
that have nothing to do with this repository.

The local tree at `~/src/openwrt` sits at `r38521+2` — the router's own
revision — with its toolchain already built, so a package built there matches
the running system exactly rather than approximately.

## `PKG_RELEASE` is 99 on purpose

Official 2026.95 is `-r2`. A plain `apk upgrade` compares `r2` against `r99`,
finds nothing newer and leaves this package alone. Without that, the next
official rebuild would quietly replace a `dropbear` that the only working
login key for this host depends on, and the first symptom would be an `ssh`
that no longer authenticates.

## What the apply script carries, and why it is a cherry-pick

`OpenWrt`'s own `93ddf3c2bff1`, "dropbear: update to 2026.95", does two things
at once: it moves the version and it refreshes four of the eight patches
`OpenWrt` ships. A version bump without that refresh does not build — the
first attempt here failed on `100-pubkey_path.patch`, which at `r38521` is
written against 2026.94. So the script cherry-picks that commit rather than
reproducing its work, forces `PKG_RELEASE`, and adds this fork's patch as
`950-mldsa44-ed25519-signatures.patch`, after `OpenWrt`'s highest at 901.

All eight of `OpenWrt`'s patches apply to 2026.95 and this one applies on top
of the result; `Makefile.in` is the only file both touch. The recipe's
`Makefile` always conflicts, which is expected rather than a fault, so the
script writes the three values outright and then checks them.

The patch itself is not copied here. It is read from
`debian/patches/mldsa44-ed25519-signatures.patch`, the same file the Debian
packaging applies, so one upstream version and one patch serve all three
targets.

## Before swapping it on the router

The serial console on `homelab` — `/dev/ttyUSB0` at 115200 — is the way back
in if this locks `ssh` out, and it was proved to reach a root prompt on
2026-12-19 rather than assumed. Keep the previous `.apk` and keep an
`Ed25519` key in `authorized_keys` until a login with the `ML-DSA` key has
actually succeeded.
