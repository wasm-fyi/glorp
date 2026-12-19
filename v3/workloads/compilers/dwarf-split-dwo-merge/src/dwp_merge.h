#ifndef DWP_MERGE_H
#define DWP_MERGE_H

#include <stdint.h>
#include <stddef.h>

#define DWP_SEC_INFO 0
#define DWP_SEC_TYPES 1
#define DWP_SEC_ABBREV 2
#define DWP_SEC_STR_OFFSETS 3
#define DWP_SEC_LINE 4
#define DWP_NUM_COLS 5

typedef struct {
    uint32_t offset;
    uint32_t size;
} DwoSlice;

typedef struct {
    uint64_t type_sig;
    uint32_t type_offset;
    uint32_t length;
    uint8_t payload[24];
} DwoTypeUnit;

typedef struct {
    uint64_t dwo_id;
    DwoSlice slices[DWP_NUM_COLS];
    uint32_t n_tus;
    DwoTypeUnit tus[6];
} DwoUnitInput;

/* DWARF5 .debug_cu_index / .debug_tu_index in-memory representation */
typedef struct {
    uint16_t version;
    uint16_t padding;
    uint32_t section_count;
    uint32_t unit_count;
    uint32_t slot_count;
    uint64_t *signatures;       /* [slot_count] */
    uint32_t *indices;          /* [slot_count], 1-based into row tables */
    uint32_t *col_ids;          /* [section_count] */
    uint32_t *offsets;          /* [unit_count * section_count] */
    uint32_t *sizes;            /* [unit_count * section_count] */
} DwpIndex;

typedef struct {
    uint64_t sig;
    uint32_t merged_offset;
    uint32_t length;
    uint32_t type_offset;
    uint32_t ref_count;
    uint32_t abbrev_off;
    uint32_t abbrev_sz;
    uint8_t occupied;
} TuDedupSlot;

__attribute__((import_module("ec_const"), import_name("dwp_layout_magic")))
uint32_t ec_dwp_layout_magic(void);

uint32_t run_dwarf_dwp_merge(void);

#endif
