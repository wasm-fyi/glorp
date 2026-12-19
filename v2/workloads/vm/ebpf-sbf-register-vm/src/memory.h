#ifndef SBF_MEMORY_H
#define SBF_MEMORY_H

#include "sbf_isa.h"

typedef struct {
    uint8_t *rodata;
    uint32_t rodata_len;
    uint8_t *stack; /* SBF_MAX_CALL_DEPTH * SBF_STACK_FRAME_SIZE */
    uint8_t *heap;
    uint32_t heap_len;
    uint8_t *input;
    uint32_t input_len;
    uint64_t mem_reads;
    uint64_t mem_writes;
    uint64_t bounds_checks;
} SbfMemoryMap;

/* Returned via Wasm multi-value ABI! */
typedef struct {
    uint8_t *host_ptr;
    uint32_t err;
} SbfTranslateRet;

typedef struct {
    uint64_t val;
    uint32_t err;
} SbfLoadRet;

void sbf_mem_init(SbfMemoryMap *mm);
SbfTranslateRet sbf_mem_translate(SbfMemoryMap *mm, uint64_t vaddr, uint32_t len, bool write_access);
SbfLoadRet sbf_mem_load(SbfMemoryMap *mm, uint64_t vaddr, uint32_t width);
uint32_t sbf_mem_store(SbfMemoryMap *mm, uint64_t vaddr, uint32_t width, uint64_t val);

#endif /* SBF_MEMORY_H */
