#ifndef GLORP_AAC_TNS_H
#define GLORP_AAC_TNS_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define AAC_LONG_N       2048
#define AAC_LONG_BINS    1024
#define AAC_SHORT_N      256
#define AAC_SHORT_BINS   128
#define AAC_SHORT_WINDOWS 8
#define TNS_MAX_ORDER    12
#define TNS_MAX_FILTERS  3

typedef struct {
    int start_bin;
    int stop_bin;
    int direction; /* +1 upward, -1 downward */
    int order;     /* 0..12 */
    int coef_res;  /* 3 or 4 bits */
    int q_coef[TNS_MAX_ORDER];
    float refl[TNS_MAX_ORDER];
    float lpc[TNS_MAX_ORDER + 1];
    float pred_gain;
    int active;
} TnsFilter;

typedef struct {
    int is_short;
    int num_filters[AAC_SHORT_WINDOWS];
    TnsFilter filters[AAC_SHORT_WINDOWS][TNS_MAX_FILTERS];
} TnsFrameState;

/* MDCT / IMDCT backed by vendor kissfft */
void mdct_init_tables(void);
void mdct_forward(const float *time_win, float *mdct_out, int n_time);
void mdct_inverse(const float *mdct_in, float *time_win_out, int n_time);

/* AAC windowing and transient synthesis */
void synth_percussive_frame(float *pcm, int frame_idx, int total_samples);
void apply_kbd_window(const float *in, float *out, int n);
void apply_sine_window(const float *in, float *out, int n);

/* TNS analysis, Levinson-Durbin, quantization, and lattice filtering */
int tns_solve_levinson(const float *r, int order, float *refl_out, float *lpc_out, float *pred_gain_out);
void tns_quantize_refl(const float *refl_in, int order, int res_bits, int *q_out, float *refl_deq);
void tns_step_up(const float *refl, int order, float *lpc_out);
void tns_apply_analysis_fir(float *spec, int start_bin, int stop_bin, int direction, const float *lpc, int order);
void tns_apply_synthesis_iir(float *spec, int start_bin, int stop_bin, int direction, const float *lpc, int order);

/* Exported to WAT typed-function-references & exception wrapper */
int tns_kernel_long_fwd(int spec_ptr, int filter_ptr, int direction);
int tns_kernel_short_fwd(int spec_ptr, int filter_ptr, int direction);
int tns_kernel_inv_synth(int spec_ptr, int filter_ptr, int direction);
int tns_checked_levinson_c(int r_ptr, int filter_ptr, int order);

/* Implemented in src/tns_exn_dispatch.wat (Wasm 3.0 exceptions + typed-function-references) */
int tns_run_kernel_ref(int mode, int spec_ptr, int filter_ptr, int direction);
int tns_try_levinson_or_fallback(int r_ptr, int filter_ptr, int order);
void tns_throw_unstable(int code);

#ifdef __cplusplus
}
#endif

#endif /* GLORP_AAC_TNS_H */
