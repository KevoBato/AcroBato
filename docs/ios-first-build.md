# First iPhone build: risks and fixes

Target: iPhone 11 (A13, 4 GB), iOS 26, inside LiveContainer. Checked 28 Dec 2026.
"Checked" = compiled, linked or read in source.

**Works on a real iPhone 11 (iOS 26), inside LiveContainer, 28 Dec 2026:** AcroBato opens, its menus work by touch, the
Content Downloader installs RetroArch without pasting a link, and tapping a game starts it in the emulator.

## Test runs so far (28 Dec 2026)
- iPhone 11 in LiveContainer: install and game start both work. AcroBato closes each time, because LiveContainer runs one app at a time.
- Test app on GitHub's simulated iPhone 11 (iOS 26.5): draws, sound, files and notch all fine.
- AcroBato, first run: opened its window, then closed while loading the theme, and couldn't read pictures. Causes: objects
  deleted through a base class without a virtual destructor (Apple's compiler makes that a crash; the grid and
  carousel had it too), and FreeImage never being started. Both fixed.
- The same source also ran on Linux with memory checking (clang, ASan + UBSan, 1600x828, OpenGL ES 3), using taps only:
  menus, game list, settings, scrolling, Content Downloader and Install. No memory errors. It showed menu rows
  2.6 mm high (now about 5 mm, full-screen menus) and two shaders that don't compile on OpenGL ES (fixed).

## Known good
- EmulationStation 200/200 files, SDL2 2.32.10 (186 files) and FreeImage 3.18 compile for iOS arm64.
- Trial link (lld, iOS 16.5 SDK) of those plus the bundled externals: the only missing symbols belong to
  FreeType, SDL_mixer, curl and VLC, which were left out. vcpkg has ports for the first three.
- ES handles a failed `popen()`; iOS blocks starting programs, and these return empty instead of crashing.
- Touch: SDL turns taps into mouse clicks and ES accepts those.
- LiveContainer attaches old-style (non-scene) app windows to its own scene, which SDL2 needs.
- A Ren'Py app (SDL2 + OpenGL ES) crash in LiveContainer was fixed (issue 272); a native game port runs on
  an iPhone 11 installed through LiveContainer (bep1s69/nfsmw-ios issue 10).

## Built in (what the first build already handles)
All of it is in `packaging/ios/AcroBatoIOS.mm` and the iOS half of `scripts/apply-es-ios.py`; the Linux build doesn't use it.

| Problem | What was done |
|---|---|
| ES draws to framebuffer 0, which doesn't exist on iOS (black screen) | It asks which one SDL made and uses that everywhere |
| Apps built with the iOS 27 SDK crash at launch with SDL2 | Built with Xcode 26 (`macos-26`, `macos-15`) |
| Screen size read before the phone has turned | Landscape only, waits for the turn, handles later changes |
| Blurry picture, menus under the notch | Full resolution, menus kept clear of the notch, touches converted to match |
| iOS kills apps that draw in the background | Drawing stops; the menu position is saved first |
| Failures leave no trace | `Documents/acrobato.log`: every start-up step, free memory, crash reason. The run before is `acrobato.old.log` |
| Paths change after updates and re-signing | Worked out at every start, never stored |
| Controllers were only set up for Batocera's own SDL | SDL's own controller list is used |
| ES never checked HTTPS certificates | Checked on iOS, with a bundled certificate list. **Linux still doesn't check: see below** |
| Quitting left a black app open | The app really closes |
| FreeImage, libcheevos and VLC don't build for iOS | Patched, trimmed and stubbed (no video previews yet) |
| 231 systems, many with no iPhone emulator | 98 kept, with iOS core names (`packaging/ios/make-systems.py`); theme 85 MB instead of 334 MB |
| Content Downloader runs Linux scripts | It finds each project's newest `.ipa` on GitHub. In LiveContainer 3.7+ the install starts when LiveContainer opens; the link is also copied as a backup. Otherwise it goes to SideStore or AltStore |

