#include "glorp_shim.h"
#include "crc32c.h"
#include "kafka_batch.h"
#include <stdio.h>
#include <string.h>

static int verify_crc32c_vectors(void) {
    // RFC 3720 / iSCSI standard CRC32C test vectors
    const uint8_t* s = (const uint8_t*)"123456789";
    if (crc32c_compute(s, 9) != 0xE3069283u) return 0;

    uint8_t zeros[32];
    memset(zeros, 0, sizeof(zeros));
    if (crc32c_compute(zeros, 32) != 0x8A9136AAu) return 0;

    uint8_t ones[32];
    memset(ones, 0xFF, sizeof(ones));
    if (crc32c_compute(ones, 32) != 0x62A8AB43u) return 0;

    return 1;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_crc32c_vectors()) {
        return 0xDEAD0001ULL;
    }

    uint8_t* wire = (uint8_t*)glorp_malloc(131072);
    KafkaRecordInput* recs = (KafkaRecordInput*)glorp_malloc(sizeof(KafkaRecordInput) * 64);
    KafkaHeader* hdrs = (KafkaHeader*)glorp_malloc(sizeof(KafkaHeader) * 128);
    uint8_t* str_pool = (uint8_t*)glorp_malloc(65536);
    if (!wire || !recs || !hdrs || !str_pool) return 0xDEAD0002ULL;

    static const uint16_t codecs[3] = { KAFKA_CODEC_NONE, KAFKA_CODEC_GZIP, KAFKA_CODEC_LZ4 };
    static const char* topics[3] = { "orders.events", "payments.ledger", "telemetry.spans" };

    uint64_t total_hash = glorp_fnv1a64_init();
    uint64_t rng = 0x4B41464B41563230ULL;

    for (int b = 0; b < 18; b++) {
        size_t sp = 0;
        int32_t num_recs = 24 + (b % 4) * 8;
        int64_t base_ts = 1766000000000LL + (int64_t)b * 5000LL;
        int64_t max_ts = base_ts;

        for (int32_t i = 0; i < num_recs; i++) {
            uint64_t r0 = glorp_splitmix64(&rng);
            uint8_t* kp = str_pool + sp;
            int klen = snprintf((char*)kp, 64, "tenant-%03u/key-%04d", (unsigned)(r0 & 31u), i);
            sp += (size_t)klen + 1;

            uint8_t* vp = str_pool + sp;
            int vlen = snprintf(
                (char*)vp, 512,
                "{\"topic\":\"%s\",\"partition\":%d,\"seq\":%d,\"amount_cents\":%llu,\"region\":\"eu-central-1\",\"status\":\"committed\",\"trace\":\"%016llx\"}",
                topics[b % 3], b % 6, i, (unsigned long long)(100 + (r0 & 0xFFFFu)), (unsigned long long)r0
            );
            sp += (size_t)vlen + 1;

            int hbase = i * 2;
            uint8_t* hk0 = (uint8_t*)"x-schema-id";
            uint8_t* hv0 = str_pool + sp;
            int hv0l = snprintf((char*)hv0, 32, "v%d", 1 + (b & 3));
            sp += (size_t)hv0l + 1;

            uint8_t* hk1 = (uint8_t*)"x-producer-region";
            uint8_t* hv1 = (uint8_t*)((b & 1) ? "us-east-1" : "eu-west-1");

            hdrs[hbase + 0] = (KafkaHeader){ hk0, 11, hv0, (size_t)hv0l };
            hdrs[hbase + 1] = (KafkaHeader){ hk1, 17, hv1, 9 };

            int64_t tdelta = (int64_t)(i * 15 + (int32_t)(r0 & 7u));
            if (base_ts + tdelta > max_ts) max_ts = base_ts + tdelta;

            recs[i] = (KafkaRecordInput){
                .timestamp_delta = tdelta,
                .offset_delta = i,
                .key = kp,
                .key_len = klen,
                .val = vp,
                .val_len = vlen,
                .headers = &hdrs[hbase],
                .num_headers = 2,
            };
        }

        KafkaBatchMeta meta = {
            .base_offset = (int64_t)b * 100LL,
            .partition_leader_epoch = 7 + (b % 3),
            .attributes = codecs[b % 3] | KAFKA_ATTR_TRANSACTIONAL,
            .base_timestamp = base_ts,
            .max_timestamp = max_ts,
            .producer_id = 900100LL + (b % 4),
            .producer_epoch = (int16_t)(1 + (b / 6)),
            .base_sequence = b * 64,
        };

        size_t wlen = kafka_encode_batch(&meta, recs, num_recs, wire, 131072);
        if (wlen == 0) return 0xDEAD0003ULL;

        total_hash = glorp_fnv1a64_bytes(total_hash, wire, wlen);

        uint64_t dec_hash = 0;
        int32_t ratio_bps = 0;
        int32_t dec_cnt = 0;
        if (!kafka_decode_and_verify_batch(wire, wlen, &dec_hash, &ratio_bps, &dec_cnt)) {
            return 0xDEAD0004ULL;
        }
        if (dec_cnt != num_recs) return 0xDEAD0005ULL;
        total_hash = glorp_fnv1a64_u64(total_hash, dec_hash ^ (uint64_t)(uint32_t)ratio_bps);
    }

    // Encode & verify a Kafka Control Batch (COMMIT marker: key=[0,0,0,1], val=[0,0,0,0,0,0])
    uint8_t ctrl_key[4] = { 0, 0, 0, 1 };
    uint8_t ctrl_val[6] = { 0, 0, 0, 0, 0, 0 };
    KafkaRecordInput ctrl_rec = {
        .timestamp_delta = 0,
        .offset_delta = 0,
        .key = ctrl_key,
        .key_len = 4,
        .val = ctrl_val,
        .val_len = 6,
        .headers = NULL,
        .num_headers = 0,
    };
    KafkaBatchMeta ctrl_meta = {
        .base_offset = 1800,
        .partition_leader_epoch = 8,
        .attributes = KAFKA_CODEC_NONE | KAFKA_ATTR_TRANSACTIONAL | KAFKA_ATTR_CONTROL,
        .base_timestamp = 1766000900000LL,
        .max_timestamp = 1766000900000LL,
        .producer_id = 900100LL,
        .producer_epoch = 2,
        .base_sequence = -1,
    };
    size_t clen = kafka_encode_batch(&ctrl_meta, &ctrl_rec, 1, wire, 131072);
    if (clen == 0) return 0xDEAD0006ULL;
    uint64_t ctrl_h = 0;
    int32_t ctrl_ratio = 0, ctrl_cnt = 0;
    if (!kafka_decode_and_verify_batch(wire, clen, &ctrl_h, &ctrl_ratio, &ctrl_cnt) || ctrl_cnt != 1) {
        return 0xDEAD0007ULL;
    }
    total_hash = glorp_fnv1a64_u64(total_hash, ctrl_h);

    return total_hash;
}
