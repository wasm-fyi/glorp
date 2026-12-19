#pragma once
#include <stddef.h>
#include <stdint.h>
#include "module.hpp"

namespace glorp_wasm {

struct VmStats {
    uint64_t instructions = 0;
    uint64_t calls = 0;
    uint64_t indirect_calls = 0;
    uint64_t branches = 0;
    uint64_t mem_loads = 0;
    uint64_t mem_stores = 0;
    uint64_t mem_grows = 0;
    uint32_t max_operand_depth = 0;
    uint32_t max_call_depth = 0;
};

struct CallFrame {
    uint32_t func_idx = 0;
    uint32_t pc = 0;
    uint32_t locals_base = 0;
    uint32_t stack_base = 0;
    uint8_t result_arity = 0;
};

class Instance {
public:
    static constexpr uint32_t kPageSize = 65536u;
    static constexpr uint32_t kMaxGuestPages = 16u;
    static constexpr uint32_t kMaxStackSlots = 16384u;
    static constexpr uint32_t kMaxCallDepth = 512u;

    Status instantiate(const uint8_t* wasm_bytes, size_t wasm_len);
    Status invoke(const char* export_name, const Val* args, uint32_t argc, Val* out_result);
    Status call_func(uint32_t func_idx, const Val* args, uint32_t argc, Val* out_result);

    const Module& module() const { return mod_; }
    const VmStats& stats() const { return stats_; }
    const uint8_t* memory_data() const { return memory_.data(); }
    uint32_t memory_size_bytes() const { return memory_.size(); }
    uint32_t memory_pages() const { return mem_pages_; }

private:
    Status eval_init_expr(const InitExpr& expr, Val& out) const;
    int32_t grow_memory(uint32_t delta_pages);

    Module mod_;
    Vec<uint8_t> memory_;
    uint32_t mem_pages_ = 0;
    uint32_t mem_max_pages_ = kMaxGuestPages;
    Vec<Val> globals_;
    Vec<int32_t> table_;
    Vec<Val> stack_;
    Vec<CallFrame> frames_;
    VmStats stats_;
};

} // namespace glorp_wasm
