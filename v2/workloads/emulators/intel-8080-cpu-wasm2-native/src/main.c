#include "glorp_shim.h"
#include "i8080.h"
#include "rom.h"
#include <stdint.h>

static inline uint64_t fnv_mix(uint64_t h, uint64_t v) {
    h ^= v;
    return h * 1099511628211ULL;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    I8080 *cpu = (I8080 *)glorp_malloc(sizeof(I8080));
    i8080_reset(cpu);
    i8080_load_suite(cpu);

    uint32_t steps = 0;
    while (!cpu->halted && steps < 20000u) {
        i8080_step(cpu);
        steps++;
    }

    uint64_t h = 14695981039346656037ULL;
    h = fnv_mix(h, cpu->halted ? 1ULL : 0ULL);
    h = fnv_mix(h, cpu->cycles);
    h = fnv_mix(h, cpu->irq_count);
    h = fnv_mix(h, cpu->crc8_acc);
    h = fnv_mix(h, cpu->a);
    h = fnv_mix(h, cpu->f);
    h = fnv_mix(h, ((uint64_t)cpu->b << 8) | cpu->c);
    h = fnv_mix(h, ((uint64_t)cpu->d << 8) | cpu->e);
    h = fnv_mix(h, ((uint64_t)cpu->h << 8) | cpu->l);
    h = fnv_mix(h, cpu->pc);

    for (uint32_t i = 0; i < 64u; i++) {
        h = fnv_mix(h, cpu->mem[0x2000u + i]);
    }
    for (uint32_t i = 0; i < cpu->uart_tx_len; i++) {
        h = fnv_mix(h, cpu->uart_tx[i]);
    }

    glorp_free(cpu);
    return h;
}
