# Update runbook

How to take in upstream changes without breaking a board. Every path ends the
same way: build, put it on the dev card, and run the smoke test.

```bash
scripts/smoke-test.sh <board-address>
```

It must report `0 failed`. Run it with `ETH_WINDOW=300` before a release, to
watch the Ethernet link for five minutes.

## How updates reach devices

Devices update the PiKVM way (`rw`, `pacman -Syu`, `reboot`), from two places:

- **Arch Linux ARM's mirrors**, for the base system, as on PiKVM.
- **bravoKVM's repo**, `[bravokvm]` in `/etc/pacman.conf`, instead of PiKVM's. It
  holds our packages (`linux-blikvm-v4`, `kvmd-platform-blikvm-v4`, our
  `ustreamer`, `bravokvm-keyring`, our signing key) and PiKVM's packages (kvmd, Janus, their Python libraries) at
  the versions `rootfs/packages.lock` pins. It is this repository's GitHub
  Pages site, signed with the project key (`keys/`).

So nothing new from PiKVM reaches a device until a lock with it has passed
the smoke test on a board: a kvmd that needs a kernel change we have not
ported stays out. Our own changes pass the same gate, and `main` only ever
holds what passed it. Every change goes through the branch `testing`:

1. **Pull request to `testing`.** CI runs the quick checks
   (`scripts/lint.sh`, about a minute) on it. Merge when they pass. For a
   risky change, build the branch first: Actions → build → Run workflow. Pull
   requests from forks are built in full before they are merged.
2. **CI builds `testing`** after the merge (`.github/workflows/build.yml`, on
   GitHub's arm64 runners): firmware, kernel, packages, the release image and
   the staged repo, from the pinned lock; files the lock pins come from its
   snapshot release, `snapshot-<id>` (`scripts/snapshot.sh`). Changes to
   documentation only are skipped. If the build fails, fix it with another
   pull request; nothing is released from a build that failed.
3. **Test that build of `testing`.** Download the `image` artifact of the
   run on `testing`, write it to a card, boot a v4 and run the smoke test.
   If it fails, fix it with another pull request to `testing` and test that
   build instead.
4. **Merge `testing` into `main`** with a pull request (a merge commit, so
   the two branches keep the same commits). It is not built again: its
   commit was built on `testing`. `main` takes pull requests from `testing`
   only (`.github/workflows/promote.yml`).
5. **Release that run.** Actions → publish → Run workflow, from `main`, with
   a version number (below) and the run's ID (the number in its URL). People
   who flash and devices that update get what was tested, byte for byte.

**What the publish workflow does** (`.github/workflows/publish.yml`):

1. **Checks** (`scripts/release.sh`): the version is new, and the run is a
   successful build of `testing` whose commit is in `main`, with the packages
   `main` has now.
2. **Source code** (`scripts/gather-sources.sh`): collects the complete
   source of everything in the image, which the GPL requires us to offer. It
   starts from what the newest release or pre-release has, or else a failed
   run, and fetches only what changed. If anything is missing, the workflow
   stops here and nothing is released: we may not publish the image without
   it. For servers that are often down, `scripts/srcpkg.sh` has mirrors.
3. **Packages:** signs ours with the signing subkey (secrets
   `PACKAGES_SIGNING_KEY` and `PACKAGES_SIGNING_KEY_PASSPHRASE` of the
   `packages` environment, which only `main` may use) and builds the database
   (`scripts/repo-index.sh`). The site keeps the last release's packages next
   to the new ones, for devices in the middle of an update
   (`scripts/repo-site.sh`). It never holds more than those two sets.
4. **Release:** a GitHub release `v<version>` with the image, its checksum
   and the source code, as a draft; then the packages go online; then the
   release becomes public.

If a job fails, for example because a server was down, use "Re-run failed
jobs". What was already fetched is kept.

**Version numbers** are `major.minor.patch`: raise the last for fixes and
package updates, the middle one for new features, the first when people must
do something, such as flashing again. The release's files have the same names
every time, so this link always gives the latest image:
`https://github.com/hashemamireh/bravokvm-blikvm-v4/releases/latest/download/bravokvm-blikvm-v4.img.xz`.

**The update address** (`BRAVOKVM_REPO_URL` in `scripts/versions.env`) is
written into every image: a device that has another one gets no more updates
from us. It is this repository's GitHub Pages site (Settings → Pages →
Source: GitHub Actions). If the account has a custom domain, GitHub redirects
to it, which `pacman` follows. If you give up that domain, remove it from the
Pages settings too.

**CI caches.** Builds keep two caches in GitHub's Actions cache: ccache for
the kernel and U-Boot (keyed on the compiler version and their inputs, so a
change there starts from the nearest older cache), and the lock's snapshot
files (keyed on `rootfs/packages.lock`). Pushes to `testing` and the nightly
build save them; pull requests only read them. Neither can make a build
wrong: ccache matches on the preprocessed source, compiler and flags, and
every snapshot file is checked against the lock's sha256. To start from
scratch, delete the caches under Actions → Caches.

