#ifndef RSP_H
#define RSP_H

#include <stdint.h>
#include <stdbool.h>
#include <wasm_simd128.h>

#define RSP_DMEM_SIZE 4096
#define RSP_IMEM_SIZE 4096

typedef union {
    v128_t vec;
    int16_t s16[8];
    uint16_t u16[8];
    uint8_t u8[16];
} rsp_vpr_t;

typedef struct {
    uint8_t dmem[RSP_DMEM_SIZE];
    uint8_t imem[RSP_IMEM_SIZE];

    uint32_t gpr[32];
    uint32_t pc;
    uint32_t next_pc;
    bool branch_pending;
    bool halted;

    rsp_vpr_t vpr[32];
    /* 48-bit 8-lane accumulator: acc_hi (bits 47..32), acc_md (31..16), acc_lo (15..0) */
    int16_t acc_hi[8];
    uint16_t acc_md[8];
    uint16_t acc_lo[8];

    uint16_t vco;
    uint16_t vcc;
    uint8_t vce;

    int32_t div_in;
    int32_t div_out;
    bool div_dp;

    uint64_t su_cycles;
    uint64_t vu_ops;
    uint64_t vmem_ops;
} rsp_state_t;

void rsp_reset(rsp_state_t *rsp);

/* Big-endian DMEM helpers */
static inline uint8_t rsp_dmem_r8(const rsp_state_t *r, uint32_t addr) {
    return r->dmem[addr & 0xFFFu];
}
static inline void rsp_dmem_w8(rsp_state_t *r, uint32_t addr, uint8_t v) {
    r->dmem[addr & 0xFFFu] = v;
}
static inline uint16_t rsp_dmem_r16(const rsp_state_t *r, uint32_t addr) {
    uint32_t a = addr & 0xFFFu;
    return ((uint16_t)r->dmem[a] << 8) | r->dmem[(a + 1u) & 0xFFFu];
}
static inline void rsp_dmem_w16(rsp_state_t *r, uint32_t addr, uint16_t v) {
    uint32_t a = addr & 0xFFFu;
    r->dmem[a] = (uint8_t)(v >> 8);
    r->dmem[(a + 1u) & 0xFFFu] = (uint8_t)(v & 0xFFu);
}
static inline uint32_t rsp_dmem_r32(const rsp_state_t *r, uint32_t addr) {
    uint32_t a = addr & 0xFFFu;
    return ((uint32_t)r->dmem[a] << 24) |
           ((uint32_t)r->dmem[(a + 1u) & 0xFFFu] << 16) |
           ((uint32_t)r->dmem[(a + 2u) & 0xFFFu] << 8) |
           (uint32_t)r->dmem[(a + 3u) & 0xFFFu];
}
static inline void rsp_dmem_w32(rsp_state_t *r, uint32_t addr, uint32_t v) {
    uint32_t a = addr & 0xFFFu;
    r->dmem[a] = (uint8_t)(v >> 24);
    r->dmem[(a + 1u) & 0xFFFu] = (uint8_t)((v >> 16) & 0xFFu);
    r->dmem[(a + 2u) & 0xFFFu] = (uint8_t)((v >> 8) & 0xFFu);
    r->dmem[(a + 3u) & 0xFFFu] = (uint8_t)(v & 0xFFu);
}

/* VU & SU entrypoints */
void rsp_vu_exec(rsp_state_t *rsp, uint32_t instr);
void rsp_lwc2(rsp_state_t *rsp, uint32_t instr);
void rsp_swc2(rsp_state_t *rsp, uint32_t instr);
uint32_t rsp_cfc2(const rsp_state_t *rsp, uint32_t rd);
void rsp_ctc2(rsp_state_t *rsp, uint32_t rd, uint32_t val);
uint32_t rsp_mfc2(const rsp_state_t *rsp, uint32_t rd, uint32_t e);
void rsp_mtc2(rsp_state_t *rsp, uint32_t rd, uint32_t e, uint32_t val);

void rsp_run(rsp_state_t *rsp, uint32_t max_steps);

#endif
