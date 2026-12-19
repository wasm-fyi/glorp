#pragma once
#include <stdint.h>
#include "bus.hpp"
#include "csr.hpp"

namespace rv32 {

struct Cpu {
    uint32_t x[32] = {};
    uint32_t pc = 0;
    bool halted = false;
    uint32_t ecall_count = 0;
    uint32_t ebreak_count = 0;
    uint32_t illegal_count = 0;
    uint32_t m_ext_count = 0;

    Bus bus;
    CsrFile csr;

    void init();
    void reset(uint32_t entry_pc);
    void step();
    void run(uint32_t max_steps);
};

} // namespace rv32