Package versions: the kernel's is its release (`7.4.0`; `7.4.0rc5` for a release candidate) and the number of
commits that changed its inputs; the platform's is the number of commits
that changed it. Every change committed is therefore a newer package. The
version comes from git history, so a CI checkout needs `fetch-depth: 0`.

What an update cannot change: U-Boot (written to the card, outside any
package) and the partition layout. Those need a new image.

## Packages: Arch Linux ARM and kvmd

Arch Linux ARM and PiKVM's repo are rolling, so the image is built from a
fixed snapshot, `rootfs/packages.lock`. Updating means taking a new snapshot
on purpose.

**The nightly workflow does the first steps.** Every night
(`.github/workflows/nightly.yml`) CI looks for new versions in PiKVM's repo
(`scripts/pikvm-updates.sh`). If there are any, and every Sunday to catch
breakage from Arch Linux ARM, it builds everything with that day's
packages, so a change that breaks the build shows up as a failed run. When a
PiKVM package changed, it uploads the new lock's snapshot, pushes the lock to
the branch `refresh/packages`, opens a pull request listing the changes (or
an issue with a link to open one, unless "Allow GitHub Actions to create and
approve pull requests" is on in the repository's Actions settings), and
starts the quick checks on the branch, which the pull request needs. The
nightly run itself was its build.
The pull request goes to `testing`. Later nights touch the proposal only if
a PiKVM package changes again, so what you review stays what you merge. Do
step 1 below, merge when the check passes, then test, promote and release
the build of `testing` (above). Run the workflow by hand with "force" to
propose a lock with Arch Linux ARM changes only.

Fixes a new kvmd needs (a kernel patch, a `main.yaml` change) go in their own
pull request to `testing`, not on `refresh/packages`: the nightly build
overwrites that branch.

By hand, in the build VM:

1. **See what PiKVM changed** since the last update, before taking it:
   - kvmd's [releases](https://github.com/pikvm/kvmd/tags) and changelog
   - PiKVM's platform config for USB-HDMI devices, `configs/kvmd/main/v2-hdmiusb-rpi4.yaml` in [kvmd](https://github.com/pikvm/kvmd), against ours in `packages/kvmd-platform-blikvm-v4/files/usr/lib/kvmd/main.yaml`
   - kvmd's Janus config (`/etc/kvmd/janus/`), against ours in `rootfs/overlay/etc/kvmd/janus/`. Devices keep ours on update and get kvmd's new one as `.pacnew`.
   - their kernel patches in [`packages/linux-rpi-pikvm`](https://github.com/pikvm/packages/tree/master/packages/linux-rpi-pikvm), against `patches/linux/`. A new gadget patch can mean kvmd now expects a kernel feature we do not have. The nightly workflow opens an issue when they change (below).
   - their ustreamer, against ours (`packages/ustreamer/PKGBUILD`). We rebuild PiKVM's recipe with our patches at a fixed version, so a new ustreamer does not arrive by itself: rebase the patches and bump the recipe. The nightly workflow opens an issue when PiKVM releases one.
2. **Take the snapshot** in the build VM:
   ```bash
   limactl shell builder -- bash "$PWD/scripts/build-rootfs.sh" --refresh
   ```
   It verifies the tarball's signature and PiKVM's repo key (both pinned in `scripts/versions.env`), and writes `~/blikvm-work/out/packages.lock`.
3. **Review the change**, then copy it in:
   ```bash
   limactl copy builder:blikvm-work/out/packages.lock rootfs/packages.lock
   ```
   ```bash
   git diff rootfs/packages.lock
   ```
4. **Rebuild** with the new lock (`build-rootfs.sh`, then `build-image.sh --dev`), flash the dev card, and run the smoke test.
5. **Check the rebrand.** `scripts/rebrand.py` fails the build if a new kvmd names the device PiKVM somewhere it does not know yet. Add the new string, or a `KEEP` pattern if it is about the PiKVM project. On devices, a pacman hook of the platform package reruns it after every kvmd update.
6. **Upload the lock's snapshot**, so CI can build it (the nightly build does this itself). From the Mac, with the files from the VM's `~/blikvm-work/dl` and `~/blikvm-work/pkgcache` in `<dir>/dl` and `<dir>/pkgcache`:
   ```bash
   WORK=<dir> scripts/snapshot.sh upload
   ```
7. **Commit** the new lock with the kvmd version in the message, then test, promote and release as above.

## Kernel

Follow the stable point releases of the kernel line we use (`LINUX_REF` in
`scripts/versions.env`). The nightly workflow watches for them (see "What
the nightly workflow watches" below).

1. Find the new tag and its commit:
   ```bash
   git ls-remote https://github.com/torvalds/linux.git 'refs/tags/v7.4*^{}'
   ```
   Point releases (v7.4.1, ...) are in the stable tree, `https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git`; set `LINUX_REPO` to it for those.
2. Set `LINUX_REF` and `LINUX_COMMIT`, then fetch and build:
   ```bash
   limactl shell builder -- sh "$PWD/scripts/fetch-sources.sh"
   ```
   ```bash
   limactl shell builder -- sh "$PWD/scripts/build-kernel.sh"
   ```
   `build-kernel.sh` stops at the first patch that no longer applies. Rebase it (each ported patch notes what changed), or drop it if the fix is now upstream. Also check the `kconfig-not-applied` list in `~/blikvm-work/out/`: options from `configs/linux/blikvm-v4.config` that the new kernel no longer has.
3. Try it in the test boot slot, which leaves the working kernel in place:
   ```bash
   scripts/dev-deploy.sh --modules <board-address>
   ```
   If it does not boot, pick entry 1 at the U-Boot menu (`scripts/uart-send '1\n'` within 3 s) or wait for the panic reboot, then `scripts/dev-deploy.sh --good`.
4. Run the smoke test with a long Ethernet window. The AC300 PHY is the most fragile part (`docs/ethernet.md`); a link that changes state is a failure.
5. Promote it to the known-good entry, then commit:
   ```bash
   scripts/dev-deploy.sh --promote <board-address>
   ```
6. Test, promote and release the build of `testing` (above): devices get the kernel as `linux-blikvm-v4`.

## U-Boot and Trusted Firmware-A

Bump `UBOOT_REF`/`UBOOT_COMMIT` or `TFA_REF`/`TFA_COMMIT` the same way. There
is no test slot for the bootloader: a broken one means writing the card again
from a computer. So build a whole dev image (`build-uboot.sh`, `build-image.sh
--dev`), flash a spare card, and check it boots and passes the smoke test
before replacing the dev card.

## What the nightly workflow watches

Besides looking for new PiKVM packages, `.github/workflows/nightly.yml`
runs a few checks. Each keeps at most one open issue, updated when there is
news; closing an issue means "seen", and the same news does not reopen it.

| Check | Issue when | Script |
| --- | --- | --- |
| Linux, U-Boot, TF-A | a release (never an `-rc`) newer than the one in `scripts/versions.env`: of our line (take it), or of a later one (a port) | `upstream-updates.sh` |
| ustreamer | PiKVM released a newer ustreamer than the one we patch | `upstream-updates.sh` |
| Our kernel patches' sources | a source changed the files we take from it since the commit pinned in `scripts/versions.env` (move the pin once ours follow): PiKVM's USB-gadget patches (`PIKVM_PATCHES_COMMIT`), RedDragon's kernel patches (`REDDRAGON_PATCHES_COMMIT`), and woffko's encoder files that RedDragon imported (`WOFFKO_ENCODER_COMMIT`). Files are compared by content, patches by name without their number; their apps, dependency bumps and docs are ignored. The issue says which changed files we carry. | `watch-patches.sh` |
| Signing key | the signing subkey expires within 90 days | `watch-signing-key.sh` |
| Package repo | the published repo does not verify as a device sees it: database signature, every package present with its size and sha256. The run fails too, and the issue comes back if the problem does. | `watch-repo.sh` |

The issues come from `scripts/report-issue.sh`.

**Actions.** The workflows pin each GitHub action they use to one commit.
Dependabot (`.github/dependabot.yml`) checks weekly and opens one pull
request to `testing` that moves the pins to new versions; merge it like any
change. Its security pull requests go to `main` instead (GitHub sends those
to the default branch), which refuses them: change their base to `testing`.

## Security updates

- Watch [Arch Linux ARM](https://archlinuxarm.org) news,
  [Arch security advisories](https://security.archlinux.org/), PiKVM's
  [kvmd releases](https://github.com/pikvm/kvmd/releases), and kernel stable
  releases.
- For a fix that matters to bravoKVM (network-facing: nginx, openssh, kvmd,
  openssl, the kernel's network or USB code), take a new package snapshot or
  kernel as above and make a release.
- Advisories reported to us arrive through GitHub (see `SECURITY.md`).

## Before a release

1. The smoke test passed on the run's image, with `ETH_WINDOW=300`.
2. For the first release, and after changes to the boot process or first
   boot: the fresh-flash checks in `docs/TODO.md` (first boot, unattended
   boot, Wi-Fi from `pikvm.txt`).
3. `README.md` is true: "What works" and "Not tested yet".

Then release the run, as in "How updates reach devices" above. The release's
notes list the merged pull requests; edit them on GitHub to say what matters
to users.
