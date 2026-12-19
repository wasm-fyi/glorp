#ifndef DPHP_DPOP_H
#define DPHP_DPOP_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include "glorp_shim.h"

#ifdef __cplusplus
extern "C" {
#endif

void sha256_hash(const uint8_t *data, size_t len, uint8_t out[32]);

int32_t dpop_guard_check(int32_t err_code);

#ifdef __cplusplus
}
#endif

#endif
