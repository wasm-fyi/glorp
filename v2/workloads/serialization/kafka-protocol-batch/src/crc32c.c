#include "crc32c.h"

#define CRC32C_POLY 0x82F63B78u

static uint32_t g_crc_tab[8][256];
static int g_crc_inited = 0;

void crc32c_init(void) {
    if (g_crc_inited) return;
    for (uint32_t i = 0; i < 256; i++) {
        uint32_t c = i;
        for (int k = 0; k < 8; k++) {
            c = (c & 1u) ? ((c >> 1) ^ CRC32C_POLY) : (c >> 1);
        }
        g_crc_tab[0][i] = c;
    }
    for (uint32_t i = 0; i < 256; i++) {
        for (int t = 1; t < 8; t++) {
            uint32_t prev = g_crc_tab[t - 1][i];
            g_crc_tab[t][i] = (prev >> 8) ^ g_crc_tab[0][prev & 0xFFu];
        }
    }
    g_crc_inited = 1;
}

uint32_t crc32c_update(uint32_t crc, const uint8_t* data, size_t len) {
    crc32c_init();
    uint32_t c = ~crc;
    size_t i = 0;
    while (i + 8 <= len) {
        uint32_t lo = (uint32_t)data[i] |
                      ((uint32_t)data[i + 1] << 8) |
                      ((uint32_t)data[i + 2] << 16) |
                      ((uint32_t)data[i + 3] << 24);
        uint32_t hi = (uint32_t)data[i + 4] |
                      ((uint32_t)data[i + 5] << 8) |
                      ((uint32_t)data[i + 6] << 16) |
                      ((uint32_t)data[i + 7] << 24);
        c ^= lo;
        c = g_crc_tab[7][c & 0xFFu] ^
            g_crc_tab[6][(c >> 8) & 0xFFu] ^
            g_crc_tab[5][(c >> 16) & 0xFFu] ^
            g_crc_tab[4][(c >> 24) & 0xFFu] ^
            g_crc_tab[3][hi & 0xFFu] ^
            g_crc_tab[2][(hi >> 8) & 0xFFu] ^
            g_crc_tab[1][(hi >> 16) & 0xFFu] ^
            g_crc_tab[0][(hi >> 24) & 0xFFu];
        i += 8;
    }
    while (i < len) {
        c = (c >> 8) ^ g_crc_tab[0][(c ^ data[i]) & 0xFFu];
        i++;
    }
    return ~c;
}

uint32_t crc32c_compute(const uint8_t* data, size_t len) {
    return crc32c_update(0u, data, len);
}
