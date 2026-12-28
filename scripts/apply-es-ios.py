#!/usr/bin/env python3
"""Source changes that let batocera-emulationstation compile for iOS (arm64, OpenGL ES 3).
Applied after 0001-relocatable-paths, apply-es-branding.py and apply-es-fixes.py. See docs/ios.md.

- LocaleES.h's include guard is _LOCALE_H_, which Apple's <locale.h> also defines, so the header
  came out empty. Renamed.
- VolumeControl: no-op on Apple (iOS apps can't set the system volume).
- system() doesn't exist on iOS: stubbed to fail, so helper commands report an error.
  popen()/fork() do compile but always fail there; ES already handles that.
- stat64 -> stat (already 64-bit on Apple), WEXITSTATUS on a temporary, two missing `typename`s,
  and Batocera's SDL_JoystickDevicePathById (Linux-only SDL patch).
- Missing virtual destructors, and new[] freed with delete.
- Everything in the second half is inside #if ACROBATO_IOS (set by the iOS build only) and calls
  packaging/ios/AcroBatoIOS.mm: folders and log, SDL's framebuffer, sharp picture, notch, touch
  positions, finger-sized menus, no drawing in the background, controller mapping, HTTPS checks, quitting, and
  starting games through links to other apps.
- At the end: menu entries that need Linux are answered another way or left out (list in docs/ios.md).
Exact-text edits; fails loudly if upstream changed. Usage: apply-es-ios.py <es source dir>
"""
import importlib.util
import re
import shutil
import sys
from pathlib import Path

root = Path(sys.argv[1])
ios = Path(__file__).resolve().parent.parent / 'packaging/ios'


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

# deleted through a base class without a virtual destructor: Apple's compiler makes that a crash
edit('es-core/src/anim/ThemeAnimation.h', '\tstd::string propertyName;\n\tint duration;\n',
     '\tvirtual ~ThemeAnimation() { }\n\n\tstd::string propertyName;\n\tint duration;\n')
edit('es-core/src/BindingManager.h', 'class IBindable\n{\npublic:\n', 'class IBindable\n{\npublic:\n\tvirtual ~IBindable() { }\n')
edit('es-app/src/FileFilterIndex.h', '\t~FileFilterIndex();', '\tvirtual ~FileFilterIndex();')
edit('es-core/src/utils/ZipFile.cpp', '\t\t\tdelete utf8buf;', '\t\t\tdelete[] utf8buf;')

# never set: menus and the game grid read a random value
edit('es-core/src/components/ComponentList.h', '\tComponentListFlags::UpdateType mUpdateType;',
     '\tComponentListFlags::UpdateType mUpdateType = ComponentListFlags::UPDATE_WHEN_SELECTED;')
edit('es-core/src/components/GridTileComponent.h', '\tbool mSelected;', '\tbool mSelected = false;')
# GLSL ES doesn't turn whole numbers into decimals
edit('resources/shaders/shadow.glsl', 'if (sampled.a > 0) {', 'if (sampled.a > 0.0) {')

# the stand-ins go right after each file's first include
for f in ('es-core/src/utils/Platform.cpp', 'es-app/src/ApiSystem.cpp', 'es-app/src/guis/GuiMenu.cpp',
          'es-core/src/InputManager.cpp'):
    p = root / f
    s = p.read_text()
    if 'utils/IosCompat.h' not in s:
        i = s.index('\n', s.index('#include ')) + 1
        p.write_text(s[:i] + '#include "utils/IosCompat.h"\n' + s[i:])
        print(f'edited {f}')


# ---- iPhone behaviour (ACROBATO_IOS) ----
def add(rel, anchor, code, after=True):
    """Put code in an #if ACROBATO_IOS block next to anchor (which must be there exactly once)."""
    block = f'#if ACROBATO_IOS\n{code}#endif\n'
    edit(rel, anchor, anchor + block if after else block + anchor)


def swap(rel, old, new):
    """Use new on iOS, old everywhere else. Whole lines."""
    edit(rel, old, f'#if ACROBATO_IOS\n{new}#else\n{old}#endif\n')


for f in ('AcroBatoIOS.h', 'AcroBatoIOS.mm'):
    shutil.copy(ios / f, root / 'es-core/src/utils' / f)
