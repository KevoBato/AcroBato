# First iPhone build: risks and fixes

Target: iPhone 11 (A13, 4 GB), iOS 26, inside LiveContainer. Checked 28 Dec 2026.
"Checked" = compiled, linked or read in source. Nothing has run on a phone yet.

## Known good
- EmulationStation 200/200 files, SDL2 2.32.10 (186 files) and FreeImage 3.18 compile for iOS arm64.
- Trial link (lld, iOS 16.5 SDK) of those plus the bundled externals: the only missing symbols belong to
  FreeType, SDL_mixer, curl and VLC, which were left out. vcpkg has ports for the first three.
- ES handles a failed `popen()`; iOS blocks starting programs, and these return empty instead of crashing.
- Touch: SDL turns taps into mouse clicks and ES accepts those.
- LiveContainer attaches old-style (non-scene) app windows to its own scene, which SDL2 needs.
- A Ren'Py app (SDL2 + OpenGL ES) crash in LiveContainer was fixed (issue 272); a native game port runs on
  an iPhone 11 installed through LiveContainer (bep1s69/nfsmw-ios issue 10).

## Fix before the first build
| Problem | Fix |
|---|---|
| ES binds framebuffer 0; on iOS SDL draws to its own one, so the screen stays black | Read `GL_FRAMEBUFFER_BINDING` right after creating the context; use it wherever the GLES30 renderer binds 0 (`swapBuffers()` does so every frame). There, `glInvalidateFramebuffer` must then name `GL_DEPTH_ATTACHMENT` / `GL_STENCIL_ATTACHMENT`. Anti-aliasing off |
| Apps built with the iOS 27 SDK crash at launch without scenes, which SDL2 lacks | Build with Xcode 26.x on the `macos-26` runner. Later: port newtonia's SDL2 scene patch or move to SDL3 |
| FreeImage is not in vcpkg; 20 files fail | `PNG_ARM_NEON_OPT=0`, `<fp.h>` to `<math.h>` in pngpriv.h, include `<unistd.h>`, declare `_byteswap_ulong`; leave out `b44ExpLogTable.cpp` (has its own `main`) |
| libcheevos `HAVE_CDROM` does not compile | Drop it and the two cdrom files on iOS |
| ES needs `ES_USERDATA` / `ES_SHARE` and a writable folder, else it exits at once | Set both at the top of `main()`: Documents and the app bundle. Work them out on every start |
| Window size read before rotation (414x896 instead of 896x414) | Landscape only in Info.plist, `SDL_HINT_ORIENTATIONS`, re-read the size after creating the window. In LiveContainer also set the per-app orientation lock |
| Drawing in the background makes iOS kill the app | Stop drawing on `SDL_APP_WILLENTERBACKGROUND` (event filter), resume on `DIDENTERFOREGROUND` |
| VLC | Stub the video player; later MobileVLCKit or AVPlayer |
| The full theme adds roughly 250 MB | Trim it (`prune-theme.py`) |
| Failures are invisible | Log each startup step to `Documents/acrobato.log`; ES's signal handler hides crash reports, so disable it on iOS |

## Order of tests (each one isolates a cause)
1. **CI, simulator:** build, start, screenshot, save the log. No phone needed.
2. **CI, device:** same code as an unsigned `.ipa`, plus a tiny **probe** `.ipa` (SDL2 + GLES3: coloured screen, touch
   dot, writes a file, lists LiveContainer's folders, buttons for the launch and install links).
3. **Phone:** probe in LiveContainer, then AcroBato.

| Result | Likely cause | Next step | If that fails |
|---|---|---|---|
| Probe fails | LiveContainer or its setup | Update it, force sign, "reset symbol offset" | Install the probe through SideStore. Works there: report to LiveContainer, use AcroBato as its own app |
| Probe works, AcroBato closes at once | Paths or missing data; last log line says which | Fix that step | Start with one system and no theme, add back in halves |
| Black screen, log keeps going | Another framebuffer or GL error | Clear to a colour each frame, log `glGetError` | GLES2 renderer (`-DGLES2=ON`), then ANGLE (OpenGL on Metal) |
| Picture sideways, cropped or tiny | Size or rotation | Re-read drawable size on resize events | Fixed landscape size for iPhone 11 |
| Closes after a while | Memory (about 2 GB per app) | Lower ES's texture limit, trim theme | Lighter theme |
| Blurry | Drawn at 896x414 | Allow high DPI, scale touch positions | Keep it; cosmetic |
| Works in simulator only | Signing, memory or LiveContainer | Compare the two logs | Test through SideStore |

## Unknown until tested on the phone
- RetroArch and PPSSPP inside LiveContainer, and whether `open-url` starts a game in them.
  Old issues (13, 14: PPSSPP and Provenance black screens) are closed as fixed.
- Emulators reading games from AcroBato's folder by full path.
- JIT inside LiveContainer on iOS 26. RewindBox says LiveContainer is unsupported for its built-in emulators.
- Controllers inside LiveContainer.
- Whether LiveContainer's developers would accept "remember the install link and restart".
- iOS 27 on this phone: LiveContainer has special handling for it, so stay on iOS 26 while testing.
