#ifndef KAFKA_BATCH_H
#define KAFKA_BATCH_H

#include <stddef.h>
#include <stdint.h>

#define KAFKA_MAGIC_V2 2
#define KAFKA_BATCH_HEADER_SIZE 61

#define KAFKA_CODEC_NONE 0
#define KAFKA_CODEC_GZIP 1
#define KAFKA_CODEC_LZ4  3

#define KAFKA_ATTR_TRANSACTIONAL 0x0010u
#define KAFKA_ATTR_CONTROL       0x0020u

typedef struct {
    const uint8_t* key;
    size_t key_len;
    const uint8_t* val;
    size_t val_len;
} KafkaHeader;

typedef struct {
    int64_t timestamp_delta;
    int32_t offset_delta;
    const uint8_t* key;
    int32_t key_len; // -1 for null
    const uint8_t* val;
    int32_t val_len; // -1 for null
    const KafkaHeader* headers;
    int32_t num_headers;
} KafkaRecordInput;

typedef struct {
    int64_t base_offset;
    int32_t partition_leader_epoch;
    uint16_t attributes;
    int64_t base_timestamp;
    int64_t max_timestamp;
    int64_t producer_id;
    int16_t producer_epoch;
    int32_t base_sequence;
} KafkaBatchMeta;

// Encodes a Kafka v2 RecordBatch (header + compressed/uncompressed records + CRC32C).
// Returns total encoded batch bytes, or 0 on error.
size_t kafka_encode_batch(
    const KafkaBatchMeta* meta,
    const KafkaRecordInput* records,
    int32_t num_records,
    uint8_t* out_buf,
    size_t out_cap
);

// Decodes and verifies a Kafka v2 RecordBatch (magic, batchLength, CRC32C, decompression,
// varint records & headers), returning 1 on success and updating `out_hash` & `out_ratio_bps`.
int kafka_decode_and_verify_batch(
    const uint8_t* batch,
    size_t batch_bytes,
    uint64_t* out_hash,
    int32_t* out_ratio_bps,
    int32_t* out_records
);

#endif
