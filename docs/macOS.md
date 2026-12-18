# GT6 for Mac (work in progress)

> [!WARNING]
> **This is an early, unfinished version.** Gran Turismo 6 starts and races on an Apple Silicon Mac.
> Version 0.1.1 fixed the frequent **crashes on loading screens**, and 0.1.2 the **pink edges** and the
> **glare on the bonnet**. There are still **stutters**. Testing and fixes are very welcome.
>
> This is an unofficial fork of [Gran Turismo 6 PC](https://github.com/Mabec-games/Gran-Turismo-6-PC).
> **Please don't report Mac problems to the Gran Turismo 6 PC project**: it doesn't support Macs.

**GT6 for Mac** is a small Mac app. You give it your own disc image, it sets everything else up,
and you press Play. Inside is the same modified PS3 emulator (RPCS3) that Gran Turismo 6 PC uses on
Windows and Linux, built for Apple Silicon.

## Contents

1. [What works and what doesn't yet](#what-works-and-what-doesnt-yet)
2. [What you need](#what-you-need)
3. [Install and play](#install-and-play)
4. [Known problems](#known-problems)
5. [Help us fix it](#help-us-fix-it)
6. [Credits](#credits)
7. [Technical notes](#technical-notes) (for developers)

## What works and what doesn't yet

Tested on an M1 Max with macOS 26 and a DualShock 4, with the US disc (BCUS98296).

| Works | Not yet |
|---|---|
| One-click setup: system software and updates 1.01–1.22 from Sony | Short **stutters** and some lag, and the picture can **shift by a pixel or two** |
| About 60 FPS in races at 720p | The first time you visit a track, parts of it can be **missing for a few minutes** |
| PlayStation and other controllers, picked automatically | Some tracks may still show **green patches** along the top of the sky |
| Your saves, the career, the dealer, the garage, races | Only the US disc has been played on a Mac. Other regions should work but are untested |
| Updates itself when a new version is out | The app is not signed by Apple, so macOS asks once before opening it |

## What you need

- A Mac with **Apple Silicon** (M1 or newer) and **macOS 15** or later
- A **disc image (.iso)** made from your own Gran Turismo 6 disc. It has to be decrypted.
  Nothing from the game is included, and the app downloads nothing from unofficial sources.
- About **30 GB** of free space and an internet connection for the first setup
- A game controller (PlayStation, Xbox and most others work) or the keyboard

Keep the disc image on your Mac itself, not in iCloud Drive or Dropbox: files there can be slow to
read, or not on your Mac at all until they download.

## Install and play

1. Download **GT6-for-Mac.zip** from the [Releases](../../releases) page, unzip it and move
   **GT6 for Mac** to your Applications folder.
2. Open it. The first time, macOS says it can't check the app for malicious software, because it
   isn't from the App Store or a registered Apple developer:
   click **Done**, then open **System Settings > Privacy & Security**, scroll down and click
   **Open Anyway** next to GT6 for Mac. You only do this once.
3. Click **Choose Disc Image…** and pick your Gran Turismo 6 .iso.
4. Click **Set Up**. The app downloads the PS3 system software and the game updates (about 12 GB)
   straight from Sony, checks every file, installs them, and sets everything up.
5. Click **Play**. The first start takes about **20 minutes**: the emulator translates the game's
   PS3 code for your Mac and prepares its graphics, and the game window shows screens like
   "Compiling PPU modules" while it works. It only happens once. After that the game starts in seconds.

Quit the game with **⌘Q** to get back to the app. If the game crashes, the app closes it for you and
you can press Play again: your last save is kept.

When a new version is out, the app shows **Update to …** at the bottom. Click it and the app updates
itself and reopens.

## Known problems

- **Stutters and lag.** Nothing is perfectly smooth yet: expect a short stutter now and then.
- **Missing graphics the first time.** The first time you visit a track, and the first time after an
  update, parts of it can be missing for a few minutes (a road made of grass, things floating in the
  air) while your Mac prepares its graphics. Keep driving or pause for a few minutes. Cars can show up
  a moment late, or black, the first time too. After that they're ready straight away.
- **The first start after an update** that changes the emulator sits on the loading screen while
  your Mac prepares every saved graphics program again, about 350 a minute on an M1 Max. The more
  you've played, the longer it takes: around 20 minutes for a well-played game. It only happens once.
- **The picture can shift by a pixel or two** while you drive.
- **Sparkles on thin, far-away detail** like fences and crowds, because nothing smooths the edges.
  Raising the resolution to 150% fixes most of it, but on an M1 Max it was no longer smooth.
- **Green patches** along the top of the sky on some tracks may still show up. 0.1.2 hasn't been
  checked for them on every track yet.
- **Your controller may fall asleep** in long menus and not always reconnect. Press any button now
  and then to keep it awake.

## Help us fix it

If you can test, the most useful thing is a crash report:

1. After a crash, open GT6 for Mac, click **⋯** at the bottom right and choose **Show Emulator Log**.
2. Open an issue on **this fork** with your Mac model, macOS version, what you were doing, and
   `RPCS3.log` attached.

### What we've tried so far

Each line is what we saw on one Mac, not a proven cause.

- **Fixed in 0.1.1: the loading-screen crash.** 0.1.0 used RPCS3's *shader interpreter*, which draws
  things with a stand-in graphics program while the real one is prepared. On a Mac that stand-in made
  the GPU hang (macOS reports a "GPU Hang Error") within a few minutes, which ended in either
  `VK_ERROR_DEVICE_LOST` or the `_gcm_intr_thread` crash as a new screen loaded. With the interpreter
  off (Shader Mode *Async Recompiler*), the game ran through the dealer, garage and race starts without
  a crash, and through repeated scene loads in 15-minute unattended tests. RPCS3's older single-threaded
  shader compiler still crashed, and turning off Metal's fast math on its own froze the game.
- **Fixed in 0.1.2: pink edges and the bonnet glare.** *Strict Rendering Mode* removes the pink
  lines on edges and chrome. Doing the game's half-precision graphics maths at full precision removes
  the white glare and flicker on the bonnet. Both had seemed to crash the game before, but that was the
  shader interpreter: with it off, both ran through 18- and 40-minute unattended tests without a GPU
  hang. The cost is a longer first start and missing graphics the first time on each track, while
  every graphics program is prepared again.
- **Before we found the cause, the loading-screen crash** happened with the race-freeze fix (GT6 patch
  06) on and off, with the DualShock 4 and SDL controller handlers, with the disc image read directly
  and mounted, and on two different builds of the same RPCS3 version.
- **KosmicKrisp**, the second Mac graphics driver that comes with RPCS3, also stopped, while preparing
  graphics before the game started.
- **AlexHaust's *Disable MLAA* patch** crashed the game at the car dealer and garage on a Mac.
  The app uses digant73's version from RPCS3's patch list instead.
- **AlexHaust's *Movie Playback*, *Auto Exposure* and *Smoke and Dust* fixes together** crashed the
  game about 30 seconds after it started.
- **Newer official RPCS3 builds** (after 0.0.44-20684) crash on Apple Silicon because of an RPCS3 bug
  ([RPCS3/rpcs3#20216](https://github.com/RPCS3/rpcs3/issues/20216)). This build is based on an
  older version without it.

## Credits

All the hard work is theirs:

- **[RPCS3](https://github.com/RPCS3/rpcs3)**: the PS3 emulator (GPL-2.0)
- **[Gran Turismo 6 PC](https://github.com/Mabec-games/Gran-Turismo-6-PC)** by Mabec-games: the GT6 fixes
  for RPCS3, the settings this starts from, and the update list (GPL-3.0)
- **abowen**: the research that GT6 fixes 01–05 are based on
- **[AlexHaust](https://github.com/AlexHaust/granturismo-RPCS3-patches)** and **digant73**: the GT6 game patches
- **[SDL](https://github.com/libsdl-org/SDL)**, **[MoltenVK](https://github.com/KhronosGroup/MoltenVK)**,
  the **Khronos Vulkan loader** and **Qt**: controllers, graphics and windows on macOS

GT6 for Mac and its build scripts use the same license as the rest of this repository (GPL-3.0).
RPCS3 stays GPL-2.0. The full list of bundled software and licences is in `NOTICES.txt` inside the app.

*Gran Turismo* is a trademark of Sony Interactive Entertainment. This is an unofficial fan project, not
affiliated with or endorsed by Sony Interactive Entertainment or Polyphony Digital.

## Technical notes

For developers. Everything is built by one script, on an Apple Silicon Mac with only the Xcode
Command Line Tools (no Homebrew, MacPorts or admin rights):

```sh
emulator/scripts/build_rpcs3_macos.sh
# -> emulator/out/GT6 for Mac.app and emulator/out/GT6-for-Mac.zip (+ .sha256)
```

**What it builds:** RPCS3 at the same pinned commit as the Linux and Windows builds (`0ca5eb0ef`) with
every patch in [`emulator/gt6-patches`](../emulator/gt6-patches), plus the Mac-only fixes in
[`emulator/macos-patches`](../emulator/macos-patches), for arm64 only. Then the launcher in
[`macos/launcher`](../macos/launcher) (Swift), with RPCS3 inside it.

**Downloads:** LLVM 22.1.8, CMake 4.5.1, Ninja 1.13.2 and MoltenVK 1.4.2 from their GitHub releases, each
checked against a pinned SHA-256; Qt 6.12.1 through [aqtinstall](https://github.com/miurahr/aqtinstall).
SDL 3, the Khronos Vulkan loader and zstd are built from source. Build-machine paths are stripped from
the binaries (`-ffile-prefix-map`).

**Options** (environment variables): `JOBS`, `RPCS3_COMMIT`, `MACOS_PICKS`, `MAC_VERSION`, and
`SKIP_PATCH=1` to rebuild without resetting and re-patching the RPCS3 source.

**Releases:** tag `mac-v<version>`, with `GT6-for-Mac.zip` and `GT6-for-Mac.zip.sha256` attached. The
app's updater only installs a download whose SHA-256 matches.

**Four newer RPCS3 fixes** are added on top of the pinned commit, so the build matches the official
0.0.44-20684 Mac build (`MACOS_PICKS`):

| Commit | Fix |
|---|---|
| [`26c0f450b`](https://github.com/RPCS3/rpcs3/commit/26c0f450b) | rsx/vk: inverted z16 depth format check in the texture cache |
| [`a997a0fc3`](https://github.com/RPCS3/rpcs3/commit/a997a0fc3) | rsx/fp: ignore the data slot after a flow control instruction |
| [`67d376314`](https://github.com/RPCS3/rpcs3/commit/67d376314) | patch_engine: alloc protection decoding |
| [`3707d20f2`](https://github.com/RPCS3/rpcs3/commit/3707d20f2) | spu: function overlap |

**Mac-only RPCS3 fix:** `macos-patches/01-headless-install-cleanup.diff`. `rpcs3 --installpkg … --headless`
returned from `main()` without `Emu.CleanUp()`, so every install ended in SIGABRT (and a macOS crash
dialog). It probably affects other systems too.

**Problems the script works around:**

| What goes wrong | Why | What the script does |
|---|---|---|
| `FLT_MAX` / `DBL_DIG` undeclared in protobuf, pugixml, SoundTouch and OpenAL | the SDK's `math.h` includes a partial `float.h` first | `-include float.h` |
| `Symbol not found: __ZNSt3__123__atomic_monitor_global…` when RPCS3 starts | the LLVM release's libc++ headers are newer than macOS's `/usr/lib/libc++.1.dylib` | builds against the SDK's libc++ headers, as the official build does |
| The renderer silently falls back to **Null** | RPCS3 requests `VK_KHR_portability_enumeration`, which only the Vulkan loader provides | links the Khronos loader and ships MoltenVK in the app as an ICD |
| Duplicate `hid_darwin_*` symbols | SDL's own hidapi clashes with RPCS3's when SDL is linked statically | ships SDL 3 as a library inside the app, as the official build does |
| x86_64 or mismatched zstd, absl, dbus, libusb or protobuf | a Homebrew or MacPorts install leaks into the build | ignores `/usr/local`, `/opt/homebrew` and `/opt/local`; no pkg-config |
| LLVM's CMake package needs `zstd::libzstd_static` | the LLVM release is built with zstd | builds arm64 zstd from RPCS3's submodule |

**The launcher** (`macos/launcher`) mirrors the Gran Turismo 6 PC launcher: it checks the disc
(PARAM.SFO title, decrypted EBOOT), installs the system software and updates with
`rpcs3 --installfw/--installpkg --headless` (updates verified by their built-in SHA-1, list from
`gt6launcher/data/gt6_updates.json`), writes the game config and patch choices without touching ones the
player changed, picks player 1's controller with `gt6-pads` (SDL names, exactly as RPCS3 shows them),
boots the ISO with `--no-gui --fullscreen`, and closes RPCS3 when its log shows a fatal error.
