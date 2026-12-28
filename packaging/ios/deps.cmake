# Libraries for the iPhone build. Used by EmulationStation's CMakeLists.txt (scripts/apply-es-ios.py)
# and by probe/. SDL2, FreeType, curl, RapidJSON, zlib: vcpkg. SDL_mixer and FreeImage: built here,
# because vcpkg's SDL_mixer has no MP3 and vcpkg dropped FreeImage.
include(FetchContent)
enable_language(OBJCXX)
add_compile_options($<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>)
# FREEIMAGE_LIB: ES must start a static FreeImage itself, else it can't read any picture
add_compile_definitions(ACROBATO_IOS=1 GLES_SILENCE_DEPRECATION FREEIMAGE_LIB)
set(BUILD_SHARED_LIBS OFF)
set(ACROBATO_INC "${VCPKG_INSTALLED_DIR}/${VCPKG_TARGET_TRIPLET}/include")

find_package(SDL2 CONFIG REQUIRED)
set(SDL2_INCLUDE_DIR "${ACROBATO_INC}/SDL2")
set(SDL2_LIBRARY SDL2::SDL2main SDL2::SDL2-static "-framework UIKit" "-framework Foundation")
set(OPENGLES3_INCLUDE_DIR "${CMAKE_CURRENT_LIST_DIR}/gles")
set(OPENGLES3_LIBRARIES "-framework OpenGLES" "-framework QuartzCore")
if(ACROBATO_PROBE)
    return()
endif()

find_package(ZLIB REQUIRED)
find_package(freetype CONFIG REQUIRED)
find_package(CURL CONFIG REQUIRED)
set(FREETYPE_INCLUDE_DIRS "${ACROBATO_INC}/freetype2")
set(FREETYPE_LIBRARIES freetype)
set(CURL_INCLUDE_DIR "${ACROBATO_INC}")
set(CURL_LIBRARIES CURL::libcurl)
set(RAPIDJSON_INCLUDE_DIRS "${ACROBATO_INC}")
set(VLC_INCLUDE_DIR "${CMAKE_CURRENT_LIST_DIR}/vlc-stub")
set(VLC_LIBRARIES "")

# ---- SDL_mixer: OGG, MP3 and WAV with its built-in decoders (its FLAC one clashes with libcheevos')
foreach(off FLAC DEPS_SHARED VENDORED SAMPLES INSTALL CMD MOD MIDI OPUS WAVPACK)
    set(SDL2MIXER_${off} OFF CACHE BOOL "" FORCE)
endforeach()
FetchContent_Declare(sdl_mixer
    URL https://github.com/libsdl-org/SDL_mixer/releases/download/release-2.8.2/SDL2_mixer-2.8.2.tar.gz
    URL_HASH SHA256=938dff531d00ace2296557a6599abe6f34599e2f34f0a4a08a397e2ccac8b8f7)
FetchContent_MakeAvailable(sdl_mixer)
set(SDLMIXER_INCLUDE_DIR "${sdl_mixer_SOURCE_DIR}/include")
set(SDLMIXER_LIBRARY SDL2_mixer::SDL2_mixer-static)

# ---- FreeImage 3.18. Its own zlib is left out: curl's is used, two copies clash.
FetchContent_Declare(freeimage
    URL https://downloads.sourceforge.net/project/freeimage/Source%20Distribution/3.18.0/FreeImage3180.zip
    URL_HASH SHA256=f41379682f9ada94ea7b34fe86bf9ee00935a3147be41b6569c9605a53e438fd)
FetchContent_MakeAvailable(freeimage)
set(FI "${freeimage_SOURCE_DIR}")
file(READ "${FI}/Source/LibPNG/pngpriv.h" text)
string(REPLACE "<fp.h>" "<math.h>" text "${text}") # a header from Mac OS 9
file(WRITE "${CMAKE_BINARY_DIR}/pngpriv.h" "${text}")
configure_file("${CMAKE_BINARY_DIR}/pngpriv.h" "${FI}/Source/LibPNG/pngpriv.h" COPYONLY)
file(STRINGS "${FI}/Makefile.srcs" srcs REGEX "^SRCS = ")
file(STRINGS "${FI}/Makefile.srcs" incs REGEX "^INCLUDE = ")
string(REGEX MATCHALL "[^ ]+\\.(cpp|cxx|cc|c)" srcs "${srcs}")
string(REGEX MATCHALL "-I[^ ]+" incs "${incs}")
list(FILTER srcs EXCLUDE REGEX "/ZLib/|b44ExpLogTable")
list(TRANSFORM srcs PREPEND "${FI}/")
list(REMOVE_DUPLICATES srcs)
list(TRANSFORM incs REPLACE "^-I" "${FI}/")
add_library(freeimage_ios STATIC ${srcs})
target_include_directories(freeimage_ios PRIVATE ${incs})
target_link_libraries(freeimage_ios PUBLIC ZLIB::ZLIB)
target_compile_definitions(freeimage_ios PRIVATE PNG_ARM_NEON_OPT=0 HAVE_UNISTD_H=1 OPJ_STATIC NO_LCMS
    DISABLE_PERF_MEASUREMENT __ANSI__)
target_compile_options(freeimage_ios PRIVATE -w "$<$<COMPILE_LANGUAGE:C>:SHELL:-include ${CMAKE_CURRENT_LIST_DIR}/freeimage-fix.h>")
set_target_properties(freeimage_ios PROPERTIES C_STANDARD 99 CXX_STANDARD 14 CXX_STANDARD_REQUIRED ON)
set(FreeImage_INCLUDE_DIRS "${FI}/Source")
set(FreeImage_LIBRARIES freeimage_ios ZLIB::ZLIB) # zlib also for libcheevos
