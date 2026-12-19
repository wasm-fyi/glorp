#include "stft_ducker.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    DuckStats st = run_spectral_ducking_suite();

    // Verify spectral ducking invariants:
    // 1. Speech-band music energy is noticeably attenuated during dialogue
    // 2. Silent-dialogue frames pass music through near unity
    if (st.attenuated_bins < 50 ||
        st.ducked_formant_ratio >= 0.85f ||
        st.silent_pass_ratio <= 0.95f) {
        return 0ULL;
    }

    uint64_t h = st.checksum;
    h = (h ^ (uint64_t)st.attenuated_bins) * 1099511628211ULL;
    h = (h ^ (uint64_t)(int64_t)(st.ducked_formant_ratio * 10000.0f)) * 1099511628211ULL;
    h = (h ^ (uint64_t)(int64_t)(st.silent_pass_ratio * 10000.0f)) * 1099511628211ULL;
    return h;
}
