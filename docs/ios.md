# AcroBato on iPhone: plan and status

Status: **EmulationStation compiles for iOS; there is no app to install yet.** Nothing has been
linked or run on a phone. Test device: iPhone 11 (A13, 4 GB RAM), iOS 26.

## What carries over

| Part | On iOS |
|---|---|
| EmulationStation (menus, theme, library) | Yes. SDL2 and OpenGL ES 3 both exist on iOS. |
| RetroArch | Yes, as its own iOS app. |
| The 30 main cores | All have an iOS arm64 build job upstream. |
| Batocera's Python launcher, evmapy, hotkeygen, `compat/bin` | No. iOS apps can't start other programs. |
| Content Downloader | Yes, with iOS emulators, installed through SideStore or AltStore. |
| Linux and Windows emulator builds, Windows arcade | No. Only emulators with an iOS version. |

## Design: menus + Content Downloader + separate emulator apps

Same idea as on Linux: AcroBato is the front end, and emulators come from each project's own releases.

**Installing.** The Content Downloader reads `packaging/store/emulators-ios.json`, finds the newest `.ipa` in the
project's GitHub releases, and opens `sidestore://install?url=<ipa>` (or AltStore / LiveContainer, same form).
That app downloads, signs and installs it. iOS doesn't let AcroBato install apps itself.
Projects without a current `.ipa` on GitHub (RetroArch) open their App Store page.

**Playing.** Picking a game opens the emulator with a link, e.g. `retroarch://topshelf?path=...&core_path=...` or
`ppsspp://?path=...`. A table made from `es_systems.cfg` picks the emulator and core, replacing the Python launcher.
RetroArch and PPSSPP can also send AcroBato their game lists. DolphiniOS declares no link scheme, so AcroBato
can only install it, not start a game in it.

**Limits.** A free Apple ID allows 3 sideloaded apps at once, including SideStore and AcroBato, so one emulator is
left. App Store apps don't count, and LiveContainer runs many apps in one slot (its apps are started through
`livecontainer://livecontainer-launch?bundle-name=...&open-url=...`). Each app has its own private folder, so games
sit in the emulator's folder. iOS doesn't return to AcroBato by itself after a game.

Building RetroArch into AcroBato stays possible later.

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
2. **Content Downloader.** A C++ version of the store backend (the Linux one is Python, started as a separate
   program). *Test: install PPSSPP from AcroBato through SideStore.*
3. **Launching** through links, RetroArch and PPSSPP first. *Test: start a game from AcroBato in each.*
4. **Touch menus**, game list import, LiveContainer launching, more emulators.

## Installing on the test phone

The `.ipa` is signed with an Apple ID while installing, using Sideloadly, AltStore or SideStore. With a free
Apple ID it must be refreshed every 7 days, and at most 3 sideloaded apps can be active. A paid developer
account makes that a year.
