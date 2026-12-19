module types;

enum size_t FFT_SIZE = 2048;
enum size_t HALF_FFT = FFT_SIZE / 2;
enum size_t HOP_SIZE = 512;
enum size_t NUM_PARTIALS = 512;
enum size_t NUM_FRAMES = 28;
enum float SAMPLE_RATE = 48000.0f;
enum int LOBE_RADIUS = 4;
enum int LOBE_TAPS = 9; /* -4 .. +4 */
enum int LUT_SUB = 64;
enum int LUT_ENTRIES = LOBE_TAPS * LUT_SUB + 1;

struct Partial {
    float freq_hz;
    float freq_end_hz;
    float amp;
    float decay;
    float phase;
    float vib_rate;
    float vib_depth;
    float pan;
}

struct SynthWorkspace {
    float[FFT_SIZE] spec_re;
    float[FFT_SIZE] spec_im;
    float[FFT_SIZE] ola_left;
    float[FFT_SIZE] ola_right;
    float[HOP_SIZE] out_left;
    float[HOP_SIZE] out_right;
    float[FFT_SIZE] synth_win;
    float[HALF_FFT] tw_cos;
    float[HALF_FFT] tw_sin;
    ushort[FFT_SIZE] bitrev;
    float[LUT_ENTRIES] bh_lobe_lut;
    Partial[NUM_PARTIALS] partials;
}
