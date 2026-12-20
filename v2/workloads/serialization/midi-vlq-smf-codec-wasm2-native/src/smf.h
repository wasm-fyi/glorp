#ifndef SMF_H
#define SMF_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

typedef enum SmfEventKind {
    SMF_EV_CHANNEL = 0,
    SMF_EV_META    = 1,
    SMF_EV_SYSEX   = 2
} SmfEventKind;

typedef struct SmfEvent {
    uint32_t delta_time; /* 28-bit max: 0x0FFFFFFF */
    SmfEventKind kind;
    uint8_t status;      /* Channel: 0x80..0xEF; Meta: 0xFF; SysEx: 0xF0 or 0xF7 */
    uint8_t data1;       /* Channel byte 1, or Meta type */
    uint8_t data2;       /* Channel byte 2 (if 2-data-byte voice msg) */
    uint8_t *payload;    /* Meta / SysEx payload bytes */
    uint32_t payload_len;
} SmfEvent;

typedef struct SmfTrack {
    SmfEvent *events;
    size_t event_count;
    size_t event_cap;
    uint64_t chunk_checksum;
} SmfTrack;

typedef struct SmfFile {
    uint16_t format;     /* 0, 1, or 2 */
    uint16_t division;   /* PPQN (bit 15 = 0) or SMPTE */
    SmfTrack *tracks;
    size_t track_count;
} SmfFile;

/* VLQ 7-bit variable-length quantity helpers (1..4 bytes, max 0x0FFFFFFF) */
size_t smf_vlq_size(uint32_t v);
bool smf_write_vlq(uint32_t v, uint8_t *out, size_t cap, size_t *pos);
bool smf_read_vlq(const uint8_t *in, size_t len, size_t *pos, uint32_t *out_val);

void smf_file_init(SmfFile *f, uint16_t format, uint16_t division, size_t track_count);
bool smf_track_push_channel(SmfTrack *t, uint32_t delta, uint8_t status, uint8_t d1, uint8_t d2);
bool smf_track_push_meta(SmfTrack *t, uint32_t delta, uint8_t meta_type, const uint8_t *data, uint32_t len);
bool smf_track_push_sysex(SmfTrack *t, uint32_t delta, uint8_t lead_byte, const uint8_t *data, uint32_t len);

bool smf_encode(const SmfFile *f, bool use_running_status, uint8_t *out, size_t cap, size_t *out_len);
bool smf_decode(const uint8_t *in, size_t len, SmfFile *out_file);
bool smf_files_equal(const SmfFile *a, const SmfFile *b);
uint64_t smf_hash_file(uint64_t h, const SmfFile *f);

#endif
