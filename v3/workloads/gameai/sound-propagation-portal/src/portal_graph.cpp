#include "acoustic.hpp"
#include "math.h"
#include <wasm_simd128.h>

static inline float clampf(float v, float lo, float hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

static inline Vec2 closest_point_on_segment(Vec2 p, Vec2 a, Vec2 b) {
    float abx = b.x - a.x;
    float aby = b.y - a.y;
    float len2 = abx * abx + aby * aby + 1e-8f;
    float t = clampf(((p.x - a.x) * abx + (p.y - a.y) * aby) / len2, 0.0f, 1.0f);
    return Vec2{ a.x + t * abx, a.y + t * aby };
}

static inline float dist2d(Vec2 a, Vec2 b) {
    float dx = a.x - b.x;
    float dy = a.y - b.y;
    return (float)sqrt((double)(dx * dx + dy * dy));
}

static void refresh_portal_acoustics(Portal &p) {
    switch (p.kind) {
        case PORTAL_OPEN_ARCH:
            p.band_loss_db[0] = 0.5f; p.band_loss_db[1] = 0.8f;
            p.band_loss_db[2] = 1.2f; p.band_loss_db[3] = 1.8f;
            p.eq_penalty_m = 0.4f;
            break;
        case PORTAL_DOOR_OPEN:
        case PORTAL_DOOR_AJAR:
        case PORTAL_DOOR_CLOSED: {
            float closed = 1.0f - clampf(p.openness, 0.0f, 1.0f);
            p.band_loss_db[0] = 1.5f + closed * 11.0f;
            p.band_loss_db[1] = 2.0f + closed * 17.0f;
            p.band_loss_db[2] = 2.5f + closed * 24.0f;
            p.band_loss_db[3] = 3.0f + closed * 31.0f;
            p.eq_penalty_m = 1.2f + closed * 18.0f;
            break;
        }
        case PORTAL_VENT:
            /* Duct attenuates high frequencies more than low rumble */
            p.band_loss_db[0] = 3.0f; p.band_loss_db[1] = 5.5f;
            p.band_loss_db[2] = 9.0f; p.band_loss_db[3] = 14.0f;
            p.eq_penalty_m = 4.5f;
            break;
        case PORTAL_GLASS_WINDOW:
            p.band_loss_db[0] = 10.0f; p.band_loss_db[1] = 16.0f;
            p.band_loss_db[2] = 22.0f; p.band_loss_db[3] = 26.0f;
            p.eq_penalty_m = 14.0f;
            break;
        case PORTAL_STEEL_BULKHEAD:
        default: {
            float closed = 1.0f - clampf(p.openness, 0.0f, 1.0f);
            p.band_loss_db[0] = 2.0f + closed * 28.0f;
            p.band_loss_db[1] = 2.5f + closed * 36.0f;
            p.band_loss_db[2] = 3.0f + closed * 44.0f;
            p.band_loss_db[3] = 3.5f + closed * 50.0f;
            p.eq_penalty_m = 1.5f + closed * 42.0f;
            break;
        }
    }
}

static void add_portal(AcousticMap &m, int32_t ra, int32_t rb,
                       Vec2 sa, Vec2 sb, PortalKind kind, float open) {
    if (m.num_portals >= MAX_PORTALS) return;
    int32_t pid = m.num_portals++;
    Portal &p = m.portals[pid];
    p.room_a = ra;
    p.room_b = rb;
    p.seg_a = sa;
    p.seg_b = sb;
    p.kind = kind;
    p.openness = open;
    refresh_portal_acoustics(p);

    if (m.rooms[ra].portal_count < 8) {
        m.rooms[ra].portal_indices[m.rooms[ra].portal_count++] = pid;
    }
    if (m.rooms[rb].portal_count < 8) {
        m.rooms[rb].portal_indices[m.rooms[rb].portal_count++] = pid;
    }
}

void AcousticMap::init_stealth_level() {
    num_rooms = 14;
    num_portals = 0;
    for (int32_t r = 0; r < num_rooms; r++) {
        rooms[r].portal_count = 0;
        rooms[r].reverb_gain = 1.0f;
    }

    /* Room centers across a 50m x 36m stealth compound */
    const Vec2 centers[14] = {
        { 5.0f, 5.0f },   /* 0: Entry Courtyard */
        { 15.0f, 5.0f },  /* 1: Guard Post */
        { 26.0f, 5.0f },  /* 2: West Hall */
        { 38.0f, 5.0f },  /* 3: Armory */
        { 5.0f, 16.0f },  /* 4: Storage */
        { 16.0f, 16.0f }, /* 5: Main Lobby */
        { 28.0f, 16.0f }, /* 6: Central Corridor */
        { 40.0f, 16.0f }, /* 7: Security Hub */
        { 5.0f, 28.0f },  /* 8: Loading Bay */
        { 16.0f, 28.0f }, /* 9: Cafeteria */
        { 28.0f, 28.0f }, /* 10: Server Room */
        { 40.0f, 28.0f }, /* 11: Vault Vestibule */
        { 22.0f, 22.0f }, /* 12: Overhead Vent Shaft A */
        { 34.0f, 22.0f }, /* 13: Overhead Vent Shaft B */
    };
    for (int32_t r = 0; r < num_rooms; r++) {
        rooms[r].center = centers[r];
        rooms[r].reverb_gain = (r == 5 || r == 8) ? 1.15f : 1.0f;
    }

    add_portal(*this, 0, 1, { 10.0f, 4.0f }, { 10.0f, 6.0f }, PORTAL_OPEN_ARCH, 1.0f);
    add_portal(*this, 1, 2, { 20.5f, 4.2f }, { 20.5f, 5.8f }, PORTAL_DOOR_OPEN, 1.0f);
    add_portal(*this, 2, 3, { 32.0f, 4.4f }, { 32.0f, 5.6f }, PORTAL_DOOR_CLOSED, 0.0f);
    add_portal(*this, 0, 4, { 4.2f, 10.5f }, { 5.8f, 10.5f }, PORTAL_DOOR_AJAR, 0.35f);
    add_portal(*this, 1, 5, { 14.5f, 10.5f }, { 16.5f, 10.5f }, PORTAL_GLASS_WINDOW, 0.0f);
    add_portal(*this, 2, 6, { 26.5f, 10.5f }, { 28.5f, 10.5f }, PORTAL_DOOR_OPEN, 1.0f);
    add_portal(*this, 3, 7, { 38.2f, 10.5f }, { 39.8f, 10.5f }, PORTAL_STEEL_BULKHEAD, 0.0f);
    add_portal(*this, 4, 5, { 10.0f, 15.2f }, { 10.0f, 16.8f }, PORTAL_DOOR_OPEN, 1.0f);
    add_portal(*this, 5, 6, { 21.5f, 14.5f }, { 21.5f, 17.5f }, PORTAL_OPEN_ARCH, 1.0f);
    add_portal(*this, 6, 7, { 34.0f, 15.2f }, { 34.0f, 16.8f }, PORTAL_DOOR_AJAR, 0.25f);
    add_portal(*this, 4, 8, { 4.0f, 22.0f }, { 6.0f, 22.0f }, PORTAL_OPEN_ARCH, 1.0f);
    add_portal(*this, 5, 9, { 15.2f, 22.0f }, { 16.8f, 22.0f }, PORTAL_DOOR_CLOSED, 0.0f);
    add_portal(*this, 6, 10, { 27.2f, 22.0f }, { 28.8f, 22.0f }, PORTAL_DOOR_CLOSED, 0.0f);
    add_portal(*this, 7, 11, { 39.2f, 22.0f }, { 40.8f, 22.0f }, PORTAL_STEEL_BULKHEAD, 0.1f);
    add_portal(*this, 8, 9, { 10.0f, 27.2f }, { 10.0f, 28.8f }, PORTAL_DOOR_OPEN, 1.0f);
    add_portal(*this, 9, 10, { 22.0f, 27.2f }, { 22.0f, 28.8f }, PORTAL_DOOR_AJAR, 0.45f);
    add_portal(*this, 10, 11, { 34.0f, 27.4f }, { 34.0f, 28.6f }, PORTAL_DOOR_CLOSED, 0.0f);
    /* Air-vent acoustic shortcut network */
    add_portal(*this, 4, 12, { 11.0f, 18.5f }, { 11.8f, 19.0f }, PORTAL_VENT, 1.0f);
    add_portal(*this, 12, 13, { 27.5f, 21.8f }, { 28.5f, 22.2f }, PORTAL_VENT, 1.0f);
    add_portal(*this, 13, 7, { 36.5f, 19.5f }, { 37.2f, 19.0f }, PORTAL_VENT, 1.0f);
    add_portal(*this, 13, 11, { 36.5f, 25.0f }, { 37.2f, 25.5f }, PORTAL_VENT, 1.0f);
}

void AcousticMap::set_portal_openness(int32_t portal_idx, float openness) {
    if (portal_idx < 0 || portal_idx >= num_portals) return;
    portals[portal_idx].openness = clampf(openness, 0.0f, 1.0f);
    refresh_portal_acoustics(portals[portal_idx]);
}

__attribute__((noinline))
static int32_t count_hops_tail(const int32_t *prev_room, int32_t cur, int32_t src_room, int32_t acc) {
    if (cur == src_room || cur < 0 || acc > MAX_ROOMS) return acc;
    __attribute__((musttail))
    return count_hops_tail(prev_room, prev_room[cur], src_room, acc + 1);
}

AcousticReading AcousticMap::trace_guard_sound(const SoundSource &src, const GuardListener &guard) const {
    if (src.room_id == guard.room_id) {
        float d = dist2d(src.pos, guard.pos);
        if (d < 0.5f) d = 0.5f;
        float spread_loss = 20.0f * (float)(log((double)d) * 0.4342944819032518);
        v128_t s_db = wasm_v128_load((const void *)src.band_db);
        v128_t eff = wasm_f32x4_sub(s_db, wasm_f32x4_splat(spread_loss));
        v128_t w = wasm_f32x4_make(0.18f, 0.42f, 0.28f, 0.12f);
        v128_t weighted = wasm_f32x4_relaxed_madd(eff, w, wasm_f32x4_splat(0.0f));
        float perceived = wasm_f32x4_extract_lane(weighted, 0)
                        + wasm_f32x4_extract_lane(weighted, 1)
                        + wasm_f32x4_extract_lane(weighted, 2)
                        + wasm_f32x4_extract_lane(weighted, 3);
        float dx = src.pos.x - guard.pos.x;
        float dy = src.pos.y - guard.pos.y;
        float inv = 1.0f / d;
        uint8_t alert = (perceived >= guard.hearing_thresh_db + 12.0f) ? 2 :
                        ((perceived >= guard.hearing_thresh_db) ? 1 : 0);
        return AcousticReading{ d, perceived, dx * inv, dy * inv, 0, alert };
    }

    float dist_room[MAX_ROOMS];
    Vec2 entry_pt[MAX_ROOMS];
    int32_t prev_room[MAX_ROOMS];
    int32_t prev_portal[MAX_ROOMS];
    uint8_t visited[MAX_ROOMS];
    float band_loss_room[MAX_ROOMS][4];

    for (int32_t i = 0; i < num_rooms; i++) {
        dist_room[i] = 1.0e9f;
        entry_pt[i] = rooms[i].center;
        prev_room[i] = -1;
        prev_portal[i] = -1;
        visited[i] = 0;
        for (int b = 0; b < 4; b++) band_loss_room[i][b] = 0.0f;
    }

    dist_room[src.room_id] = 0.0f;
    entry_pt[src.room_id] = src.pos;

    for (int32_t iter = 0; iter < num_rooms; iter++) {
        int32_t u = -1;
        float best_d = 1.0e9f;
        for (int32_t r = 0; r < num_rooms; r++) {
            if (!visited[r] && dist_room[r] < best_d) {
                best_d = dist_room[r];
                u = r;
            }
        }
        if (u < 0 || u == guard.room_id) break;
        visited[u] = 1;

        for (int32_t k = 0; k < rooms[u].portal_count; k++) {
            int32_t pid = rooms[u].portal_indices[k];
            const Portal &p = portals[pid];
            int32_t v = (p.room_a == u) ? p.room_b : p.room_a;
            if (visited[v]) continue;

            Vec2 p_pt = closest_point_on_segment(entry_pt[u], p.seg_a, p.seg_b);
            float seg_d = dist2d(entry_pt[u], p_pt);
            float cand_d = dist_room[u] + seg_d + p.eq_penalty_m;
            if (cand_d < dist_room[v]) {
                dist_room[v] = cand_d;
                entry_pt[v] = p_pt;
                prev_room[v] = u;
                prev_portal[v] = pid;
                for (int b = 0; b < 4; b++) {
                    band_loss_room[v][b] = band_loss_room[u][b] + p.band_loss_db[b];
                }
            }
        }
    }

    Vec2 last_portal_pt = entry_pt[guard.room_id];
    float final_leg = dist2d(last_portal_pt, guard.pos);
    float total_eff_dist = dist_room[guard.room_id] + final_leg;
    if (total_eff_dist < 0.5f) total_eff_dist = 0.5f;

    /* Compute 4-band SPL at guard's ear with relaxed-SIMD band weighting & facing cone */
    float spread_loss = 20.0f * (float)(log((double)total_eff_dist) * 0.4342944819032518);
    v128_t v_src = wasm_v128_load((const void *)src.band_db);
    v128_t v_ploss = wasm_v128_load((const void *)band_loss_room[guard.room_id]);
    v128_t v_ear = wasm_f32x4_sub(wasm_f32x4_sub(v_src, v_ploss), wasm_f32x4_splat(spread_loss));

    float dir_x = last_portal_pt.x - guard.pos.x;
    float dir_y = last_portal_pt.y - guard.pos.y;
    float dmag = (float)sqrt((double)(dir_x * dir_x + dir_y * dir_y)) + 1e-6f;
    dir_x /= dmag;
    dir_y /= dmag;

    float facing_dot = dir_x * guard.facing.x + dir_y * guard.facing.y;
    float ear_cone = 0.7f * (facing_dot - 1.0f); /* subtle rear attenuation in dB */
    v128_t v_weights = wasm_f32x4_make(0.18f, 0.42f, 0.28f, 0.12f);
    v128_t v_weighted = wasm_f32x4_relaxed_madd(v_ear, v_weights, wasm_f32x4_splat(ear_cone * 0.25f));
    float perceived = wasm_f32x4_extract_lane(v_weighted, 0)
                    + wasm_f32x4_extract_lane(v_weighted, 1)
                    + wasm_f32x4_extract_lane(v_weighted, 2)
                    + wasm_f32x4_extract_lane(v_weighted, 3);

    int32_t hops = count_hops_tail(prev_room, guard.room_id, src.room_id, 0);
    uint8_t alert = (perceived >= guard.hearing_thresh_db + 12.0f) ? 2 :
                    ((perceived >= guard.hearing_thresh_db) ? 1 : 0);

    return AcousticReading{ total_eff_dist, perceived, dir_x, dir_y, hops, alert };
}
