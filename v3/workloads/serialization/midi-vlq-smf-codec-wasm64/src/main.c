#include "smf.h"
#include "glorp_shim.h"
#include <string.h>

#define MIDI_CAP 131072
static uint8_t g_midi_rs[MIDI_CAP];
static uint8_t g_midi_raw[MIDI_CAP];
static uint8_t g_midi_re[MIDI_CAP];

static bool verify_smf_spec_vectors(void) {
    /* 1. SMF 1.0 VLQ canonical test vectors */
    const uint32_t vals[7] = { 0u, 0x40u, 0x7Fu, 0x80u, 0x2000u, 0x3FFFu, 0x0FFFFFFFu };
    const uint8_t expected[7][4] = {
        { 0x00 },
        { 0x40 },
        { 0x7F },
        { 0x81, 0x00 },
        { 0xC0, 0x00 },
        { 0xFF, 0x7F },
        { 0xFF, 0xFF, 0xFF, 0x7F }
    };
    const size_t elens[7] = { 1, 1, 1, 2, 2, 2, 4 };

    uint8_t buf[8];
    for (int i = 0; i < 7; i++) {
        size_t pos = 0;
        if (!smf_write_vlq(vals[i], buf, sizeof(buf), &pos)) return false;
        if (pos != elens[i] || memcmp(buf, expected[i], elens[i]) != 0) return false;
        size_t rpos = 0;
        uint32_t got = 0;
        if (!smf_read_vlq(buf, pos, &rpos, &got) || got != vals[i] || rpos != pos) return false;
    }

    /* 2. Reject non-canonical VLQ (0x80 0x01) */
    const uint8_t bad_vlq[2] = { 0x80u, 0x01u };
    size_t rpos = 0;
    uint32_t tmp = 0;
    if (smf_read_vlq(bad_vlq, 2, &rpos, &tmp)) return false;

    return true;
}

static void build_tempo_map_track(SmfTrack *trk, uint64_t *rng) {
    static const uint8_t TNAME[] = "Conductor";
    smf_track_push_meta(trk, 0u, 0x03u, TNAME, sizeof(TNAME) - 1u);

    /* 4/4 time signature: nn=4, dd=2 (2^2=4), cc=24, bb=8 */
    const uint8_t timesig[4] = { 4u, 2u, 24u, 8u };
    smf_track_push_meta(trk, 0u, 0x58u, timesig, 4u);

    /* Key signature: D major (+2 sharps, 0 major) */
    const uint8_t keysig[2] = { 2u, 0u };
    smf_track_push_meta(trk, 0u, 0x59u, keysig, 2u);

    for (int m = 0; m < 8; m++) {
        uint32_t us_per_beat = 420000u + (uint32_t)(glorp_splitmix64(rng) % 180000u);
        uint8_t tempo[3] = {
            (uint8_t)((us_per_beat >> 16) & 0xFFu),
            (uint8_t)((us_per_beat >> 8) & 0xFFu),
            (uint8_t)(us_per_beat & 0xFFu)
        };
        smf_track_push_meta(trk, m == 0 ? 0u : 1920u, 0x51u, tempo, 3u);
    }

    /* Universal SysEx GM System On */
    const uint8_t gm_on[5] = { 0x7Eu, 0x7Fu, 0x09u, 0x01u, 0xF7u };
    smf_track_push_sysex(trk, 120u, 0xF0u, gm_on, 5u);
    smf_track_push_meta(trk, 480u, 0x2Fu, NULL, 0u);
}

