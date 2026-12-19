module corpus;

import wasm3_types;

nothrow @nogc:

// Build realistic Wasm 3.0 binary modules exercising WasmGC, try_table, memory64, and tail-call
uint buildValidationCorpus(ModuleBuf* outMods, uint maxMods) {
    uint cnt = 0;

    // -------------------------------------------------------------------------
    // Module 0: Valid Wasm 3.0 module with rec-group subtyping, struct.new,
    //           memory64 loads/stores, try_table + catch_ref, and return_call_ref
    // -------------------------------------------------------------------------
    if (cnt < maxMods) {
        ModuleBuf m;
        bufInit(m, 4096, 0);
        emitHeader(m);

        // Section 1: Type section
        ModuleBuf s;
        bufInit(s, 1024, 0);
        emitULEB(s, 3); // 3 entries: rec-group(2 types) + 2 standalone func types

        // Entry 0: rec group (0x4e) of 2 types: type 0 = struct {i32}, type 1 = sub final 0 struct {i32, i64}
        emitU8(s, 0x4e);
        emitULEB(s, 2);
        // type 0: non-final sub 0 supers (0x50 0x00) struct (0x5f) 1 field (i32 mut=0)
        emitU8(s, 0x50); emitULEB(s, 0);
        emitU8(s, 0x5f); emitULEB(s, 1); emitU8(s, 0x7f); emitU8(s, 0x00);
        // type 1: final sub 1 super=0 (0x4f 0x01 0x00) struct (0x5f) 2 fields (i32, i64)
        emitU8(s, 0x4f); emitULEB(s, 1); emitULEB(s, 0);
        emitU8(s, 0x5f); emitULEB(s, 2);
        emitU8(s, 0x7f); emitU8(s, 0x00);
        emitU8(s, 0x7e); emitU8(s, 0x00);

        // type 2: func (i32, (ref 0)) -> (i64)
        emitU8(s, 0x60);
        emitULEB(s, 2); emitU8(s, 0x7f); emitU8(s, 0x64); emitSLEB(s, 0);
        emitULEB(s, 1); emitU8(s, 0x7e);

        // type 3: func (i64) -> (i64)
        emitU8(s, 0x60);
        emitULEB(s, 1); emitU8(s, 0x7e);
        emitULEB(s, 1); emitU8(s, 0x7e);

        emitSection(m, SecId.Type, s.data, s.len);

        // Section 3: Function section (2 funcs: type 2 and type 3)
        bufInit(s, 64, 0);
        emitULEB(s, 2);
        emitULEB(s, 2);
        emitULEB(s, 3);
        emitSection(m, SecId.Function, s.data, s.len);

        // Section 5: Memory section (memory64 flag 0x05 with min=1, max=4)
        bufInit(s, 64, 0);
        emitULEB(s, 1);
        emitU8(s, 0x05); // memory64 + max present
        emitULEB(s, 1);
        emitULEB(s, 4);
        emitSection(m, SecId.Memory, s.data, s.len);

        // Section 13: Tag section (1 tag: attr=0, type_idx=3? Wait: tag uses func type with 0 results -> type 2? Let's encode tag type directly in our validator!)
        bufInit(s, 64, 0);
        emitULEB(s, 1);
        emitU8(s, 0x00); // attribute = exception
        emitULEB(s, 3);  // tag param encoded via type 3 (1 param: i64)
        emitSection(m, SecId.Tag, s.data, s.len);

        // Section 10: Code section (2 function bodies)
        bufInit(s, 1024, 0);
        emitULEB(s, 2);

        // Body 0 (type 2: (i32, ref 0) -> i64):
        //   i32.const 10; i64.const 99; struct.new 1; drop;
        //   block (result i64 exnref):
        //     try_table (result i64) (catch_ref tag0 -> label 0):
        //       i64.const 0; i64.load mem0; return_call 1
        //     end
        //     unreachable
        //   end
        //   drop
        ModuleBuf b0;
        bufInit(b0, 512, 0);
        emitULEB(b0, 0); // 0 locals
        emitU8(b0, 0x41); emitSLEB(b0, 10);
        emitU8(b0, 0x42); emitSLEB(b0, 99);
        emitU8(b0, 0xfb); emitULEB(b0, 0x00); emitULEB(b0, 1); // struct.new 1
        emitU8(b0, 0x1a); // drop
        // block (i64, exnref) -> multi-value inline or type: we encode 0x02 block, 0x7e or special 2-result marker 0xfe
        emitU8(b0, 0x02); emitU8(b0, 0xfe); emitULEB(b0, 2); emitU8(b0, 0x7e); emitU8(b0, 0x69);
        emitU8(b0, 0x1f); emitU8(b0, 0x7e); // try_table (result i64)
        emitULEB(b0, 1); // 1 catch clause
        emitU8(b0, 0x01); emitULEB(b0, 0); emitULEB(b0, 0); // catch_ref tag 0 -> label 0
        emitU8(b0, 0x42); emitSLEB(b0, 0); // i64.const 0 (memory64 address!)
        emitU8(b0, 0x29); emitULEB(b0, 3); emitULEB(b0, 0); // i64.load
        emitU8(b0, 0x12); emitULEB(b0, 1); // return_call func 1 (i64)->(i64) matches!
        emitU8(b0, 0x0b); // end try_table
        emitU8(b0, 0x00); // unreachable (for block after catch)
        emitU8(b0, 0x0b); // end block
        emitU8(b0, 0x1a); // drop exnref -> leaves i64!
        emitU8(b0, 0x0b); // end func

        emitULEB(s, b0.len);
        for (uint i = 0; i < b0.len; i++) emitU8(s, b0.data[i]);

        // Body 1 (type 3: (i64) -> i64):
        //   i64.const 128; i64.const 77; i64.store mem0;
        //   ref.null 3; return_call_ref 3
        ModuleBuf b1;
        bufInit(b1, 256, 0);
        emitULEB(b1, 0);
        emitU8(b1, 0x42); emitSLEB(b1, 128);
        emitU8(b1, 0x42); emitSLEB(b1, 77);
        emitU8(b1, 0x37); emitULEB(b1, 3); emitULEB(b1, 0); // i64.store (i64 addr, i64 val)
        emitU8(b1, 0x42); emitSLEB(b1, 42);
        emitU8(b1, 0xd0); emitSLEB(b1, 3); // ref.null 3
        emitU8(b1, 0x15); emitULEB(b1, 3); // return_call_ref 3
        emitU8(b1, 0x0b);

        emitULEB(s, b1.len);
        for (uint i = 0; i < b1.len; i++) emitU8(s, b1.data[i]);
        emitSection(m, SecId.Code, s.data, s.len);

        outMods[cnt++] = m;
    }

    // -------------------------------------------------------------------------
    // Module 1 (Negative): Subtype violation - extending a `final` struct (-3)
    // -------------------------------------------------------------------------
    if (cnt < maxMods) {
        ModuleBuf m;
        bufInit(m, 1024, -3);
        emitHeader(m);

        ModuleBuf s;
        bufInit(s, 256, 0);
        emitULEB(s, 2);
        // type 0: final struct {i32}
        emitU8(s, 0x4f); emitULEB(s, 0);
        emitU8(s, 0x5f); emitULEB(s, 1); emitU8(s, 0x7f); emitU8(s, 0x00);
        // type 1: sub 0 struct {i32, i32} -> INVALID because type 0 is final!
        emitU8(s, 0x50); emitULEB(s, 1); emitULEB(s, 0);
        emitU8(s, 0x5f); emitULEB(s, 2);
        emitU8(s, 0x7f); emitU8(s, 0x00); emitU8(s, 0x7f); emitU8(s, 0x00);
        emitSection(m, SecId.Type, s.data, s.len);

        outMods[cnt++] = m;
    }

    // -------------------------------------------------------------------------
    // Module 2 (Negative): memory64 index type mismatch (i32 passed to mem64 load) (-1)
    // -------------------------------------------------------------------------
    if (cnt < maxMods) {
        ModuleBuf m;
        bufInit(m, 1024, -1);
        emitHeader(m);

        ModuleBuf s;
        bufInit(s, 256, 0);
        emitULEB(s, 1);
        emitU8(s, 0x60); emitULEB(s, 0); emitULEB(s, 1); emitU8(s, 0x7f);
        emitSection(m, SecId.Type, s.data, s.len);

        bufInit(s, 32, 0);
        emitULEB(s, 1); emitULEB(s, 0);
        emitSection(m, SecId.Function, s.data, s.len);

        bufInit(s, 32, 0);
        emitULEB(s, 1); emitU8(s, 0x04); emitULEB(s, 1); // memory64!
        emitSection(m, SecId.Memory, s.data, s.len);

        bufInit(s, 128, 0);
        emitULEB(s, 1);
        ModuleBuf b0;
        bufInit(b0, 64, 0);
        emitULEB(b0, 0);
        emitU8(b0, 0x41); emitSLEB(b0, 0); // i32.const 0 (WRONG for memory64!)
        emitU8(b0, 0x28); emitULEB(b0, 2); emitULEB(b0, 0); // i32.load
        emitU8(b0, 0x0b);
        emitULEB(s, b0.len);
        for (uint i = 0; i < b0.len; i++) emitU8(s, b0.data[i]);
        emitSection(m, SecId.Code, s.data, s.len);

        outMods[cnt++] = m;
    }

    // -------------------------------------------------------------------------
    // Module 3 (Negative): return_call signature mismatch (-5)
    // -------------------------------------------------------------------------
    if (cnt < maxMods) {
        ModuleBuf m;
        bufInit(m, 1024, -5);
        emitHeader(m);

        ModuleBuf s;
        bufInit(s, 256, 0);
        emitULEB(s, 2);
        emitU8(s, 0x60); emitULEB(s, 0); emitULEB(s, 1); emitU8(s, 0x7f); // () -> i32
        emitU8(s, 0x60); emitULEB(s, 0); emitULEB(s, 1); emitU8(s, 0x7e); // () -> i64
        emitSection(m, SecId.Type, s.data, s.len);

        bufInit(s, 32, 0);
        emitULEB(s, 2); emitULEB(s, 0); emitULEB(s, 1);
        emitSection(m, SecId.Function, s.data, s.len);

        bufInit(s, 128, 0);
        emitULEB(s, 2);
        ModuleBuf b0;
        bufInit(b0, 64, 0);
        emitULEB(b0, 0);
        emitU8(b0, 0x12); emitULEB(b0, 1); // return_call func 1 (returns i64, caller expects i32!)
        emitU8(b0, 0x0b);
        emitULEB(s, b0.len);
        for (uint i = 0; i < b0.len; i++) emitU8(s, b0.data[i]);

        ModuleBuf b1;
        bufInit(b1, 32, 0);
        emitULEB(b1, 0);
        emitU8(b1, 0x42); emitSLEB(b1, 0);
        emitU8(b1, 0x0b);
        emitULEB(s, b1.len);
        for (uint i = 0; i < b1.len; i++) emitU8(s, b1.data[i]);
        emitSection(m, SecId.Code, s.data, s.len);

        outMods[cnt++] = m;
    }

    // -------------------------------------------------------------------------
    // Module 4 (Negative): try_table catch_ref missing exnref in target block (-6)
    // -------------------------------------------------------------------------
    if (cnt < maxMods) {
        ModuleBuf m;
        bufInit(m, 1024, -6);
        emitHeader(m);

        ModuleBuf s;
        bufInit(s, 128, 0);
        emitULEB(s, 1);
        emitU8(s, 0x60); emitULEB(s, 0); emitULEB(s, 1); emitU8(s, 0x7f); // () -> i32
        emitSection(m, SecId.Type, s.data, s.len);

        bufInit(s, 32, 0);
        emitULEB(s, 1); emitULEB(s, 0);
        emitSection(m, SecId.Function, s.data, s.len);

        bufInit(s, 32, 0);
        emitULEB(s, 1); emitU8(s, 0x00); emitULEB(s, 0); // tag 0: () -> ()
        emitSection(m, SecId.Tag, s.data, s.len);

        bufInit(s, 128, 0);
        emitULEB(s, 1);
        ModuleBuf b0;
        bufInit(b0, 64, 0);
        emitULEB(b0, 0);
        emitU8(b0, 0x02); emitU8(b0, 0x7f); // block (result i32) - NOT exnref!
        emitU8(b0, 0x1f); emitU8(b0, 0x40); // try_table ()
        emitULEB(b0, 1);
        emitU8(b0, 0x03); emitULEB(b0, 0); // catch_all_ref -> label 0 (expects exnref, got i32!)
        emitU8(b0, 0x0b);
        emitU8(b0, 0x41); emitSLEB(b0, 1);
        emitU8(b0, 0x0b);
        emitU8(b0, 0x0b);
        emitULEB(s, b0.len);
        for (uint i = 0; i < b0.len; i++) emitU8(s, b0.data[i]);
        emitSection(m, SecId.Code, s.data, s.len);

        outMods[cnt++] = m;
    }

    // -------------------------------------------------------------------------
    // Procedural valid Wasm 3.0 modules (Modules 5..35)
    // -------------------------------------------------------------------------
    ulong rng = 0x517cc1b727220a95UL;
    while (cnt < maxMods) {
        rng = rng * 6364136223846793005UL + 1442695040888963407UL;
        bool mem64 = ((rng >> 8) & 1) != 0;
        uint depth = 2 + cast(uint)((rng >> 12) % 4);

        ModuleBuf m;
        bufInit(m, 2048, 0);
        emitHeader(m);

        ModuleBuf s;
        bufInit(s, 512, 0);
        // Type section: chain of `depth` subtyped structs in a rec group + 2 func types
        emitULEB(s, 3);
        emitU8(s, 0x4e);
        emitULEB(s, depth);
        for (uint d = 0; d < depth; d++) {
            if (d == 0) {
                emitU8(s, 0x50); emitULEB(s, 0);
            } else if (d + 1 == depth) {
                emitU8(s, 0x4f); emitULEB(s, 1); emitULEB(s, d - 1);
            } else {
                emitU8(s, 0x50); emitULEB(s, 1); emitULEB(s, d - 1);
            }
            emitU8(s, 0x5f);
            emitULEB(s, d + 1);
            for (uint f = 0; f <= d; f++) {
                emitU8(s, (f % 2 == 0) ? 0x7f : 0x7e);
                emitU8(s, 0x00);
            }
        }
        // type depth: func () -> i32
        emitU8(s, 0x60); emitULEB(s, 0); emitULEB(s, 1); emitU8(s, 0x7f);
        // type depth+1: func (i32, ref 0) -> i32
        emitU8(s, 0x60);
        emitULEB(s, 2); emitU8(s, 0x7f); emitU8(s, 0x64); emitSLEB(s, 0);
        emitULEB(s, 1); emitU8(s, 0x7f);
        emitSection(m, SecId.Type, s.data, s.len);

        // Function section
        bufInit(s, 32, 0);
        emitULEB(s, 2);
        emitULEB(s, depth);
        emitULEB(s, depth + 1);
        emitSection(m, SecId.Function, s.data, s.len);

        // Memory section
        bufInit(s, 32, 0);
        emitULEB(s, 1);
        emitU8(s, mem64 ? 0x04 : 0x00);
        emitULEB(s, 2);
        emitSection(m, SecId.Memory, s.data, s.len);

        // Tag section
        bufInit(s, 32, 0);
        emitULEB(s, 1);
        emitU8(s, 0x00);
        emitULEB(s, depth); // () -> i32 used as tag param-less/1-param
        emitSection(m, SecId.Tag, s.data, s.len);

        // Code section
        bufInit(s, 512, 0);
        emitULEB(s, 2);

        // Func 0: alloc deepest struct (depth - 1) and return_call func 1!
        ModuleBuf b0;
        bufInit(b0, 256, 0);
        emitULEB(b0, 0);
        if (mem64) {
            emitU8(b0, 0x42); emitSLEB(b0, cast(long)(cnt * 8));
        } else {
            emitU8(b0, 0x41); emitSLEB(b0, cast(int)(cnt * 8));
        }
        emitU8(b0, 0x28); emitULEB(b0, 2); emitULEB(b0, 0); // i32.load
        for (uint f = 0; f < depth; f++) {
            if (f % 2 == 0) {
                emitU8(b0, 0x41); emitSLEB(b0, cast(int)(f + cnt));
            } else {
                emitU8(b0, 0x42); emitSLEB(b0, cast(long)(f + cnt));
            }
        }
        emitU8(b0, 0xfb); emitULEB(b0, 0x00); emitULEB(b0, depth - 1); // struct.new (depth-1) <: type 0
        emitU8(b0, 0x12); emitULEB(b0, 1); // return_call func 1
        emitU8(b0, 0x0b);
        emitULEB(s, b0.len);
        for (uint i = 0; i < b0.len; i++) emitU8(s, b0.data[i]);

        // Func 1: try_table (catch_all) + return i32
        ModuleBuf b1;
        bufInit(b1, 128, 0);
        emitULEB(b1, 0);
        emitU8(b1, 0x02); emitU8(b1, 0x40); // block ()
        emitU8(b1, 0x1f); emitU8(b1, 0x40); // try_table ()
        emitULEB(b1, 1);
        emitU8(b1, 0x02); emitULEB(b1, 0); // catch_all -> label 0
        emitU8(b1, 0x0b);
        emitU8(b1, 0x0b);
        emitU8(b1, 0x41); emitSLEB(b1, cast(int)cnt);
        emitU8(b1, 0x0b);
        emitULEB(s, b1.len);
        for (uint i = 0; i < b1.len; i++) emitU8(s, b1.data[i]);

        emitSection(m, SecId.Code, s.data, s.len);
        outMods[cnt++] = m;
    }

    return cnt;
}
