#include "vm.hpp"

namespace glorp_wasm {

namespace {

static inline bool is_nan_f32(float f) { return f != f; }
static inline bool is_nan_f64(double d) { return d != d; }

static inline float canon_f32(float f) {
    if (is_nan_f32(f)) {
        union { uint32_t u; float f; } u;
        u.u = 0x7FC00000u;
        return u.f;
    }
    return f;
}

static inline double canon_f64(double d) {
    if (is_nan_f64(d)) {
        union { uint64_t u; double d; } u;
        u.u = 0x7FF8000000000000ULL;
        return u.d;
    }
    return d;
}

static inline uint32_t f32_to_bits(float f) {
    union { float f; uint32_t u; } u;
    u.f = f;
    return u.u;
}

static inline uint64_t f64_to_bits(double d) {
    union { double d; uint64_t u; } u;
    u.d = d;
    return u.u;
}

static inline float wasm_f32_min(float a, float b) {
    if (is_nan_f32(a) || is_nan_f32(b)) return canon_f32(a + b);
    if (a == 0.0f && b == 0.0f) {
        return (f32_to_bits(a) & 0x80000000u) ? a : b;
    }
    return a < b ? a : b;
}

static inline float wasm_f32_max(float a, float b) {
    if (is_nan_f32(a) || is_nan_f32(b)) return canon_f32(a + b);
    if (a == 0.0f && b == 0.0f) {
        return (f32_to_bits(a) & 0x80000000u) ? b : a;
    }
    return a > b ? a : b;
}

static inline double wasm_f64_min(double a, double b) {
    if (is_nan_f64(a) || is_nan_f64(b)) return canon_f64(a + b);
    if (a == 0.0 && b == 0.0) {
        return (f64_to_bits(a) & 0x8000000000000000ULL) ? a : b;
    }
    return a < b ? a : b;
}

static inline double wasm_f64_max(double a, double b) {
    if (is_nan_f64(a) || is_nan_f64(b)) return canon_f64(a + b);
    if (a == 0.0 && b == 0.0) {
        return (f64_to_bits(a) & 0x8000000000000000ULL) ? b : a;
    }
    return a > b ? a : b;
}

static inline uint32_t read_le16(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8);
}

static inline uint32_t read_le32(const uint8_t* p) {
    return static_cast<uint32_t>(p[0])
         | (static_cast<uint32_t>(p[1]) << 8)
         | (static_cast<uint32_t>(p[2]) << 16)
         | (static_cast<uint32_t>(p[3]) << 24);
}

static inline uint64_t read_le64(const uint8_t* p) {
    return static_cast<uint64_t>(read_le32(p))
         | (static_cast<uint64_t>(read_le32(p + 4)) << 32);
}

static inline void write_le16(uint8_t* p, uint32_t v) {
    p[0] = static_cast<uint8_t>(v & 0xFFu);
    p[1] = static_cast<uint8_t>((v >> 8) & 0xFFu);
}

static inline void write_le32(uint8_t* p, uint32_t v) {
    p[0] = static_cast<uint8_t>(v & 0xFFu);
    p[1] = static_cast<uint8_t>((v >> 8) & 0xFFu);
    p[2] = static_cast<uint8_t>((v >> 16) & 0xFFu);
    p[3] = static_cast<uint8_t>((v >> 24) & 0xFFu);
}

static inline void write_le64(uint8_t* p, uint64_t v) {
    write_le32(p, static_cast<uint32_t>(v));
    write_le32(p + 4, static_cast<uint32_t>(v >> 32));
}

static inline bool mem_in_bounds(uint32_t base, uint32_t offset, uint32_t width, uint32_t mem_len, uint32_t& ea) {
    uint64_t addr = static_cast<uint64_t>(base) + static_cast<uint64_t>(offset);
    if (addr + static_cast<uint64_t>(width) > static_cast<uint64_t>(mem_len)) {
        return false;
    }
    ea = static_cast<uint32_t>(addr);
    return true;
}

static inline uint32_t rotl32(uint32_t v, uint32_t k) {
    k &= 31u;
    return k == 0 ? v : ((v << k) | (v >> (32u - k)));
}

static inline uint32_t rotr32(uint32_t v, uint32_t k) {
    k &= 31u;
    return k == 0 ? v : ((v >> k) | (v << (32u - k)));
}

static inline uint64_t rotl64(uint64_t v, uint32_t k) {
    k &= 63u;
    return k == 0 ? v : ((v << k) | (v >> (64u - k)));
}

static inline uint64_t rotr64(uint64_t v, uint32_t k) {
    k &= 63u;
    return k == 0 ? v : ((v >> k) | (v << (64u - k)));
}

} // namespace

Status Instance::eval_init_expr(const InitExpr& expr, Val& out) const {
    switch (expr.kind) {
        case InitExpr::Kind::I32Const:
        case InitExpr::Kind::I64Const:
        case InitExpr::Kind::F32Const:
        case InitExpr::Kind::F64Const:
            out.bits = expr.imm;
            return Status::Ok;
        case InitExpr::Kind::GlobalGet: {
            uint32_t idx = static_cast<uint32_t>(expr.imm);
            if (idx >= globals_.size()) return Status::ErrValidation;
            out = globals_[idx];
            return Status::Ok;
        }
    }
    return Status::ErrValidation;
}

