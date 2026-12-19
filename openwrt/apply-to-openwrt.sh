#!/usr/bin/env bash
#
# Put this fork's ML-DSA patch into a local OpenWrt build tree.
#
#   ./openwrt/apply-to-openwrt.sh ~/src/openwrt
#   ./openwrt/apply-to-openwrt.sh ~/src/openwrt --check   # verify only
#
# WHY THERE IS NO CROSS-COMPILE IN CI, which is w1700k-mt76's finding and not
# a new one: airoha is a SNAPSHOT-ONLY target, so a published SDK rotates out
# within weeks. Measured 2026-12-19 - the router runs r38521-0e66e1c745 and
# downloads.openwrt.org offers only r39513-43b980141c, with no archive of the
# older one. CI depending on an SDK would go red for reasons that have nothing
# to do with this repository. The cross-compile is local, against the tree at
# ~/src/openwrt, which sits at r38521+2 - the router's own revision - with its
# toolchain already built.
#
# WHY THIS LIVES HERE AND NOT IN A REPOSITORY OF ITS OWN, unlike w1700k-mt76:
# the thing being carried is one patch file and it is already here, serving the
# Debian packaging. A separate repository would hold a second copy of a
# 22,520-line patch that vendors a crypto library.
#
# WHAT THIS DOES, and the first version of it was wrong in a way worth
# recording. It began as a hand-written patch bumping PKG_VERSION, and the
# build then failed - not on our patch, but on OpenWrt's own
# 100-pubkey_path.patch, which at r38521 is written for 2026.94. Four of
# OpenWrt's eight patches were refreshed for 2026.95 (100, 130, 160 and 600),
# and a version bump that leaves them behind produces a tree that will not
# patch. So this cherry-picks OPENWRT_BUMP below - OpenWrt's own commit, which
# is the bump and the refresh together - rather than reproducing its work.
set -euo pipefail

# "dropbear: update to 2026.95", openwrt/openwrt, 2026-12-10.
OPENWRT_BUMP=93ddf3c2bff1
# The revision the live router runs.
ROUTER_REV=0e66e1c745
# The fork's patches that belong in the OpenWrt recipe, in series order. The
# third one in debian/patches/series is a test-suite fix and stays behind.
SRC_PATCHES=(
    debian/patches/mldsa44-ed25519-signatures.patch
    debian/patches/mldsa44-host-key-filename.patch
)
PATCH_DIR="package/network/services/dropbear/patches"
# 950 up, so they land after every patch OpenWrt ships - its highest is 901.
FIRST_NUM=950
# The first one doubles as the "already applied" sentinel.
DEST_PATCH="$PATCH_DIR/$FIRST_NUM-$(basename "${SRC_PATCHES[0]}")"
WANT_VERSION=2026.95
WANT_HASH=931b8ed5e8f5493951af656bf0e52164e7cc49a073f8942fabb580472680ad36
# 99 DELIBERATELY. Official 2026.95 is -r2, so `apk upgrade` on the router
# compares r2 against r99, finds nothing newer, and leaves this alone. Without
# it the next official rebuild would silently replace a dropbear the router's
# only working login key depends on, and the first anyone would know is an ssh
# that no longer authenticates.
WANT_RELEASE=99
# THE HOST KEY HAS TO SURVIVE A SYSUPGRADE. Package/dropbear/conffiles is what
# generates /lib/upgrade/keep.d/dropbear, and it names the three stock host
# keys. The ML-DSA key is new, so nothing names it: measured 2026-12-19 on the
# live router, `sysupgrade -l` listed the ecdsa, ed25519 and rsa keys and not
# this one. A flash would destroy it, the daemon would generate a fresh one at
# first boot, and every client that had connected before would refuse to log in
# with REMOTE HOST IDENTIFICATION HAS CHANGED. The path has to match the one
# patch 951 compiles in.
WANT_CONFFILE=/etc/dropbear/dropbear_mldsa44-ed25519_host_key

die() { printf 'error: %s\n' "$1" >&2; exit 1; }

TREE="${1:-}"
[ -n "$TREE" ] || die "usage: $0 <openwrt-tree> [--check]"
git -C "$TREE" rev-parse --git-dir >/dev/null 2>&1 || die "$TREE is not a git tree"
CHECK=0
case "${2:-}" in
    "")       ;;
    --check)  CHECK=1 ;;
    *)        die "unknown argument: $2" ;;
esac

for src in "${SRC_PATCHES[@]}"; do
    [ -f "$src" ] || die "run this from the root of the dropbear repository ($src is missing)"
done

if [ -f "$TREE/$DEST_PATCH" ]; then
    echo "already applied: $DEST_PATCH is in the tree"
    exit 0
fi
if [ -n "$(git -C "$TREE" status --porcelain --untracked-files=no)" ]; then
    die "$TREE has uncommitted changes - commit or stash them first"
fi

git -C "$TREE" cat-file -e "${ROUTER_REV}^{commit}" 2>/dev/null \
    || die "$TREE does not contain the router's revision $ROUTER_REV"
git -C "$TREE" merge-base --is-ancestor "$ROUTER_REV" HEAD \
    || die "HEAD of $TREE does not descend from the router's revision $ROUTER_REV"
printf 'base ok: %s is an ancestor of HEAD\n' "$ROUTER_REV"

# THE TREE IS A SHALLOW CLONE and the bump is newer than its horizon, so
# "git fetch origin <sha>" fails with "couldn't find remote ref" and fetching
# main alone does not bring it either. Deepening does.
if ! git -C "$TREE" cat-file -e "${OPENWRT_BUMP}^{commit}" 2>/dev/null; then
    echo "deepening the clone to reach $OPENWRT_BUMP ..."
    git -C "$TREE" fetch --deepen=600 origin main >/dev/null 2>&1 || true
    git -C "$TREE" cat-file -e "${OPENWRT_BUMP}^{commit}" 2>/dev/null \
        || die "cannot reach $OPENWRT_BUMP; deepen further by hand"
