#pragma once
#include "statechart.hpp"

namespace harel {

uint64_t run_media_player_chart(StatechartVM& vm);
uint64_t run_reactor_control_chart(StatechartVM& vm);

} // namespace harel