int32_t Instance::grow_memory(uint32_t delta_pages) {
    if (delta_pages == 0) return static_cast<int32_t>(mem_pages_);
    if (delta_pages > mem_max_pages_ || mem_pages_ > mem_max_pages_ - delta_pages) {
        return -1;
    }
    uint32_t old_pages = mem_pages_;
    uint32_t new_pages = mem_pages_ + delta_pages;
    uint32_t old_bytes = old_pages * kPageSize;
    uint32_t new_bytes = new_pages * kPageSize;
    if (!memory_.resize(new_bytes)) return -1;
    for (uint32_t i = old_bytes; i < new_bytes; i++) {
        memory_[i] = 0;
    }
    mem_pages_ = new_pages;
    stats_.mem_grows++;
    return static_cast<int32_t>(old_pages);
}

Status Instance::instantiate(const uint8_t* wasm_bytes, size_t wasm_len) {
    stats_ = VmStats{};

    Status st = decode_module(wasm_bytes, wasm_len, mod_);
    if (st != Status::Ok) return st;

    st = compile_module(mod_);
    if (st != Status::Ok) return st;

    // Pre-allocate operand stack and call-frame stack
    if (!stack_.resize(kMaxStackSlots)) return Status::ErrOutOfMemory;
    if (!frames_.reserve(kMaxCallDepth)) return Status::ErrOutOfMemory;

    // Initialize globals
    if (!globals_.resize(mod_.globals.size())) return Status::ErrOutOfMemory;
    for (uint32_t i = 0; i < mod_.globals.size(); i++) {
        st = eval_init_expr(mod_.globals[i].init, globals_[i]);
        if (st != Status::Ok) return st;
    }

    // Initialize guest linear memory
    if (mod_.has_memory) {
        mem_pages_ = mod_.memory_limits.min;
        mem_max_pages_ = mod_.memory_limits.has_max ? mod_.memory_limits.max : kMaxGuestPages;
        if (mem_max_pages_ > kMaxGuestPages) mem_max_pages_ = kMaxGuestPages;
        if (mem_pages_ > mem_max_pages_) return Status::ErrOutOfMemory;
        uint32_t bytes = mem_pages_ * kPageSize;
        if (!memory_.resize(bytes)) return Status::ErrOutOfMemory;
        for (uint32_t i = 0; i < bytes; i++) memory_[i] = 0;
    }

    // Apply active data segments
    for (uint32_t i = 0; i < mod_.data_segments.size(); i++) {
        const DataSegment& seg = mod_.data_segments[i];
        Val off_val;
        st = eval_init_expr(seg.offset, off_val);
        if (st != Status::Ok) return st;
        uint32_t ea = 0;
        if (!mem_in_bounds(off_val.as_u32(), 0, seg.len, memory_.size(), ea)) {
            return Status::TrapOutOfBoundsMemory;
        }
        uint8_t* dst = memory_.data() + ea;
        for (uint32_t j = 0; j < seg.len; j++) dst[j] = seg.bytes[j];
    }

    // Initialize function table & active element segments
    if (mod_.has_table) {
        if (!table_.resize(mod_.table_limits.min)) return Status::ErrOutOfMemory;
        for (uint32_t i = 0; i < table_.size(); i++) table_[i] = -1;
        for (uint32_t i = 0; i < mod_.elements.size(); i++) {
            const ElemSegment& seg = mod_.elements[i];
            Val off_val;
            st = eval_init_expr(seg.offset, off_val);
            if (st != Status::Ok) return st;
            uint64_t start = static_cast<uint64_t>(off_val.as_u32());
            if (start + seg.func_indices.size() > table_.size()) {
                return Status::TrapUndefinedElement;
            }
            for (uint32_t j = 0; j < seg.func_indices.size(); j++) {
                table_[static_cast<uint32_t>(start) + j] = static_cast<int32_t>(seg.func_indices[j]);
            }
        }
    }

    // Execute start function if present
    if (mod_.has_start) {
        st = call_func(mod_.start_func, nullptr, 0, nullptr);
        if (st != Status::Ok) return st;
    }

    return Status::Ok;
}

Status Instance::invoke(const char* export_name, const Val* args, uint32_t argc, Val* out_result) {
    int32_t fidx = mod_.find_export(export_name, ExportKind::Func);
    if (fidx < 0) return Status::ErrExportNotFound;
    return call_func(static_cast<uint32_t>(fidx), args, argc, out_result);
}

