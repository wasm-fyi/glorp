#pragma once

#include "epic.hpp"

namespace epic {

void cpu_init(Cpu& cpu, Bundle* code, uint32_t num_bundles, uint8_t* mem);
void cpu_run(Cpu& cpu, uint32_t max_bundles);

} // namespace epic
