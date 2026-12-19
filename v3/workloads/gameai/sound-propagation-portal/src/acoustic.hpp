#ifndef ACOUSTIC_HPP
#define ACOUSTIC_HPP

#include <stdint.h>

#define MAX_ROOMS   16
#define MAX_PORTALS 32
#define MAX_GUARDS  12

enum PortalKind : uint8_t {
    PORTAL_OPEN_ARCH = 0,
    PORTAL_DOOR_OPEN,
    PORTAL_DOOR_AJAR,
    PORTAL_DOOR_CLOSED,
    PORTAL_VENT,
    PORTAL_GLASS_WINDOW,
    PORTAL_STEEL_BULKHEAD
};

struct Vec2 {
    float x, y;
};

struct Portal {
    int32_t room_a;
    int32_t room_b;
    Vec2 seg_a;
    Vec2 seg_b;
    PortalKind kind;
    float openness;        /* 0.0 (closed) .. 1.0 (wide open) */
    float band_loss_db[4]; /* attenuation in dB for [250Hz, 1kHz, 4kHz, 8kHz] */
    float eq_penalty_m;    /* equivalent acoustic distance penalty in meters */
};

struct RoomNode {
    Vec2 center;
    float reverb_gain;
    int32_t portal_indices[8];
    int32_t portal_count;
};

struct SoundSource {
    int32_t room_id;
    Vec2 pos;
    float band_db[4];      /* source SPL at 1m across 4 frequency bands */
};

struct GuardListener {
    int32_t room_id;
    Vec2 pos;
    Vec2 facing;
    float hearing_thresh_db;
};

struct AcousticReading {
    float eff_distance_m;
    float perceived_db;
    float arrival_dir_x;
    float arrival_dir_y;
    int32_t hops;
    uint8_t alert_level;   /* 0=unaware, 1=suspicious, 2=alerted */
};

struct AcousticMap {
    RoomNode rooms[MAX_ROOMS];
    int32_t num_rooms;
    Portal portals[MAX_PORTALS];
    int32_t num_portals;

    void init_stealth_level();
    void set_portal_openness(int32_t portal_idx, float openness);
    AcousticReading trace_guard_sound(const SoundSource &src, const GuardListener &guard) const;
};

#endif