## Order of tests (each one isolates a cause)
1. **CI, simulator:** build, start, screenshot, save the log. No phone needed.
2. **CI, device:** same code as an unsigned `.ipa`, plus a tiny **probe** `.ipa` (SDL2 + GLES3: coloured screen, touch
   dot, writes a file, lists LiveContainer's folders, buttons to start a game and to install PPSSPP).
3. **Phone:** probe in LiveContainer, then AcroBato.

| Result | Likely cause | Next step | If that fails |
|---|---|---|---|
| Probe fails | LiveContainer or its setup | Update it, force sign, "reset symbol offset" | Install the probe through SideStore. Works there: report to LiveContainer, use AcroBato as its own app |
| Probe works, AcroBato closes at once | Paths or missing data; last log line says which | Fix that step | Start with one system and no theme, add back in halves |
| Black screen, log keeps going | Another framebuffer or GL error | Clear to a colour each frame, log `glGetError` | GLES2 renderer (`-DGLES2=ON`), then ANGLE (OpenGL on Metal) |
| Picture sideways, cropped or tiny | Size or rotation | Re-read drawable size on resize events | Fixed landscape size for iPhone 11 |
| Closes after a while | Memory (about 2 GB per app) | Lower ES's texture limit, trim theme | Lighter theme |
| Slow menus | Full resolution is 1792x828 | Draw at half size | Lighter theme |
| Works in simulator only | Signing, memory or LiveContainer | Compare the two logs | Test through SideStore |

## Five steps ahead
Each step only matters once the one before it works. "Plan B" is ready to do, not just an idea.

**1. AcroBato opens and shows its menus**
- Most likely trouble: black screen or closing at once. The log's last line names the step.
- Plan B: OpenGL ES 2 renderer, then ANGLE. For memory: lower ES's texture limit (`MaxVRAM`), then smaller theme pictures.

**2. Moving around by touch**
- Tried on Linux: taps, drag to scroll, BACK buttons, and the hints at the bottom (MENU, OPTIONS, BACK) all work by tap.
- If the bottom hints are hard to hit next to the home bar: move them up, or add a swipe from the edge for back.
- "Configure input" had no way out by touch: a tap now closes it.
- If a controller isn't seen in LiveContainer: turn its Bluetooth access on in iOS Settings; test the same app through SideStore to see whose fault it is.

**3. Installing emulators from the Content Downloader**
- LiveContainer older than 3.7 can't start the install by itself: paste the copied link.
- GitHub allows 60 lookups an hour per address. If people hit that: keep the last answer for an hour.
- Projects rename their files. If an entry breaks, only `emulators-ios.json` changes. Later: fetch that list from
  AcroBato's repository so a fix needs no new app.
- RetroArch comes from its nightly build server, not GitHub (it publishes no `.ipa` there). Big download: use Wi-Fi.

**4. Starting a game**
- **LiveContainer 3.8.0 or newer (or its nightly) is needed**: older ones lose the link when an app is started fresh (their issue 1339).
- LiveContainer asks before switching apps unless "switch app without asking" is on. Tell users once.
- RetroArch opens but no game: its log says which path or core it was given. Plan B is `retroarch://game/<file name>`
  after RetroArch has scanned the folder.
- PPSSPP rewrites paths it is given; read in its code, the result inside LiveContainer is the same path, so it should work. As a
  separate app it can't read AcroBato's games, and AcroBato says so.
- A game that needs a BIOS: RetroArch looks in its own `system` folder. AcroBato copies missing files there from its `bios/` before a RetroArch game (log: `bios:`).
- LiveContainer apps kept in its private folder and in its shared folder have different paths; both are searched.

**5. Coming back, saves and updates**
- Returning means opening AcroBato again; it reopens where it was. Plan: a Home Screen shortcut, and ask LiveContainer
  about a "previous app" link.
- Saves live in each emulator's folder, so deleting an app inside LiveContainer deletes them. Plan: one shared `saves/` folder.
- Free Apple IDs need a refresh every 7 days. SideStore does it on Wi-Fi; if it lapses nothing is lost.
- AcroBato updates: add AcroBato itself to the Content Downloader list once releases exist.
- iOS 27: LiveContainer supports it, but SDL2 needs a patch before we can build with that SDK (newtonia's scene patch, or SDL3).

## Found along the way (not only iPhone)
- **ES switches off HTTPS certificate checks for all its downloads, on Linux too** (`HttpReq.cpp`). Someone on the same network
  could swap a download. Fixed for iOS only; the Linux fix needs a certificate path that works on every distribution, so test it there first.
- Upstream ES keeps errors only and writes them late, so a crash can lose the lines that matter. iOS writes every line at once.
- ES uses fixed `/tmp` files (`/tmp/game.xml`, launch errors). Harmless on iPhone, but two copies on Linux would share them.

## Useful projects
- [PPSSPP](https://github.com/hrydgard/ppsspp): can send its game list to another app (`ppsspp://gameInfo?scheme=`).
- [MaskPad](https://github.com/chrissotraidis/maskpad): game port built on GitHub's free Macs; touch controls that move and
  resize, and stay clear of the notch. Its notes on finding the app's folder inside LiveContainer match ours.
- [nfsmw-ios](https://github.com/bep1s69/nfsmw-ios): button hints that can be tapped, controls that hide when a controller connects.
- [LiveContainer issue 1833](https://github.com/LiveContainer/LiveContainer/issues/1833) (open, 28 Dec 2026): asks for a proper way for
  add-ons to install an `.ipa`. It would replace our workaround, so follow it.

## Not tested on the phone yet
- PPSSPP and the other emulators (only RetroArch was reported).
- Controllers, long sessions and memory, coming back after a game, saves.
- JIT inside LiveContainer on iOS 26. RewindBox says LiveContainer is unsupported for its built-in emulators.
- iOS 27 on this phone: LiveContainer has special handling for it, so stay on iOS 26 while testing.

## Feedback from the phone, 28 Dec 2026 (one LiveContainer)
Works: touch, downloading themes, PSP games. Artwork search found nothing: fixed in the next build, not yet tried on the phone.