fi

start_head="$(git -C "$TREE" rev-parse HEAD)"
undo() {
    git -C "$TREE" cherry-pick --abort >/dev/null 2>&1 || true
    git -C "$TREE" reset --hard "$start_head" >/dev/null 2>&1
    git -C "$TREE" clean -fdq package/network/services/dropbear >/dev/null 2>&1 || true
}

# THE MAKEFILE ALWAYS CONFLICTS, and that is expected rather than a fault: the
# bump moves 2026.94-r3 to 2026.95-r1 while this tree is at r38521's r3, and we
# want r99 regardless. Every other file in the commit applies cleanly. So the
# conflict is resolved by writing the three values outright and then CHECKING
# them, rather than by trusting a merge strategy to pick a side.
git -C "$TREE" cherry-pick --no-commit "$OPENWRT_BUMP" >/dev/null 2>&1 || true
mk="$TREE/package/network/services/dropbear/Makefile"
[ -f "$mk" ] || { undo; die "the cherry-pick left no recipe behind"; }
python3 - "$mk" "$WANT_VERSION" "$WANT_RELEASE" "$WANT_HASH" "$WANT_CONFFILE" <<'PY'
import re, sys
path, version, release, pkghash, conffile = sys.argv[1:6]
text = open(path).read()
# Drop any conflict markers the cherry-pick left, keeping the incoming side:
# the three values below are then written from scratch regardless.
#
# LINE-WISE AND NOT A REGEX, because the regex that was here deleted the rest
# of the file. It was `^>>>>>>> .*\n` under re.S, where "." matches newlines
# and ".*" is greedy, so it ran from the marker to the final newline and took
# PKG_HASH with it. The script then failed its own check, which is the only
# reason it was caught.
out, state = [], 'keep'
for line in text.splitlines(keepends=True):
    if line.startswith('<<<<<<<'):
        state = 'ours'
    elif line.startswith('=======') and state == 'ours':
        state = 'theirs'
    elif line.startswith('>>>>>>>') and state == 'theirs':
        state = 'keep'
    elif state != 'ours':
        out.append(line)
text = ''.join(out)
text = re.sub(r'^PKG_VERSION:=.*$', f'PKG_VERSION:={version}', text, count=1, flags=re.M)
text = re.sub(r'^PKG_RELEASE:=.*$', f'PKG_RELEASE:={release}', text, count=1, flags=re.M)
text = re.sub(r'^PKG_HASH:=.*$', f'PKG_HASH:={pkghash}', text, count=1, flags=re.M)
# Add the ML-DSA host key to the conffiles list, which is what OpenWrt turns
# into /lib/upgrade/keep.d/dropbear. Anchored on the block's own "endef" rather
# than on a neighbouring path, so a future reordering of the list cannot make
# this a silent no-op.
if conffile not in text:
    opened = False
    out = []
    for line in text.splitlines(keepends=True):
        if line.startswith('define Package/dropbear/conffiles'):
            opened = True
        elif opened and line.startswith('endef'):
            out.append(conffile + '\n')
            opened = False
        out.append(line)
    text = ''.join(out)
open(path, 'w').write(text)
PY
grep -q "^PKG_VERSION:=$WANT_VERSION\$" "$mk" || { undo; die "PKG_VERSION is not $WANT_VERSION"; }
grep -q "^PKG_RELEASE:=$WANT_RELEASE\$" "$mk" || { undo; die "PKG_RELEASE is not $WANT_RELEASE"; }
grep -q "^PKG_HASH:=$WANT_HASH\$" "$mk" || { undo; die "PKG_HASH is not $WANT_HASH"; }
grep -q '^<<<<<<<\|^>>>>>>>' "$mk" && { undo; die "conflict markers left in the recipe"; }
grep -qx "$WANT_CONFFILE" "$mk" || { undo; die "$WANT_CONFFILE is not in the recipe's conffiles"; }
printf '  recipe:  %s-r%s, hash checked\n' "$WANT_VERSION" "$WANT_RELEASE"
printf '  keep:    %s\n' "$WANT_CONFFILE"

num=$FIRST_NUM
for src in "${SRC_PATCHES[@]}"; do
    dest="$num-$(basename "$src")"
    install -m 0644 "$src" "$TREE/$PATCH_DIR/$dest"
    printf '  staged:  %s\n' "$dest"
    num=$((num + 1))
done

if [ "$CHECK" -eq 1 ]; then
    undo
    echo "check only: tree restored to ${start_head:0:12}"
    exit 0
fi

git -C "$TREE" add package/network/services/dropbear
git -C "$TREE" commit -q \
    -m "dropbear: $WANT_VERSION with ssh-mldsa44-ed25519 (mkj/dropbear#507)" \
    -m "OpenWrt's own $OPENWRT_BUMP cherry-picked for the version and its patch refresh, PKG_RELEASE forced to $WANT_RELEASE, the fork's two patches added as 950 and 951, and $WANT_CONFFILE added to the recipe's conffiles so a sysupgrade keeps the host key. Drop all of it when upstream merges." \
    || { undo; die "commit failed; tree reset to ${start_head:0:12}"; }

printf '\napplied as %s. Now build only this package:\n' "$(git -C "$TREE" rev-parse --short HEAD)"
printf '  cd %s && make package/network/services/dropbear/{clean,compile} V=s\n' "$TREE"
printf 'The .apk lands in bin/targets/airoha/an7581/packages/ - save the old one first.\n'
