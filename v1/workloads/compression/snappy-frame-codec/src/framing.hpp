#pragma once

#include <cstddef>
#include <cstdint>
#include <string>

namespace snappy_frame {

constexpr uint8_t kChunkStreamIdentifier = 0xFF;
constexpr uint8_t kChunkCompressedData = 0x00;
constexpr uint8_t kChunkUncompressedData = 0x01;
constexpr uint8_t kChunkPadding = 0xFE;

constexpr size_t kMaxFrameChunkSize = 16384; // <= 65536 per Snappy framing spec

uint32_t crc32c(const uint8_t* data, size_t len);
uint32_t mask_checksum(uint32_t crc);

struct FrameStats {
    uint32_t compressed_chunks = 0;
    uint32_t uncompressed_chunks = 0;
    uint32_t skipped_chunks = 0;
    uint32_t last_masked_crc = 0;
};

bool encode_framed(const uint8_t* input,
                   size_t input_len,
                   std::string* out_frame,
                   size_t chunk_size,
                   bool emit_padding,
                   FrameStats* stats);

bool decode_framed(const uint8_t* frame,
                   size_t frame_len,
                   std::string* out_plain,
                   FrameStats* stats);

} // namespace snappy_frame