static void build_instrument_track(SmfTrack *trk, uint8_t channel, uint8_t program, uint64_t *rng) {
    uint8_t name[10] = { 'T', 'r', 'k', '_', (uint8_t)('0' + (channel % 10)), '_', 'C', 'h', 'n', (uint8_t)('A' + channel) };
    smf_track_push_meta(trk, 0u, 0x03u, name, sizeof(name));

    /* Program Change (1 data byte) + Volume CC + Pan CC */
    smf_track_push_channel(trk, 0u, (uint8_t)(0xC0u | channel), program & 0x7Fu, 0u);
    smf_track_push_channel(trk, 0u, (uint8_t)(0xB0u | channel), 7u, 100u);
    smf_track_push_channel(trk, 0u, (uint8_t)(0xB0u | channel), 10u, (uint8_t)(32u + (channel * 7u) % 64u));

    /* Dense polyphonic note stream designed to exercise running status + Meta interruption */
    for (int bar = 0; bar < 16; bar++) {
        uint8_t root = (uint8_t)(48u + (glorp_splitmix64(rng) % 24u));
        /* Arpeggio Note On streak (same 0x9n status -> running status compression!) */
        for (int n = 0; n < 4; n++) {
            uint8_t note = (uint8_t)(root + n * 4);
            uint8_t vel = (uint8_t)(72u + (glorp_splitmix64(rng) % 48u));
            smf_track_push_channel(trk, n == 0 ? 120u : 60u, (uint8_t)(0x90u | channel), note, vel);
        }
        /* Periodic Meta lyric/marker cancelling running status mid-stream */
        if ((bar & 3) == 1) {
            uint8_t marker[6] = { 'B', 'A', 'R', '_', (uint8_t)('0' + (bar / 10)), (uint8_t)('0' + (bar % 10)) };
            smf_track_push_meta(trk, 30u, 0x06u, marker, 6u);
        }
        /* Note Off via 0x9n vel=0 (classic MIDI running-status trick) or 0x8n */
        for (int n = 0; n < 4; n++) {
            uint8_t note = (uint8_t)(root + n * 4);
            uint8_t st = ((bar & 1) == 0) ? (uint8_t)(0x90u | channel) : (uint8_t)(0x80u | channel);
            uint8_t vel = ((bar & 1) == 0) ? 0u : 64u;
            smf_track_push_channel(trk, 180u, st, note, vel);
        }
        /* Pitch bend modulation */
        uint16_t bend = (uint16_t)(8192u + (int)((glorp_splitmix64(rng) % 1024u) - 512u));
        smf_track_push_channel(trk, 15u, (uint8_t)(0xE0u | channel), (uint8_t)(bend & 0x7Fu), (uint8_t)((bend >> 7) & 0x7Fu));
    }

    smf_track_push_meta(trk, 240u, 0x2Fu, NULL, 0u);
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    if (!verify_smf_spec_vectors()) return 0xDEAD0001ULL;

    uint64_t checksum = glorp_fnv1a64_init();
    uint64_t rng = 0x4d4944495f534d46ULL; /* "MIDI_SMF" */

    for (int round = 0; round < 10; round++) {
        glorp_heap_reset();

        SmfFile song;
        smf_file_init(&song, 1u, 480u, 5u); /* Format 1, 480 PPQN, 1 conductor + 4 instrument tracks */
        build_tempo_map_track(&song.tracks[0], &rng);
        for (size_t ch = 0; ch < 4; ch++) {
            build_instrument_track(&song.tracks[ch + 1], (uint8_t)(ch * 2u), (uint8_t)(round * 7 + ch * 11), &rng);
        }

        size_t len_rs = 0, len_raw = 0;
        if (!smf_encode(&song, true, g_midi_rs, MIDI_CAP, &len_rs)) return 0xDEAD0002ULL;
        if (!smf_encode(&song, false, g_midi_raw, MIDI_CAP, &len_raw)) return 0xDEAD0003ULL;

        /* Running status MUST strictly save bytes compared to explicit status */
        if (len_rs >= len_raw) return 0xDEAD0004ULL;

        checksum = glorp_fnv1a64_bytes(checksum, g_midi_rs, len_rs);

        SmfFile dec_rs, dec_raw;
        if (!smf_decode(g_midi_rs, len_rs, &dec_rs)) return 0xDEAD0005ULL;
        if (!smf_decode(g_midi_raw, len_raw, &dec_raw)) return 0xDEAD0006ULL;

        if (!smf_files_equal(&song, &dec_rs) || !smf_files_equal(&song, &dec_raw)) {
            return 0xDEAD0007ULL;
        }

        size_t len_re = 0;
        if (!smf_encode(&dec_rs, true, g_midi_re, MIDI_CAP, &len_re)) return 0xDEAD0008ULL;
        if (len_re != len_rs || memcmp(g_midi_rs, g_midi_re, len_rs) != 0) return 0xDEAD0009ULL;

        checksum = smf_hash_file(checksum, &dec_rs);
        checksum = glorp_fnv1a64_u64(checksum, (uint64_t)(len_raw - len_rs));
    }

    return checksum;
}
