#ifndef WASM_DECODE_H
#define WASM_DECODE_H

#include <stddef.h>
#include <stdint.h>

typedef enum {
    WDEC_OK = 0,
    WDEC_ERR_TRUNCATED = 1,
    WDEC_ERR_BAD_MAGIC = 2,
    WDEC_ERR_BAD_VERSION = 3,
    WDEC_ERR_BAD_SECTION_ID = 4,
    WDEC_ERR_SECTION_ORDER = 5,
    WDEC_ERR_SECTION_DUPLICATE = 6,
    WDEC_ERR_SECTION_SIZE = 7,
    WDEC_ERR_LEB128 = 8,
    WDEC_ERR_BAD_VALTYPE = 9,
    WDEC_ERR_BAD_FUNCTYPE = 10,
    WDEC_ERR_BAD_UTF8 = 11,
    WDEC_ERR_BAD_LIMITS = 12,
    WDEC_ERR_BAD_MUTABILITY = 13,
    WDEC_ERR_BAD_EXPR = 14,
    WDEC_ERR_BAD_KIND = 15,
    WDEC_ERR_CODE_FUNC_MISMATCH = 16,
    WDEC_ERR_BAD_INDEX = 17,
    WDEC_ERR_BAD_OPCODE = 18,
    WDEC_ERR_OOM = 19,
} WasmDecodeStatus;

typedef enum {
    SEC_CUSTOM = 0,
    SEC_TYPE = 1,
    SEC_IMPORT = 2,
    SEC_FUNCTION = 3,
    SEC_TABLE = 4,
    SEC_MEMORY = 5,
    SEC_GLOBAL = 6,
    SEC_EXPORT = 7,
    SEC_START = 8,
    SEC_ELEMENT = 9,
    SEC_CODE = 10,
    SEC_DATA = 11,
} WasmSectionId;

typedef struct {
    uint32_t offset;
    uint32_t size;
    uint8_t id;
    uint8_t seen;
} SectionEntry;

typedef struct {
    uint32_t param_count;
    uint32_t result_count;
    uint64_t sig_hash;
} DecodedFuncType;

typedef struct {
    WasmDecodeStatus status;
    uint32_t error_offset;
    uint32_t section_count;
    uint32_t custom_section_count;
    uint32_t seen_mask;
    uint8_t last_known_id;

    uint32_t type_count;
    uint32_t import_func_count;
    uint32_t import_table_count;
    uint32_t import_mem_count;
    uint32_t import_global_count;
    uint32_t func_count;
    uint32_t table_count;
    uint32_t mem_count;
    uint32_t global_count;
    uint32_t export_count;
    uint32_t has_start;
    uint32_t start_func_idx;
    uint32_t elem_count;
    uint32_t code_count;
    uint32_t data_count;

    uint32_t total_instrs;
    uint32_t total_locals;
    uint32_t padded_leb_count;
    uint64_t structural_hash;

    SectionEntry sections[12];
} DecodedModuleSummary;

WasmDecodeStatus wasm_decode_module(
    const uint8_t *bytes,
    size_t len,
    DecodedModuleSummary *out_summary
);

#endif