INC = '#include "utils/AcroBatoIOS.h"\n'

# build: libraries come from packaging/ios/deps.cmake
C = 'CMakeLists.txt'
p = root / C
s = p.read_text()
if 'ACROBATO_IOS' not in s:
    a = s.index('if(${GLSystem} MATCHES "Desktop OpenGL")\n    find_package(OpenGL REQUIRED)')
    e = 'find_package(RapidJSON REQUIRED)\n'
    b = s.index(e, a) + len(e)
    s = s[:a] + 'if(ACROBATO_IOS)\n    include(${ACROBATO_IOS}/deps.cmake)\nelse()\n' + s[a:b] + 'endif()\n' + s[b:]
    s, n = re.subn(r'\n            EGL\n            \$\{OPENGLES3_LIBRARIES\}', '\n            ${OPENGLES3_LIBRARIES}', s)
    assert n == 1, 'EGL link line changed upstream'
    p.write_text(s)
    print(f'edited {C}')
edit('es-core/CMakeLists.txt', 'if(${GLSystem} MATCHES "OpenGL ES 3.0")\n',
     'if(ACROBATO_IOS)\n\tLIST(APPEND CORE_SOURCES ${CMAKE_CURRENT_SOURCE_DIR}/src/utils/AcroBatoIOS.mm)\nendif()\n\n'
     'if(${GLSystem} MATCHES "OpenGL ES 3.0")\n')
# reading real CD drives: not on a phone, and doesn't compile there
p = root / 'external/libcheevos/CMakeLists.txt'
s = p.read_text()
if '-DHAVE_CDROM ' in s:
    s = s.replace('-DHAVE_CDROM ', '')
    # libchdr_cdrom.c stays: it reads CHD disc images, not drives
    s, n = re.subn(r'(?m)^[^\n]*/src/(cdrom/cdrom|vfs/vfs_implementation_cdrom)\.c\s*?\n', '', s)
    assert n == 2, 'cdrom lines changed upstream'
    # its own old zlib clashes with the one curl uses
    s, n = re.subn(r'(?m)^[^\n]*/src/libz/[a-z0-9-]+\.c\s*?\n', '', s)
    assert n == 14, 'zlib lines changed upstream'
    # its MD5 has the same function names as OpenSSL's, which curl uses
    a = 'add_definitions("-DRC_DISABLE_LUA")\n'
    assert s.count(a) == 1
    s = s.replace(a, a + 'if(ACROBATO_IOS)\n\tadd_definitions(-DMD5_Init=cheevos_MD5_Init -DMD5_Update=cheevos_MD5_Update '
                     '-DMD5_Final=cheevos_MD5_Final)\nendif()\n')
    p.write_text(s)
    print('edited external/libcheevos/CMakeLists.txt')
M = 'es-app/src/main.cpp'
edit(M, '#include "AudioManager.h"\n', '#include "AudioManager.h"\n#if ACROBATO_IOS\n' + INC + '#endif\n')
swap(M, """\tsignal(SIGFPE, signalHandler);
\tsignal(SIGILL, signalHandler);
\tsignal(SIGINT, signalHandler);
\tsignal(SIGSEGV, signalHandler);
""", "\t// no signal handlers: they would hide iOS's crash reports\n\tAcroBatoIOS::prepare();\n")
for anchor, text in (('\tif (!window.init(true, false))\n', 'opening the window'),
                     ('\tSystemScreenSaver screensaver(&window);\n', 'window open'),
                     ('\tconst char* errorMsg = NULL;\n', 'loading systems'),
                     ('\tViewController::get()->preload();\n', 'loading views'),
                     ('\tInputManager::getInstance()->init();\n\tSDL_StopTextInput();\n', 'controllers'),
                     ('\tthreadPool->wait();\n\tdelete threadPool;\n', 'theme loaded'),
                     ('\tint lastTime = SDL_GetTicks();\n\tint ps_time = SDL_GetTicks();\n', 'READY: menus running')):
    add(M, anchor, f'\tAcroBatoIOS::step("{text}");\n', after=False)
