#pragma once

#include "crc16.hpp"
#include <stdint.h>
#include <stddef.h>

namespace fdc {

static constexpr uint8_t kNumTracks = 8;
static constexpr uint8_t kNumSides = 2;
static constexpr uint16_t kTrackBytes = 6250; // Standard DD 300 RPM MFM track length

struct MfmDiskImage {
    // Raw MFM track byte stream + parallel sync-mark bitmask (1 = 0xA1 sync mark vs normal 0xA1)
    uint8_t tracks[kNumTracks][kNumSides][kTrackBytes];
    uint8_t sync_marks[kNumTracks][kNumSides][kTrackBytes];
    bool write_protected;

    void clear() {
        write_protected = false;
        for (uint8_t t = 0; t < kNumTracks; ++t) {
            for (uint8_t s = 0; s < kNumSides; ++s) {
                for (uint16_t i = 0; i < kTrackBytes; ++i) {
                    tracks[t][s][i] = 0x4Eu;
                    sync_marks[t][s][i] = 0;
                }
            }
        }
    }

    // Helper to build a standard IBM System 34 / Atari ST 9-sector MFM track
    void format_standard_track(uint8_t track, uint8_t side, uint8_t interleave = 1) {
        if (track >= kNumTracks || side >= kNumSides) return;
        uint8_t* buf = tracks[track][side];
        uint8_t* sync = sync_marks[track][side];
        uint16_t pos = 0;

        auto emit = [&](uint8_t b, bool is_sync = false) {
            if (pos < kTrackBytes) {
                buf[pos] = b;
                sync[pos] = is_sync ? 1 : 0;
                ++pos;
            }
        };

        // GAP 1 (60 bytes 0x4E)
        for (int i = 0; i < 60; ++i) emit(0x4Eu);

        for (uint8_t s_idx = 0; s_idx < 9; ++s_idx) {
            uint8_t sec_num = static_cast<uint8_t>(((s_idx * interleave) % 9) + 1);

            // Sync (12 x 0x00) + 3 x 0xA1 sync + IDAM 0xFE
            for (int i = 0; i < 12; ++i) emit(0x00u);
            uint16_t crc = 0xFFFFu;
            for (int i = 0; i < 3; ++i) {
                emit(0xA1u, true);
                crc = crc16_step(crc, 0xA1u);
            }
            emit(0xFEu); crc = crc16_step(crc, 0xFEu);
            emit(track); crc = crc16_step(crc, track);
            emit(side);  crc = crc16_step(crc, side);
            emit(sec_num); crc = crc16_step(crc, sec_num);
            emit(0x02u); crc = crc16_step(crc, 0x02u); // 512 bytes
            emit(static_cast<uint8_t>(crc >> 8));
            emit(static_cast<uint8_t>(crc & 0xFFu));

            // GAP 2 (22 x 0x4E)
            for (int i = 0; i < 22; ++i) emit(0x4Eu);

            // Sync (12 x 0x00) + 3 x 0xA1 sync + DAM 0xFB
            for (int i = 0; i < 12; ++i) emit(0x00u);
            crc = 0xFFFFu;
            for (int i = 0; i < 3; ++i) {
                emit(0xA1u, true);
                crc = crc16_step(crc, 0xA1u);
            }
            emit(0xFBu); crc = crc16_step(crc, 0xFBu);
            for (uint16_t b = 0; b < 512; ++b) {
                uint8_t val = static_cast<uint8_t>((track * 31u + side * 17u + sec_num * 13u + b) & 0xFFu);
                emit(val);
                crc = crc16_step(crc, val);
            }
            emit(static_cast<uint8_t>(crc >> 8));
            emit(static_cast<uint8_t>(crc & 0xFFu));

            // GAP 3 (40 x 0x4E)
            for (int i = 0; i < 40; ++i) emit(0x4Eu);
        }

        while (pos < kTrackBytes) emit(0x4Eu);
    }
};

} // namespace fdc
