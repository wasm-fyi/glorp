#pragma once

#include "closure.hpp"

namespace scm {

struct WasmAsmArtifact {
    Vec<uint8_t> bytes;
    uint32_t rec_types = 0;
    uint32_t func_count = 0;
    uint32_t return_call_ops = 0;
    uint32_t return_call_ref_ops = 0;
    uint32_t gc_struct_ops = 0;
    uint32_t sections_verified = 0;
};

WasmAsmArtifact assemble_wasmgc_tailcall(const FlatModule &mod);

} // namespace scm
