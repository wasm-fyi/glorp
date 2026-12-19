use alloc::borrow::Cow;
use alloc::vec;
use alloc::vec::Vec;
use wasm_encoder::{
    CodeSection, ConstExpr, CustomSection, DataSection, DataSymbolDefinition, Encode, EntityType,
    FunctionSection, GlobalSection, GlobalType, ImportSection, LinkingSection, MemoryType, Module,
    RefType, SymbolTable, TableType, TypeSection, ValType,
};

struct RelocRecord {
    kind: u8,
    offset: u32,
    sym_idx: u32,
    addend: Option<i32>,
}

fn push_uleb(out: &mut Vec<u8>, mut v: u32) {
    loop {
        let mut b = (v & 0x7F) as u8;
        v >>= 7;
        if v != 0 {
            b |= 0x80;
        }
        out.push(b);
        if v == 0 {
            break;
        }
    }
}

fn push_sleb(out: &mut Vec<u8>, mut v: i32) {
    loop {
        let mut b = (v & 0x7F) as u8;
        v >>= 7;
        let done = (v == 0 && (b & 0x40) == 0) || (v == -1 && (b & 0x40) != 0);
        if !done {
            b |= 0x80;
        }
        out.push(b);
        if done {
            break;
        }
    }
}

fn has_addend(kind: u8) -> bool {
    matches!(kind, 3 | 4 | 5 | 8 | 9 | 10 | 12 | 15 | 16 | 17 | 18)
}

fn encode_reloc_custom(section_index: u32, records: &[RelocRecord]) -> Vec<u8> {
    let mut data = Vec::new();
    push_uleb(&mut data, section_index);
    push_uleb(&mut data, records.len() as u32);
    for r in records {
        data.push(r.kind);
        push_uleb(&mut data, r.offset);
        push_uleb(&mut data, r.sym_idx);
        if has_addend(r.kind) {
            push_sleb(&mut data, r.addend.unwrap_or(0));
        }
    }
    data
}

fn encode_padded_body(ops: &[u8]) -> Vec<u8> {
    // locals_vec_count = 0 (1 byte) + ops
    let mut body = Vec::with_capacity(1 + ops.len());
    body.push(0x00); // 0 local decls
    body.extend_from_slice(ops);
    body
}

fn encode_code_section_raw(bodies: &[Vec<u8>], body_offsets_out: &mut Vec<u32>) -> Vec<u8> {
    let mut payload = Vec::new();
    push_uleb(&mut payload, bodies.len() as u32);
    for b in bodies {
        push_uleb(&mut payload, b.len() as u32);
        let start = payload.len() as u32;
        body_offsets_out.push(start);
        payload.extend_from_slice(b);
    }
    payload
}

fn encode_data_section_raw(segments: &[&[u8]], seg_offsets_out: &mut Vec<u32>) -> Vec<u8> {
    let mut payload = Vec::new();
    push_uleb(&mut payload, segments.len() as u32);
    for seg in segments {
        payload.push(0x00); // active segment mem 0
        payload.push(0x41); // i32.const 0
        payload.push(0x00);
        payload.push(0x0B); // end
        push_uleb(&mut payload, seg.len() as u32);
        let start = payload.len() as u32;
        seg_offsets_out.push(start);
        payload.extend_from_slice(seg);
    }
    payload
}

struct RawCodeSec(Vec<u8>);
impl Encode for RawCodeSec {
    fn encode(&self, sink: &mut Vec<u8>) {
        sink.push(10); // Code section id
        push_uleb(sink, self.0.len() as u32);
        sink.extend_from_slice(&self.0);
    }
}
impl wasm_encoder::Section for RawCodeSec {
    fn id(&self) -> u8 { 10 }
}

struct RawDataSec(Vec<u8>);
impl Encode for RawDataSec {
    fn encode(&self, sink: &mut Vec<u8>) {
        sink.push(11); // Data section id
        push_uleb(sink, self.0.len() as u32);
        sink.extend_from_slice(&self.0);
    }
}
impl wasm_encoder::Section for RawDataSec {
    fn id(&self) -> u8 { 11 }
}

