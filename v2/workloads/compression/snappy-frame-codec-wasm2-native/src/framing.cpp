#include "framing.hpp"
#include "snappy.h"

#include <algorithm>
#include <cstring>
#include <vector>

namespace snappy_frame {

namespace {

constexpr uint32_t kCrc32cPoly = 0x82F63B78u;

struct CrcTable {
    uint32_t entries[256];
    constexpr CrcTable() : entries{} {
        for (uint32_t i = 0; i < 256; ++i) {
            uint32_t c = i;
            for (int k = 0; k < 8; ++k) {
                c = (c & 1u) ? (kCrc32cPoly ^ (c >> 1)) : (c >> 1);
            }
            entries[i] = c;
        }
    }
};

constexpr CrcTable kCrcTable{};

constexpr uint8_t kStreamMagic[10] = {
    0xFF, 0x06, 0x00, 0x00, 's', 'N', 'a', 'P', 'p', 'Y'
};

inline void write_le24(std::string* out, uint32_t v) {
    uint8_t b[3] = {
        static_cast<uint8_t>(v & 0xFFu),
        static_cast<uint8_t>((v >> 8) & 0xFFu),
        static_cast<uint8_t>((v >> 16) & 0xFFu)
    };
    out->append(reinterpret_cast<const char*>(b), 3);
}

inline void write_le32(std::string* out, uint32_t v) {
    uint8_t b[4] = {
        static_cast<uint8_t>(v & 0xFFu),
        static_cast<uint8_t>((v >> 8) & 0xFFu),
        static_cast<uint8_t>((v >> 16) & 0xFFu),
        static_cast<uint8_t>((v >> 24) & 0xFFu)
    };
    out->append(reinterpret_cast<const char*>(b), 4);
}

inline uint32_t read_le24(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16);
}

inline uint32_t read_le32(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

} // namespace

uint32_t crc32c(const uint8_t* data, size_t len) {
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; ++i) {
        crc = kCrcTable.entries[(crc ^ data[i]) & 0xFFu] ^ (crc >> 8);
    }
    return crc ^ 0xFFFFFFFFu;
}

uint32_t mask_checksum(uint32_t crc) {
    return ((crc >> 15) | (crc << 17)) + 0xA282EAD8u;
}

bool encode_framed(const uint8_t* input,
                   size_t input_len,
                   std::string* out_frame,
                   size_t chunk_size,
                   bool emit_padding,
                   FrameStats* stats) {
    out_frame->clear();
    if (stats) *stats = FrameStats{};
    if (chunk_size == 0 || chunk_size > 65536) chunk_size = kMaxFrameChunkSize;

    out_frame->append(reinterpret_cast<const char*>(kStreamMagic), sizeof(kStreamMagic));

    std::vector<char> scratch(snappy::MaxCompressedLength(chunk_size));

    size_t offset = 0;
    while (offset < input_len) {
        size_t take = std::min(chunk_size, input_len - offset);
        const uint8_t* chunk_ptr = input + offset;
        uint32_t masked = mask_checksum(crc32c(chunk_ptr, take));
        if (stats) stats->last_masked_crc = masked;

        size_t comp_len = 0;
        snappy::RawCompress(reinterpret_cast<const char*>(chunk_ptr), take,
                            scratch.data(), &comp_len);

        if (comp_len < take) {
            out_frame->push_back(static_cast<char>(kChunkCompressedData));
            write_le24(out_frame, static_cast<uint32_t>(4 + comp_len));
            write_le32(out_frame, masked);
            out_frame->append(scratch.data(), comp_len);
            if (stats) stats->compressed_chunks++;
        } else {
            out_frame->push_back(static_cast<char>(kChunkUncompressedData));
            write_le24(out_frame, static_cast<uint32_t>(4 + take));
            write_le32(out_frame, masked);
            out_frame->append(reinterpret_cast<const char*>(chunk_ptr), take);
            if (stats) stats->uncompressed_chunks++;
        }
        offset += take;
    }

    if (emit_padding) {
        // Align stream length + 4 byte padding header to 16-byte boundary using skippable 0xFE chunk
        size_t pad_len = (16 - ((out_frame->size() + 4) & 15)) & 15;
        if (pad_len > 0) {
            out_frame->push_back(static_cast<char>(kChunkPadding));
            write_le24(out_frame, static_cast<uint32_t>(pad_len));
            for (size_t i = 0; i < pad_len; ++i) out_frame->push_back('\0');
        }
    }

    return true;
}

bool decode_framed(const uint8_t* frame,
                   size_t frame_len,
                   std::string* out_plain,
                   FrameStats* stats) {
    out_plain->clear();
    if (stats) *stats = FrameStats{};

    if (frame_len < sizeof(kStreamMagic) ||
        std::memcmp(frame, kStreamMagic, sizeof(kStreamMagic)) != 0) {
        return false;
    }

    size_t pos = sizeof(kStreamMagic);
    std::vector<char> chunk_out(65536);

    while (pos < frame_len) {
        if (pos + 4 > frame_len) return false;
        uint8_t chunk_type = frame[pos];
        uint32_t chunk_len = read_le24(frame + pos + 1);
        pos += 4;
        if (pos + chunk_len > frame_len) return false;
        const uint8_t* payload = frame + pos;
        pos += chunk_len;

        if (chunk_type == kChunkStreamIdentifier) {
            if (chunk_len != 6 || std::memcmp(payload, kStreamMagic + 4, 6) != 0) {
                return false;
            }
            if (stats) stats->skipped_chunks++;
            continue;
        }

        if (chunk_type == kChunkCompressedData) {
            if (chunk_len < 4) return false;
            uint32_t expected_crc = read_le32(payload);
            const char* comp_ptr = reinterpret_cast<const char*>(payload + 4);
            size_t comp_len = chunk_len - 4;

            size_t plain_len = 0;
            if (!snappy::GetUncompressedLength(comp_ptr, comp_len, &plain_len) ||
                plain_len > 65536) {
                return false;
            }
            if (!snappy::RawUncompress(comp_ptr, comp_len, chunk_out.data())) {
                return false;
            }
            uint32_t actual_crc = mask_checksum(
                crc32c(reinterpret_cast<const uint8_t*>(chunk_out.data()), plain_len));
            if (actual_crc != expected_crc) return false;
            out_plain->append(chunk_out.data(), plain_len);
            if (stats) {
                stats->compressed_chunks++;
                stats->last_masked_crc = actual_crc;
            }
        } else if (chunk_type == kChunkUncompressedData) {
            if (chunk_len < 4 || chunk_len - 4 > 65536) return false;
            uint32_t expected_crc = read_le32(payload);
            const uint8_t* raw_ptr = payload + 4;
            size_t raw_len = chunk_len - 4;
            uint32_t actual_crc = mask_checksum(crc32c(raw_ptr, raw_len));
            if (actual_crc != expected_crc) return false;
            out_plain->append(reinterpret_cast<const char*>(raw_ptr), raw_len);
            if (stats) {
                stats->uncompressed_chunks++;
                stats->last_masked_crc = actual_crc;
            }
        } else if (chunk_type >= 0x80) {
            // Skippable chunks (including 0xFE padding)
            if (stats) stats->skipped_chunks++;
        } else {
            // Reserved unskippable chunk (0x02..0x7F)
            return false;
        }
    }

    return true;
}

} // namespace snappy_frame
