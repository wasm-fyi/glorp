#pragma once

#include <stdint.h>
#include <stddef.h>

namespace fdc {

// CRC-16-CCITT (polynomial 0x1021, initial 0xFFFF) used by WD1770 MFM ID and Data fields
inline uint16_t crc16_step(uint16_t crc, uint8_t byte) {
    crc ^= static_cast<uint16_t>(byte) << 8;
    for (int i = 0; i < 8; ++i) {
        if ((crc & 0x8000u) != 0) {
            crc = static_cast<uint16_t>((crc << 1) ^ 0x1021u);
        } else {
            crc = static_cast<uint16_t>(crc << 1);
        }
    }
    return crc;
}

inline uint16_t crc16_buf(const uint8_t* data, size_t len, uint16_t init = 0xFFFFu) {
    uint16_t crc = init;
    for (size_t i = 0; i < len; ++i) {
        crc = crc16_step(crc, data[i]);
    }
    return crc;
}

} // namespace fdc
