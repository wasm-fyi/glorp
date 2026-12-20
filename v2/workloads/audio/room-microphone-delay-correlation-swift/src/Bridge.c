#include "kiss_fft.h"
#include "glorp_shim.h"

void *make_plan(int inverse) {
    return kiss_fft_alloc(512, inverse, 0, 0);
}

void apply_plan(void *plan, const void *input, void *output) {
    kiss_fft((kiss_fft_cfg)plan, (const kiss_fft_cpx *)input, (kiss_fft_cpx *)output);
}
