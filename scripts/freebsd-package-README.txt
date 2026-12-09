Quill for FreeBSD
=================

Run in place:   ./quill
Install:        ./install.sh            (to ~/.local; add a prefix argument to change)
Uninstall:      ./install.sh --uninstall

This directory is relocatable. Quill finds libtdjson.so (the TDLib library it
talks to Telegram through) and its other pkg libraries in lib/ beside the
executable, so no environment variables are needed.

What this package does not ship yet (docs/decisions/freebsd-ci.md): the call
library (libquill_calls, group calls), FFmpeg/libquillvideo (video playback,
editing and voice-note waveforms) and the mini-app web view helper. Those
features are off in this build; the Linux, Windows and macOS packages carry
them. The tdjson here comes from the FreeBSD pkg (`pkg install tdlib`,
FreeBSD:15:latest) at the version src/pins.rs pins, and its license text is
under licenses/tdlib/.

System requirements (not bundled): FreeBSD for this package's CPU
(x86_64 or arm64) with the base system, and a Vulkan loader with a driver for
rendering — the loader from pkg, the driver from your GPU vendor or the mesa
software path (lavapipe) where the build provides it.

  pkg install -y vulkan-loader

No other pkg libraries are required: everything else the binary links from
/usr/local (ALSA, libxkbcommon, OpenSSL when the pkg tdlib uses it) is inside
lib/ in this directory. Do not move quill out of this directory without lib/.
