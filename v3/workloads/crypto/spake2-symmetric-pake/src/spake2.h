#ifndef GLORP_SPAKE2_H
#define GLORP_SPAKE2_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint8_t ke[16];
    uint8_t ka[16];
    uint8_t kca[32];
    uint8_t kcb[32];
    uint8_t mac_a[32];
    uint8_t mac_b[32];
    int valid;
} spake2_result;

int spake2_run_exchange(
    const uint8_t *id_a, size_t id_a_len,
    const uint8_t *id_b, size_t id_b_len,
    const uint8_t *pw_a, size_t pw_a_len,
    const uint8_t *pw_b, size_t pw_b_len,
    const uint8_t seed_x[32],
    const uint8_t seed_y[32],
    const uint8_t *override_pa,
    const uint8_t *override_pb,
    spake2_result *out_a,
    spake2_result *out_b
);

int spake2_self_test_blinding_points(void);

#endif
