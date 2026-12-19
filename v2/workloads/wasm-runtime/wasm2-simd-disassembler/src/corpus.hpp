#pragma once
#include <stddef.h>
#include <stdint.h>

size_t build_wasm2_corpus_module(uint32_t variant, uint8_t* out, size_t cap);