add(M, '\t\tif (window.isSleeping())\n', """\t\tif (AcroBatoIOS::inBackground())
\t\t{
\t\t\tViewController::saveState(); // iOS may close the app any time from here
\t\t\tLog::flush();
\t\t\tAcroBatoIOS::waitForForeground();
\t\t\tlastTime = SDL_GetTicks();
\t\t}
""", after=False)
edit(M, 'event.window.event == SDL_WINDOWEVENT_RESIZED && Settings::getInstance()->getBool("Windowed"))\n',
     'event.window.event == SDL_WINDOWEVENT_RESIZED && (ACROBATO_IOS || Settings::getInstance()->getBool("Windowed")))\n')
edit(M, 'bool verifyHomeFolderExists()\n', '#ifndef ACROBATO_IOS\n#define ACROBATO_IOS 0\n#endif\n\nbool verifyHomeFolderExists()\n')
swap(M, """\tLOG(LogInfo) << "EmulationStation cleanly shutting down.";

\tLog::flush();

\treturn 0;
""", """\tLog::flush();
\tAcroBatoIOS::step("quit");
\t_Exit(0); // SDL keeps an iOS app open (black) after main() returns
""")
swap(M, """\t\t\t\t_("NO GAMES FOUND YET. PUT YOUR GAMES IN THE FOLDER OF EACH SYSTEM IN:") + "\\n" + roms + "\\n\\n" +
\t\t\t\t_("EACH SYSTEM FOLDER HAS AN _info.txt FILE LISTING THE FILE TYPES AND BIOS FILES IT NEEDS. "
\t\t\t\t  "RESTART ACROBATO AFTER ADDING GAMES."), _("OK"), nullptr));
""", """\t\t\t\t_("NO GAMES FOUND YET. IN THE FILES APP, OPEN ACROBATO'S FOLDER AND PUT YOUR GAMES IN roms, IN THE FOLDER OF EACH SYSTEM.") + "\\n\\n" +
\t\t\t\t_("RESTART ACROBATO AFTER ADDING GAMES."), _("OK"), nullptr));
""")

R = 'es-core/src/renderers/Renderer.cpp'
edit(R, '#include "ImageIO.h"\n', '#include "ImageIO.h"\n#if ACROBATO_IOS\n' + INC + """#endif
""")
add(R, '\t\tif (Settings::getInstance()->getBool("Windowed"))\n\t\t{\n\t\t\twindowFlags |= SDL_WINDOW_RESIZABLE;\n',
    '\t\twindowFlags |= SDL_WINDOW_ALLOW_HIGHDPI;\n', after=False)
add(R, '\t\tcreateContext();\n\t\tsetIcon();\n', """\t\t{
\t\t\tauto phone = AcroBatoIOS::screen(sdlWindow, true);
\t\t\twindowWidth = phone.width;
\t\t\twindowHeight = screenHeight = phone.height;
\t\t\tscreenOffsetX = phone.left;
\t\t\tscreenWidth = phone.width - phone.left - phone.right;
\t\t}
""", after=False)
add(R, '\tbool onScreenSizeChanged(int width, int height)\n\t{\n', """\t\tauto phone = AcroBatoIOS::screen(sdlWindow, false); // pixels; the event has points
\t\twidth = phone.width;
\t\theight = phone.height;
""")
edit(R, '\t\tscreenOffsetY = Settings::getInstance()->getInt("ScreenOffsetY");\n',
     '\t\tscreenOffsetY = Settings::getInstance()->getInt("ScreenOffsetY");\n#if ACROBATO_IOS\n'
     '\t\tscreenOffsetX = phone.left;\n\t\tscreenWidth = width - phone.left - phone.right;\n#endif\n')

# phones: menus fill the screen, rows big enough for a finger (UI settings still override)
edit(R, '\t\t//return true;\n\t\treturn isSmallScreen();\n',
     '#if ACROBATO_IOS\n\t\tif (AcroBatoIOS::phone())\n\t\t\treturn true;\n#endif\n\t\treturn isSmallScreen();\n')
