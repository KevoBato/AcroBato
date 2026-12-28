#!/usr/bin/env python3
"""Source changes that let batocera-emulationstation compile for iOS (arm64, OpenGL ES 3).
Applied after 0001-relocatable-paths, apply-es-branding.py and apply-es-fixes.py. See docs/ios.md.

- LocaleES.h's include guard is _LOCALE_H_, which Apple's <locale.h> also defines, so the header
  came out empty. Renamed.
- VolumeControl: no-op on Apple (iOS apps can't set the system volume).
- system() doesn't exist on iOS: stubbed to fail, so helper commands report an error.
  popen()/fork() do compile but always fail there; ES already handles that. Starting games
  needs a real replacement (RetroArch in the same process) and is NOT done here.
- stat64 -> stat (already 64-bit on Apple), WEXITSTATUS on a temporary, two missing `typename`s,
  and Batocera's SDL_JoystickDevicePathById (Linux-only SDL patch).
Exact-text edits; fails loudly if upstream changed. Usage: apply-es-ios.py <es source dir>
"""
import sys
from pathlib import Path

root = Path(sys.argv[1])


def edit(rel, old, new, count=1):
    p = root / rel
    s = p.read_text()
    if new in s:
        return  # already applied
    if s.count(old) != count:
        sys.exit(f'{rel}: expected {count} match(es) of {old[:60]!r}, found {s.count(old)}')
    p.write_text(s.replace(old, new))
    print(f'edited {rel}')


(root / 'es-core/src/utils/IosCompat.h').write_text('''#pragma once
// AcroBato: stand-ins for calls that don't exist on iOS (see scripts/apply-es-ios.py)
#if defined(__APPLE__)
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
#include <stdlib.h>
#include <sys/wait.h>
#include <string>

// Apps can't start other programs: report failure
static inline int ios_no_system(const char*) { return -1; }
#define system(cmd) ios_no_system(cmd)

// Apple's macro takes the address of its argument, which fails for WEXITSTATUS(pclose(pipe))
#undef WEXITSTATUS
#define WEXITSTATUS(x) (((x) >> 8) & 0xff)

// Batocera's SDL has this for /dev/input paths; iOS has no such thing
static inline std::string SDL_JoystickDevicePathById(int) { return std::string(); }
#endif
#endif
''')

L = 'es-core/src/LocaleES.h'
edit(L, '#ifndef _LOCALE_H_\n#define _LOCALE_H_\n', '#ifndef ES_CORE_LOCALE_ES_H\n#define ES_CORE_LOCALE_ES_H\n')

for f, d in (('ImageGridComponent.h', 'ImageGridData'), ('TextListComponent.h', 'TextListData')):
    edit(f'es-core/src/components/{f}', f'\tusing IList<{d}, T>::Entry;', f'\tusing typename IList<{d}, T>::Entry;')

edit('es-core/src/VolumeControl.h', '    #error TODO: Not implemented for MacOS yet!!!\n',
     '    // AcroBato: no volume control on Apple platforms\n', 2)
edit('es-core/src/VolumeControl.cpp', '\t#error TODO: Not implemented for MacOS yet!!!\n',
     '\t// AcroBato: no volume control on Apple platforms\n', 5)

edit('es-core/src/utils/FileSystemUtil.cpp', '#include <mutex>\n#endif // _WIN32\n',
     '#include <mutex>\n#if defined(__APPLE__)\n#define stat64 stat\n#endif\n#endif // _WIN32\n')

# the stand-ins go right after each file's first include
for f in ('es-core/src/utils/Platform.cpp', 'es-app/src/ApiSystem.cpp', 'es-app/src/guis/GuiMenu.cpp',
          'es-core/src/InputManager.cpp'):
    p = root / f
    s = p.read_text()
    if 'utils/IosCompat.h' not in s:
        i = s.index('\n', s.index('#include ')) + 1
        p.write_text(s[:i] + '#include "utils/IosCompat.h"\n' + s[i:])
        print(f'edited {f}')
