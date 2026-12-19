#pragma once

#include <stddef.h>
#include <stdint.h>

extern "C" {
#include "aes.h"

void eax_mem_reset(void);
void eax_load_slot(int32_t slot, const uint8_t *ptr);
void eax_store_slot(int32_t slot, uint8_t *ptr);
void eax_gf128_double(int32_t src_slot, int32_t dst_slot);
void eax_xor_m0_into_slot(int32_t slot, const uint8_t *ptr);
void eax_omac_pad_xor(int32_t state_slot, const uint8_t *ptr, uint32_t rem);
int32_t eax_finalize_and_verify_tag(uint8_t *tag_ptr, int32_t verify);
}
