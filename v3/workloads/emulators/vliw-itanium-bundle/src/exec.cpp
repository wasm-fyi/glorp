#include "exec.hpp"
#include "bundle.hpp"
#include <wasm_simd128.h>

namespace epic {

namespace {

inline int64_t sext7(uint8_t v) {
    return (v & 0x40u) ? int64_t(int8_t(v | 0x80u)) : int64_t(v);
}

inline uint64_t mem_read64(const Cpu& cpu, uint64_t addr) {
    if (addr + 8u > MEM_SIZE) return 0;
    uint64_t v = 0;
    for (int i = 0; i < 8; i++) v |= uint64_t(cpu.mem[addr + i]) << (i * 8);
    return v;
}

inline void mem_write64(Cpu& cpu, uint64_t addr, uint64_t val) {
    if (addr + 8u > MEM_SIZE) return;
    for (int i = 0; i < 8; i++) cpu.mem[addr + i] = uint8_t((val >> (i * 8)) & 0xFFu);
}

inline bool is_guarded_addr(uint64_t addr) {
    return (addr >= GUARD_ADDR && addr < GUARD_END) || (addr + 8u > MEM_SIZE);
}

inline void set_pred(Cpu& cpu, uint8_t p, bool val) {
    if (p == 0 || p >= 64) return;
    const uint64_t bit = 1ULL << p;
    if (val) cpu.pr |= bit;
    else cpu.pr &= ~bit;
}

inline bool get_pred(const Cpu& cpu, uint8_t p) {
    if (p == 0) return true;
    if (p >= 64) return false;
    return (cpu.pr & (1ULL << p)) != 0;
}

inline void write_gr(Cpu& cpu, uint8_t r, uint64_t val, uint8_t nat_bit) {
    if (r == 0 || r >= 128) return;
    cpu.gr[r] = val;
    cpu.nat[r] = nat_bit;
    if (nat_bit) cpu.nat_propagations++;
}

inline void alat_insert(Cpu& cpu, uint8_t reg, uint64_t addr) {
    if (reg == 0) return;
    cpu.alat_inserts++;
    // Reuse existing entry for same register or first invalid slot, else round-robin
    uint32_t slot = (uint32_t(reg) + uint32_t(cpu.alat_inserts)) & (ALAT_SIZE - 1u);
    for (uint32_t i = 0; i < ALAT_SIZE; i++) {
        if (cpu.alat_valid[i] && cpu.alat_reg[i] == reg) {
            slot = i;
            break;
        }
        if (!cpu.alat_valid[i]) {
            slot = i;
            break;
        }
    }
    cpu.alat_reg[slot] = reg;
    cpu.alat_valid[slot] = 1u;
    cpu.alat_addr_lo[slot] = uint32_t(addr & 0xFFFFFFFFu);
    cpu.alat_addr_hi[slot] = uint32_t(addr >> 32);
}

// Relaxed-SIMD parallel 4-way ALAT CAM invalidation sweep on every st8 store
__attribute__((noinline))
void alat_invalidate_addr(Cpu& cpu, uint64_t store_addr) {
    const v128_t v_lo = wasm_i32x4_splat(int32_t(store_addr & 0xFFFFFFFFu));
    const v128_t v_hi = wasm_i32x4_splat(int32_t(store_addr >> 32));
    const v128_t v_zero = wasm_i32x4_splat(0);
    const v128_t v_one = wasm_i32x4_splat(1);

    v128_t hits = wasm_i32x4_splat(0);
    for (uint32_t i = 0; i < ALAT_SIZE; i += 4) {
        v128_t alo = wasm_v128_load(&cpu.alat_addr_lo[i]);
        v128_t ahi = wasm_v128_load(&cpu.alat_addr_hi[i]);
        v128_t val = wasm_v128_load(&cpu.alat_valid[i]);

        v128_t eq_lo = wasm_i32x4_eq(alo, v_lo);
        v128_t eq_hi = wasm_i32x4_eq(ahi, v_hi);
        v128_t is_val = wasm_i32x4_eq(val, v_one);
        v128_t match = wasm_v128_and(wasm_v128_and(eq_lo, eq_hi), is_val);

        // Relaxed-SIMD laneselect: clears valid bit for matching lanes (all-0/all-1 mask)
        v128_t next_val = wasm_i32x4_relaxed_laneselect(v_zero, val, match);
        wasm_v128_store(&cpu.alat_valid[i], next_val);

        v128_t hit_inc = wasm_i32x4_relaxed_laneselect(v_one, v_zero, match);
        hits = wasm_i32x4_add(hits, hit_inc);
    }

    uint32_t total_hits = uint32_t(wasm_i32x4_extract_lane(hits, 0))
                        + uint32_t(wasm_i32x4_extract_lane(hits, 1))
                        + uint32_t(wasm_i32x4_extract_lane(hits, 2))
                        + uint32_t(wasm_i32x4_extract_lane(hits, 3));
    cpu.alat_invalidations += total_hits;
}

__attribute__((noinline))
bool alat_check_and_clear(Cpu& cpu, uint8_t reg) {
    const v128_t v_reg = wasm_i32x4_splat(int32_t(reg));
    const v128_t v_one = wasm_i32x4_splat(1);
    const v128_t v_zero = wasm_i32x4_splat(0);
    v128_t found_vec = wasm_i32x4_splat(0);

    for (uint32_t i = 0; i < ALAT_SIZE; i += 4) {
        v128_t rvec = wasm_v128_load(&cpu.alat_reg[i]);
        v128_t vvec = wasm_v128_load(&cpu.alat_valid[i]);
        v128_t match = wasm_v128_and(wasm_i32x4_eq(rvec, v_reg), wasm_i32x4_eq(vvec, v_one));
        v128_t cleared = wasm_i32x4_relaxed_laneselect(v_zero, vvec, match);
        wasm_v128_store(&cpu.alat_valid[i], cleared);
        found_vec = wasm_v128_or(found_vec, match);
    }
    return wasm_v128_any_true(found_vec);
}

inline uint8_t template_stops_mask(uint8_t tmpl) {
    // Bit i = stop after slot i
    switch (tmpl) {
        case TMPL_MII_STOP: return 0x4u;
        case TMPL_MI_I:     return 0x2u;
        case TMPL_M_MI:     return 0x1u;
        default:            return 0x0u;
    }
}

} // namespace

void cpu_init(Cpu& cpu, Bundle* code, uint32_t num_bundles, uint8_t* mem) {
    for (int i = 0; i < 128; i++) {
        cpu.gr[i] = 0;
        cpu.nat[i] = 0;
    }
    cpu.pr = 1ULL; // p0 is always 1
    for (int i = 0; i < 8; i++) cpu.br[i] = 0;
    cpu.ar_lc = 0;
    cpu.ar_pfs = 0;
    cpu.ip = 0;
    cpu.halted = false;
    cpu.faulted = false;

    for (uint32_t i = 0; i < ALAT_SIZE; i++) {
        cpu.alat_reg[i] = 0;
        cpu.alat_valid[i] = 0;
        cpu.alat_addr_lo[i] = 0;
        cpu.alat_addr_hi[i] = 0;
    }

    cpu.code = code;
    cpu.num_bundles = num_bundles;
    cpu.mem = mem;

    cpu.bundles_executed = 0;
    cpu.slots_executed = 0;
    cpu.slots_squashed = 0;
    cpu.stops_hit = 0;
    cpu.nat_propagations = 0;
    cpu.nat_recoveries = 0;
    cpu.alat_inserts = 0;
    cpu.alat_invalidations = 0;
    cpu.alat_recoveries = 0;
}

void cpu_run(Cpu& cpu, uint32_t max_bundles) {
    while (!cpu.halted && !cpu.faulted && cpu.bundles_executed < max_bundles) {
        if (cpu.ip >= cpu.num_bundles) {
            cpu.faulted = true;
            break;
        }

        const Bundle b = cpu.code[cpu.ip];
        const uint8_t tmpl = bundle_template(b);
        const uint8_t stops = template_stops_mask(tmpl);
        cpu.bundles_executed++;

        uint32_t next_ip = cpu.ip + 1u;
        bool branched = false;

        // Special handling for TMPL_MLX (slot 0 + 64-bit MOVL in slots 1+2)
        if (tmpl == TMPL_MLX) {
            const Slot s0 = unpack_slot(bundle_raw_slot(b, 0));
            const uint64_t k1 = bundle_raw_slot(b, 1);
            const uint64_t k2 = bundle_raw_slot(b, 2);
            const uint8_t qp_mlx = uint8_t((k2 >> 30) & 0x3Fu);
            const uint8_t dst_mlx = uint8_t((k2 >> 23) & 0x7Fu);
            const uint64_t imm64 = k1 | ((k2 & 0x7FFFFFULL) << 41);

            if (s0.op != OP_NOP) {
                if (get_pred(cpu, s0.qp)) {
                    cpu.slots_executed++;
                    if (s0.op == OP_ADDS) {
                        write_gr(cpu, s0.a, cpu.gr[s0.c] + uint64_t(sext7(s0.b)), cpu.nat[s0.c]);
                    }
                } else {
                    cpu.slots_squashed++;
                }
            }
            if (get_pred(cpu, qp_mlx)) {
                cpu.slots_executed++;
                write_gr(cpu, dst_mlx, imm64, 0);
            } else {
                cpu.slots_squashed++;
            }
            cpu.ip = next_ip;
            continue;
        }

        for (int sidx = 0; sidx < 3 && !branched && !cpu.halted && !cpu.faulted; sidx++) {
            if (stops & (1u << sidx)) cpu.stops_hit++;
            const Slot s = unpack_slot(bundle_raw_slot(b, sidx));
            if (s.op == OP_NOP) continue;

            const bool pred_true = get_pred(cpu, s.qp);

            // Unconditional compares clear targets even when qp is false
            if (!pred_true) {
                if (s.op == OP_CMP_LT_UNC || s.op == OP_CMP_EQ_UNC) {
                    set_pred(cpu, s.a, false);
                    set_pred(cpu, s.b, false);
                }
                cpu.slots_squashed++;
                continue;
            }

            cpu.slots_executed++;

            switch (s.op) {
                case OP_NOP:
                    break;
                case OP_BREAK:
                    cpu.halted = true;
                    break;
                case OP_LD8: {
                    const uint64_t addr = cpu.gr[s.c] + uint64_t(sext7(s.b));
                    if (cpu.nat[s.c] || is_guarded_addr(addr)) {
                        cpu.faulted = true;
                    } else {
                        write_gr(cpu, s.a, mem_read64(cpu, addr), 0);
                    }
                    break;
                }
                case OP_LD8_S: {
                    const uint64_t addr = cpu.gr[s.c] + uint64_t(sext7(s.b));
                    if (cpu.nat[s.c] || is_guarded_addr(addr)) {
                        write_gr(cpu, s.a, 0, 1); // Defer exception via NaT bit!
                    } else {
                        write_gr(cpu, s.a, mem_read64(cpu, addr), 0);
                    }
                    break;
                }
                case OP_LD8_A: {
                    const uint64_t addr = cpu.gr[s.c] + uint64_t(sext7(s.b));
                    if (cpu.nat[s.c] || is_guarded_addr(addr)) {
                        cpu.faulted = true;
                    } else {
                        write_gr(cpu, s.a, mem_read64(cpu, addr), 0);
                        alat_insert(cpu, s.a, addr);
                    }
                    break;
                }
                case OP_LD8_SA: {
                    const uint64_t addr = cpu.gr[s.c] + uint64_t(sext7(s.b));
                    if (cpu.nat[s.c] || is_guarded_addr(addr)) {
                        write_gr(cpu, s.a, 0, 1);
                    } else {
                        write_gr(cpu, s.a, mem_read64(cpu, addr), 0);
                        alat_insert(cpu, s.a, addr);
                    }
                    break;
                }
                case OP_ST8: {
                    const uint64_t addr = cpu.gr[s.c] + uint64_t(sext7(s.b));
                    if (cpu.nat[s.a] || cpu.nat[s.c] || is_guarded_addr(addr)) {
                        cpu.faulted = true;
                    } else {
                        mem_write64(cpu, addr, cpu.gr[s.a]);
                        alat_invalidate_addr(cpu, addr);
                    }
                    break;
                }
                case OP_CHK_S: {
                    if (cpu.nat[s.a]) {
                        cpu.nat_recoveries++;
                        next_ip = (uint32_t(s.b) << 7) | uint32_t(s.c);
                        branched = true;
                    }
                    break;
                }
                case OP_CHK_A_CLR: {
                    if (!alat_check_and_clear(cpu, s.a)) {
                        cpu.alat_recoveries++;
                        next_ip = (uint32_t(s.b) << 7) | uint32_t(s.c);
                        branched = true;
                    }
                    break;
                }
                case OP_ADD:
                    write_gr(cpu, s.a, cpu.gr[s.b] + cpu.gr[s.c], cpu.nat[s.b] | cpu.nat[s.c]);
                    break;
                case OP_SUB:
                    write_gr(cpu, s.a, cpu.gr[s.b] - cpu.gr[s.c], cpu.nat[s.b] | cpu.nat[s.c]);
                    break;
                case OP_ADDS:
                    write_gr(cpu, s.a, cpu.gr[s.c] + uint64_t(sext7(s.b)), cpu.nat[s.c]);
                    break;
                case OP_SHLADD:
                    write_gr(cpu, s.a, (cpu.gr[s.b] << (s.d & 3u)) + cpu.gr[s.c], cpu.nat[s.b] | cpu.nat[s.c]);
                    break;
                case OP_AND:
                    write_gr(cpu, s.a, cpu.gr[s.b] & cpu.gr[s.c], cpu.nat[s.b] | cpu.nat[s.c]);
                    break;
                case OP_OR:
                    write_gr(cpu, s.a, cpu.gr[s.b] | cpu.gr[s.c], cpu.nat[s.b] | cpu.nat[s.c]);
                    break;
                case OP_XOR:
                    write_gr(cpu, s.a, cpu.gr[s.b] ^ cpu.gr[s.c], cpu.nat[s.b] | cpu.nat[s.c]);
                    break;
                case OP_MOV_AR_LC:
                    cpu.ar_lc = cpu.gr[s.b] + uint64_t(sext7(s.c));
                    break;
                case OP_CMP_LT:
                case OP_CMP_LT_UNC: {
                    if (cpu.nat[s.c] || cpu.nat[s.d]) {
                        set_pred(cpu, s.a, false);
                        set_pred(cpu, s.b, false);
                    } else {
                        const bool res = int64_t(cpu.gr[s.c]) < int64_t(cpu.gr[s.d]);
                        set_pred(cpu, s.a, res);
                        set_pred(cpu, s.b, !res);
                    }
                    break;
                }
                case OP_CMP_EQ:
                case OP_CMP_EQ_UNC: {
                    if (cpu.nat[s.c] || cpu.nat[s.d]) {
                        set_pred(cpu, s.a, false);
                        set_pred(cpu, s.b, false);
                    } else {
                        const bool res = cpu.gr[s.c] == cpu.gr[s.d];
                        set_pred(cpu, s.a, res);
                        set_pred(cpu, s.b, !res);
                    }
                    break;
                }
                case OP_CMP_GT: {
                    if (cpu.nat[s.c] || cpu.nat[s.d]) {
                        set_pred(cpu, s.a, false);
                        set_pred(cpu, s.b, false);
                    } else {
                        const bool res = int64_t(cpu.gr[s.c]) > int64_t(cpu.gr[s.d]);
                        set_pred(cpu, s.a, res);
                        set_pred(cpu, s.b, !res);
                    }
                    break;
                }
                case OP_BR_COND:
                    next_ip = (uint32_t(s.b) << 7) | uint32_t(s.c);
                    branched = true;
                    break;
                case OP_BR_CLOOP:
                    if (cpu.ar_lc > 0) {
                        cpu.ar_lc--;
                        next_ip = (uint32_t(s.b) << 7) | uint32_t(s.c);
                        branched = true;
                    }
                    break;
                case OP_BR_CALL:
                    cpu.br[s.a & 7u] = cpu.ip + 1u;
                    next_ip = (uint32_t(s.b) << 7) | uint32_t(s.c);
                    branched = true;
                    break;
                case OP_BR_RET:
                    next_ip = uint32_t(cpu.br[s.a & 7u]);
                    branched = true;
                    break;
                case OP_MOVL:
                    break;
            }
        }

        cpu.ip = next_ip;
    }
}

} // namespace epic
