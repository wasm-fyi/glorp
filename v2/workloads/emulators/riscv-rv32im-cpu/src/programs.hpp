#pragma once
#include "cpu.hpp"

namespace rv32 {

void load_trap_and_syscall_program(Cpu& cpu);
void load_m_ext_math_program(Cpu& cpu);
void load_mergesort_program(Cpu& cpu);

} // namespace rv32
