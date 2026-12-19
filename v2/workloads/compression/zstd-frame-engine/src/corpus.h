#ifndef ZSTD_ENGINE_CORPUS_H
#define ZSTD_ENGINE_CORPUS_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    const char *label;
    uint8_t *data;
    size_t size;
    int target_level;
} ZstdCorpus;

size_t corpus_build_json_logs(uint8_t *buf, size_t cap);
size_t corpus_build_source_code(uint8_t *buf, size_t cap);
size_t corpus_build_columnar_metrics(uint8_t *buf, size_t cap);
size_t corpus_build_rpc_dict(uint8_t *buf, size_t cap);
size_t corpus_build_rpc_message(uint8_t *buf, size_t cap, uint32_t msg_id);

#endif
