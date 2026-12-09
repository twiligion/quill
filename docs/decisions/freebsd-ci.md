# FreeBSD CI (15.1 VM)

FreeBSD has real platform code since #1552 — gpui-pre-linux ships Linux and
FreeBSD from one crate, the tray is ksni over D-Bus, net_watch has a
non-netlink fallback (`src/net_watch/platform.rs`), cpal 0.18's ALSA backend
gate lists FreeBSD next to Linux, DragonFly and NetBSD, and
`cfg(target_os = "freebsd")` gates two dozen files across `src` and the
vendored platform crates — but nothing in CI ever
compiled it: GitHub hosts no FreeBSD runner. The workflow boots the official
FreeBSD 15.1 image and compiles the tree there, so #1552's claim is checked
on every push and pull request instead of resting on one-off local builds.

## What changed

`.github/workflows/freebsd.yml`, a new optional workflow (not a required
check — every run boots a VM and compiles the tree from scratch, slower than
the hosted jobs). It runs on pushes to `main`/`cursor/**`, pull requests and
`workflow_dispatch`, mirrors `ci.yml`'s env and `permissions: contents:
read`, and cancels superseded runs per ref.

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
- aarch64: the action can emulate an aarch64 VM on the same runner, but
  QEMU cross-ISA emulation is far slower; the amd64 VM matches the
  architecture the release tarballs are built for first.
