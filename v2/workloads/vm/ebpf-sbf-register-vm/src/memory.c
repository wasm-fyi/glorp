#include "memory.h"
#include "glorp_shim.h"
#include <string.h>

void sbf_mem_init(SbfMemoryMap *mm) {
    mm->rodata_len = SBF_RODATA_SIZE;
    mm->heap_len = SBF_HEAP_SIZE;
    mm->input_len = SBF_INPUT_SIZE;
    mm->rodata = (uint8_t *)glorp_calloc(1, SBF_RODATA_SIZE);
    mm->stack  = (uint8_t *)glorp_calloc(1, SBF_MAX_CALL_DEPTH * SBF_STACK_FRAME_SIZE);
    mm->heap   = (uint8_t *)glorp_calloc(1, SBF_HEAP_SIZE);
    mm->input  = (uint8_t *)glorp_calloc(1, SBF_INPUT_SIZE);
    mm->mem_reads = 0;
    mm->mem_writes = 0;
    mm->bounds_checks = 0;
}

/* Segmented SBF address translation with per-frame stack guard gaps.
 * Returns multi-value {host_ptr, err}. */
__attribute__((noinline))
SbfTranslateRet sbf_mem_translate(SbfMemoryMap *mm, uint64_t vaddr, uint32_t len, bool write_access) {
    SbfTranslateRet ret = { NULL, SBF_ERR_ACCESS_VIOLATION };
    mm->bounds_checks++;

    if (len == 0) {
        ret.host_ptr = mm->heap;
        ret.err = SBF_OK;
        return ret;
    }
    if (vaddr + (uint64_t)len < vaddr) {
        return ret; /* overflow wraparound */
    }

    uint64_t region = vaddr >> 32;
    uint64_t off = vaddr & 0xFFFFFFFFULL;

    if (region == (SBF_MM_RODATA_START >> 32)) {
        if (write_access) return ret; /* read-only segment */
        if (off + len <= mm->rodata_len) {
            ret.host_ptr = mm->rodata + off;
            ret.err = SBF_OK;
        }
        return ret;
    }
    if (region == (SBF_MM_STACK_START >> 32)) {
        /* Stack is laid out as: [Frame 0: 4KB][Guard: 4KB][Frame 1: 4KB][Guard: 4KB]...
         * Stride per frame = SBF_STACK_FRAME_SIZE + SBF_STACK_GAP_SIZE = 8192 bytes.
         * Accessing a guard gap or straddling across a frame boundary traps ACCESS_VIOLATION! */
        uint64_t stride = (uint64_t)(SBF_STACK_FRAME_SIZE + SBF_STACK_GAP_SIZE);
        uint64_t frame_idx = off / stride;
        uint64_t frame_off = off % stride;
        if (frame_idx < SBF_MAX_CALL_DEPTH && frame_off + len <= SBF_STACK_FRAME_SIZE) {
            ret.host_ptr = mm->stack + frame_idx * SBF_STACK_FRAME_SIZE + frame_off;
            ret.err = SBF_OK;
        }
        return ret;
    }
    if (region == (SBF_MM_HEAP_START >> 32)) {
        if (off + len <= mm->heap_len) {
            ret.host_ptr = mm->heap + off;
            ret.err = SBF_OK;
        }
        return ret;
    }
    if (region == (SBF_MM_INPUT_START >> 32)) {
        if (off + len <= mm->input_len) {
            ret.host_ptr = mm->input + off;
            ret.err = SBF_OK;
        }
        return ret;
    }
    return ret;
}

__attribute__((noinline))
SbfLoadRet sbf_mem_load(SbfMemoryMap *mm, uint64_t vaddr, uint32_t width) {
    SbfLoadRet out = { 0, SBF_OK };
    SbfTranslateRet tr = sbf_mem_translate(mm, vaddr, width, false);
    if (tr.err != SBF_OK) {
        out.err = tr.err;
        return out;
    }
    mm->mem_reads++;
    const uint8_t *p = tr.host_ptr;
    uint64_t v = 0;
    if (width == 1) {
        v = p[0];
    } else if (width == 2) {
        v = (uint64_t)p[0] | ((uint64_t)p[1] << 8);
    } else if (width == 4) {
        v = (uint64_t)p[0] | ((uint64_t)p[1] << 8) | ((uint64_t)p[2] << 16) | ((uint64_t)p[3] << 24);
    } else {
        v = (uint64_t)p[0] | ((uint64_t)p[1] << 8) | ((uint64_t)p[2] << 16) | ((uint64_t)p[3] << 24)
          | ((uint64_t)p[4] << 32) | ((uint64_t)p[5] << 40) | ((uint64_t)p[6] << 48) | ((uint64_t)p[7] << 56);
    }
    out.val = v;
    return out;
}

__attribute__((noinline))
uint32_t sbf_mem_store(SbfMemoryMap *mm, uint64_t vaddr, uint32_t width, uint64_t val) {
    SbfTranslateRet tr = sbf_mem_translate(mm, vaddr, width, true);
    if (tr.err != SBF_OK) return tr.err;
    mm->mem_writes++;
    uint8_t *p = tr.host_ptr;
    if (width == 1) {
        p[0] = (uint8_t)val;
    } else if (width == 2) {
        p[0] = (uint8_t)val;
        p[1] = (uint8_t)(val >> 8);
    } else if (width == 4) {
        p[0] = (uint8_t)val;
        p[1] = (uint8_t)(val >> 8);
        p[2] = (uint8_t)(val >> 16);
        p[3] = (uint8_t)(val >> 24);
    } else {
        p[0] = (uint8_t)val;
        p[1] = (uint8_t)(val >> 8);
        p[2] = (uint8_t)(val >> 16);
        p[3] = (uint8_t)(val >> 24);
        p[4] = (uint8_t)(val >> 32);
        p[5] = (uint8_t)(val >> 40);
        p[6] = (uint8_t)(val >> 48);
        p[7] = (uint8_t)(val >> 56);
    }
    return SBF_OK;
}
