#ifndef ED448_H
#define ED448_H

#include <stdint.h>
#include <stddef.h>
#include "gf448.h"

typedef struct {
    gf448_t x;
    gf448_t y;
    gf448_t z;
} ed448_point_t;

void ed448_pubkey(uint8_t pk[57], const uint8_t sk[57]);
void ed448_sign(uint8_t sig[114], const uint8_t sk[57], const uint8_t pk[57], const uint8_t *msg, size_t mlen);
int ed448_verify(const uint8_t pk[57], const uint8_t *msg, size_t mlen, const uint8_t sig[114]);
int ed448_self_check_curve(void);

#endif
