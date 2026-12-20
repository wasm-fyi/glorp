#include "glorp_shim.h"
#include "xxhash.h"
#include "terrain.hpp"
#include "vehicle.hpp"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

static sim::ProvingGroundTerrain g_terrain;
static sim::TrackedVehicle g_vehicle;

static bool self_check() {
    g_vehicle.init(g_terrain);
    // Settle on flat pad for 45 frames
    for (int f = 0; f < 45; f++) {
        g_vehicle.step_frame(g_terrain, 1.0f / 60.0f, 5, 0.0f, 0.0f);
    }
    if (g_vehicle.pos.y < 0.55f || g_vehicle.pos.y > 1.55f) {
        return false;
    }
    float total_load = 0.0f;
    for (int i = 0; i < sim::NUM_ROADWHEELS; i++) {
        total_load += g_vehicle.left_susp.bogies[i].load_force;
        total_load += g_vehicle.right_susp.bogies[i].load_force;
    }
    if (total_load < 150000.0f) {
        return false;
    }
    return true;
}

static inline uint32_t f32_bits(float v) {
    uint32_t u = 0;
    __builtin_memcpy(&u, &v, sizeof(u));
    return u;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    if (!self_check()) {
        return 0xDEAD0001ULL;
    }

    g_vehicle.init(g_terrain);

    // Traverse flat -> washboard -> alternating moguls -> trench -> climb ramp
    for (int f = 0; f < 220; f++) {
        float target_v = 7.5f;
        float steer = 0.0f;
        if (f >= 60 && f < 110) {
            steer = 0.22f * sinf(static_cast<float>(f - 60) * 0.12f);
        } else if (f >= 140) {
            target_v = 6.2f;
            steer = -0.10f;
        }
        g_vehicle.step_frame(g_terrain, 1.0f / 60.0f, 5, target_v, steer);
    }

    // Verify vehicle actually traversed forward across obstacles
    if (g_vehicle.pos.x < 10.0f) {
        return 0xDEAD0002ULL;
    }

    // Pack deterministic state buffer for XXH64 hashing
    const size_t cap = 4096;
    uint32_t* words = static_cast<uint32_t*>(glorp_malloc(cap * sizeof(uint32_t)));
    if (!words) return 0xDEAD0003ULL;
    size_t n = 0;

    auto push_v3 = [&](sim::Vec3 v) {
        words[n++] = f32_bits(v.x);
        words[n++] = f32_bits(v.y);
        words[n++] = f32_bits(v.z);
    };

    push_v3(g_vehicle.pos);
    push_v3(g_vehicle.vel);
    push_v3(g_vehicle.omega);
    words[n++] = f32_bits(g_vehicle.rot.x);
    words[n++] = f32_bits(g_vehicle.rot.y);
    words[n++] = f32_bits(g_vehicle.rot.z);
    words[n++] = f32_bits(g_vehicle.rot.w);

    for (int i = 0; i < sim::NUM_ROADWHEELS; i++) {
        words[n++] = f32_bits(g_vehicle.left_susp.bogies[i].angle);
        words[n++] = f32_bits(g_vehicle.left_susp.bogies[i].angle_vel);
        words[n++] = f32_bits(g_vehicle.right_susp.bogies[i].angle);
        words[n++] = f32_bits(g_vehicle.right_susp.bogies[i].angle_vel);
    }
    words[n++] = f32_bits(g_vehicle.left_susp.idler.slide_offset);
    words[n++] = f32_bits(g_vehicle.right_susp.idler.slide_offset);
    words[n++] = f32_bits(g_vehicle.left_chain.total_tension);
    words[n++] = f32_bits(g_vehicle.right_chain.total_tension);

    for (int i = 0; i < sim::NUM_TRACK_LINKS; i++) {
        push_v3(g_vehicle.left_chain.links[i].pos);
        push_v3(g_vehicle.right_chain.links[i].pos);
    }

    uint64_t digest = XXH64(words, n * sizeof(uint32_t), 0x545241434B53494DULL);
    return digest;
}
