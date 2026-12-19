#include "shaper.h"
#include "glorp_shim.h"
#include <math.h>

#define SAMPLE_RATE 48000.0f
#define BLOCK_LEN   64u
#define NUM_BLOCKS  64u

static inline int32_t quantize_q24(float x) {
    if (x < -1.99f) x = -1.99f;
    if (x > 1.99f) x = 1.99f;
    return (int32_t)(x * 8388608.0f);
}

static void gen_snare_hit(float *l, float *r, size_t n, float sr) {
    uint64_t rng = 0x534E4152453031ULL;
    const float two_pi = 6.2831853f;
    for (size_t i = 0; i < n; i++) {
        float t = (float)i / sr;
        float noise = (float)(int32_t)(glorp_splitmix64(&rng) >> 32) * (1.0f / 2147483648.0f);
        float body = sinf(two_pi * 195.0f * t) * expf(-38.0f * t);
        float snap = noise * expf(-32.0f * t);
        /* Sharp 2.5 ms initial transient + drum body + decaying room tail */
        float env_click = (i < 120u) ? 0.55f : 0.30f;
        float room = 0.08f * noise * expf(-12.0f * t);
        float s = env_click * (0.55f * body + 0.45f * snap) + room;
        l[i] = s;
        r[i] = s * 0.96f;
    }
}

enum { HIT_LEN = 3072 };
static float g_dry_l[HIT_LEN], g_dry_r[HIT_LEN];
static float g_att_boost_l[HIT_LEN], g_att_boost_r[HIT_LEN];
static float g_att_soft_l[HIT_LEN], g_att_soft_r[HIT_LEN];
static float g_sus_boost_l[HIT_LEN], g_sus_boost_r[HIT_LEN];

