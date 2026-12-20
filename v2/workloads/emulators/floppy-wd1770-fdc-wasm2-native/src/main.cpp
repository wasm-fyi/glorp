#include "glorp_shim.h"
#include "wd1770.hpp"
#include <stdint.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void* operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

using namespace fdc;

static inline uint64_t fnv_mix(uint64_t h, uint64_t v) {
    h ^= v;
    return h * 1099511628211ULL;
}

static uint8_t wait_command(Wd1770& fdc, uint8_t* rx_buf, uint32_t max_rx, uint32_t& rx_len,
                            const uint8_t* tx_buf, uint32_t tx_len) {
    uint32_t tx_idx = 0;
    rx_len = 0;
    for (uint32_t guard = 0; guard < 120000; ++guard) {
        fdc.tick(1);
        if (fdc.drq()) {
            if (tx_buf && tx_idx < tx_len) {
                fdc.write_reg(3, tx_buf[tx_idx++]);
            } else {
                uint8_t b = fdc.read_reg(3);
                if (rx_buf && rx_len < max_rx) {
                    rx_buf[rx_len++] = b;
                }
            }
        }
        if (fdc.intrq()) {
            return fdc.read_reg(0);
        }
    }
    return fdc.read_reg(0);
}

static uint32_t build_format_track_stream(uint8_t track, uint8_t side, uint8_t* out, uint32_t cap) {
    uint32_t p = 0;
    auto push = [&](uint8_t b) {
        if (p < cap) out[p++] = b;
    };
    for (int i = 0; i < 60; ++i) push(0x4Eu);
    for (uint8_t s = 1; s <= 9; ++s) {
        for (int i = 0; i < 12; ++i) push(0x00u);
        for (int i = 0; i < 3; ++i) push(0xF5u); // 0xA1 sync + reset CRC
        push(0xFEu);
        push(track);
        push(side);
        push(s);
        push(0x02u);
        push(0xF7u); // Emit 2-byte CRC16
        for (int i = 0; i < 22; ++i) push(0x4Eu);
        for (int i = 0; i < 12; ++i) push(0x00u);
        for (int i = 0; i < 3; ++i) push(0xF5u);
        push(0xFBu);
        for (int b = 0; b < 512; ++b) {
            push(static_cast<uint8_t>((track * 19u + side * 7u + s * 29u + b) & 0xFFu));
        }
        push(0xF7u);
        for (int i = 0; i < 40; ++i) push(0x4Eu);
    }
    while (p < kTrackBytes) push(0x4Eu);
    return p;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    auto* disk = new MfmDiskImage();
    auto* fdc = new Wd1770();
    auto* fmt_stream = new uint8_t[kTrackBytes];
    auto* xfer_buf = new uint8_t[2048];

    disk->clear();
    for (uint8_t t = 0; t < kNumTracks; ++t) {
        disk->format_standard_track(t, 0, 2);
        disk->format_standard_track(t, 1, 2);
    }
    fdc->init(disk);

    uint64_t hash = 14695981039346656037ULL;
    uint32_t rx_len = 0;

    // 1. Seek to track 5 with verify (V=1, 6ms rate), then step out to track 3
    fdc->write_reg(3, 5);
    fdc->write_reg(0, 0x14u); // SEEK + V
    hash = fnv_mix(hash, wait_command(*fdc, nullptr, 0, rx_len, nullptr, 0));
    hash = fnv_mix(hash, fdc->physical_track());

    fdc->write_reg(0, 0x74u); // STEP_OUT + U + V
    hash = fnv_mix(hash, wait_command(*fdc, nullptr, 0, rx_len, nullptr, 0));
    fdc->write_reg(0, 0x74u); // STEP_OUT + U + V -> track 3
    hash = fnv_mix(hash, wait_command(*fdc, nullptr, 0, rx_len, nullptr, 0));
    hash = fnv_mix(hash, fdc->physical_track());

    // 2. WRITE_TRACK formatting track 3 side 1 using WD1770 format tokens (0xF5/0xF7)
    fdc->select_side(1);
    uint32_t fmt_len = build_format_track_stream(3, 1, fmt_stream, kTrackBytes);
    fdc->write_reg(0, 0xF0u); // WRITE_TRACK
    hash = fnv_mix(hash, wait_command(*fdc, nullptr, 0, rx_len, fmt_stream, fmt_len));

    // 3. READ_ADDRESS on track 3 side 1
    fdc->write_reg(0, 0xC0u);
    hash = fnv_mix(hash, wait_command(*fdc, xfer_buf, 16, rx_len, nullptr, 0));
    for (uint32_t i = 0; i < rx_len; ++i) {
        hash = fnv_mix(hash, xfer_buf[i]);
    }

    // 4. Multi-sector WRITE_SECTOR (sectors 2, 3, 4 on track 3 side 1)
    for (uint32_t i = 0; i < 1536; ++i) {
        xfer_buf[i] = static_cast<uint8_t>((i * 41u + (i >> 4) * 13u + 0xA3u) & 0xFFu);
    }
    fdc->write_reg(2, 2); // Sector 2
    fdc->write_reg(0, 0xB0u); // Multi-sector Write
    hash = fnv_mix(hash, wait_command(*fdc, nullptr, 0, rx_len, xfer_buf, 1536));

    // 5. Write sector 6 with Deleted Data Address Mark (0xF8 via flag a0=1 -> 0xA1)
    for (uint32_t i = 0; i < 512; ++i) {
        xfer_buf[i] = static_cast<uint8_t>((i ^ 0x5Au) + 3u);
    }
    fdc->write_reg(2, 6);
    fdc->write_reg(0, 0xA1u); // Write sector, deleted DAM
    hash = fnv_mix(hash, wait_command(*fdc, nullptr, 0, rx_len, xfer_buf, 512));

    // 6. Multi-sector READ_SECTOR back for sectors 2, 3, 4 and single read of deleted sector 6
    fdc->write_reg(2, 2);
    fdc->write_reg(0, 0x90u); // Multi-sector Read
    hash = fnv_mix(hash, wait_command(*fdc, xfer_buf, 2048, rx_len, nullptr, 0));
    hash = fnv_mix(hash, rx_len);
    for (uint32_t i = 0; i < rx_len; ++i) {
        hash = fnv_mix(hash, xfer_buf[i]);
    }

    fdc->write_reg(2, 6);
    fdc->write_reg(0, 0x80u);
    hash = fnv_mix(hash, wait_command(*fdc, xfer_buf, 2048, rx_len, nullptr, 0));
    for (uint32_t i = 0; i < rx_len; ++i) {
        hash = fnv_mix(hash, xfer_buf[i]);
    }

    // 7. Corrupt 1 bit in sector 5 on track 3 side 1 to verify CRC-16 error detection
    disk->tracks[3][1][2700] ^= 0x04u;
    fdc->write_reg(2, 5);
    fdc->write_reg(0, 0x80u);
    uint8_t crc_status = wait_command(*fdc, xfer_buf, 2048, rx_len, nullptr, 0);
    hash = fnv_mix(hash, crc_status);

    // 8. FORCE_INTERRUPT mid-READ_TRACK + RESTORE to track 0
    fdc->write_reg(0, 0xE0u); // READ_TRACK
    fdc->tick(128);
    fdc->write_reg(0, 0xD8u); // FORCE_INTERRUPT immediate
    hash = fnv_mix(hash, fdc->read_reg(0));

    fdc->write_reg(0, 0x04u); // RESTORE + V
    hash = fnv_mix(hash, wait_command(*fdc, nullptr, 0, rx_len, nullptr, 0));
    hash = fnv_mix(hash, fdc->physical_track());
    hash = fnv_mix(hash, fdc->step_pulses());
    hash = fnv_mix(hash, fdc->intrq_count());

    delete[] xfer_buf;
    delete[] fmt_stream;
    delete fdc;
    delete disk;

    return hash;
}
