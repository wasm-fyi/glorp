#pragma once

#include <stdint.h>
#include <stddef.h>

namespace epic {

constexpr uint32_t MEM_SIZE = 128u * 1024u;
constexpr uint32_t GUARD_ADDR = 0x10000u; // Addresses in [0x10000, 0x11000) are unmapped/guarded for ld8.s testing
constexpr uint32_t GUARD_END  = 0x11000u;
constexpr uint32_t ALAT_SIZE  = 32u;
constexpr uint32_t MAX_BUNDLES = 512u;

// Itanium-style 5-bit bundle templates (encoding M/I/B/L+X units and stop bits)
enum Template : uint8_t {
    TMPL_MII      = 0x00, // M | I | I
    TMPL_MII_STOP = 0x01, // M | I | I ;;
    TMPL_MI_I     = 0x02, // M | I ;; I
    TMPL_MLX      = 0x04, // M | L + X
    TMPL_MMI      = 0x08, // M | M | I
    TMPL_M_MI     = 0x09, // M ;; M | I
    TMPL_MIB      = 0x10, // M | I | B
    TMPL_MBB      = 0x12, // M | B | B
    TMPL_BBB      = 0x16, // B | B | B
    TMPL_MMB      = 0x18, // M | M | B
};

enum EpicOp : uint8_t {
    OP_NOP = 0,
    OP_BREAK,       // halt execution
    // M-unit memory & ALU
    OP_LD8,         // r[a] = mem64[r[c] + sext(b)]
    OP_LD8_S,       // speculative load: sets nat[a]=1 on guarded/bad addr instead of fault
    OP_LD8_A,       // advanced load: inserts (a, addr, 8) into ALAT
    OP_LD8_SA,      // speculative + advanced load
    OP_ST8,         // mem64[r[c] + sext(b)] = r[a]; sweeps & invalidates ALAT aliases via relaxed-SIMD
    OP_CHK_S,       // if nat[a] == 1, branch to bundle index (signed offset in b,c)
    OP_CHK_A_CLR,   // if ALAT miss for reg a, branch to recovery bundle index (and clear entry)
    // I/M-unit ALU
    OP_ADD,         // r[a] = r[b] + r[c]
    OP_SUB,         // r[a] = r[b] - r[c]
    OP_ADDS,        // r[a] = r[c] + sext(b)
    OP_SHLADD,      // r[a] = (r[b] << (d & 3)) + r[c]
    OP_AND,         // r[a] = r[b] & r[c]
    OP_OR,          // r[a] = r[b] | r[c]
    OP_XOR,         // r[a] = r[b] ^ r[c]
    OP_MOV_AR_LC,   // ar_lc = r[b] + sext(c)
    // Compare instructions writing predicate pair (p1=a, p2=b)
    OP_CMP_LT,      // if (i64)r[c] < (i64)r[d]: p1=1,p2=0 else p1=0,p2=1
    OP_CMP_LT_UNC,  // unconditional: clears p1,p2 even if qp==0
    OP_CMP_EQ,      // if r[c] == r[d]: p1=1,p2=0 else p1=0,p2=1
    OP_CMP_EQ_UNC,
    OP_CMP_GT,      // if (i64)r[c] > (i64)r[d]: p1=1,p2=0 else p1=0,p2=1
    // B-unit branches
    OP_BR_COND,     // if qp true, jump to bundle (b<<7)|c
    OP_BR_CLOOP,    // if ar_lc > 0 { ar_lc--; jump to bundle (b<<7)|c }
    OP_BR_CALL,     // br[a] = ip + 1; jump to bundle (b<<7)|c
    OP_BR_RET,      // jump to br[a]
    // L+X long immediate
    OP_MOVL,        // handled specially for TMPL_MLX
};

struct alignas(16) Bundle {
    uint64_t lo;
    uint64_t hi;
};

struct Slot {
    uint8_t qp;
    EpicOp op;
    uint8_t a;
    uint8_t b;
    uint8_t c;
    uint8_t d;
};

struct AlatEntry {
    uint64_t addr;
    uint8_t reg;
    uint8_t valid;
    uint8_t size;
    uint8_t pad;
};

struct Cpu {
    uint64_t gr[128];
    uint8_t nat[128];
    uint64_t pr;        // 64 predicate bits; bit 0 is always 1
    uint64_t br[8];
    uint64_t ar_lc;
    uint64_t ar_pfs;
    uint32_t ip;        // bundle index
    bool halted;
    bool faulted;

    // 32-entry ALAT (16-byte aligned for SIMD128 / relaxed-SIMD sweeps)
    alignas(16) uint32_t alat_reg[ALAT_SIZE];
    alignas(16) uint32_t alat_valid[ALAT_SIZE];
    alignas(16) uint32_t alat_addr_lo[ALAT_SIZE];
    alignas(16) uint32_t alat_addr_hi[ALAT_SIZE];

    Bundle* code;
    uint32_t num_bundles;
    uint8_t* mem;

    // Telemetry
    uint64_t bundles_executed;
    uint64_t slots_executed;
    uint64_t slots_squashed;
    uint64_t stops_hit;
    uint64_t nat_propagations;
    uint64_t nat_recoveries;
    uint64_t alat_inserts;
    uint64_t alat_invalidations;
    uint64_t alat_recoveries;
};

} // namespace epic
