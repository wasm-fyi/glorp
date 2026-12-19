#ifndef KECCAK_MERLIN_H
#define KECCAK_MERLIN_H

#include "bn254_curve.h"
#include <stddef.h>

typedef struct {
    uint64_t st[25];
    uint32_t counter;
} merlin_transcript_t;

void keccak256(uint8_t out[32], const uint8_t *in, size_t len);

void merlin_init(merlin_transcript_t *tr, const char *domain);
void merlin_append_bytes(merlin_transcript_t *tr, const char *label, const uint8_t *data, size_t len);
void merlin_append_fr(merlin_transcript_t *tr, const char *label, const u256_t *fr_mont);
void merlin_append_g1(merlin_transcript_t *tr, const char *label, const g1_aff_t *pt);
void merlin_challenge_fr(merlin_transcript_t *tr, const char *label, u256_t *fr_mont_out);

#endif
