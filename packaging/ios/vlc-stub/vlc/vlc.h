// AcroBato on iPhone has no video previews yet: just enough of libVLC's names for ES to compile.
// libvlc_new() returns null and ES then never starts a video (its own checks).
#pragma once
#include <cstdint>
struct libvlc_instance_t; struct libvlc_media_t; struct libvlc_media_player_t;
enum libvlc_state_t { libvlc_NothingSpecial, libvlc_Ended = 6 };
enum libvlc_track_type_t { libvlc_track_unknown = -1, libvlc_track_audio, libvlc_track_video };
enum { libvlc_media_parse_local = 0 };
struct libvlc_video_track_t { unsigned i_height, i_width, i_sar_num, i_sar_den; };
struct libvlc_media_track_t { libvlc_track_type_t i_type; union { libvlc_video_track_t* video; }; };
typedef void* (*libvlc_video_lock_cb)(void*, void**);
typedef void (*libvlc_video_unlock_cb)(void*, void*, void* const*);
typedef void (*libvlc_video_display_cb)(void*, void*);
static inline libvlc_instance_t* libvlc_new(int, const char* const*) { return nullptr; }
static inline void libvlc_release(libvlc_instance_t*) {}
static inline const char* libvlc_get_version() { return "0"; }
static inline libvlc_media_t* libvlc_media_new_path(libvlc_instance_t*, const char*) { return nullptr; }
static inline void libvlc_media_release(libvlc_media_t*) {}
static inline void libvlc_media_add_option(libvlc_media_t*, const char*) {}
static inline void libvlc_media_parse(libvlc_media_t*) {}
static inline int libvlc_media_parse_with_options(libvlc_media_t*, int, int) { return -1; }
static inline int libvlc_media_get_parsed_status(libvlc_media_t*) { return 0; }
static inline unsigned libvlc_media_tracks_get(libvlc_media_t*, libvlc_media_track_t*** t) { *t = nullptr; return 0; }
static inline void libvlc_media_tracks_release(libvlc_media_track_t**, unsigned) {}
static inline libvlc_media_player_t* libvlc_media_player_new_from_media(libvlc_media_t*) { return nullptr; }
static inline void libvlc_media_player_release(libvlc_media_player_t*) {}
static inline void libvlc_media_player_set_media(libvlc_media_player_t*, libvlc_media_t*) {}
static inline int libvlc_media_player_play(libvlc_media_player_t*) { return -1; }
static inline void libvlc_media_player_pause(libvlc_media_player_t*) {}
static inline void libvlc_media_player_stop(libvlc_media_player_t*) {}
static inline libvlc_state_t libvlc_media_player_get_state(libvlc_media_player_t*) { return libvlc_NothingSpecial; }
static inline int64_t libvlc_media_player_get_time(libvlc_media_player_t*) { return 0; }
static inline void libvlc_media_player_set_time(libvlc_media_player_t*, int64_t) {}
static inline int libvlc_media_player_set_rate(libvlc_media_player_t*, float) { return -1; }
static inline void libvlc_audio_set_mute(libvlc_media_player_t*, int) {}
static inline void libvlc_video_set_callbacks(libvlc_media_player_t*, libvlc_video_lock_cb, libvlc_video_unlock_cb, libvlc_video_display_cb, void*) {}
static inline void libvlc_video_set_format(libvlc_media_player_t*, const char*, unsigned, unsigned, unsigned) {}
static inline int libvlc_video_take_snapshot(libvlc_media_player_t*, unsigned, const char*, unsigned, unsigned) { return -1; }
