#pragma once
#include <stddef.h>
#include <stdint.h>
#include "opcode_lut.hpp"

struct DisasmResult {
    uint32_t total_insns;
    uint32_t func_count;
    uint32_t text_len;
    uint32_t cat_counts[static_cast<size_t>(InsnCat::NumCats)];
    bool ok;
};

DisasmResult disassemble_wasm2_module(
    const uint8_t* bytes,
    size_t len,
    char* text_out,
    size_t text_cap
);