for setting, size in (('MenuFontScale', '2.0f'), ('FontScale', '1.25f')):
    head = (f'\t\tauto scale = Settings::getInstance()->getString("{setting}");\n\t\tif (!scale.empty())\n\t\t{{\n'
            '\t\t\tauto val = Utils::String::toFloat(scale);\n\t\t\tif (val > 0 && val < 4)\n\t\t\t\treturn val;\n\t\t}\n')
    edit(R, head, head + f'#if ACROBATO_IOS\n\t\tif (AcroBatoIOS::phone())\n\t\t\treturn {size};\n#endif\n')

# "configure input" waits for a button: without a controller a tap closes it
D = 'es-core/src/guis/GuiDetectDevice.cpp'
edit(D, '\tPowerSaver::pause();\n', '\tPowerSaver::pause();\n#if ACROBATO_IOS\n\tif (config->getDeviceId() == DEVICE_MOUSE)\n\t{\n'
     '\t\tif (input.value != 0)\n\t\t{\n\t\t\tPowerSaver::resume();\n\t\t\tdelete this;\n\t\t}\n\t\treturn true;\n\t}\n#endif\n')
edit(D, '_("PRESS ESC OR A HOTKEY TO CANCEL.")', 'ACROBATO_IOS ? std::string("TAP ANYWHERE TO CANCEL") : std::string(_("PRESS ESC OR A HOTKEY TO CANCEL."))')
edit(D, '#include "guis/GuiDetectDevice.h"\n', '#include "guis/GuiDetectDevice.h"\n#ifndef ACROBATO_IOS\n#define ACROBATO_IOS 0\n#endif\n')

# SDL draws to its own framebuffer on iOS; number 0 doesn't exist there
G = 'es-core/src/renderers/Renderer_GLES30.cpp'
p = root / G
s = p.read_text()
if 'acrobatoScreenFbo' not in s:
    s, n = re.subn(r'glBindFramebuffer\((GL_\w+), 0\)', r'glBindFramebuffer(\1, acrobatoScreenFbo)', s)
    assert n == 6, f'{n} uses of framebuffer 0, expected 6'
    s = s.replace('const GLenum discardedAttachments[] = { GL_DEPTH, GL_STENCIL };',
                  'const GLenum discardedAttachments[] = { (GLenum)(acrobatoScreenFbo ? GL_DEPTH_ATTACHMENT : GL_DEPTH), '
                  '(GLenum)(acrobatoScreenFbo ? GL_STENCIL_ATTACHMENT : GL_STENCIL) };')
    a = '#if defined(USE_OPENGLES_30)\n\t\tint contextMajor = 0;\n'
    assert s.count(a) == 1
    s = s.replace(a, '#if ACROBATO_IOS\n\t\t{\n\t\t\tGLint fbo = 0;\n\t\t\tglGetIntegerv(GL_FRAMEBUFFER_BINDING, &fbo);\n'
                     '\t\t\tacrobatoScreenFbo = (GLuint)fbo;\n\t\t}\n#endif\n\n' + a)
    i = s.index('\n', s.rindex('#include ', 0, s.index('namespace Renderer'))) + 1
    s = s[:i] + '\n// AcroBato: the screen\'s framebuffer. 0 except on iOS (see createContext)\nstatic GLuint acrobatoScreenFbo = 0;\n' + s[i:]
    p.write_text(s)
    print(f'edited {G}')

I = 'es-core/src/InputManager.cpp'
edit(I, '#if !BATOCERA\n\t\t\tstd::string mappingString;', '#if !BATOCERA || ACROBATO_IOS\n\t\t\tstd::string mappingString;')
edit(I, '#include "utils/IosCompat.h"\n', '#include "utils/IosCompat.h"\n#if ACROBATO_IOS\n' + INC + '#endif\n')
add(I, '\t\tif (!getGunManager()->isReplacingMouse())\n\t\t\tif (!window->processMouseButton(',
    '\t\t{ int x = ev.button.x, y = ev.button.y; AcroBatoIOS::toPixels(x, y);\n'
    '\t\t\tif (!window->processMouseButton(ev.button.button, ev.type == SDL_MOUSEBUTTONDOWN, x, y))\n'
    '\t\t\t\twindow->input(getInputConfigByDevice(DEVICE_MOUSE), Input(DEVICE_MOUSE, TYPE_BUTTON, ev.button.button, ev.type == SDL_MOUSEBUTTONDOWN, false)); }\n'
    '\t\treturn true;\n', after=False)
