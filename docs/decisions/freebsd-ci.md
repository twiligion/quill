# FreeBSD CI (15.1 VM)

FreeBSD has real platform code since #1552 — gpui-pre-linux ships Linux and
FreeBSD from one crate, the tray is ksni over D-Bus, net_watch has a
non-netlink fallback (`src/net_watch/platform.rs`), cpal 0.18's ALSA backend
gate lists FreeBSD next to Linux, DragonFly and NetBSD, and
`cfg(target_os = "freebsd")` gates two dozen files across `src` and the
vendored platform crates — but nothing in CI ever
compiled it: GitHub hosts no FreeBSD runner. The workflows boot the official
FreeBSD 15.1 image and build the tree there, so #1552's claim is checked on
every push and pull request instead of resting on one-off local builds.

## What changed

Two workflows, both optional (not required checks — every run boots a VM and
builds the tree from scratch, slower than the hosted jobs). Both mirror
`ci.yml`'s env and `permissions: contents: read`, and cancel superseded runs
per ref.

`.github/workflows/freebsd.yml` — the check gate. Runs on pushes to
`main`/`cursor/**`, pull requests and `workflow_dispatch`.

- The VM comes from `vmactions/freebsd-vm@v1`: the official 15.1 image,
  QEMU on the hosted Ubuntu x86_64 runner, workspace rsynced in. `release`
  and `arch` are pinned explicitly so a future default bump upstream cannot
  silently change the VM. `copyback: false` — the `target/` the build writes
  stays inside the throwaway VM instead of rsyncing back.
- `prepare` installs `curl pkgconf alsa-lib libxkbcommon` and rustup with
  the pinned 1.100.1 toolchain (rustfmt and clippy added eagerly, so the
  `cache-after-prepare` snapshot contains them — not lazily on the first
  cargo call, which would redownload every run). `cache-after-prepare`
  snapshots the VM after `prepare`, keyed on the workflow file's hash, so
  package installs and the toolchain download are one-time costs. rustup
  rather than pkg's `rust` package because `rust-version = "1.100"` in
  Cargo.toml refuses an older rustc, and the pkg rust version moves with
  the release; rustup also honors `rust-toolchain.toml`.
- One `run:` step, `set -e` (sh does not stop on its own), because every
  extra freebsd-shell step would rsync the workspace again. `CARGO_INCREMENTAL=0`
  keeps `target/` small inside a VM whose disk is not resizable from here.
- What runs: the core gate exactly as the Linux job runs it (`cargo fmt
  --all -- --check`; `cargo clippy --no-default-features --all-targets
  --locked -- -D warnings`; `cargo test --no-default-features --locked`),
  the text contract and input engine suites unfiltered like every OS job
  (`quill-text-conformance`; `gpui-base` with `test-support`), and
  `cargo check --features demo-capture --all-targets --locked` so the whole
  UI tree — gpui-pre-linux's wayland and x11 backends, the widget runtime's
  C++, the ksni tray, the D-Bus services — compiles for FreeBSD.

`.github/workflows/package-freebsd.yml` — the FreeBSD package, the analogue
of `package-linux.yml` one slice thinner. `ci.yml` calls it on pushes to
`main` only (same `if: github.event_name == 'push'` as `linux-package`:
pull requests run the check workflow and nothing else), plus
`workflow_dispatch` for test runs from a branch, plus `workflow_call` for
the release wiring below. `release.yml` does not call it yet.

- Same VM, more packages: `bash patchelf tdlib` join the four above, and
  this VM reads the `FreeBSD:15:latest` pkg repo instead of quarterly —
  quarterly's tdlib lags the `src/pins.rs` pin, and the package must ship
  the schema the binary compiled against. `scripts/freebsd-package.sh`
  fails with that exact hint if `pkg query tdlib` drifts from
  `TDLIB_CMAKE_VERSION` (currently both are 1.8.71).
