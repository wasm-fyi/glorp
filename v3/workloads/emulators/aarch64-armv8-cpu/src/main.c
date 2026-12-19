#include "aarch64.h"
#include "glorp_shim.h"
#include "xxhash.h"

/* Extended-const static address offset table so clang emits Wasm 3.0 extended-const */
static uint8_t s_sentinel_buf[64];
static uint8_t * const s_sentinel_ptr = s_sentinel_buf + 16;

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    /* Reset deterministic bump heap for strict double-invocation idempotency */
    glorp_heap_reset();

    /* Allocate 16-byte aligned AArch64 CPU state and 256 KB flat guest RAM */
    uint8_t *raw_cpu = (uint8_t *)glorp_calloc(1, sizeof(AArch64Cpu) + 32u);
    uint8_t *raw_ram = (uint8_t *)glorp_calloc(1, A64_RAM_SIZE + 32u);
    uintptr_t cpu_addr = ((uintptr_t)raw_cpu + 15u) & ~(uintptr_t)15u;
    uintptr_t ram_addr = ((uintptr_t)raw_ram + 15u) & ~(uintptr_t)15u;

    AArch64Cpu *cpu = (AArch64Cpu *)cpu_addr;
    cpu->ram = (uint8_t *)ram_addr;
    cpu->ram_size = A64_RAM_SIZE;

    uint64_t acc = XXH64(s_sentinel_ptr, 16, 0xA640A8082026ULL);

    /* Execute full 4-program AArch64 + NEON suite across 3 distinct seeds */
    static const uint64_t seeds[3] = {
        0x20261218A6400001ULL,
        0x9E3779B97F4A7C15ULL,
        0xD1B54A32D192ED03ULL
    };

    for (int r = 0; r < 3; r++) {
        uint64_t prog_sig = run_guest_programs(cpu, seeds[r]);
        if (cpu->fault_code != 0 || cpu->sp != 0x0003F000ULL) {
            return 0xDEAD000000000000ULL | (uint64_t)cpu->fault_code;
        }
        /* Verify Program 4's AArch64 insertion sort produced a strictly sorted 96-element array */
        for (uint32_t i = 0; i < 95u; i++) {
            uint64_t a = a64_read64(cpu, 0x0001A000ULL + (uint64_t)i * 8ULL);
            uint64_t b = a64_read64(cpu, 0x0001A000ULL + (uint64_t)(i + 1u) * 8ULL);
            if (a > b) {
                return 0xDEAD200000000000ULL | (uint64_t)i;
            }
        }
        acc = glorp_fnv1a64_u64(acc, prog_sig);

        /* Hash architectural register files (31 x X-regs + 32 x V-regs) & outputs with vendored XXH64 */
        uint64_t reg_h = XXH64(cpu->x, sizeof(cpu->x), acc);
        uint64_t vec_h = XXH64(cpu->v, sizeof(cpu->v), reg_h);
        uint64_t mem1  = XXH64(cpu->ram + 0x00004800u, 1024u, vec_h);
        uint64_t mem2  = XXH64(cpu->ram + 0x0000A200u, 512u, mem1);
        uint64_t mem3  = XXH64(cpu->ram + 0x00012900u, 1024u, mem2);
        uint64_t mem4  = XXH64(cpu->ram + 0x0001A000u, 96u * 8u, mem3);
        acc = glorp_fnv1a64_u64(acc, mem4);
        acc = glorp_fnv1a64_u64(acc, (uint64_t)cpu->nzcv);
        acc = glorp_fnv1a64_u64(acc, cpu->sp);
    }

    /* Fold architectural instruction telemetry */
    acc = glorp_fnv1a64_u64(acc, cpu->insn_count);
    acc = glorp_fnv1a64_u64(acc, cpu->alu_ops);
    acc = glorp_fnv1a64_u64(acc, cpu->mem_ops);
    acc = glorp_fnv1a64_u64(acc, cpu->neon_ops);
    acc = glorp_fnv1a64_u64(acc, cpu->branch_ops);
    return acc;
}