add(I, '\tcase SDL_MOUSEMOTION:\n',
    '\t\t{ int x = ev.motion.x, y = ev.motion.y; AcroBatoIOS::toPixels(x, y);\n'
    '\t\twindow->processMouseMove(x, y, ev.motion.which == SDL_TOUCH_MOUSEID); }\n\t\treturn true;\n')

# downloads: check the server's certificate (upstream turns that off)
H = 'es-core/src/HttpReq.cpp'
edit(H, '#include "HttpReq.h"\n', '#include "HttpReq.h"\n#if ACROBATO_IOS\n' + INC + '#endif\n')
swap(H, '\tcurl_easy_setopt(mHandle, CURLOPT_SSL_VERIFYPEER, 0L);\n',
     '\tcurl_easy_setopt(mHandle, CURLOPT_CAINFO, AcroBatoIOS::certificates().c_str());\n')

# the log is written by another thread: on iOS write every line at once, so a crash loses nothing
edit('es-core/src/Log.cpp', '            if (++mBatchCount % kFsyncEveryNBatches == 0)\n',
     '            if (++mBatchCount % kFsyncEveryNBatches == 0 || ACROBATO_IOS)\n')
edit('es-core/src/Log.cpp', 'LogLevel Log::mReportingLevel', '#ifndef ACROBATO_IOS\n#define ACROBATO_IOS 0\n#endif\n\nLogLevel Log::mReportingLevel')
swap('es-core/src/Log.cpp', '        else if (level.empty())          lvl = LogError;\n',
     '        else if (level.empty())          lvl = LogInfo;\n')

# start games in another app (LiveContainer closes this one, so save first)
F = 'es-app/src/FileData.cpp'
edit(F, '#include "watchers/WatchersManager.h"\n', '#include "watchers/WatchersManager.h"\n#if ACROBATO_IOS\n' + INC +
     '#include "views/ViewController.h"\n#endif\n')
add(F, '\tstd::string command = getlaunchCommand(options);\n\tif (command.empty())\n\t\treturn false;\n\n\tAudioManager::getInstance()->deinit();\n',
    """\t{
\t\tint played = gameToUpdate->getMetadata().getInt(MetaDataId::PlayCount) + 1;
\t\tgameToUpdate->setMetadata(MetaDataId::PlayCount, std::to_string(played));
\t\tgameToUpdate->setMetadata(MetaDataId::LastPlayed, Utils::Time::DateTime(Utils::Time::now()));
\t\tsaveToGamelistRecovery(gameToUpdate);
\t\tViewController::saveState();
\t\tLog::flush();
\t\tstd::string error;
\t\tif (!AcroBatoIOS::launchGame(system->getName(), getEmulator(), getCore(), getPath(), error))
\t\t{
\t\t\twindow->pushGui(new GuiMsgBox(window, error, _("OK"), nullptr, GuiMsgBoxIcon::ICON_ERROR));
\t\t\treturn false;
\t\t}
\t\treturn true;
\t}
""", after=False)

# artwork: Linux runs the acrobato-scrape program, iOS apps can't run programs (packaging/ios/Scrape.h does its work)
spec = importlib.util.spec_from_file_location('scrape', ios.parent / 'scraper/acrobato_scrape.py')
scrape = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scrape)
(root / 'es-app/src/scrapers/ScrapeSystems.h').write_text(
    '// Made by scripts/apply-es-ios.py from packaging/scraper/acrobato_scrape.py\n#pragma once\n#include <map>\n'
    '#include <string>\n#include <vector>\nstatic const std::map<std::string, std::vector<std::string>> SYSTEMS = {\n'
    + ''.join('\t{ "%s", { %s } },\n' % (k, ', '.join(f'"{f}"' for f in v[0])) for k, v in scrape.SYSTEMS.items() if v[0])
    + '};\n')
