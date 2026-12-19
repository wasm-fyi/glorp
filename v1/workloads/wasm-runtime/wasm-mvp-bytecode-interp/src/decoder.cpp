#include "module.hpp"
#include "leb128.hpp"

namespace glorp_wasm {

namespace {

Status read_limits(ByteReader& r, Limits& out) {
    uint8_t flags = 0;
    Status st = r.read_u8(flags);
    if (st != Status::Ok) return st;
    if (flags != 0x00 && flags != 0x01) return Status::ErrInvalidSection;
    st = r.read_u32_leb(out.min);
    if (st != Status::Ok) return st;
    out.has_max = (flags == 0x01);
    if (out.has_max) {
        st = r.read_u32_leb(out.max);
        if (st != Status::Ok) return st;
        if (out.max < out.min) return Status::ErrValidation;
    } else {
        out.max = 0;
    }
    return Status::Ok;
}

Status read_init_expr(ByteReader& r, InitExpr& out) {
    uint8_t op = 0;
    Status st = r.read_u8(op);
    if (st != Status::Ok) return st;

    switch (op) {
        case Op::I32Const: {
            int32_t v = 0;
            st = r.read_i32_leb(v);
            if (st != Status::Ok) return st;
            out.kind = InitExpr::Kind::I32Const;
            out.imm = static_cast<uint64_t>(static_cast<uint32_t>(v));
            break;
        }
        case Op::I64Const: {
            int64_t v = 0;
            st = r.read_i64_leb(v);
            if (st != Status::Ok) return st;
            out.kind = InitExpr::Kind::I64Const;
            out.imm = static_cast<uint64_t>(v);
            break;
        }
        case Op::F32Const: {
            uint32_t bits = 0;
            st = r.read_u32_le(bits);
            if (st != Status::Ok) return st;
            out.kind = InitExpr::Kind::F32Const;
            out.imm = static_cast<uint64_t>(bits);
            break;
        }
        case Op::F64Const: {
            uint64_t bits = 0;
            st = r.read_u64_le(bits);
            if (st != Status::Ok) return st;
            out.kind = InitExpr::Kind::F64Const;
            out.imm = bits;
            break;
        }
        case Op::GlobalGet: {
            uint32_t idx = 0;
            st = r.read_u32_leb(idx);
            if (st != Status::Ok) return st;
            out.kind = InitExpr::Kind::GlobalGet;
            out.imm = static_cast<uint64_t>(idx);
            break;
        }
        default:
            return Status::ErrValidation;
    }

    uint8_t end_op = 0;
    st = r.read_u8(end_op);
    if (st != Status::Ok) return st;
    if (end_op != Op::End) return Status::ErrValidation;
    return Status::Ok;
}

Status parse_type_section(ByteReader& r, Module& mod) {
    uint32_t count = 0;
    Status st = r.read_u32_leb(count);
    if (st != Status::Ok) return st;
    if (!mod.types.reserve(count)) return Status::ErrOutOfMemory;

    for (uint32_t i = 0; i < count; i++) {
        uint8_t form = 0;
        st = r.read_u8(form);
        if (st != Status::Ok) return st;
        if (form != 0x60) return Status::ErrInvalidType;

        FuncType ft;
        uint32_t nparams = 0;
        st = r.read_u32_leb(nparams);
        if (st != Status::Ok) return st;
        if (!ft.params.reserve(nparams)) return Status::ErrOutOfMemory;
        for (uint32_t p = 0; p < nparams; p++) {
            uint8_t vt = 0;
            st = r.read_u8(vt);
            if (st != Status::Ok) return st;
            if (!is_valid_val_type(vt)) return Status::ErrInvalidType;
            if (!ft.params.push_back(static_cast<ValType>(vt))) return Status::ErrOutOfMemory;
        }

        uint32_t nresults = 0;
        st = r.read_u32_leb(nresults);
        if (st != Status::Ok) return st;
        if (nresults > 1) return Status::ErrInvalidType; // Wasm 1.0 MVP allows 0 or 1 result
        if (nresults == 1) {
            uint8_t vt = 0;
            st = r.read_u8(vt);
            if (st != Status::Ok) return st;
            if (!is_valid_val_type(vt)) return Status::ErrInvalidType;
            ft.result = static_cast<ValType>(vt);
        } else {
            ft.result = ValType::Void;
        }

        if (!mod.types.push_back(static_cast<FuncType&&>(ft))) return Status::ErrOutOfMemory;
    }
    return Status::Ok;
}

Status parse_function_section(ByteReader& r, Module& mod) {
    uint32_t count = 0;
    Status st = r.read_u32_leb(count);
    if (st != Status::Ok) return st;
    if (!mod.func_type_indices.reserve(count)) return Status::ErrOutOfMemory;
    for (uint32_t i = 0; i < count; i++) {
        uint32_t tidx = 0;
        st = r.read_u32_leb(tidx);
        if (st != Status::Ok) return st;
        if (tidx >= mod.types.size()) return Status::ErrValidation;
        if (!mod.func_type_indices.push_back(tidx)) return Status::ErrOutOfMemory;
    }
    return Status::Ok;
}

Status parse_table_section(ByteReader& r, Module& mod) {
    uint32_t count = 0;
    Status st = r.read_u32_leb(count);
    if (st != Status::Ok) return st;
    if (count > 1) return Status::ErrValidation; // Wasm 1.0 MVP max 1 table
    if (count == 1) {
        uint8_t elem_type = 0;
        st = r.read_u8(elem_type);
        if (st != Status::Ok) return st;
        if (elem_type != 0x70) return Status::ErrInvalidType; // funcref
        st = read_limits(r, mod.table_limits);
        if (st != Status::Ok) return st;
        mod.has_table = true;
    }
    return Status::Ok;
}

Status parse_memory_section(ByteReader& r, Module& mod) {
    uint32_t count = 0;
    Status st = r.read_u32_leb(count);
    if (st != Status::Ok) return st;
    if (count > 1) return Status::ErrValidation; // Wasm 1.0 MVP max 1 memory
    if (count == 1) {
        st = read_limits(r, mod.memory_limits);
        if (st != Status::Ok) return st;
        if (mod.memory_limits.min > 65536u) return Status::ErrValidation;
        if (mod.memory_limits.has_max && mod.memory_limits.max > 65536u) return Status::ErrValidation;
        mod.has_memory = true;
    }
    return Status::Ok;
}

Status parse_global_section(ByteReader& r, Module& mod) {
    uint32_t count = 0;
    Status st = r.read_u32_leb(count);
    if (st != Status::Ok) return st;
    if (!mod.globals.reserve(count)) return Status::ErrOutOfMemory;
    for (uint32_t i = 0; i < count; i++) {
        uint8_t vt = 0;
        uint8_t mut = 0;
        st = r.read_u8(vt);
        if (st != Status::Ok) return st;
        if (!is_valid_val_type(vt)) return Status::ErrInvalidType;
        st = r.read_u8(mut);
        if (st != Status::Ok) return st;
        if (mut != 0 && mut != 1) return Status::ErrValidation;
        GlobalDef gd;
        gd.type = static_cast<ValType>(vt);
        gd.is_mutable = (mut == 1);
        st = read_init_expr(r, gd.init);
        if (st != Status::Ok) return st;
        if (!mod.globals.push_back(gd)) return Status::ErrOutOfMemory;
    }
    return Status::Ok;
}

Status parse_export_section(ByteReader& r, Module& mod) {
    uint32_t count = 0;
    Status st = r.read_u32_leb(count);
    if (st != Status::Ok) return st;
    if (!mod.exports.reserve(count)) return Status::ErrOutOfMemory;
    for (uint32_t i = 0; i < count; i++) {
        ExportDef ed;
        st = r.read_name(ed.name);
        if (st != Status::Ok) return st;
        uint8_t kind = 0;
        st = r.read_u8(kind);
        if (st != Status::Ok) return st;
        if (kind > 3) return Status::ErrValidation;
        ed.kind = static_cast<ExportKind>(kind);
        st = r.read_u32_leb(ed.index);
        if (st != Status::Ok) return st;
        if (!mod.exports.push_back(ed)) return Status::ErrOutOfMemory;
    }
    return Status::Ok;
}

Status parse_start_section(ByteReader& r, Module& mod) {
    uint32_t fidx = 0;
    Status st = r.read_u32_leb(fidx);
    if (st != Status::Ok) return st;
    if (fidx >= mod.func_type_indices.size()) return Status::ErrValidation;
    mod.has_start = true;
    mod.start_func = fidx;
    return Status::Ok;
}

Status parse_element_section(ByteReader& r, Module& mod) {
    uint32_t count = 0;
    Status st = r.read_u32_leb(count);
    if (st != Status::Ok) return st;
    if (!mod.elements.reserve(count)) return Status::ErrOutOfMemory;
    for (uint32_t i = 0; i < count; i++) {
        ElemSegment seg;
        st = r.read_u32_leb(seg.table_idx);
        if (st != Status::Ok) return st;
        if (seg.table_idx != 0 || !mod.has_table) return Status::ErrValidation;
        st = read_init_expr(r, seg.offset);
        if (st != Status::Ok) return st;
        uint32_t nfuncs = 0;
        st = r.read_u32_leb(nfuncs);
        if (st != Status::Ok) return st;
        if (!seg.func_indices.reserve(nfuncs)) return Status::ErrOutOfMemory;
        for (uint32_t j = 0; j < nfuncs; j++) {
            uint32_t fidx = 0;
            st = r.read_u32_leb(fidx);
            if (st != Status::Ok) return st;
            if (fidx >= mod.func_type_indices.size()) return Status::ErrValidation;
            if (!seg.func_indices.push_back(fidx)) return Status::ErrOutOfMemory;
        }
        if (!mod.elements.push_back(static_cast<ElemSegment&&>(seg))) return Status::ErrOutOfMemory;
    }
    return Status::Ok;
}

Status parse_code_section(ByteReader& r, Module& mod) {
    uint32_t count = 0;
    Status st = r.read_u32_leb(count);
    if (st != Status::Ok) return st;
    if (count != mod.func_type_indices.size()) return Status::ErrValidation;
    if (!mod.codes.reserve(count)) return Status::ErrOutOfMemory;

    for (uint32_t i = 0; i < count; i++) {
        uint32_t body_size = 0;
        st = r.read_u32_leb(body_size);
        if (st != Status::Ok) return st;
        if (body_size > r.remaining()) return Status::ErrUnexpectedEof;

        ByteReader br(r.cur(), body_size);
        st = r.skip(body_size);
        if (st != Status::Ok) return st;

        CodeBody body;
        uint32_t local_decls = 0;
        st = br.read_u32_leb(local_decls);
        if (st != Status::Ok) return st;
        for (uint32_t d = 0; d < local_decls; d++) {
            uint32_t n = 0;
            uint8_t vt = 0;
            st = br.read_u32_leb(n);
            if (st != Status::Ok) return st;
            st = br.read_u8(vt);
            if (st != Status::Ok) return st;
            if (!is_valid_val_type(vt)) return Status::ErrInvalidType;
            if (body.locals.size() + n > 65536u) return Status::ErrValidation;
            if (!body.locals.reserve(body.locals.size() + n)) return Status::ErrOutOfMemory;
            for (uint32_t k = 0; k < n; k++) {
                if (!body.locals.push_back(static_cast<ValType>(vt))) return Status::ErrOutOfMemory;
            }
        }
        body.code = br.cur();
        body.code_len = static_cast<uint32_t>(br.remaining());
        if (!mod.codes.push_back(static_cast<CodeBody&&>(body))) return Status::ErrOutOfMemory;
    }
    return Status::Ok;
}

Status parse_data_section(ByteReader& r, Module& mod) {
    uint32_t count = 0;
    Status st = r.read_u32_leb(count);
    if (st != Status::Ok) return st;
    if (!mod.data_segments.reserve(count)) return Status::ErrOutOfMemory;

    for (uint32_t i = 0; i < count; i++) {
        DataSegment seg;
        st = r.read_u32_leb(seg.mem_idx);
        if (st != Status::Ok) return st;
        if (seg.mem_idx != 0 || !mod.has_memory) return Status::ErrValidation;
        st = read_init_expr(r, seg.offset);
        if (st != Status::Ok) return st;
        uint32_t len = 0;
        st = r.read_u32_leb(len);
        if (st != Status::Ok) return st;
        if (len > r.remaining()) return Status::ErrUnexpectedEof;
        seg.bytes = r.cur();
        seg.len = len;
        st = r.skip(len);
        if (st != Status::Ok) return st;
        if (!mod.data_segments.push_back(seg)) return Status::ErrOutOfMemory;
    }
    return Status::Ok;
}

} // namespace

Status decode_module(const uint8_t* bytes, size_t len, Module& out) {
    ByteReader r(bytes, len);

    uint32_t magic = 0;
    uint32_t version = 0;
    Status st = r.read_u32_le(magic);
    if (st != Status::Ok) return st;
    if (magic != 0x6D736100u) return Status::ErrInvalidMagic; // "\0asm"

    st = r.read_u32_le(version);
    if (st != Status::Ok) return st;
    if (version != 1u) return Status::ErrInvalidVersion;

    uint8_t prev_sec = 0;
    while (!r.eof()) {
        uint8_t sec_id = 0;
        uint32_t sec_size = 0;
        st = r.read_u8(sec_id);
        if (st != Status::Ok) return st;
        st = r.read_u32_leb(sec_size);
        if (st != Status::Ok) return st;
        if (sec_size > r.remaining()) return Status::ErrUnexpectedEof;

        ByteReader sr(r.cur(), sec_size);
        st = r.skip(sec_size);
        if (st != Status::Ok) return st;
        out.section_count++;

        if (sec_id != 0) {
            if (sec_id <= prev_sec || sec_id > 11) return Status::ErrInvalidSection;
            prev_sec = sec_id;
        }

        switch (static_cast<SectionId>(sec_id)) {
            case SectionId::Custom:
                break;
            case SectionId::Type:
                st = parse_type_section(sr, out);
                break;
            case SectionId::Import: {
                uint32_t icount = 0;
                st = sr.read_u32_leb(icount);
                if (st == Status::Ok && icount > 0) return Status::ErrUnsupportedImport;
                break;
            }
            case SectionId::Function:
                st = parse_function_section(sr, out);
                break;
            case SectionId::Table:
                st = parse_table_section(sr, out);
                break;
            case SectionId::Memory:
                st = parse_memory_section(sr, out);
                break;
            case SectionId::Global:
                st = parse_global_section(sr, out);
                break;
            case SectionId::Export:
                st = parse_export_section(sr, out);
                break;
            case SectionId::Start:
                st = parse_start_section(sr, out);
                break;
            case SectionId::Element:
                st = parse_element_section(sr, out);
                break;
            case SectionId::Code:
                st = parse_code_section(sr, out);
                break;
            case SectionId::Data:
                st = parse_data_section(sr, out);
                break;
            default:
                return Status::ErrInvalidSection;
        }
        if (st != Status::Ok) return st;
        if (sec_id != 0 && !sr.eof()) return Status::ErrInvalidSection;
    }

    if (out.func_type_indices.size() != out.codes.size()) return Status::ErrValidation;
    return Status::Ok;
}

} // namespace glorp_wasm
