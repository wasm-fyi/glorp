#pragma once
#include <stdint.h>

#include "delay_line.hpp"
#include "fir_convolver.hpp"
#include "hrtf_database.hpp"

namespace glorp_binaural {

static constexpr int NUM_DIRECT_SOURCES = 12;
static constexpr int NUM_REFLECTION_VOICES = 4;
static constexpr int TOTAL_VOICES = NUM_DIRECT_SOURCES + NUM_REFLECTION_VOICES;

struct Vec3 {
    float x;
    float y;
    float z;
};

enum class SynthKind : uint8_t {
    FmBell = 0,
    HarmonicPad = 1,
    PluckedString = 2,
    FilteredNoise = 3,
    TransientPulse = 4,
};

struct alignas(16) SpatialVoice {
    FractionalDelayLine itd_left;
    FractionalDelayLine itd_right;
    CrossfadeHrirConvolver conv_left;
    CrossfadeHrirConvolver conv_right;

    // Air-absorption 1-pole LPF state
    float lpf_state;

    // Procedural source synthesis state
    SynthKind kind;
    float phase1;
    float phase2;
    float base_freq;
    float env;
    uint32_t rng_state;
    float ks_buf[64];
    int ks_pos;
    int ks_len;

    // 3D motion trajectory parameters
    float orbit_radius;
    float orbit_speed;
    float orbit_phase;
    float elev_amp;
    float elev_speed;
    float base_height;
    float base_gain;
    bool is_reflection;
    int parent_source;
    int wall_index;
};

struct ListenerPose {
    Vec3 pos;
    float yaw;    // rad, + = turn right
    float pitch;  // rad, + = look up
    float roll;   // rad, + = tilt right
};

struct RenderTelemetry {
    uint64_t pcm_hash;
    float peak_left;
    float peak_right;
    float rms_left;
    float rms_right;
    float mean_itd_samples;
    int32_t clipped_samples;
};

class BinauralScene {
public:
    explicit BinauralScene(const KemarHrtfDatabase *db);
    ~BinauralScene();

    bool init();

    // Render `num_hops` blocks of BLOCK_SIZE stereo samples and collect PCM hash + telemetry
    RenderTelemetry render(int num_hops);

private:
    void synth_source_block(SpatialVoice &v, float *out, int hop_idx);
    Vec3 compute_source_world_pos(const SpatialVoice &v, float t_sec) const;
    Vec3 world_to_head_local(const Vec3 &world_p, const ListenerPose &pose) const;

    const KemarHrtfDatabase *db_;
    SpatialVoice *voices_;
    float direct_audio_[NUM_DIRECT_SOURCES][BLOCK_SIZE];
    float dc_x_l_, dc_y_l_;
    float dc_x_r_, dc_y_r_;
};

}  // namespace glorp_binaural