shutil.copy(ios / 'Scrape.h', root / 'es-app/src/scrapers/Scrape.h')
F = 'es-app/src/scrapers/ExternalScraper.cpp'
edit(F, '#include <cstdio>\n', '#include <cstdio>\n#if ACROBATO_IOS\n' + INC + '#include "Paths.h"\n#include "scrapers/Scrape.h"\n#endif\n')
edit(F, '\tstd::string cmd = "acrobato-scrape "', """#if ACROBATO_IOS
\tstd::string cache = Paths::getUserEmulationStationPath() + "/scrapers", source = mSource;
\tUtils::FileSystem::createDirectory(cache);
\tstd::string system = params.system->getName(), file = params.game->getPath();
\tbool manual = params.isManualScrape;
\trequests.push(std::unique_ptr<ScraperRequest>(new ExternalScraperRequest(results, Scraper::getScraperName(this),
\t\t[=] { return Scrape::run(source, system, file, name, manual, cache, AcroBatoIOS::fetch); })));
#else
\tstd::string cmd = "acrobato-scrape \"""")
edit(F, 'ExternalScraperRequest(results, scraperName, cmd)));\n', 'ExternalScraperRequest(results, scraperName, cmd)));\n#endif\n')
edit(F, '\nstatic std::string str(const Value& o', """
#if ACROBATO_IOS
ExternalScraperRequest::ExternalScraperRequest(std::vector<ScraperSearchResult>& resultsWrite, const std::string& scraperName, std::function<std::string()> work)
\t: ScraperRequest(resultsWrite), mScraperName(scraperName), mDone(false)
{
\tmThread = std::thread([this, work] { mOutput = work(); mDone = true; });
}
#endif

static std::string str(const Value& o""")
edit(F, '\t\treturn; // no results; never throw (an uncaught exception closes ES)\n', """#if ACROBATO_IOS
\t\tsetError(err); // shown to the user
#endif
\t\treturn; // no results; never throw (an uncaught exception closes ES)
""")
edit('es-app/src/scrapers/ExternalScraper.h', '\t~ExternalScraperRequest();\n', """#if ACROBATO_IOS
\tExternalScraperRequest(std::vector<ScraperSearchResult>& resultsWrite, const std::string& scraperName, std::function<std::string()> work);
#endif
\t~ExternalScraperRequest();
""")
edit('es-app/src/scrapers/ExternalScraper.h', '#include <atomic>\n', '#include <atomic>\n#include <functional>\n')
F = 'es-app/src/scrapers/Scraper.cpp'
edit(F, '\t{ "LaunchBox", new', '#if !ACROBATO_IOS // needs a 110 MB database\n\t{ "LaunchBox", new')
edit(F, '\t{ "libretro", new', '#endif\n\t{ "libretro", new')

# Content Downloader: the iPhone list, and links instead of Linux packages
A = 'es-app/src/ApiSystem.cpp'
edit(A, '#include "ApiSystem.h"\n', '#include "ApiSystem.h"\n#if ACROBATO_IOS\n' + INC + '#endif\n')
add(A, '\tcase ApiSystem::BATOCERASTORE:\n', '\t\treturn true;\n')
add(A, '\tauto res = executeEnumerationScript("batocera-store list");\n', """\tfor (auto& app : AcroBatoIOS::apps())
\t{
\t\tPacmanPackage package;
\t\tpackage.name = app.id;
\t\tpackage.repository = "acrobato";
\t\tpackage.group = app.group;
\t\tpackage.description = app.name + ": " + app.description;
\t\tpackage.url = app.url;
\t\tpackage.status = app.installed ? "installed" : "";
\t\tpackages.push_back(package);
\t}
\treturn packages;
""", after=False)
add(A, '\treturn executeScript("batocera-store install \\"" + name + "\\"", func);\n', """\tstd::string message;
\tbool ready = AcroBatoIOS::installApp(name, message);
\treturn { message, ready ? 0 : 1 };
""", after=False)
add(A, '\treturn executeScript("batocera-store remove \\"" + name + "\\"", func);\n',
    '\treturn { "REMOVE IT IN LIVECONTAINER OR ON THE HOME SCREEN", 1 };\n', after=False)
swap('es-app/src/ContentInstaller.cpp',
     '\t\t\t\tmWindow->displayNotificationMessage(ICONINDEX + data.second + " : " + _("PACKAGE INSTALLED SUCCESSFULLY"));\n',
     '\t\t\t\tmWindow->displayNotificationMessage(ICONINDEX + updateStatus.first);\n')


