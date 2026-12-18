#include "conv2d.h"

static ConvWorkspace g_ws;

__attribute__((export_name("benchmark")))
uint32_t benchmark(void) {
    uint32_t acc = 0x811C9DC5u;
    for (uint32_t round = 0; round < 2; round++) {
        conv_init_weights_and_input(&g_ws, 0x13579BDFu + round * 0x9E3779B9u);
        conv2d_int8_3x3(&g_ws);
        depthwise_conv2d_q15(&g_ws);
        pointwise_fma_residual(&g_ws);
        uint32_t h = conv_pool_and_checksum(&g_ws);
        acc = (acc ^ h) * 16777619u;
    }
    return acc;
}
