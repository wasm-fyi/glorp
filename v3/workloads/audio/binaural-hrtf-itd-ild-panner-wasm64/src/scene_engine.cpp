#include "scene_engine.hpp"

#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

#include "glorp_shim.h"

namespace glorp_binaural {

namespace {

static constexpr float kTwoPi = 6.28318530717959647692f;

inline uint32_t xorshift32(uint32_t &s) {
    s ^= s << 13;
    s ^= s >> 17;
    s ^= s << 5;
    return s;
}

inline float rng_signed(uint32_t &s) {
    const uint32_t r = xorshift32(s);
    return static_cast<float>(static_cast<int32_t>(r >> 8)) * (1.0f / 8388608.0f) - 1.0f;
}

inline float clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

// Smooth stereo soft-clipper: x / (1 + |x| * 0.25) near unity, saturates cleanly
inline float soft_limit(float x) {
    const float ax = fabsf(x);
    if (ax <= 0.75f) return x;
    const float over = ax - 0.75f;
    const float shaped = 0.75f + over / (1.0f + 4.0f * over);
    return x < 0.0f ? -shaped : shaped;
}

}  // namespace

BinauralScene::BinauralScene(const KemarHrtfDatabase *db)
    : db_(db), voices_(nullptr), dc_x_l_(0.0f), dc_y_l_(0.0f), dc_x_r_(0.0f), dc_y_r_(0.0f) {}

BinauralScene::~BinauralScene() {
    if (voices_) {
        glorp_free(voices_);
        voices_ = nullptr;
    }
}

bool BinauralScene::init() {
    voices_ = static_cast<SpatialVoice *>(glorp_calloc(TOTAL_VOICES, sizeof(SpatialVoice)));
    if (!voices_) return false;

    static constexpr float kFreqs[NUM_DIRECT_SOURCES] = {
        220.0f, 329.63f, 440.0f, 587.33f,
        659.25f, 880.0f, 1174.66f, 293.66f,
        392.0f, 523.25f, 783.99f, 1046.5f
    };

    for (int i = 0; i < NUM_DIRECT_SOURCES; ++i) {
        SpatialVoice &v = voices_[i];
        v.itd_left.reset();
        v.itd_right.reset();
        v.conv_left.reset();
        v.conv_right.reset();
        v.lpf_state = 0.0f;
        v.kind = static_cast<SynthKind>(i % 5);
        v.phase1 = 0.13f * static_cast<float>(i);
        v.phase2 = 0.37f * static_cast<float>(i);
        v.base_freq = kFreqs[i];
        v.env = 1.0f;
        v.rng_state = 0x9E3779B9u ^ static_cast<uint32_t>((i + 1) * 0x85EBCA6Bu);
        v.ks_len = 24 + (i * 3) % 36;
        v.ks_pos = 0;
        for (int k = 0; k < v.ks_len; ++k) {
            v.ks_buf[k] = rng_signed(v.rng_state) * 0.6f;
        }
        v.orbit_radius = 1.1f + 0.45f * static_cast<float>(i % 5);
        v.orbit_speed = ((i & 1) ? 1.0f : -1.0f) * (1.2f + 0.35f * static_cast<float>(i % 4));
        v.orbit_phase = static_cast<float>(i) * (kTwoPi / static_cast<float>(NUM_DIRECT_SOURCES));
        v.elev_amp = 0.55f + 0.25f * static_cast<float>(i % 3);
        v.elev_speed = 0.9f + 0.4f * static_cast<float>(i % 4);
        v.base_height = -0.25f + 0.12f * static_cast<float>(i % 6);
        v.base_gain = 0.22f;
        v.is_reflection = false;
        v.parent_source = i;
        v.wall_index = -1;
    }

    // 4 early room-wall image-source reflections for lead sources 0..3
    for (int r = 0; r < NUM_REFLECTION_VOICES; ++r) {
        SpatialVoice &v = voices_[NUM_DIRECT_SOURCES + r];
        v.itd_left.reset();
        v.itd_right.reset();
        v.conv_left.reset();
        v.conv_right.reset();
        v.lpf_state = 0.0f;
        v.base_gain = 0.095f;
        v.is_reflection = true;
        v.parent_source = r;
        v.wall_index = r;  // 0:+x wall, 1:-x wall, 2:+y wall, 3:-y wall
    }

    return true;
}

void BinauralScene::synth_source_block(SpatialVoice &v, float *out, int hop_idx) {
    const float inv_sr = 1.0f / static_cast<float>(SAMPLE_RATE);
    const float dp1 = kTwoPi * v.base_freq * inv_sr;
    const float dp2 = kTwoPi * (v.base_freq * 2.71f) * inv_sr;

    // Periodic re-excitation for plucked strings and transients
    if ((hop_idx & 15) == (v.parent_source & 15)) {
        v.env = 1.0f;
        if (v.kind == SynthKind::PluckedString) {
            for (int k = 0; k < v.ks_len; ++k) {
                v.ks_buf[k] = 0.5f * v.ks_buf[k] + 0.45f * rng_signed(v.rng_state);
            }
        }
    }

    for (int s = 0; s < BLOCK_SIZE; ++s) {
        float x = 0.0f;
        switch (v.kind) {
            case SynthKind::FmBell: {
                const float mod = 2.4f * v.env * sinf(v.phase2);
                x = v.env * sinf(v.phase1 + mod);
                v.env *= 0.9991f;
                break;
            }
            case SynthKind::HarmonicPad: {
                const float s1 = sinf(v.phase1);
                const float s2 = 0.5f * sinf(2.0f * v.phase1 + 0.3f);
                const float s3 = 0.33f * sinf(3.0f * v.phase1 + 0.7f);
                const float s5 = 0.2f * sinf(5.0f * v.phase1);
                x = 0.48f * (s1 + s2 + s3 + s5);
                break;
            }
            case SynthKind::PluckedString: {
                const int next = (v.ks_pos + 1) % v.ks_len;
                const float y = 0.497f * (v.ks_buf[v.ks_pos] + v.ks_buf[next]);
                v.ks_buf[v.ks_pos] = y;
                v.ks_pos = next;
                x = y;
                break;
            }
            case SynthKind::FilteredNoise: {
                const float n = rng_signed(v.rng_state);
                const float carrier = 0.65f + 0.35f * sinf(v.phase1 * 0.25f);
                x = 0.45f * n * carrier;
                break;
            }
            case SynthKind::TransientPulse: {
                const float click = v.env * (0.6f * sinf(v.phase1 * 3.0f) +
                                             0.4f * rng_signed(v.rng_state));
                v.env *= 0.9945f;
                x = click;
                break;
            }
        }

        v.phase1 += dp1;
        if (v.phase1 >= kTwoPi) v.phase1 -= kTwoPi;
        v.phase2 += dp2;
        if (v.phase2 >= kTwoPi) v.phase2 -= kTwoPi;

        out[s] = x;
    }
}

Vec3 BinauralScene::compute_source_world_pos(const SpatialVoice &v, float t_sec) const {
    if (!v.is_reflection) {
        const float ang = v.orbit_phase + v.orbit_speed * t_sec;
        const float r = v.orbit_radius * (1.0f + 0.22f * sinf(0.7f * ang));
        return Vec3{
            r * sinf(ang),
            r * cosf(ang),
            v.base_height + v.elev_amp * sinf(v.elev_speed * t_sec + v.orbit_phase),
        };
    }

    // Image-source reflection across a 7m x 7m shoebox acoustic room
    const Vec3 p = compute_source_world_pos(voices_[v.parent_source], t_sec);
    static constexpr float kHalfRoom = 3.5f;
    switch (v.wall_index) {
        case 0: return Vec3{2.0f * kHalfRoom - p.x, p.y, p.z};
        case 1: return Vec3{-2.0f * kHalfRoom - p.x, p.y, p.z};
        case 2: return Vec3{p.x, 2.0f * kHalfRoom - p.y, p.z};
        default: return Vec3{p.x, -2.0f * kHalfRoom - p.y, p.z};
    }
}

Vec3 BinauralScene::world_to_head_local(const Vec3 &world_p, const ListenerPose &pose) const {
    const float dx = world_p.x - pose.pos.x;
    const float dy = world_p.y - pose.pos.y;
    const float dz = world_p.z - pose.pos.z;

    // Inverse yaw around +z
    const float cy = cosf(-pose.yaw);
    const float sy = sinf(-pose.yaw);
    const float x1 = dx * cy - dy * sy;
    const float y1 = dx * sy + dy * cy;
    const float z1 = dz;

    // Inverse pitch around +x
    const float cp = cosf(-pose.pitch);
    const float sp = sinf(-pose.pitch);
    const float x2 = x1;
    const float y2 = y1 * cp - z1 * sp;
    const float z2 = y1 * sp + z1 * cp;

    // Inverse roll around +y
    const float cr = cosf(-pose.roll);
    const float sr = sinf(-pose.roll);
    return Vec3{
        x2 * cr + z2 * sr,
        y2,
        -x2 * sr + z2 * cr,
    };
}

RenderTelemetry BinauralScene::render(int num_hops) {
    alignas(16) float hrir_l[HRIR_TAPS];
    alignas(16) float hrir_r[HRIR_TAPS];
    alignas(16) float mono_filt[BLOCK_SIZE];
    alignas(16) float del_l[BLOCK_SIZE];
    alignas(16) float del_r[BLOCK_SIZE];
    alignas(16) float bus_l[BLOCK_SIZE];
    alignas(16) float bus_r[BLOCK_SIZE];

    uint64_t hash = glorp_fnv1a64_init();
    float peak_l = 0.0f;
    float peak_r = 0.0f;
    double sum_sq_l = 0.0;
    double sum_sq_r = 0.0;
    double sum_itd = 0.0;
    int32_t clipped = 0;

    for (int hop = 0; hop < num_hops; ++hop) {
        const float t_sec = static_cast<float>(hop * BLOCK_SIZE) /
                            static_cast<float>(SAMPLE_RATE);

        // Gently moving listener head tracking the scene
        const ListenerPose listener{
            Vec3{0.15f * sinf(1.4f * t_sec), 0.12f * cosf(1.1f * t_sec), 0.0f},
            0.45f * sinf(1.8f * t_sec),
            0.18f * sinf(1.3f * t_sec + 0.5f),
            0.08f * cosf(0.9f * t_sec),
        };

        memset(bus_l, 0, sizeof(bus_l));
        memset(bus_r, 0, sizeof(bus_r));

        // 1. Synthesize dry mono blocks for all 12 direct sources
        for (int i = 0; i < NUM_DIRECT_SOURCES; ++i) {
            synth_source_block(voices_[i], direct_audio_[i], hop);
        }

        // 2. Spatialize all 16 voices (12 direct + 4 early wall reflections)
        for (int vi = 0; vi < TOTAL_VOICES; ++vi) {
            SpatialVoice &v = voices_[vi];
            const float *dry = direct_audio_[v.parent_source];

            const Vec3 world_p = compute_source_world_pos(v, t_sec);
            const Vec3 local = world_to_head_local(world_p, listener);

            const float dist_sq = local.x * local.x + local.y * local.y + local.z * local.z;
            const float dist = sqrtf(dist_sq > 0.04f ? dist_sq : 0.04f);
            const float inv_dist = 1.0f / dist;
            const float ux = local.x * inv_dist;
            const float uy = local.y * inv_dist;
            const float uz = local.z * inv_dist;

            const float az = static_cast<float>(atan2(static_cast<double>(ux),
                                                      static_cast<double>(uy)));
            const float horiz = sqrtf(ux * ux + uy * uy);
            const float el = static_cast<float>(atan2(static_cast<double>(uz),
                                                      static_cast<double>(horiz)));

            // Distance attenuation + 1-pole air-absorption LPF
            const float gain = v.base_gain / (1.0f + 0.38f * dist);
            const float absorb = clampf(0.06f * dist + (v.is_reflection ? 0.28f : 0.0f),
                                        0.0f, 0.72f);
            const float a = 1.0f - absorb;
            float lp = v.lpf_state;
            for (int s = 0; s < BLOCK_SIZE; ++s) {
                lp = a * dry[s] + absorb * lp;
                mono_filt[s] = lp;
            }
            v.lpf_state = lp;

            // Interpolate 128-tap L/R HRIRs (SIMD128) & spherical-head Woodworth ITD
            float itd_l = 0.0f;
            float itd_r = 0.0f;
            db_->interpolate_hrir(az, el, hrir_l, hrir_r, itd_l, itd_r);
            sum_itd += static_cast<double>(itd_l + itd_r);

            // Fractional cubic ITD delay lines
            v.itd_left.process_block(mono_filt, del_l, BLOCK_SIZE, itd_l);
            v.itd_right.process_block(mono_filt, del_r, BLOCK_SIZE, itd_r);

            // Dual-bank crossfaded 128-tap SIMD128 HRIR FIR convolutions
            v.conv_left.set_target_hrir(hrir_l);
            v.conv_right.set_target_hrir(hrir_r);
            v.conv_left.process_accumulate(del_l, bus_l, gain);
            v.conv_right.process_accumulate(del_r, bus_r, gain);
        }

        // 3. Stereo mastering bus: DC blocker + soft limiter + saturating float-to-int PCM16
        const v128_t vscale = wasm_f32x4_splat(32767.0f);
        const v128_t vmin_i = wasm_i32x4_splat(-32768);
        const v128_t vmax_i = wasm_i32x4_splat(32767);

        for (int s = 0; s < BLOCK_SIZE; ++s) {
            const float xl = bus_l[s];
            const float yl = xl - dc_x_l_ + 0.995f * dc_y_l_;
            dc_x_l_ = xl;
            dc_y_l_ = yl;

            const float xr = bus_r[s];
            const float yr = xr - dc_x_r_ + 0.995f * dc_y_r_;
            dc_x_r_ = xr;
            dc_y_r_ = yr;

            const float sl = soft_limit(yl);
            const float sr = soft_limit(yr);
            bus_l[s] = sl;
            bus_r[s] = sr;

            const float al = fabsf(sl);
            const float ar = fabsf(sr);
            if (al > peak_l) peak_l = al;
            if (ar > peak_r) peak_r = ar;
            if (al >= 0.98f) clipped++;
            if (ar >= 0.98f) clipped++;
            sum_sq_l += static_cast<double>(sl * sl);
            sum_sq_r += static_cast<double>(sr * sr);
        }

        // Vectorized saturating float-to-int quantization (i32x4.trunc_sat_f32x4_s)
        for (int s = 0; s < BLOCK_SIZE; s += 4) {
            const v128_t fl = wasm_f32x4_mul(wasm_v128_load(&bus_l[s]), vscale);
            const v128_t fr = wasm_f32x4_mul(wasm_v128_load(&bus_r[s]), vscale);

            v128_t ql = wasm_i32x4_trunc_sat_f32x4(fl);
            v128_t qr = wasm_i32x4_trunc_sat_f32x4(fr);
            ql = wasm_i32x4_min(wasm_i32x4_max(ql, vmin_i), vmax_i);
            qr = wasm_i32x4_min(wasm_i32x4_max(qr, vmin_i), vmax_i);

            int32_t pl[4];
            int32_t pr[4];
            wasm_v128_store(pl, ql);
            wasm_v128_store(pr, qr);
            for (int lane = 0; lane < 4; ++lane) {
                const uint64_t packed =
                    (static_cast<uint64_t>(static_cast<uint16_t>(pl[lane])) << 16) |
                    static_cast<uint64_t>(static_cast<uint16_t>(pr[lane]));
                hash = glorp_fnv1a64_u64(hash, packed);
            }
        }
    }

    const double total_samples = static_cast<double>(num_hops * BLOCK_SIZE);
    return RenderTelemetry{
        hash,
        peak_l,
        peak_r,
        static_cast<float>(sqrt(sum_sq_l / total_samples)),
        static_cast<float>(sqrt(sum_sq_r / total_samples)),
        static_cast<float>(sum_itd / static_cast<double>(num_hops * TOTAL_VOICES)),
        clipped,
    };
}

}  // namespace glorp_binaural
