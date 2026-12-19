#pragma once

#include <stddef.h>
#include <stdint.h>

constexpr int IMG_W = 128;
constexpr int IMG_H = 128;
constexpr size_t N_PIX = static_cast<size_t>(IMG_W) * static_cast<size_t>(IMG_H);
constexpr size_t RGBA_BYTES = N_PIX * 4u;
// Worst-case QOI encoded size: 14 header + 5 bytes/pixel + 8 end marker
constexpr size_t QOI_MAX_BYTES = 14u + N_PIX * 5u + 8u;

void synthesize_bgra_frame(uint32_t scene_id, uint8_t* bgra, int w, int h);
void simd_bgra_to_rgba_premul(const uint8_t* bgra, uint8_t* rgba_out, size_t n_pixels);
void simd_rgba_to_bgra(const uint8_t* rgba, uint8_t* bgra_out, size_t n_pixels);
size_t simd_qoi_encode(const uint8_t* rgba, int w, int h, uint8_t* out_bytes);
bool verify_qoi_with_upstream(const uint8_t* qoi_bytes, size_t qoi_len, const uint8_t* expected_rgba, int w, int h);