- The build keeps `target/` in the VM's home (`CARGO_TARGET_DIR`), so the
  default rsync copyback returns only `dist/` — that is how the package
  reaches the runner for `actions/upload-artifact` — instead of a
  multi-gigabyte release tree. The snapshot cache key is prefixed per job
  (`check-`/`package-`) because the two prepares install different lists.
- `scripts/freebsd-package.sh` assembles `quill-freebsd-<arch>/` (the name
  `quill --release-asset-name` already returns on FreeBSD): the binary with
  `RUNPATH $ORIGIN/lib`, and a `lib/` holding libtdjson.so plus every other
  `/usr/local` library the walk of `ldd` finds (alsa-lib, libxkbcommon, the
  port's OpenSSL if tdlib links it). Base-system libraries stay on the
  system — every FreeBSD install has them. Desktop entry, icons,
  `scripts/stage-licenses.sh`, tdlib's pkg license, `install.sh` (the Linux
  installer reused: bash and core utilities only, its desktop-database and
  icon-cache refreshes are already optional), and a FreeBSD README that says
  plainly what is not in the package. Tarball + sha256 in the Linux
  package's format.
- The job runs the binary from the package with no env vars (the RUNPATHs
  must resolve everything on their own), checks `--build-info`,
  `--release-asset-name`, extracts the tarball and runs
  `install.sh` against a prefix, and uploads the tarball + sha256 as
  `quill-freebsd-x86_64-bundle`.

## Why the package list is only four entries

The Linux apt list in `ci.yml` serves jobs this one does not have. Nothing
in the main build links GTK: `tray-icon` is macOS/Windows only (the Linux
and FreeBSD tray is ksni), and `quill-webview`'s `gtk`/`webkit2gtk`
dependencies are `cfg(target_os = "linux")`. `ash` loads Vulkan through
`libloading` at run time, so `libvulkan-dev` is not a build dependency.
That leaves `pkgconf` (alsa-sys's pkg-config probe), `alsa-lib` (cpal's
ALSA backend, build-time linked on FreeBSD), and `libxkbcommon` (the
xkbcommon crate's `#[link(name = "xkbcommon")]`, which the linker needs
even for `cargo check`). The C compiler comes with the FreeBSD base system.
The package VM adds `bash patchelf tdlib` and pins pkg to `latest` for the
pinned tdlib — see above.

## Not done

- UI tests and the launch smoke stay on Linux and Windows. The Linux UI
  tests run against GPUI's headless test platform; the launch smoke needs a
  real renderer (Xvfb + lavapipe, WARP on Windows). This VM has neither a
  display nor a Vulkan device. If the headless tests prove out on FreeBSD,
  adding them is a one-line follow-up.
- The web view carrier (`quill-webview`, WebKitGTK) is a Linux binary and
  is checked in `carrier-live-linux`. On FreeBSD, wry and tao compile
  through their unsupported-platform stubs, so the member builds but has no
  web view backend; the mini-app windows feature remains Linux/macOS/
  Windows only.
- The FreeBSD package ships no call library (libquill_calls), FFmpeg/
  libquillvideo or web view helper — those builds (scripts/build-tgcalls.sh,
  scripts/build-ffmpeg.sh) are Linux/macOS/Windows slices, and porting them
  is its own work. The package's README says so; the features degrade the
  same way they do when their libraries are absent anywhere else.
- `release.yml` does not attach the FreeBSD package to releases yet (no
  `workflow_call` entry there, no embedded-credentials input): the first
  packages come from pushes and manual dispatches, and the release
  integration is a separate, deliberately small follow-up once the VM jobs
  have run green a few times.
- No FreeBSD analogue of `scripts/check-bundle-elf.sh`: its allowlist of
  standard system libraries is Linux-specific. The job checks RUNPATHs and
  runs the packaged binary instead; a soname allowlist for FreeBSD base
  libraries is a follow-up when the package contents settle.
- aarch64: the action can emulate an aarch64 VM on the same runner, but
  QEMU cross-ISA emulation is far slower; the amd64 VM matches the
  architecture the release tarballs are built for first.
