#pragma once
#include "beam_vm.hpp"

namespace beam {

uint64_t run_ring_and_selective_receive(BeamVM& vm);
uint64_t run_bitstring_pipeline(BeamVM& vm);
uint64_t run_gc_closure_mapreduce(BeamVM& vm);

} // namespace beam
