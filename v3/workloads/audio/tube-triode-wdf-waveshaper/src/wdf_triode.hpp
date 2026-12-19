#ifndef WDF_TRIODE_HPP
#define WDF_TRIODE_HPP

#include <stdint.h>
#include <stddef.h>

namespace wdf {

/* 12AX7 Koren + Grid Conduction model parameters */
struct Triode12AX7Params {
    double mu;       /* Amplification factor (~100.0) */
    double kp;       /* Knee parameter (~600.0) */
    double kvb;      /* Knee voltage (~300.0) */
    double kg1;      /* Plate perveance divisor (~1060.0) */
    double ex;       /* Power exponent (~1.4) */
    double ig_sat;   /* Grid saturation current (A) (~1.2e-7) */
    double vg_vt;    /* Grid thermal voltage * eta (~0.12) */
    double rg_series;/* Grid stopper/cathode internal resistance (Ohm) */
    double v_supply; /* B+ plate supply voltage (250 V) */
};

/*
 * 6-port R-type Wave Digital Filter scattering junction for a common-cathode
 * 12AX7 triode stage with Miller capacitance Cgp and cathode bypass Ck:
 *   Port 0: Input coupling + source (Cin + Rs)
 *   Port 1: Cathode network (Rk || Ck)
 *   Port 2: Grid-Plate Miller capacitance (Cgp)
 *   Port 3: Plate load + B+ supply (Rp, Vcc)
 *   Port 4: Nonlinear Grid-Cathode port (connected to Triode Grid)
 *   Port 5: Nonlinear Plate-Cathode port (connected to Triode Plate)
 */
static constexpr int NUM_PORTS = 6;

struct RTypeJunction {
    double R[NUM_PORTS];
    double G[NUM_PORTS];
    double S[NUM_PORTS][NUM_PORTS]; /* Scattering matrix b = S * a */
    /* Linear state for reactive ports */
    double cap_in_state;
    double cap_k_state;
    double cap_gp_state;
    /* Precomputed Thevenin/Norton equivalents */
    double R_in_eq;
    double R_k_eq;
    double R_gp_eq;
    double R_p_eq;
    double b_plus_wave;
};

struct TriodeStageState {
    RTypeJunction junc;
    Triode12AX7Params params;
    double vg_prev;
    double vp_prev;
    double vk_prev;
    uint64_t newton_iters_total;
    uint64_t fallback_recoveries;
    uint64_t grid_clip_events;
    double peak_grid_current;
    double min_plate_voltage;
};

void init_triode_stage(TriodeStageState &st, double fs_oversampled, double drive_gain);
void scatter_linear_ports(const RTypeJunction &j, const double a[NUM_PORTS], double b[NUM_PORTS]);
double process_triode_sample(TriodeStageState &st, double v_in);

/* 4x polyphase FIR oversampling up/downsampler using relaxed-SIMD */
struct Oversampler4x {
    static constexpr int TAPS_PER_PHASE = 8;
    float up_hist[TAPS_PER_PHASE];
    float down_hist[32];
    int up_idx;
    int down_idx;
};

void init_oversampler(Oversampler4x &os);
void upsample_4x(Oversampler4x &os, float x, float out4[4]);
float downsample_4x_relaxed(Oversampler4x &os, const float in4[4]);

} /* namespace wdf */

extern "C" {
/* Provided by wdf_exn_rt.wat via wasm-merge (Wasm 3.0 exceptions + typed-function-references) */
double wdf_eval_nonlinear_exn(int32_t mode, double vgk, double vpk, double drive);
}

#endif /* WDF_TRIODE_HPP */