// Synthesize 4 relocatable .o object files with linking + reloc.CODE + reloc.DATA sections.
pub fn build_object_suite(variant: u32) -> Vec<Vec<u8>> {
    // -----------------------------------------------------------------
    // Object 0: crt_math.o
    //   Defines: func vec_dot(i32, i32)->i32, weak_crc32(i32)->i32 [WEAK]
    //            data CONST_TABLE (16 bytes)
    //   Section layout:
    //     0: Type, 1: Import, 2: Function, 3: Code, 4: Data, 5: linking, 6: reloc.CODE
    // -----------------------------------------------------------------
    let obj0 = {
        let mut m = Module::new();
        let mut types = TypeSection::new();
        types.ty().function([ValType::I32, ValType::I32], [ValType::I32]); // 0
        types.ty().function([ValType::I32], [ValType::I32]);               // 1
        m.section(&types);

        let mut imports = ImportSection::new();
        imports.import(
            "env",
            "__linear_memory",
            MemoryType { minimum: 1, maximum: None, memory64: false, shared: false, page_size_log2: None },
        );
        imports.import(
            "env",
            "__indirect_function_table",
            TableType { element_type: RefType::FUNCREF, minimum: 0, maximum: None, table64: false, shared: false },
        );
        m.section(&imports);

        let mut funcs = FunctionSection::new();
        funcs.function(0); // local func 0: vec_dot
        funcs.function(1); // local func 1: weak_crc32
        m.section(&funcs);

        // vec_dot: local.get 0, i32.load 2 (offset=0 -> reloc to CONST_TABLE + 4), i32.add, local.get 1, i32.add, end
        let b0 = encode_padded_body(&[
            0x20, 0x00, // local.get 0
            0x28, 0x02, 0x80, 0x80, 0x80, 0x80, 0x00, // i32.load align=2, offset=(5-byte LEB128 placeholder)
            0x6A, // i32.add
            0x20, 0x01, // local.get 1
            0x6A, // i32.add
            0x0B, // end
        ]);
        // weak_crc32: local.get 0, i32.const 1, i32.add, end
        let b1 = encode_padded_body(&[0x20, 0x00, 0x41, 0x01, 0x6A, 0x0B]);

        let mut code_offs = Vec::new();
        let code_payload = encode_code_section_raw(&[b0, b1], &mut code_offs);
        m.section(&RawCodeSec(code_payload));

        let const_bytes: [u8; 16] = [
            11 + variant as u8, 0, 0, 0,
            23 + variant as u8, 0, 0, 0,
            37, 0, 0, 0,
            53, 0, 0, 0,
        ];
        let mut data_offs = Vec::new();
        let data_payload = encode_data_section_raw(&[&const_bytes], &mut data_offs);
        m.section(&RawDataSec(data_payload));

        let mut linking = LinkingSection::new();
        let mut syms = SymbolTable::new();
        // sym 0: vec_dot (func 0)
        syms.function(SymbolTable::WASM_SYM_EXPORTED, 0, Some("vec_dot"));
        // sym 1: weak_crc32 (func 1, WEAK)
        syms.function(SymbolTable::WASM_SYM_BINDING_WEAK, 1, Some("weak_crc32"));
        // sym 2: CONST_TABLE (data seg 0, off 0, len 16)
        syms.data(0, "CONST_TABLE", Some(DataSymbolDefinition { index: 0, offset: 0, size: 16 }));
        linking.symbol_table(&syms);
        m.section(&linking);

        // Reloc on Code section (sec index 3): MemoryAddrLeb (kind=3) at body0 + 1 + 4 (after local_decl + local.get 0 + 0x28 + 0x02)
        let relocs = [RelocRecord {
            kind: 3, // R_WASM_MEMORY_ADDR_LEB
            offset: code_offs[0] + 1 + 4,
            sym_idx: 2, // CONST_TABLE
            addend: Some(4),
        }];
        m.section(&CustomSection {
            name: "reloc.CODE".into(),
            data: Cow::Owned(encode_reloc_custom(3, &relocs)),
        });

        let _ = (CodeSection::new(), DataSection::new());
        m.finish()
    };

    // -----------------------------------------------------------------
    // Object 1: hash_core.o
    //   Defines: STRONG weak_crc32(i32)->i32, hash_block(i32)->i32
    //            data HASH_DISPATCH (8 bytes: [table_idx_i32, const_addr_i32])
    //   Imports: data CONST_TABLE (UNDEFINED)
    //   Section layout:
    //     0: Type, 1: Import, 2: Function, 3: Code, 4: Data, 5: linking, 6: reloc.CODE, 7: reloc.DATA
    // -----------------------------------------------------------------
    let obj1 = {
        let mut m = Module::new();
        let mut types = TypeSection::new();
        types.ty().function([ValType::I32], [ValType::I32]); // 0
        m.section(&types);

        let mut imports = ImportSection::new();
        imports.import(
            "env",
            "__linear_memory",
            MemoryType { minimum: 1, maximum: None, memory64: false, shared: false, page_size_log2: None },
        );
        imports.import(
            "env",
            "__indirect_function_table",
            TableType { element_type: RefType::FUNCREF, minimum: 0, maximum: None, table64: false, shared: false },
        );
        m.section(&imports);

        let mut funcs = FunctionSection::new();
        funcs.function(0); // local func 0: weak_crc32 (STRONG override!)
        funcs.function(0); // local func 1: hash_block
        m.section(&funcs);

        let b0 = encode_padded_body(&[
            0x20, 0x00,
            0x41, 0x1F, // i32.const 31
            0x6C,       // i32.mul
            0x0B,
        ]);
        // hash_block(x): x ^ (i32.const CONST_TABLE) -> call weak_crc32
        let b1 = encode_padded_body(&[
            0x20, 0x00,
            0x41, 0x80, 0x80, 0x80, 0x80, 0x00, // i32.const <CONST_TABLE> (MemoryAddrSleb kind=4)
            0x73, // i32.xor
            0x10, 0x80, 0x80, 0x80, 0x80, 0x00, // call <weak_crc32> (FunctionIndexLeb kind=0)
            0x0B,
        ]);

        let mut code_offs = Vec::new();
        let code_payload = encode_code_section_raw(&[b0, b1], &mut code_offs);
        m.section(&RawCodeSec(code_payload));

        let dispatch_bytes: [u8; 8] = [0; 8];
        let mut data_offs = Vec::new();
        let data_payload = encode_data_section_raw(&[&dispatch_bytes], &mut data_offs);
        m.section(&RawDataSec(data_payload));

        let mut linking = LinkingSection::new();
        let mut syms = SymbolTable::new();
        // sym 0: weak_crc32 (STRONG!)
        syms.function(0, 0, Some("weak_crc32"));
        // sym 1: hash_block
        syms.function(0, 1, Some("hash_block"));
        // sym 2: CONST_TABLE (UNDEFINED)
        syms.data(SymbolTable::WASM_SYM_UNDEFINED, "CONST_TABLE", None);
        // sym 3: HASH_DISPATCH (data seg 0)
        syms.data(0, "HASH_DISPATCH", Some(DataSymbolDefinition { index: 0, offset: 0, size: 8 }));
        linking.symbol_table(&syms);
        m.section(&linking);

        let code_relocs = [
            RelocRecord {
                kind: 4, // R_WASM_MEMORY_ADDR_SLEB
                offset: code_offs[1] + 1 + 3, // local_decl + local.get 0 + 0x41
                sym_idx: 2, // CONST_TABLE
                addend: Some(8),
            },
            RelocRecord {
                kind: 0, // R_WASM_FUNCTION_INDEX_LEB
                offset: code_offs[1] + 1 + 10, // + 5-byte sleb + 0x73 + 0x10
                sym_idx: 0, // weak_crc32
                addend: None,
            },
        ];
        m.section(&CustomSection {
            name: "reloc.CODE".into(),
            data: Cow::Owned(encode_reloc_custom(3, &code_relocs)),
        });

        let data_relocs = [
            RelocRecord {
                kind: 2, // R_WASM_TABLE_INDEX_I32
                offset: data_offs[0],
                sym_idx: 1, // hash_block
                addend: None,
            },
            RelocRecord {
                kind: 5, // R_WASM_MEMORY_ADDR_I32
                offset: data_offs[0] + 4,
                sym_idx: 2, // CONST_TABLE
                addend: Some(0),
            },
        ];
        m.section(&CustomSection {
            name: "reloc.DATA".into(),
            data: Cow::Owned(encode_reloc_custom(4, &data_relocs)),
        });

        m.finish()
    };

    // -----------------------------------------------------------------
    // Object 2: parser.o
    //   Imports: func hash_block (fn 0), global g_seed (gl 0)
    //   Defines: func parse_header(i32)->i32, global g_local (gl 1)
    //   Uses: R_WASM_FUNCTION_INDEX_LEB, R_WASM_TABLE_INDEX_SLEB, R_WASM_TYPE_INDEX_LEB, R_WASM_GLOBAL_INDEX_LEB
    //   Section layout:
    //     0: Type, 1: Import, 2: Function, 3: Global, 4: Code, 5: linking, 6: reloc.CODE
    // -----------------------------------------------------------------
    let obj2 = {
        let mut m = Module::new();
        let mut types = TypeSection::new();
        types.ty().function([ValType::I32], [ValType::I32]); // 0
        types.ty().function([ValType::I32, ValType::I32], [ValType::I32]); // 1 (extra)
        m.section(&types);

        let mut imports = ImportSection::new();
        imports.import(
            "env",
            "__indirect_function_table",
            TableType { element_type: RefType::FUNCREF, minimum: 0, maximum: None, table64: false, shared: false },
        );
        imports.import("env", "hash_block", EntityType::Function(0)); // fn 0
        imports.import("env", "g_seed", EntityType::Global(GlobalType { val_type: ValType::I32, mutable: true, shared: false })); // gl 0
        m.section(&imports);

        let mut funcs = FunctionSection::new();
        funcs.function(0); // fn 1: parse_header
        m.section(&funcs);

        let mut globals = GlobalSection::new();
        globals.global(GlobalType { val_type: ValType::I32, mutable: false, shared: false }, &ConstExpr::i32_const(77)); // gl 1
        m.section(&globals);

        // parse_header(x):
        //   call hash_block(x)
        //   global.get g_seed
        //   i32.add
        //   i32.const <table_idx hash_block>
        //   call_indirect (type 0, table 0)
        //   global.get g_local
        //   i32.xor
        //   end
        let b0 = encode_padded_body(&[
            0x20, 0x00,                                     // 0..2
            0x10, 0x80, 0x80, 0x80, 0x80, 0x00,             // 2..8: call <hash_block> @ off+3
            0x23, 0x80, 0x80, 0x80, 0x80, 0x00,             // 8..14: global.get <g_seed> @ off+9
            0x6A,                                           // 14..15: i32.add
            0x41, 0x80, 0x80, 0x80, 0x80, 0x00,             // 15..21: i32.const <table_idx> @ off+16
            0x11, 0x80, 0x80, 0x80, 0x80, 0x00, 0x00,       // 21..28: call_indirect <type 0> @ off+22, table 0
            0x23, 0x81, 0x80, 0x80, 0x80, 0x00,             // 28..34: global.get <g_local> @ off+29
            0x73,                                           // 34..35: i32.xor
            0x0B,                                           // 35..36: end
        ]);

        let mut code_offs = Vec::new();
        let code_payload = encode_code_section_raw(&[b0], &mut code_offs);
        m.section(&RawCodeSec(code_payload));

        let mut linking = LinkingSection::new();
        let mut syms = SymbolTable::new();
        syms.function(0, 1, Some("parse_header"));                             // sym 0
        syms.function(SymbolTable::WASM_SYM_UNDEFINED, 0, Some("hash_block")); // sym 1
        syms.global(SymbolTable::WASM_SYM_UNDEFINED, 0, Some("g_seed"));       // sym 2
        syms.global(SymbolTable::WASM_SYM_BINDING_LOCAL, 1, Some("g_local"));  // sym 3
        linking.symbol_table(&syms);
        m.section(&linking);

        let code_relocs = [
            RelocRecord { kind: 0, offset: code_offs[0] + 1 + 3, sym_idx: 1, addend: None },  // FunctionIndexLeb
            RelocRecord { kind: 7, offset: code_offs[0] + 1 + 9, sym_idx: 2, addend: None },  // GlobalIndexLeb (g_seed)
            RelocRecord { kind: 1, offset: code_offs[0] + 1 + 16, sym_idx: 1, addend: None }, // TableIndexSleb (hash_block)
            RelocRecord { kind: 6, offset: code_offs[0] + 1 + 22, sym_idx: 0, addend: None }, // TypeIndexLeb (type 0 via sym 0? wait: type reloc sym_idx is raw type index!)
            RelocRecord { kind: 7, offset: code_offs[0] + 1 + 29, sym_idx: 3, addend: None }, // GlobalIndexLeb (g_local)
        ];
        m.section(&CustomSection {
            name: "reloc.CODE".into(),
            data: Cow::Owned(encode_reloc_custom(4, &code_relocs)),
        });

        m.finish()
    };

    // -----------------------------------------------------------------
    // Object 3: main.o
    //   Imports: vec_dot, weak_crc32, parse_header, HASH_DISPATCH
    //   Defines: g_seed (global 0), entry_run (exported fn)
    //   Section layout:
    //     0: Type, 1: Import, 2: Function, 3: Global, 4: Code, 5: linking, 6: reloc.CODE
    // -----------------------------------------------------------------
    let obj3 = {
        let mut m = Module::new();
        let mut types = TypeSection::new();
        types.ty().function([ValType::I32, ValType::I32], [ValType::I32]); // 0
        types.ty().function([ValType::I32], [ValType::I32]);               // 1
        m.section(&types);

        let mut imports = ImportSection::new();
        imports.import(
            "env",
            "__linear_memory",
            MemoryType { minimum: 1, maximum: None, memory64: false, shared: false, page_size_log2: None },
        );
        imports.import("env", "vec_dot", EntityType::Function(0));      // fn 0
        imports.import("env", "weak_crc32", EntityType::Function(1));   // fn 1
        imports.import("env", "parse_header", EntityType::Function(1)); // fn 2
        m.section(&imports);

        let mut funcs = FunctionSection::new();
        funcs.function(1); // fn 3: entry_run(i32)->i32
        m.section(&funcs);

        let mut globals = GlobalSection::new();
        globals.global(GlobalType { val_type: ValType::I32, mutable: true, shared: false }, &ConstExpr::i32_const(1337 + variant as i32));
        m.section(&globals);

        // entry_run(x):
        //   call parse_header(x)
        //   local.get 0
        //   call vec_dot
        //   call weak_crc32
        //   i32.const <HASH_DISPATCH>
        //   i32.load align=2 offset=4
        //   i32.add
        //   end
        let b0 = encode_padded_body(&[
            0x20, 0x00,                                     // 0..2
            0x10, 0x82, 0x80, 0x80, 0x80, 0x00,             // 2..8: call <parse_header> @ off+3
            0x20, 0x00,                                     // 8..10
            0x10, 0x80, 0x80, 0x80, 0x80, 0x00,             // 10..16: call <vec_dot> @ off+11
            0x10, 0x81, 0x80, 0x80, 0x80, 0x00,             // 16..22: call <weak_crc32> @ off+17
            0x41, 0x80, 0x80, 0x80, 0x80, 0x00,             // 22..28: i32.const <HASH_DISPATCH> @ off+23
            0x28, 0x02, 0x04,                               // 28..31: i32.load offset=4
            0x6A,                                           // 31..32
            0x0B,                                           // 32..33
        ]);

        let mut code_offs = Vec::new();
        let code_payload = encode_code_section_raw(&[b0], &mut code_offs);
        m.section(&RawCodeSec(code_payload));

        let mut linking = LinkingSection::new();
        let mut syms = SymbolTable::new();
        syms.function(SymbolTable::WASM_SYM_EXPORTED, 3, Some("entry_run"));     // sym 0
        syms.function(SymbolTable::WASM_SYM_UNDEFINED, 0, Some("vec_dot"));      // sym 1
        syms.function(SymbolTable::WASM_SYM_UNDEFINED, 1, Some("weak_crc32"));   // sym 2
        syms.function(SymbolTable::WASM_SYM_UNDEFINED, 2, Some("parse_header")); // sym 3
        syms.global(0, 0, Some("g_seed"));                                       // sym 4
        syms.data(SymbolTable::WASM_SYM_UNDEFINED, "HASH_DISPATCH", None);       // sym 5
        linking.symbol_table(&syms);
        m.section(&linking);

        let code_relocs = [
            RelocRecord { kind: 0, offset: code_offs[0] + 1 + 3, sym_idx: 3, addend: None },
            RelocRecord { kind: 0, offset: code_offs[0] + 1 + 11, sym_idx: 1, addend: None },
            RelocRecord { kind: 0, offset: code_offs[0] + 1 + 17, sym_idx: 2, addend: None },
            RelocRecord { kind: 4, offset: code_offs[0] + 1 + 23, sym_idx: 5, addend: Some(0) },
        ];
        m.section(&CustomSection {
            name: "reloc.CODE".into(),
            data: Cow::Owned(encode_reloc_custom(4, &code_relocs)),
        });

        m.finish()
    };

    vec![obj0, obj1, obj2, obj3]
}