Status Instance::call_func(uint32_t entry_func_idx, const Val* args, uint32_t argc, Val* out_result) {
    if (entry_func_idx >= mod_.compiled.size()) return Status::ErrValidation;
    const CompiledFunc* cf = &mod_.compiled[entry_func_idx];
    if (argc != cf->num_params) return Status::ErrArgMismatch;
    if (cf->num_locals + 64u > kMaxStackSlots) return Status::TrapOperandStackExhausted;

    frames_.resize(0);
    Val* const st = stack_.data();
    uint32_t sp = 0;
    for (uint32_t i = 0; i < argc; i++) st[sp++] = args[i];
    for (uint32_t i = argc; i < cf->num_locals; i++) st[sp++] = Val{};

    CallFrame cur;
    cur.func_idx = entry_func_idx;
    cur.pc = 0;
    cur.locals_base = 0;
    cur.stack_base = cf->num_locals;
    cur.result_arity = cf->result_arity;
    frames_.push_back(cur);
    stats_.calls++;
    if (frames_.size() > stats_.max_call_depth) stats_.max_call_depth = frames_.size();

    const DecodedInstr* code = cf->instrs.data();
    const BranchTarget* branches = cf->branches.data();
    uint32_t pc = 0;
    uint32_t locals_base = cur.locals_base;
    uint32_t stack_base = cur.stack_base;

    auto do_branch = [&](const BranchTarget& bt) {
        stats_.branches++;
        if (bt.arity == 1) {
            Val v = st[sp - 1u];
            sp = stack_base + bt.stack_height;
            st[sp++] = v;
        } else {
            sp = stack_base + bt.stack_height;
        }
        pc = bt.target_pc;
    };

    auto push_call = [&](uint32_t callee_idx) -> Status {
        if (frames_.size() >= kMaxCallDepth) return Status::TrapCallStackExhausted;
        const CompiledFunc* next_cf = &mod_.compiled[callee_idx];
        uint32_t next_locals_base = sp - next_cf->num_params;
        uint32_t next_stack_base = next_locals_base + next_cf->num_locals;
        if (next_stack_base + 64u > kMaxStackSlots) return Status::TrapOperandStackExhausted;

        // Save caller pc
        frames_.back().pc = pc;

        // Zero-init non-param locals
        for (uint32_t i = sp; i < next_stack_base; i++) st[i] = Val{};
        sp = next_stack_base;

        CallFrame nf;
        nf.func_idx = callee_idx;
        nf.pc = 0;
        nf.locals_base = next_locals_base;
        nf.stack_base = next_stack_base;
        nf.result_arity = next_cf->result_arity;
        frames_.push_back(nf);

        stats_.calls++;
        if (frames_.size() > stats_.max_call_depth) stats_.max_call_depth = frames_.size();

        cf = next_cf;
        code = cf->instrs.data();
        branches = cf->branches.data();
        pc = 0;
        locals_base = next_locals_base;
        stack_base = next_stack_base;
        return Status::Ok;
    };

    while (true) {
        if (sp > stats_.max_operand_depth) stats_.max_operand_depth = sp;
        const DecodedInstr& ins = code[pc++];
        stats_.instructions++;

        switch (ins.op) {
            case Op::Unreachable:
                return Status::TrapUnreachable;

            case Op::Nop:
                break;

            case Op::If: {
                int32_t cond = st[--sp].as_i32();
                if (cond == 0) {
                    pc = ins.imm_a;
                    stats_.branches++;
                }
                break;
            }

            case Op::Else:
                pc = ins.imm_a;
                stats_.branches++;
                break;

            case Op::Br:
                do_branch(branches[ins.imm_a]);
                break;

            case Op::BrIf: {
                int32_t cond = st[--sp].as_i32();
                if (cond != 0) {
                    do_branch(branches[ins.imm_a]);
                }
                break;
            }

            case Op::BrTable: {
                uint32_t idx = st[--sp].as_u32();
                uint32_t sel = (idx < ins.imm_b) ? idx : ins.imm_b;
                do_branch(branches[ins.imm_a + sel]);
                break;
            }

            case Op::Call: {
                Status cst = push_call(ins.imm_a);
                if (cst != Status::Ok) return cst;
                break;
            }

            case Op::CallIndirect: {
                stats_.indirect_calls++;
                uint32_t elem_idx = st[--sp].as_u32();
                if (elem_idx >= table_.size()) return Status::TrapUndefinedElement;
                int32_t callee = table_[elem_idx];
                if (callee < 0) return Status::TrapUndefinedElement;
                uint32_t callee_u = static_cast<uint32_t>(callee);
                const FuncType& expected_ty = mod_.types[ins.imm_a];
                const FuncType& actual_ty = mod_.types[mod_.func_type_indices[callee_u]];
                if (!expected_ty.equals(actual_ty)) return Status::TrapIndirectTypeMismatch;
                Status cst = push_call(callee_u);
                if (cst != Status::Ok) return cst;
                break;
            }

            case Op::FuncEnd: {
                CallFrame finished = frames_.back();
                frames_.pop_back();
                Val ret{};
                if (finished.result_arity == 1) ret = st[sp - 1u];
                sp = finished.locals_base;
                if (frames_.empty()) {
                    if (out_result && finished.result_arity == 1) *out_result = ret;
                    return Status::Ok;
                }
                if (finished.result_arity == 1) st[sp++] = ret;
                const CallFrame& parent = frames_.back();
                cf = &mod_.compiled[parent.func_idx];
                code = cf->instrs.data();
                branches = cf->branches.data();
                pc = parent.pc;
                locals_base = parent.locals_base;
                stack_base = parent.stack_base;
                break;
            }

            // Parametric
            case Op::Drop:
                --sp;
                break;

            case Op::Select: {
                int32_t c = st[--sp].as_i32();
                Val v2 = st[--sp];
                Val v1 = st[--sp];
                st[sp++] = (c != 0) ? v1 : v2;
                break;
            }

            // Locals & Globals
            case Op::LocalGet:
                st[sp++] = st[locals_base + ins.imm_a];
                break;
            case Op::LocalSet:
                st[locals_base + ins.imm_a] = st[--sp];
                break;
            case Op::LocalTee:
                st[locals_base + ins.imm_a] = st[sp - 1u];
                break;
            case Op::GlobalGet:
                st[sp++] = globals_[ins.imm_a];
                break;
            case Op::GlobalSet:
                globals_[ins.imm_a] = st[--sp];
                break;

            // Memory loads
            case Op::I32Load:
            case Op::F32Load: {
                uint32_t ea = 0;
                if (!mem_in_bounds(st[sp - 1u].as_u32(), ins.imm_a, 4, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_loads++;
                st[sp - 1u] = Val::from_u32(read_le32(memory_.data() + ea));
                break;
            }
            case Op::I64Load:
            case Op::F64Load: {
                uint32_t ea = 0;
                if (!mem_in_bounds(st[sp - 1u].as_u32(), ins.imm_a, 8, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_loads++;
                st[sp - 1u] = Val::from_u64(read_le64(memory_.data() + ea));
                break;
            }
            case Op::I32Load8S: {
                uint32_t ea = 0;
                if (!mem_in_bounds(st[sp - 1u].as_u32(), ins.imm_a, 1, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_loads++;
                st[sp - 1u] = Val::from_i32(static_cast<int32_t>(static_cast<int8_t>(memory_[ea])));
                break;
            }
            case Op::I32Load8U: {
                uint32_t ea = 0;
                if (!mem_in_bounds(st[sp - 1u].as_u32(), ins.imm_a, 1, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_loads++;
                st[sp - 1u] = Val::from_u32(static_cast<uint32_t>(memory_[ea]));
                break;
            }
            case Op::I32Load16S: {
                uint32_t ea = 0;
                if (!mem_in_bounds(st[sp - 1u].as_u32(), ins.imm_a, 2, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_loads++;
                int16_t v = static_cast<int16_t>(static_cast<uint16_t>(read_le16(memory_.data() + ea)));
                st[sp - 1u] = Val::from_i32(static_cast<int32_t>(v));
                break;
            }
            case Op::I32Load16U: {
                uint32_t ea = 0;
                if (!mem_in_bounds(st[sp - 1u].as_u32(), ins.imm_a, 2, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_loads++;
                st[sp - 1u] = Val::from_u32(read_le16(memory_.data() + ea));
                break;
            }
            case Op::I64Load8S: {
                uint32_t ea = 0;
                if (!mem_in_bounds(st[sp - 1u].as_u32(), ins.imm_a, 1, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_loads++;
                st[sp - 1u] = Val::from_i64(static_cast<int64_t>(static_cast<int8_t>(memory_[ea])));
                break;
            }
            case Op::I64Load8U: {
                uint32_t ea = 0;
                if (!mem_in_bounds(st[sp - 1u].as_u32(), ins.imm_a, 1, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_loads++;
                st[sp - 1u] = Val::from_u64(static_cast<uint64_t>(memory_[ea]));
                break;
            }
            case Op::I64Load16S: {
                uint32_t ea = 0;
                if (!mem_in_bounds(st[sp - 1u].as_u32(), ins.imm_a, 2, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_loads++;
                int16_t v = static_cast<int16_t>(static_cast<uint16_t>(read_le16(memory_.data() + ea)));
                st[sp - 1u] = Val::from_i64(static_cast<int64_t>(v));
                break;
            }
            case Op::I64Load16U: {
                uint32_t ea = 0;
                if (!mem_in_bounds(st[sp - 1u].as_u32(), ins.imm_a, 2, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_loads++;
                st[sp - 1u] = Val::from_u64(static_cast<uint64_t>(read_le16(memory_.data() + ea)));
                break;
            }
            case Op::I64Load32S: {
                uint32_t ea = 0;
                if (!mem_in_bounds(st[sp - 1u].as_u32(), ins.imm_a, 4, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_loads++;
                int32_t v = static_cast<int32_t>(read_le32(memory_.data() + ea));
                st[sp - 1u] = Val::from_i64(static_cast<int64_t>(v));
                break;
            }
            case Op::I64Load32U: {
                uint32_t ea = 0;
                if (!mem_in_bounds(st[sp - 1u].as_u32(), ins.imm_a, 4, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_loads++;
                st[sp - 1u] = Val::from_u64(static_cast<uint64_t>(read_le32(memory_.data() + ea)));
                break;
            }

            // Memory stores
            case Op::I32Store:
            case Op::F32Store: {
                uint32_t val = st[--sp].as_u32();
                uint32_t base = st[--sp].as_u32();
                uint32_t ea = 0;
                if (!mem_in_bounds(base, ins.imm_a, 4, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_stores++;
                write_le32(memory_.data() + ea, val);
                break;
            }
            case Op::I64Store:
            case Op::F64Store: {
                uint64_t val = st[--sp].as_u64();
                uint32_t base = st[--sp].as_u32();
                uint32_t ea = 0;
                if (!mem_in_bounds(base, ins.imm_a, 8, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_stores++;
                write_le64(memory_.data() + ea, val);
                break;
            }
            case Op::I32Store8:
            case Op::I64Store8: {
                uint8_t val = static_cast<uint8_t>(st[--sp].as_u64() & 0xFFu);
                uint32_t base = st[--sp].as_u32();
                uint32_t ea = 0;
                if (!mem_in_bounds(base, ins.imm_a, 1, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_stores++;
                memory_[ea] = val;
                break;
            }
            case Op::I32Store16:
            case Op::I64Store16: {
                uint32_t val = static_cast<uint32_t>(st[--sp].as_u64() & 0xFFFFu);
                uint32_t base = st[--sp].as_u32();
                uint32_t ea = 0;
                if (!mem_in_bounds(base, ins.imm_a, 2, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_stores++;
                write_le16(memory_.data() + ea, val);
                break;
            }
            case Op::I64Store32: {
                uint32_t val = static_cast<uint32_t>(st[--sp].as_u64());
                uint32_t base = st[--sp].as_u32();
                uint32_t ea = 0;
                if (!mem_in_bounds(base, ins.imm_a, 4, memory_.size(), ea))
                    return Status::TrapOutOfBoundsMemory;
                stats_.mem_stores++;
                write_le32(memory_.data() + ea, val);
                break;
            }

            case Op::MemorySize:
                st[sp++] = Val::from_u32(mem_pages_);
                break;

            case Op::MemoryGrow: {
                uint32_t delta = st[sp - 1u].as_u32();
                st[sp - 1u] = Val::from_i32(grow_memory(delta));
                break;
            }

            // Constants
            case Op::I32Const:
            case Op::I64Const:
            case Op::F32Const:
            case Op::F64Const:
                st[sp++].bits = ins.imm64;
                break;

            // i32 comparisons
            case Op::I32Eqz: st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u32() == 0 ? 1 : 0); break;
            case Op::I32Eq:  { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u32() == b ? 1 : 0); break; }
            case Op::I32Ne:  { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u32() != b ? 1 : 0); break; }
            case Op::I32LtS: { int32_t  b = st[--sp].as_i32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_i32() <  b ? 1 : 0); break; }
            case Op::I32LtU: { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u32() <  b ? 1 : 0); break; }
            case Op::I32GtS: { int32_t  b = st[--sp].as_i32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_i32() >  b ? 1 : 0); break; }
            case Op::I32GtU: { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u32() >  b ? 1 : 0); break; }
            case Op::I32LeS: { int32_t  b = st[--sp].as_i32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_i32() <= b ? 1 : 0); break; }
            case Op::I32LeU: { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u32() <= b ? 1 : 0); break; }
            case Op::I32GeS: { int32_t  b = st[--sp].as_i32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_i32() >= b ? 1 : 0); break; }
            case Op::I32GeU: { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u32() >= b ? 1 : 0); break; }

            // i64 comparisons
            case Op::I64Eqz: st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u64() == 0 ? 1 : 0); break;
            case Op::I64Eq:  { uint64_t b = st[--sp].as_u64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u64() == b ? 1 : 0); break; }
            case Op::I64Ne:  { uint64_t b = st[--sp].as_u64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u64() != b ? 1 : 0); break; }
            case Op::I64LtS: { int64_t  b = st[--sp].as_i64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_i64() <  b ? 1 : 0); break; }
            case Op::I64LtU: { uint64_t b = st[--sp].as_u64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u64() <  b ? 1 : 0); break; }
            case Op::I64GtS: { int64_t  b = st[--sp].as_i64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_i64() >  b ? 1 : 0); break; }
            case Op::I64GtU: { uint64_t b = st[--sp].as_u64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u64() >  b ? 1 : 0); break; }
            case Op::I64LeS: { int64_t  b = st[--sp].as_i64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_i64() <= b ? 1 : 0); break; }
            case Op::I64LeU: { uint64_t b = st[--sp].as_u64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u64() <= b ? 1 : 0); break; }
            case Op::I64GeS: { int64_t  b = st[--sp].as_i64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_i64() >= b ? 1 : 0); break; }
            case Op::I64GeU: { uint64_t b = st[--sp].as_u64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_u64() >= b ? 1 : 0); break; }

            // f32 comparisons
            case Op::F32Eq: { float b = st[--sp].as_f32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_f32() == b ? 1 : 0); break; }
            case Op::F32Ne: { float b = st[--sp].as_f32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_f32() != b ? 1 : 0); break; }
            case Op::F32Lt: { float b = st[--sp].as_f32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_f32() <  b ? 1 : 0); break; }
            case Op::F32Gt: { float b = st[--sp].as_f32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_f32() >  b ? 1 : 0); break; }
            case Op::F32Le: { float b = st[--sp].as_f32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_f32() <= b ? 1 : 0); break; }
            case Op::F32Ge: { float b = st[--sp].as_f32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_f32() >= b ? 1 : 0); break; }

            // f64 comparisons
            case Op::F64Eq: { double b = st[--sp].as_f64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_f64() == b ? 1 : 0); break; }
            case Op::F64Ne: { double b = st[--sp].as_f64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_f64() != b ? 1 : 0); break; }
            case Op::F64Lt: { double b = st[--sp].as_f64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_f64() <  b ? 1 : 0); break; }
            case Op::F64Gt: { double b = st[--sp].as_f64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_f64() >  b ? 1 : 0); break; }
            case Op::F64Le: { double b = st[--sp].as_f64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_f64() <= b ? 1 : 0); break; }
            case Op::F64Ge: { double b = st[--sp].as_f64(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_f64() >= b ? 1 : 0); break; }

            // i32 arithmetic & bitwise
            case Op::I32Clz: {
                uint32_t v = st[sp - 1u].as_u32();
                st[sp - 1u] = Val::from_u32(v == 0 ? 32u : static_cast<uint32_t>(__builtin_clz(v)));
                break;
            }
            case Op::I32Ctz: {
                uint32_t v = st[sp - 1u].as_u32();
                st[sp - 1u] = Val::from_u32(v == 0 ? 32u : static_cast<uint32_t>(__builtin_ctz(v)));
                break;
            }
            case Op::I32Popcnt:
                st[sp - 1u] = Val::from_u32(static_cast<uint32_t>(__builtin_popcount(st[sp - 1u].as_u32())));
                break;
            case Op::I32Add: { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_u32(st[sp - 1u].as_u32() + b); break; }
            case Op::I32Sub: { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_u32(st[sp - 1u].as_u32() - b); break; }
            case Op::I32Mul: { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_u32(st[sp - 1u].as_u32() * b); break; }
            case Op::I32DivS: {
                int32_t b = st[--sp].as_i32();
                int32_t a = st[sp - 1u].as_i32();
                if (b == 0) return Status::TrapDivByZero;
                if (a == static_cast<int32_t>(0x80000000u) && b == -1) return Status::TrapIntOverflow;
                st[sp - 1u] = Val::from_i32(a / b);
                break;
            }
            case Op::I32DivU: {
                uint32_t b = st[--sp].as_u32();
                if (b == 0) return Status::TrapDivByZero;
                st[sp - 1u] = Val::from_u32(st[sp - 1u].as_u32() / b);
                break;
            }
            case Op::I32RemS: {
                int32_t b = st[--sp].as_i32();
                int32_t a = st[sp - 1u].as_i32();
                if (b == 0) return Status::TrapDivByZero;
                if (a == static_cast<int32_t>(0x80000000u) && b == -1) {
                    st[sp - 1u] = Val::from_i32(0);
                } else {
                    st[sp - 1u] = Val::from_i32(a % b);
                }
                break;
            }
            case Op::I32RemU: {
                uint32_t b = st[--sp].as_u32();
                if (b == 0) return Status::TrapDivByZero;
                st[sp - 1u] = Val::from_u32(st[sp - 1u].as_u32() % b);
                break;
            }
            case Op::I32And:  { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_u32(st[sp - 1u].as_u32() & b); break; }
            case Op::I32Or:   { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_u32(st[sp - 1u].as_u32() | b); break; }
            case Op::I32Xor:  { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_u32(st[sp - 1u].as_u32() ^ b); break; }
            case Op::I32Shl:  { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_u32(st[sp - 1u].as_u32() << (b & 31u)); break; }
            case Op::I32ShrS: { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_i32(st[sp - 1u].as_i32() >> (b & 31u)); break; }
            case Op::I32ShrU: { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_u32(st[sp - 1u].as_u32() >> (b & 31u)); break; }
            case Op::I32Rotl: { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_u32(rotl32(st[sp - 1u].as_u32(), b)); break; }
            case Op::I32Rotr: { uint32_t b = st[--sp].as_u32(); st[sp - 1u] = Val::from_u32(rotr32(st[sp - 1u].as_u32(), b)); break; }

            // i64 arithmetic & bitwise
            case Op::I64Clz: {
                uint64_t v = st[sp - 1u].as_u64();
                st[sp - 1u] = Val::from_u64(v == 0 ? 64ULL : static_cast<uint64_t>(__builtin_clzll(v)));
                break;
            }
            case Op::I64Ctz: {
                uint64_t v = st[sp - 1u].as_u64();
                st[sp - 1u] = Val::from_u64(v == 0 ? 64ULL : static_cast<uint64_t>(__builtin_ctzll(v)));
                break;
            }
            case Op::I64Popcnt:
                st[sp - 1u] = Val::from_u64(static_cast<uint64_t>(__builtin_popcountll(st[sp - 1u].as_u64())));
                break;
            case Op::I64Add: { uint64_t b = st[--sp].as_u64(); st[sp - 1u] = Val::from_u64(st[sp - 1u].as_u64() + b); break; }
            case Op::I64Sub: { uint64_t b = st[--sp].as_u64(); st[sp - 1u] = Val::from_u64(st[sp - 1u].as_u64() - b); break; }
            case Op::I64Mul: { uint64_t b = st[--sp].as_u64(); st[sp - 1u] = Val::from_u64(st[sp - 1u].as_u64() * b); break; }
            case Op::I64DivS: {
                int64_t b = st[--sp].as_i64();
                int64_t a = st[sp - 1u].as_i64();
                if (b == 0) return Status::TrapDivByZero;
                if (a == static_cast<int64_t>(0x8000000000000000ULL) && b == -1) return Status::TrapIntOverflow;
                st[sp - 1u] = Val::from_i64(a / b);
                break;
            }
            case Op::I64DivU: {
                uint64_t b = st[--sp].as_u64();
                if (b == 0) return Status::TrapDivByZero;
                st[sp - 1u] = Val::from_u64(st[sp - 1u].as_u64() / b);
                break;
            }
            case Op::I64RemS: {
                int64_t b = st[--sp].as_i64();
                int64_t a = st[sp - 1u].as_i64();
                if (b == 0) return Status::TrapDivByZero;
                if (a == static_cast<int64_t>(0x8000000000000000ULL) && b == -1) {
                    st[sp - 1u] = Val::from_i64(0);
                } else {
                    st[sp - 1u] = Val::from_i64(a % b);
                }
                break;
            }
            case Op::I64RemU: {
                uint64_t b = st[--sp].as_u64();
                if (b == 0) return Status::TrapDivByZero;
                st[sp - 1u] = Val::from_u64(st[sp - 1u].as_u64() % b);
                break;
            }
            case Op::I64And:  { uint64_t b = st[--sp].as_u64(); st[sp - 1u] = Val::from_u64(st[sp - 1u].as_u64() & b); break; }
            case Op::I64Or:   { uint64_t b = st[--sp].as_u64(); st[sp - 1u] = Val::from_u64(st[sp - 1u].as_u64() | b); break; }
            case Op::I64Xor:  { uint64_t b = st[--sp].as_u64(); st[sp - 1u] = Val::from_u64(st[sp - 1u].as_u64() ^ b); break; }
            case Op::I64Shl:  { uint32_t b = static_cast<uint32_t>(st[--sp].as_u64()); st[sp - 1u] = Val::from_u64(st[sp - 1u].as_u64() << (b & 63u)); break; }
            case Op::I64ShrS: { uint32_t b = static_cast<uint32_t>(st[--sp].as_u64()); st[sp - 1u] = Val::from_i64(st[sp - 1u].as_i64() >> (b & 63u)); break; }
            case Op::I64ShrU: { uint32_t b = static_cast<uint32_t>(st[--sp].as_u64()); st[sp - 1u] = Val::from_u64(st[sp - 1u].as_u64() >> (b & 63u)); break; }
            case Op::I64Rotl: { uint32_t b = static_cast<uint32_t>(st[--sp].as_u64()); st[sp - 1u] = Val::from_u64(rotl64(st[sp - 1u].as_u64(), b)); break; }
            case Op::I64Rotr: { uint32_t b = static_cast<uint32_t>(st[--sp].as_u64()); st[sp - 1u] = Val::from_u64(rotr64(st[sp - 1u].as_u64(), b)); break; }

            // f32 arithmetic
            case Op::F32Abs:      st[sp - 1u] = Val::from_f32_bits(st[sp - 1u].as_f32_bits() & 0x7FFFFFFFu); break;
            case Op::F32Neg:      st[sp - 1u] = Val::from_f32_bits(st[sp - 1u].as_f32_bits() ^ 0x80000000u); break;
            case Op::F32Ceil:     st[sp - 1u] = Val::from_f32(canon_f32(__builtin_ceilf(st[sp - 1u].as_f32()))); break;
            case Op::F32Floor:    st[sp - 1u] = Val::from_f32(canon_f32(__builtin_floorf(st[sp - 1u].as_f32()))); break;
            case Op::F32Trunc:    st[sp - 1u] = Val::from_f32(canon_f32(__builtin_truncf(st[sp - 1u].as_f32()))); break;
            case Op::F32Nearest:  st[sp - 1u] = Val::from_f32(canon_f32(__builtin_rintf(st[sp - 1u].as_f32()))); break;
            case Op::F32Sqrt:     st[sp - 1u] = Val::from_f32(canon_f32(__builtin_sqrtf(st[sp - 1u].as_f32()))); break;
            case Op::F32Add:      { float b = st[--sp].as_f32(); st[sp - 1u] = Val::from_f32(canon_f32(st[sp - 1u].as_f32() + b)); break; }
            case Op::F32Sub:      { float b = st[--sp].as_f32(); st[sp - 1u] = Val::from_f32(canon_f32(st[sp - 1u].as_f32() - b)); break; }
            case Op::F32Mul:      { float b = st[--sp].as_f32(); st[sp - 1u] = Val::from_f32(canon_f32(st[sp - 1u].as_f32() * b)); break; }
            case Op::F32Div:      { float b = st[--sp].as_f32(); st[sp - 1u] = Val::from_f32(canon_f32(st[sp - 1u].as_f32() / b)); break; }
            case Op::F32Min:      { float b = st[--sp].as_f32(); st[sp - 1u] = Val::from_f32(wasm_f32_min(st[sp - 1u].as_f32(), b)); break; }
            case Op::F32Max:      { float b = st[--sp].as_f32(); st[sp - 1u] = Val::from_f32(wasm_f32_max(st[sp - 1u].as_f32(), b)); break; }
            case Op::F32Copysign: {
                uint32_t sb = st[--sp].as_f32_bits() & 0x80000000u;
                uint32_t ma = st[sp - 1u].as_f32_bits() & 0x7FFFFFFFu;
                st[sp - 1u] = Val::from_f32_bits(ma | sb);
                break;
            }

            // f64 arithmetic
            case Op::F64Abs:      st[sp - 1u] = Val::from_f64_bits(st[sp - 1u].as_f64_bits() & 0x7FFFFFFFFFFFFFFFULL); break;
            case Op::F64Neg:      st[sp - 1u] = Val::from_f64_bits(st[sp - 1u].as_f64_bits() ^ 0x8000000000000000ULL); break;
            case Op::F64Ceil:     st[sp - 1u] = Val::from_f64(canon_f64(__builtin_ceil(st[sp - 1u].as_f64()))); break;
            case Op::F64Floor:    st[sp - 1u] = Val::from_f64(canon_f64(__builtin_floor(st[sp - 1u].as_f64()))); break;
            case Op::F64Trunc:    st[sp - 1u] = Val::from_f64(canon_f64(__builtin_trunc(st[sp - 1u].as_f64()))); break;
            case Op::F64Nearest:  st[sp - 1u] = Val::from_f64(canon_f64(__builtin_rint(st[sp - 1u].as_f64()))); break;
            case Op::F64Sqrt:     st[sp - 1u] = Val::from_f64(canon_f64(__builtin_sqrt(st[sp - 1u].as_f64()))); break;
            case Op::F64Add:      { double b = st[--sp].as_f64(); st[sp - 1u] = Val::from_f64(canon_f64(st[sp - 1u].as_f64() + b)); break; }
            case Op::F64Sub:      { double b = st[--sp].as_f64(); st[sp - 1u] = Val::from_f64(canon_f64(st[sp - 1u].as_f64() - b)); break; }
            case Op::F64Mul:      { double b = st[--sp].as_f64(); st[sp - 1u] = Val::from_f64(canon_f64(st[sp - 1u].as_f64() * b)); break; }
            case Op::F64Div:      { double b = st[--sp].as_f64(); st[sp - 1u] = Val::from_f64(canon_f64(st[sp - 1u].as_f64() / b)); break; }
            case Op::F64Min:      { double b = st[--sp].as_f64(); st[sp - 1u] = Val::from_f64(wasm_f64_min(st[sp - 1u].as_f64(), b)); break; }
            case Op::F64Max:      { double b = st[--sp].as_f64(); st[sp - 1u] = Val::from_f64(wasm_f64_max(st[sp - 1u].as_f64(), b)); break; }
            case Op::F64Copysign: {
                uint64_t sb = st[--sp].as_f64_bits() & 0x8000000000000000ULL;
                uint64_t ma = st[sp - 1u].as_f64_bits() & 0x7FFFFFFFFFFFFFFFULL;
                st[sp - 1u] = Val::from_f64_bits(ma | sb);
                break;
            }

            // Conversions & reinterprets
            case Op::I32WrapI64:
                st[sp - 1u] = Val::from_u32(static_cast<uint32_t>(st[sp - 1u].as_u64()));
                break;
            case Op::I32TruncF32S: {
                float v = st[sp - 1u].as_f32();
                if (is_nan_f32(v)) return Status::TrapInvalidConversion;
                if (v < -2147483648.0f || v >= 2147483648.0f) return Status::TrapIntOverflow;
                st[sp - 1u] = Val::from_i32(static_cast<int32_t>(v));
                break;
            }
            case Op::I32TruncF32U: {
                float v = st[sp - 1u].as_f32();
                if (is_nan_f32(v)) return Status::TrapInvalidConversion;
                if (v <= -1.0f || v >= 4294967296.0f) return Status::TrapIntOverflow;
                st[sp - 1u] = Val::from_u32(static_cast<uint32_t>(v));
                break;
            }
            case Op::I32TruncF64S: {
                double v = st[sp - 1u].as_f64();
                if (is_nan_f64(v)) return Status::TrapInvalidConversion;
                if (v <= -2147483649.0 || v >= 2147483648.0) return Status::TrapIntOverflow;
                st[sp - 1u] = Val::from_i32(static_cast<int32_t>(v));
                break;
            }
            case Op::I32TruncF64U: {
                double v = st[sp - 1u].as_f64();
                if (is_nan_f64(v)) return Status::TrapInvalidConversion;
                if (v <= -1.0 || v >= 4294967296.0) return Status::TrapIntOverflow;
                st[sp - 1u] = Val::from_u32(static_cast<uint32_t>(v));
                break;
            }
            case Op::I64ExtendI32S:
                st[sp - 1u] = Val::from_i64(static_cast<int64_t>(st[sp - 1u].as_i32()));
                break;
            case Op::I64ExtendI32U:
                st[sp - 1u] = Val::from_u64(static_cast<uint64_t>(st[sp - 1u].as_u32()));
                break;
            case Op::I64TruncF32S: {
                float v = st[sp - 1u].as_f32();
                if (is_nan_f32(v)) return Status::TrapInvalidConversion;
                if (v < -9223372036854775808.0f || v >= 9223372036854775808.0f) return Status::TrapIntOverflow;
                st[sp - 1u] = Val::from_i64(static_cast<int64_t>(v));
                break;
            }
            case Op::I64TruncF32U: {
                float v = st[sp - 1u].as_f32();
                if (is_nan_f32(v)) return Status::TrapInvalidConversion;
                if (v <= -1.0f || v >= 18446744073709551616.0f) return Status::TrapIntOverflow;
                st[sp - 1u] = Val::from_u64(static_cast<uint64_t>(v));
                break;
            }
            case Op::I64TruncF64S: {
                double v = st[sp - 1u].as_f64();
                if (is_nan_f64(v)) return Status::TrapInvalidConversion;
                if (v < -9223372036854775808.0 || v >= 9223372036854775808.0) return Status::TrapIntOverflow;
                st[sp - 1u] = Val::from_i64(static_cast<int64_t>(v));
                break;
            }
            case Op::I64TruncF64U: {
                double v = st[sp - 1u].as_f64();
                if (is_nan_f64(v)) return Status::TrapInvalidConversion;
                if (v <= -1.0 || v >= 18446744073709551616.0) return Status::TrapIntOverflow;
                st[sp - 1u] = Val::from_u64(static_cast<uint64_t>(v));
                break;
            }
            case Op::F32ConvertI32S:
                st[sp - 1u] = Val::from_f32(static_cast<float>(st[sp - 1u].as_i32()));
                break;
            case Op::F32ConvertI32U:
                st[sp - 1u] = Val::from_f32(static_cast<float>(st[sp - 1u].as_u32()));
                break;
            case Op::F32ConvertI64S:
                st[sp - 1u] = Val::from_f32(static_cast<float>(st[sp - 1u].as_i64()));
                break;
            case Op::F32ConvertI64U:
                st[sp - 1u] = Val::from_f32(static_cast<float>(st[sp - 1u].as_u64()));
                break;
            case Op::F32DemoteF64:
                st[sp - 1u] = Val::from_f32(canon_f32(static_cast<float>(st[sp - 1u].as_f64())));
                break;
            case Op::F64ConvertI32S:
                st[sp - 1u] = Val::from_f64(static_cast<double>(st[sp - 1u].as_i32()));
                break;
            case Op::F64ConvertI32U:
                st[sp - 1u] = Val::from_f64(static_cast<double>(st[sp - 1u].as_u32()));
                break;
            case Op::F64ConvertI64S:
                st[sp - 1u] = Val::from_f64(static_cast<double>(st[sp - 1u].as_i64()));
                break;
            case Op::F64ConvertI64U:
                st[sp - 1u] = Val::from_f64(static_cast<double>(st[sp - 1u].as_u64()));
                break;
            case Op::F64PromoteF32:
                st[sp - 1u] = Val::from_f64(canon_f64(static_cast<double>(st[sp - 1u].as_f32())));
                break;
            case Op::I32ReinterpretF32:
                st[sp - 1u] = Val::from_u32(st[sp - 1u].as_f32_bits());
                break;
            case Op::I64ReinterpretF64:
                st[sp - 1u] = Val::from_u64(st[sp - 1u].as_f64_bits());
                break;
            case Op::F32ReinterpretI32:
                st[sp - 1u] = Val::from_f32_bits(st[sp - 1u].as_u32());
                break;
            case Op::F64ReinterpretI64:
                st[sp - 1u] = Val::from_f64_bits(st[sp - 1u].as_u64());
                break;

            default:
                return Status::ErrValidation;
        }
    }
}

} // namespace glorp_wasm