# ---- things that need Linux: answer them the iPhone way, or leave out menu entries that do nothing ----
def cut(rel, first, until):
    """Leave out everything from the text first up to (not including) the text until."""
    p = root / rel
    s = p.read_text()
    mark = '#if !ACROBATO_IOS\n' + first
    if mark in s:
        return
    if s.count(first) != 1 or s.count(until, s.index(first)) < 1:
        sys.exit(f'{rel}: could not leave out {first[:60]!r}')
    a = s.index(first)
    b = s.index(until, a)
    part = s[a:b]
    assert len(re.findall(r'(?m)^#if', part)) == len(re.findall(r'(?m)^#endif', part)), f'{rel}: uneven #if in {first[:60]!r}'
    p.write_text(s[:a] + '#if !ACROBATO_IOS\n' + part + '#endif\n' + s[b:])
    print(f'edited {rel}')


# Settings for the emulators: on Linux AcroBato writes them into the emulator's own files. Emulators are
# separate apps here, so those would do nothing. The website key for RetroAchievements pages isn't there either.
add(A, 'bool ApiSystem::isScriptingSupported(ScriptId script)\n{\n',
    '\tif (script == SHADERS || script == VIDEOFILTERS || script == DECORATIONS || script == RETROACHIVEMENTS)\n\t\treturn false;\n')
# Apple counts blocks in f_frsize; f_bsize is up to 256 times bigger
edit(A, 'fiData.f_bfree * fiData.f_bsize)', '(unsigned long long)fiData.f_bfree * fiData.f_frsize)')
edit(A, '(unsigned long long) (fiData.f_bsize)', '(unsigned long long) (fiData.f_frsize)', 2)

P = 'es-core/src/utils/Platform.cpp'
edit(P, 'ifName.find("eth") != std::string::npos', 'ifName.find("eth") != std::string::npos || ifName.find("pdp_ip") != std::string::npos /* iPhone: mobile data */', 2)
edit(P, '#include "utils/IosCompat.h"\n', '#include "utils/IosCompat.h"\n#include <SDL_power.h>\n')
add(P, '\t\t\tstatic std::string batteryStatusPath;\n', """\t\t\tint percent = -1;
\t\t\tauto power = SDL_GetPowerInfo(nullptr, &percent);
\t\t\tret.hasBattery = percent >= 0;
\t\t\tret.isCharging = power == SDL_POWERSTATE_CHARGING || power == SDL_POWERSTATE_CHARGED;
\t\t\tret.level = percent < 0 ? 0 : percent;
\t\t\treturn ret;
""", after=False)

# savestates: each emulator app keeps its own, AcroBato can't see or start them
add('es-app/src/SaveStateRepository.cpp', 'bool SaveStateRepository::isEnabled(FileData* game)\n{\n', '\treturn false;\n')

U = 'es-app/src/guis/GuiMenu.cpp'
cut(U, '\t// Custom config for systems\n\ts->addGroup(_("SAVESTATES"));\n', '\ts->addGroup(_("SYSTEM SETTINGS"));\n')
cut(U, '#if !WIN32\n\n\tstd::string curLayout = ', '\t// Timezone\n')
cut(U, '#ifdef BATOCERA\n\ts->addGroup(_("HARDWARE"));\n', '\t// Developer options\n\tif (isFullUI)\n')
cut(U, '#ifndef WIN32\n\t// Set as boot game\n', '\n\tmWindow->pushGui(systemConfiguration);\n')
cut(U, '#ifdef BATOCERA\n\t// overscan\n', '\n\ts->addGroup(_("TOOLS"));\n')
cut(U, '\t// WEB ACCESS\n', '\t// log level\n')
cut(U, '\tif (ApiSystem::getInstance()->isScriptingSupported(ApiSystem::GAMESETTINGS))\n\t{\n\t\tauto retroarchRgui', '\tauto invertJoy = ')
cut(U, '  s->addSwitch(_("RIGHT ANALOG STICK CHANGES VOLUME"),\n', '//#if !defined(WIN32)\n')
cut(U, '#if defined(BATOCERA)\n\t// PS3 controller enable\n', '\n#if defined(WIN32)\n')
cut(U, '\ts->addEntry(_("FIND ALL GAMES WITH NETPLAY/ACHIEVEMENTS"), false,', '\ts->addEntry(_("CLEAR CACHES")')
K = 'es-app/src/guis/GuiControllersSettings.cpp'
cut(K, '#ifdef BATOCERA\n\taddGroup(_("BEHAVIOR"));\n', '#ifdef BATOCERA\n\t// controller LEDs\n')
cut(K, '\taddGroup(controllers_group_label);\n', '}\n\nvoid GuiControllersSettings::openControllersHotkeys()\n')
cut(K, '\taddSwitch(_("SHOW GUN NOTIFICATIONS")', '\n#if !ACROBATO_IOS\n#ifdef BATOCERA\n\taddGroup(_("BEHAVIOR"));\n')
cut('es-app/src/guis/GuiSystemInformation.cpp', '\taddWithLabel(_("SYSTEM DISK USAGE")', '\tstd::vector<std::string> infos = ')

