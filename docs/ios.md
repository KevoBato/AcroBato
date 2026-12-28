# AcroBato on iPhone: plan and status

Status: **works on an iPhone 11 (iOS 26) inside LiveContainer**: menus by touch, installing RetroArch from the Content
Downloader, and starting a game (28 Dec 2026). Built by `.github/workflows/ios.yml`. Details: [ios-first-build.md](ios-first-build.md).

Risks, fixes and test order for the first build: [ios-first-build.md](ios-first-build.md).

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
RetroArch has no `.ipa` on GitHub; its official one is on libretro's buildbot.

**Playing.** Picking a game opens the emulator with a link, e.g. `retroarch://topshelf?path=...&core_path=...` or
`ppsspp://?path=...`. A table made from `es_systems.cfg` picks the emulator and core, replacing the Python launcher.
RetroArch and PPSSPP can also send AcroBato their game lists. DolphiniOS declares no link scheme, so AcroBato
can only install it, not start a game in it.

**Limits.** A free Apple ID allows 3 sideloaded apps at once, including SideStore and AcroBato, so one emulator is
left. App Store apps don't count, and LiveContainer runs many apps in one slot (its apps are started through
`livecontainer://livecontainer-launch?bundle-name=...&open-url=...`). Each app has its own private folder, so games
sit in the emulator's folder. iOS doesn't return to AcroBato by itself after a game.

## Artwork
Linux asks the `acrobato-scrape` program; iOS apps can't start programs, so every search ended at once with "No games found".
`packaging/ios/Scrape.h` does the libretro (default) and GameTDB (DS) part inside the app. SteamGridDB works as on Linux.
Left out: LaunchBox, which also has descriptions, because it needs a 110 MB download turned into a database on the phone.

## LiveContainer (the expected setup)

Most users will run AcroBato and the emulators inside LiveContainer, installed with SideStore. Read from
LiveContainer's source (27 Dec 2026).

- **Files: simpler.** Apps inside are not sandboxed from each other, so all emulators can read one
  `roms/` and `bios/` folder owned by AcroBato, and AcroBato can see which emulators are installed
  (`$LC_HOME_PATH/Documents/Applications`, or the app group for shared apps). Full paths can change after an
  update, so work them out at each start.
- **Launching: a different link.** iOS doesn't know the apps inside, so `retroarch://...` never reaches them. Use
  `livecontainer://livecontainer-launch?bundle-name=<app>&open-url=<base64 of the emulator's link>`.
  LiveContainer closes AcroBato and restarts as the emulator. It asks first, unless its
  "switch app without asking" setting is on. AcroBato must save its place in the menus before launching.
- **Returning.** Reopening LiveContainer and picking AcroBato, or a Home Screen shortcut to AcroBato.
- **Installing.** `livecontainer://install?url=...` only works on LiveContainer's own screen. AcroBato leaves the install for
  LiveContainer's next start (its "open this page" memory, with an `itms-services` address; 3.7.0+), then switches to it. The
  link is also copied, for "+", "Install from URL", paste.
- **Version.** 3.8.0 or newer: older ones can lose the link that starts a game.
- **JIT** is switched on per app in LiveContainer, not by AcroBato.

### With LiveContainer2: AcroBato stays open
Not tried on a phone yet. One LiveContainer runs one app, but a second copy is a separate app to iOS, so both stay open.
- Put AcroBato in **LiveContainer2** and let the first one run emulators: only the first may install apps, and it can do
  that by link (`livecontainer://install?url=`) while AcroBato waits behind it.
- AcroBato and each emulator must be **shared apps** (app settings, "Convert to Shared App"), else the other copy can't see them or the games.
- AcroBato sends the game straight to the other LiveContainer. Left to itself, LiveContainer only brings an emulator that is
  already open to the front and drops the new game.
- If AcroBato is not shared, it stays in one LiveContainer as before.
- Costs: a third app slot on a free Apple ID (SideStore and two LiveContainers make 3) and one more weekly refresh. Shared
  apps' folders **don't show in the Files app**, so games must be added before converting. Next step: an "add games" button that opens
  the file picker. iOS may still close AcroBato when memory is short; it reopens where it was.
- LiveContainer's own multitasking (windows) would also keep AcroBato open. Second choice: it runs apps as extensions, with less memory.

AcroBato detects LiveContainer by `LC_HOME_PATH` and uses the plain links otherwise.

Building RetroArch into AcroBato stays possible later.

## Done

`scripts/apply-es-ios.py` patches ES for iOS. Checked with clang 18 against the iPhoneOS 16.5 SDK,
target `arm64-apple-ios15.0`: from a clean checkout of the pinned ES commit with AcroBato's patches,
all 200 source files in the build compile. Order: the Batocera patches in `build-es.sh` except
`config-event-codes` (needs the Linux-patched SDL), `patches/emulationstation/*.patch`, then
`apply-es-branding.py`, `apply-es-fixes.py`, `apply-es-ios.py`.

## Linux-only parts of the menus

AcroBato's menus were written for a computer: they start helper programs, read Linux folders and write settings
into the emulators' own files. None of that exists on iPhone. Checked on 28 Dec 2026, item by item:

- **Has an iPhone answer now:** artwork search, languages (the Windows reader for `.po` files), battery level, free
  space (Apple counts blocks in `f_frsize`), "are you online" on mobile data, AcroBato's version number, auto-lock.
- **Left out, because it would do nothing:** keyboard layout, everything under HARDWARE and STORAGE, security, public
  web access, overscan, savestates, RetroAchievements, shaders, bezels, aspect ratio and other emulator settings,
  hotkeys, player order, starting a game at launch, video screensaver. Choosing the emulator per system or game stays.
- **Hidden by ES itself** when the helper isn't there: Kodi, Wi-Fi, Bluetooth, BIOS check, netplay, manuals, updates.
- **BIOS files:** RetroArch only looks in its own `system` folder. Before each RetroArch game, AcroBato copies what is
  missing there from its `bios/` folder (`packaging/ios/Bios.h`) and never replaces a file. Only inside LiveContainer, and
  only once RetroArch has been opened before (LiveContainer makes its data folder then).

New menu entries from upstream need the same question: does it start a program, or write a file only Linux reads?

## Next

The app, the Content Downloader and starting games are written; `.github/workflows/ios.yml` builds and tests them
(`scripts/build-ios.sh`, `scripts/test-ios-simulator.sh`). Then, on the phone: the test app, AcroBato's menus, installing PPSSPP,
starting a game. After that: touch controls, shared BIOS and saves, video previews. Risks and fixes: `ios-first-build.md`.

## Installing on the test phone

The `.ipa` is signed with an Apple ID while installing, using Sideloadly, AltStore or SideStore. With a free
Apple ID it must be refreshed every 7 days, and at most 3 sideloaded apps can be active. A paid developer
account makes that a year.
