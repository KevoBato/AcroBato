# AcroBato on iPhone: plan and status

Status: **EmulationStation compiles for iOS; there is no app to install yet.** Nothing has been
linked or run on a phone. Test device: iPhone 11 (A13, 4 GB RAM), iOS 26.

## What carries over

| Part | On iOS |
|---|---|
| EmulationStation (menus, theme, library) | Yes. SDL2 and OpenGL ES 3 both exist on iOS. |
| RetroArch | Yes. Upstream has an iOS app and an iOS CI build. |
| The 30 main cores | All have an iOS arm64 build job upstream. |
| Batocera's Python launcher, evmapy, hotkeygen, `compat/bin` | No. iOS apps can't start other programs. |
| Standalone emulators, Content Downloader installs | No. Code must be signed inside the app. Cores ship with it. |
| Windows arcade, Switch, PS3, PS4, PS5 | No. |

## Design: one app, one process

On Linux, ES runs `batocera-launch`, which runs `retroarch`. On iOS both live in one app:

1. RetroArch's iOS app is the host. ES draws in its own view on top.
2. Picking a game calls RetroArch's `task_push_load_content_with_new_core_from_companion_ui(core, rom, ...)`,
   which it already uses for its own `retroarch://topshelf` links.
3. Closing the game must return to ES. RetroArch's quit path calls `exit()`, so it has to become
   "close content, stop RetroArch's draw loop, show ES".
4. A table generated at build time from `es_systems.cfg` replaces the Python launcher's choice of core.
5. Games, BIOS and saves live in the app's Documents folder, visible in the Files app.

Step 3 is the main risk: ES and RetroArch each expect to own the screen, audio and main loop.

## Done

`scripts/apply-es-ios.py` patches ES for iOS. Checked with clang 18 against the iPhoneOS 16.5 SDK,
target `arm64-apple-ios15.0`: from a clean checkout of the pinned ES commit with AcroBato's patches,
all 200 source files in the build compile. Order: the Batocera patches in `build-es.sh` except
`config-event-codes` (needs the Linux-patched SDL), `patches/emulationstation/*.patch`, then
`apply-es-branding.py`, `apply-es-fixes.py`, `apply-es-ios.py`.

## Next

1. **ES on the phone.** Build SDL2, SDL2_mixer, FreeType, FreeImage and curl for iOS, link ES, add the
   theme and paths, and produce an unsigned `.ipa` on a GitHub Actions macOS runner (no Mac needed).
   Video previews (libVLC) off at first. *Test: menus appear and a controller works.*
2. **One game.** Add RetroArch and one light core (fceumm). *Test: start a game, quit, land back in ES, repeat.*
3. **The other cores that need no JIT**, touch menus, on-screen game controls, importing games.
4. **JIT cores.** GameCube/Wii needs JIT; Dreamcast, PSP and N64 want it for speed. iOS only allows it
   with a helper such as StikDebug attached.

## Installing on the test phone

The `.ipa` is signed with an Apple ID while installing, using Sideloadly, AltStore or SideStore. With a free
Apple ID it must be refreshed every 7 days, and at most 3 sideloaded apps can be active. A paid developer
account makes that a year.
