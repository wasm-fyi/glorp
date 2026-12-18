#ifndef CORPUS_H
#define CORPUS_H

#include <stdint.h>
#include "lzjb.h"

static inline uint32_t splitmix32(uint32_t s) {
    uint32_t z = s + 0x9E3779B9u;
    z = (z ^ (z >> 16)) * 0x85EBCA6Bu;
    z = (z ^ (z >> 13)) * 0xC2B2AE35u;
    return z ^ (z >> 16);
}

static inline void generate_zfs_block(uint32_t profile, uint8_t *buf) {
    if (profile == 0u) {
        /* ZFS dnode metadata block: 512-byte zero-padded records with block pointers */
        for (uint32_t i = 0; i < LZJB_BLOCK_SIZE; ++i) {
            uint32_t off = i & 511u;
            uint32_t rec = i >> 9;
            if (off < 16u) {
                buf[i] = (uint8_t)((rec * 17u + off) & 0xFFu);
            } else if (off < 128u) {
                buf[i] = (uint8_t)((off & 7u) == 0u ? (rec ^ 0xA5u) : 0u);
            } else if (off < 192u) {
                buf[i] = (uint8_t)(0x40u + (off & 0x0Fu));
            } else {
                buf[i] = 0u; /* Long zero runs -> 66-byte max matches */
            }
        }
    } else if (profile == 1u) {
        /* ZFS extent & directory block: repeated path prefixes + timestamps */
        static const char entry[] = "/var/log/zfs/pool0/dataset-01/segment-";
        uint32_t elen = sizeof(entry) - 1u;
        uint32_t rng = 0x11223344u;
        for (uint32_t i = 0; i < LZJB_BLOCK_SIZE; ++i) {
            uint32_t slot = i & 63u;
            if (slot < elen) {
                buf[i] = (uint8_t)entry[slot];
            } else if (slot < 48u) {
                rng = splitmix32(rng);
                buf[i] = (uint8_t)('0' + ((i >> 6) + (slot - elen)) % 10u);
            } else {
                buf[i] = (uint8_t)((slot == 63u) ? '\n' : ' ');
            }
        }
    } else if (profile == 2u) {
        /* Moderate-entropy structured telemetry (exercises multi-chunk 64B bitmap headers) */
        uint32_t rng = 0x55AA33CCu;
        for (uint32_t i = 0; i < LZJB_BLOCK_SIZE; ++i) {
            if ((i & 31u) < 12u) {
                buf[i] = (uint8_t)('a' + (i & 7u));
            } else {
                rng = splitmix32(rng);
                buf[i] = (uint8_t)(0x20u + (rng & 0x3Fu));
            }
        }
    } else {
        /* High-entropy encrypted-like block (triggers incompressible fallback) */
        uint32_t rng = 0xCAFEBABEu;
        for (uint32_t i = 0; i < LZJB_BLOCK_SIZE; ++i) {
            rng = splitmix32(rng);
            buf[i] = (uint8_t)(rng ^ (rng >> 13));
        }
    }
}

#endif /* CORPUS_H */