static bool run_kat(uint64_t *hash_io) {
    gen_snare_hit(g_dry_l, g_dry_r, HIT_LEN, SAMPLE_RATE);
    for (size_t i = 0; i < HIT_LEN; i++) {
        g_att_boost_l[i] = g_dry_l[i]; g_att_boost_r[i] = g_dry_r[i];
        g_att_soft_l[i]  = g_dry_l[i]; g_att_soft_r[i]  = g_dry_r[i];
        g_sus_boost_l[i] = g_dry_l[i]; g_sus_boost_r[i] = g_dry_r[i];
    }

    TransientShaper ts;
    shaper_init(&ts, SAMPLE_RATE);

    /* 1. Attack boost */
    shaper_set_params(&ts, 0.85f, 0.0f, 1.0f);
    shaper_process_block(&ts, g_att_boost_l, g_att_boost_r, HIT_LEN);

    /* 2. Attack soften */
    shaper_reset(&ts);
    shaper_set_params(&ts, -0.85f, 0.0f, 1.0f);
    shaper_process_block(&ts, g_att_soft_l, g_att_soft_r, HIT_LEN);

    /* 3. Sustain boost */
    shaper_reset(&ts);
    shaper_set_params(&ts, 0.0f, 0.85f, 1.0f);
    shaper_process_block(&ts, g_sus_boost_l, g_sus_boost_r, HIT_LEN);

    float dry_peak = 0.0f, boost_peak = 0.0f, soft_peak = 0.0f;
    for (size_t i = 0; i < 160u; i++) {
        float ad = fabsf(g_dry_l[i]);
        float ab = fabsf(g_att_boost_l[i]);
        float as = fabsf(g_att_soft_l[i]);
        if (ad > dry_peak) dry_peak = ad;
        if (ab > boost_peak) boost_peak = ab;
        if (as > soft_peak) soft_peak = as;
    }

    float dry_tail = 0.0f, sus_tail = 0.0f;
    for (size_t i = 1024u; i < HIT_LEN; i++) {
        dry_tail += g_dry_l[i] * g_dry_l[i];
        sus_tail += g_sus_boost_l[i] * g_sus_boost_l[i];
    }

    if (boost_peak <= dry_peak * 1.25f) { *hash_io = 1; return false; }
    if (soft_peak >= dry_peak * 0.82f) { *hash_io = 2; return false; }
    if (sus_tail <= dry_tail * 1.20f) { *hash_io = 3; return false; }

    *hash_io = glorp_fnv1a64_u64(*hash_io, (uint64_t)(uint32_t)quantize_q24(boost_peak));
    *hash_io = glorp_fnv1a64_u64(*hash_io, (uint64_t)(uint32_t)quantize_q24(soft_peak));
    *hash_io = glorp_fnv1a64_u64(*hash_io, (uint64_t)(uint32_t)quantize_q24(sus_tail * 0.05f));
    return true;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t hash = glorp_fnv1a64_init();
    if (!run_kat(&hash)) {
        return 0xDEADBEEFCAFE0010ULL + hash;
    }

    TransientShaper ts;
    shaper_init(&ts, SAMPLE_RATE);

    float l_buf[BLOCK_LEN];
    float r_buf[BLOCK_LEN];
    uint64_t rng = 0x5452414E5349454EULL;
    const float two_pi = 6.2831853f;

    for (uint32_t blk = 0u; blk < NUM_BLOCKS; blk++) {
        /* 4 shaper automation scenes across 64 blocks */
        uint32_t scene = blk / 16u;
        if (scene == 0u)      shaper_set_params(&ts,  0.80f, -0.35f, 1.0f); /* Punchy dry drums */
        else if (scene == 1u) shaper_set_params(&ts,  0.70f,  0.75f, 0.95f); /* Explosive room */
        else if (scene == 2u) shaper_set_params(&ts, -0.75f,  0.65f, 1.0f); /* Softened bloom */
        else                  shaper_set_params(&ts, -0.50f, -0.75f, 1.10f); /* Tight gated percussion */

        for (uint32_t i = 0u; i < BLOCK_LEN; i++) {
            uint32_t n = blk * BLOCK_LEN + i;
            uint32_t hit_pos = n % 512u; /* Trigger drum hit every 512 samples (~10.6 ms) */
            float dt = (float)hit_pos / SAMPLE_RATE;
            float noise = (float)(int32_t)(glorp_splitmix64(&rng) >> 32) * (1.0f / 2147483648.0f);

            float hit_type = (float)((n / 512u) & 3u);
            float s_l = 0.0f;
            float s_r = 0.0f;

            if (hit_type < 0.5f) {
                /* Kick: pitch drop sine + sharp beater click */
                float f_kick = 52.0f + 130.0f * expf(-45.0f * dt);
                float body = 0.52f * sinf(two_pi * f_kick * dt) * expf(-14.0f * dt);
                float click = (hit_pos < 40u) ? (0.30f * noise) : 0.0f;
                s_l = body + click;
                s_r = body + click * 0.92f;
            } else if (hit_type < 1.5f) {
                /* Snare: tuned shell + stereo wire burst */
                float body = 0.35f * sinf(two_pi * 210.0f * dt) * expf(-25.0f * dt);
                float wires = 0.38f * noise * expf(-18.0f * dt);
                s_l = body + wires;
                s_r = body + wires * 0.88f;
            } else {
                /* Hi-hat / room ambience */
                float hat = 0.32f * noise * expf(-38.0f * dt);
                float room = 0.14f * sinf(two_pi * 330.0f * dt) * expf(-8.0f * dt);
                s_l = hat + room;
                s_r = -hat * 0.85f + room;
            }

            l_buf[i] = s_l;
            r_buf[i] = s_r;
        }

        shaper_process_block(&ts, l_buf, r_buf, BLOCK_LEN);

        hash = glorp_fnv1a64_u64(hash, (uint64_t)(uint32_t)quantize_q24(ts.env_fast));
        hash = glorp_fnv1a64_u64(hash, (uint64_t)(uint32_t)quantize_q24(ts.env_slow));
        hash = glorp_fnv1a64_u64(hash, (uint64_t)(uint32_t)quantize_q24(ts.gain_smooth));
        for (uint32_t i = 0u; i < BLOCK_LEN; i++) {
            hash = glorp_fnv1a64_u64(hash, (uint64_t)(uint32_t)quantize_q24(l_buf[i]));
            hash = glorp_fnv1a64_u64(hash, (uint64_t)(uint32_t)quantize_q24(r_buf[i]));
        }
    }

    hash = glorp_fnv1a64_u64(hash, (uint64_t)ts.clip_events);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)(uint32_t)quantize_q24(ts.max_attack_diff));
    hash = glorp_fnv1a64_u64(hash, (uint64_t)(uint32_t)quantize_q24(ts.max_sustain_diff));
    return hash;
}