# no video player on iPhone yet
N = 'es-app/src/guis/GuiGeneralScreensaverOptions.cpp'
swap(N, '\t\tctlBehavior->addRange({ "dim", "black", "random video", "slideshow" }, ssBehavior);\n',
     '\t\tctlBehavior->addRange({ "dim", "black", "slideshow" }, ssBehavior);\n')
cut('es-app/src/guis/GuiGameOptions.cpp', '\t\tif (hasVideo)\n\t\t{\n\t\t\tmMenu.addEntry(_("VIEW FULLSCREEN VIDEO")', '\t\tif (hasAlternateMedias)\n')

# SDL keeps the phone awake. Let it lock itself again once AcroBato's screensaver has started
Z = 'es-app/src/SystemScreenSaver.cpp'
add(Z, '\tif (mState == STATE_INACTIVE)\n\t\tScripting::fireEvent("screensaver-start", screensaver_behavior);\n\n\tstopScreenSaver();\n',
    '\tSDL_EnableScreenSaver();\n')
add(Z, 'void SystemScreenSaver::stopScreenSaver()\n{\n', '\tSDL_DisableScreenSaver();\n')

# Languages: Linux uses gettext, which isn't on iOS. The code for Windows reads the .po files itself: use that
# (build-ios.sh copies them). Texts are looked up from several threads, so take turns.
for f, count in (('es-core/src/LocaleES.h', 1), ('es-core/src/LocaleES.cpp', 1)):
    edit(f, '#if !defined(WIN32)\n', '#if !defined(WIN32) && !ACROBATO_IOS\n', count)
edit('es-core/src/LocaleES.h', '#define _U(x) Utils::String::convertFromWideString(L ## x)\n\nstruct PluralRule',
     '#if ACROBATO_IOS\n#define _U(x) x\n#else\n#define _U(x) Utils::String::convertFromWideString(L ## x)\n#endif\n\nstruct PluralRule')
edit('es-core/src/LocaleES.h', '};\n\n#define _U(x) Utils::String::convertFromWideString(L ## x)\n\n#define _(x)', '};\n\n#define _(x)')
F = 'es-core/src/LocaleES.cpp'
edit(F, 'std::map<std::string, std::string> EsLocale::mItems;\n', '#if ACROBATO_IOS\n#include <mutex>\n#include <vector>\n'
     'static std::recursive_mutex& turn() { static std::recursive_mutex m; return m; }\n'
     '#define TAKE_TURN std::lock_guard<std::recursive_mutex> turnLock(turn());\n#else\n#define TAKE_TURN\n#endif\n\n'
     'std::map<std::string, std::string> EsLocale::mItems;\n')
edit(F, 'std::ifstream file(xmlpath);', 'std::ifstream po(xmlpath);')
edit(F, 'std::getline(file, line)', 'std::getline(po, line)', 4)
cut(M, '\tif (Utils::FileSystem::exists("./locale/lang")) // for local builds\n', '#endif\n\n\tsetlocale(LC_TIME, "");\n')
for f in ('getText(const std::string& text)', 'getTextWithContext(const std::string& context, const std::string& text)',
          'nGetText(const std::string msgid, const std::string msgid_plural, int n)'):
    edit(F, f'const std::string EsLocale::{f}\n{{\n', f'const std::string EsLocale::{f}\n{{\n\tTAKE_TURN\n')
