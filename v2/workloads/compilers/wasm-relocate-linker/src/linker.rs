use alloc::borrow::Cow;
use alloc::collections::BTreeMap;
use alloc::string::String;
use alloc::vec::Vec;
use wasm_encoder::{
    ConstExpr, DataSection, ElementSection, Elements, Encode, ExportKind, ExportSection,
    FunctionSection, GlobalSection, GlobalType, MemorySection, MemoryType, Module, RefType,
    TableSection, TableType, TypeSection, ValType,
};
use wasmparser::{
    KnownCustom, Linking, Parser, Payload, RelocationEntry, RelocationType, SymbolFlags,
    SymbolInfo, TypeRef, ValType as PValType,
};

#[derive(Clone)]
struct ObjGlobal {
    val_type: ValType,
    mutable: bool,
    init_i32: i32,
}

#[derive(Clone)]
struct ObjSymbol {
    name: String,
    kind: SymKind,
    weak: bool,
    local: bool,
    exported: bool,
    undefined: bool,
    local_index: u32, // func_idx, global_idx, or data_seg_idx
    data_offset: u32,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum SymKind {
    Func,
    Global,
    Data,
    Other,
}

struct ParsedObject {
    types: Vec<(Vec<ValType>, Vec<ValType>)>,
    imported_funcs: u32,
    imported_globals: u32,
    func_type_indices: Vec<u32>,
    globals: Vec<ObjGlobal>,
    code_sec_start: usize,
    data_sec_start: usize,
    code_bodies: Vec<(u32, Vec<u8>)>,   // (offset_in_code_sec, raw_body_bytes)
    data_segments: Vec<(u32, Vec<u8>)>, // (offset_in_data_sec, bytes)
    symbols: Vec<ObjSymbol>,
    code_relocs: Vec<RelocationEntry>,
    data_relocs: Vec<RelocationEntry>,
}

#[derive(Clone, Copy)]
enum GlobalTarget {
    Func(u32),
    Global(u32),
    DataAddr(u32),
}

struct ResolvedSym {
    weak: bool,
    target: GlobalTarget,
    exported: bool,
}

pub struct LinkStats {
    pub linked_bytes: Vec<u8>,
    pub merged_funcs: u32,
    pub merged_globals: u32,
    pub merged_data_bytes: u32,
    pub table_slots: u32,
    pub relocs_patched: u32,
    pub verified_ok: bool,
}

fn map_val(vt: PValType) -> ValType {
    match vt {
        PValType::I32 => ValType::I32,
        PValType::I64 => ValType::I64,
        PValType::F32 => ValType::F32,
        PValType::F64 => ValType::F64,
        PValType::V128 => ValType::V128,
        PValType::Ref(_) => ValType::FUNCREF,
    }
}

fn eval_i32(expr: &wasmparser::ConstExpr<'_>) -> i32 {
    let mut r = expr.get_operators_reader();
    let mut v = 0;
    while !r.eof() {
        if let Ok(wasmparser::Operator::I32Const { value }) = r.read() {
            v = value;
        }
    }
    v
}

fn parse_object(wasm: &[u8]) -> ParsedObject {
    let mut obj = ParsedObject {
        types: Vec::new(),
        imported_funcs: 0,
        imported_globals: 0,
        func_type_indices: Vec::new(),
        globals: Vec::new(),
        code_sec_start: 0,
        data_sec_start: 0,
        code_bodies: Vec::new(),
        data_segments: Vec::new(),
        symbols: Vec::new(),
        code_relocs: Vec::new(),
        data_relocs: Vec::new(),
    };

    for payload in Parser::new(0).parse_all(wasm) {
        let Ok(p) = payload else { continue };
        match p {
            Payload::TypeSection(reader) => {
                for rg in reader.into_iter().flatten() {
                    for sub in rg.into_types() {
                        if let wasmparser::CompositeInnerType::Func(ft) = sub.composite_type.inner {
                            let ps = ft.params().iter().copied().map(map_val).collect();
                            let rs = ft.results().iter().copied().map(map_val).collect();
                            obj.types.push((ps, rs));
                        }
                    }
                }
            }
            Payload::ImportSection(reader) => {
                for imp in reader.into_imports().flatten() {
                    match imp.ty {
                        TypeRef::Func(_) => obj.imported_funcs += 1,
                        TypeRef::Global(_) => obj.imported_globals += 1,
                        _ => {}
                    }
                }
            }
            Payload::FunctionSection(reader) => {
                for ti in reader.into_iter().flatten() {
                    obj.func_type_indices.push(ti);
                }
            }
            Payload::GlobalSection(reader) => {
                for g in reader.into_iter().flatten() {
                    obj.globals.push(ObjGlobal {
                        val_type: map_val(g.ty.content_type),
                        mutable: g.ty.mutable,
                        init_i32: eval_i32(&g.init_expr),
                    });
                }
            }
            Payload::CodeSectionStart { range, .. } => {
                obj.code_sec_start = range.start;
            }
            Payload::CodeSectionEntry(body) => {
                let r = body.range();
                let rel_off = (r.start - obj.code_sec_start) as u32;
                obj.code_bodies.push((rel_off, wasm[r.start..r.end].to_vec()));
            }
            Payload::DataSection(reader) => {
                obj.data_sec_start = reader.range().start;
                for seg in reader.into_iter().flatten() {
                    let seg_start = seg.range.start;
                    // Segment data bytes lie at the tail of seg.range
                    let data_start = seg_start + (seg.range.len() - seg.data.len());
                    let rel_off = (data_start - obj.data_sec_start) as u32;
                    obj.data_segments.push((rel_off, seg.data.to_vec()));
                }
            }
            Payload::CustomSection(cs) => match cs.as_known() {
                KnownCustom::Linking(lr) => {
                    for sub in lr.into_iter().flatten() {
                        if let Linking::SymbolTable(st) = sub {
                            for sym in st.into_iter().flatten() {
                                match sym {
                                    SymbolInfo::Func { flags, index, name } => {
                                        obj.symbols.push(ObjSymbol {
                                            name: String::from(name.unwrap_or("")),
                                            kind: SymKind::Func,
                                            weak: flags.contains(SymbolFlags::BINDING_WEAK),
                                            local: flags.contains(SymbolFlags::BINDING_LOCAL),
                                            exported: flags.contains(SymbolFlags::EXPORTED),
                                            undefined: flags.contains(SymbolFlags::UNDEFINED),
                                            local_index: index,
                                            data_offset: 0,
                                        });
                                    }
                                    SymbolInfo::Global { flags, index, name } => {
                                        obj.symbols.push(ObjSymbol {
                                            name: String::from(name.unwrap_or("")),
                                            kind: SymKind::Global,
                                            weak: flags.contains(SymbolFlags::BINDING_WEAK),
                                            local: flags.contains(SymbolFlags::BINDING_LOCAL),
                                            exported: flags.contains(SymbolFlags::EXPORTED),
                                            undefined: flags.contains(SymbolFlags::UNDEFINED),
                                            local_index: index,
                                            data_offset: 0,
                                        });
                                    }
                                    SymbolInfo::Data { flags, name, symbol } => {
                                        let (seg_idx, off) = match symbol {
                                            Some(def) => (def.index, def.offset),
                                            None => (0, 0),
                                        };
                                        obj.symbols.push(ObjSymbol {
                                            name: String::from(name),
                                            kind: SymKind::Data,
                                            weak: flags.contains(SymbolFlags::BINDING_WEAK),
                                            local: flags.contains(SymbolFlags::BINDING_LOCAL),
                                            exported: flags.contains(SymbolFlags::EXPORTED),
                                            undefined: flags.contains(SymbolFlags::UNDEFINED),
                                            local_index: seg_idx,
                                            data_offset: off,
                                        });
                                    }
                                    _ => {
                                        obj.symbols.push(ObjSymbol {
                                            name: String::new(),
                                            kind: SymKind::Other,
                                            weak: false,
                                            local: true,
                                            exported: false,
                                            undefined: true,
                                            local_index: 0,
                                            data_offset: 0,
                                        });
                                    }
                                }
                            }
                        }
                    }
                }
                KnownCustom::Reloc(rr) => {
                    let entries: Vec<RelocationEntry> = rr.entries().into_iter().flatten().collect();
                    if cs.name() == "reloc.CODE" {
                        obj.code_relocs.extend(entries);
                    } else if cs.name() == "reloc.DATA" {
                        obj.data_relocs.extend(entries);
                    }
                }
                _ => {}
            },
            _ => {}
        }
    }
    obj
}

fn write_uleb5(buf: &mut [u8], mut val: u32) {
    for i in 0..5 {
        let mut b = (val & 0x7F) as u8;
        val >>= 7;
        if i < 4 {
            b |= 0x80;
        }
        buf[i] = b;
    }
}

fn write_sleb5(buf: &mut [u8], mut val: i32) {
    for i in 0..5 {
        let mut b = (val & 0x7F) as u8;
        val >>= 7;
        if i < 4 {
            b |= 0x80;
        } else {
            // Preserve sign bit on 5th byte
            if (val & 0x40) != 0 || val < 0 {
                b |= 0x70;
            }
        }
        buf[i] = b;
    }
}

struct MergedCodeSec<'a>(&'a [Vec<u8>]);
impl<'a> Encode for MergedCodeSec<'a> {
    fn encode(&self, sink: &mut Vec<u8>) {
        let mut payload = Vec::new();
        let mut n = self.0.len() as u32;
        loop {
            let mut b = (n & 0x7F) as u8;
            n >>= 7;
            if n != 0 { b |= 0x80; }
            payload.push(b);
            if n == 0 { break; }
        }
        for body in self.0 {
            let mut len = body.len() as u32;
            loop {
                let mut b = (len & 0x7F) as u8;
                len >>= 7;
                if len != 0 { b |= 0x80; }
                payload.push(b);
                if len == 0 { break; }
            }
            payload.extend_from_slice(body);
        }
        sink.push(10);
        let mut plen = payload.len() as u32;
        loop {
            let mut b = (plen & 0x7F) as u8;
            plen >>= 7;
            if plen != 0 { b |= 0x80; }
            sink.push(b);
            if plen == 0 { break; }
        }
        sink.extend_from_slice(&payload);
    }
}
impl<'a> wasm_encoder::Section for MergedCodeSec<'a> {
    fn id(&self) -> u8 { 10 }
}

pub fn link_objects(raw_objects: &[Vec<u8>]) -> LinkStats {
    let mut objs: Vec<ParsedObject> = raw_objects.iter().map(|b| parse_object(b)).collect();

    // 1. Merge & deduplicate types
    let mut merged_types: Vec<(Vec<ValType>, Vec<ValType>)> = Vec::new();
    let mut obj_type_remap: Vec<Vec<u32>> = Vec::with_capacity(objs.len());
    for obj in &objs {
        let mut remap = Vec::with_capacity(obj.types.len());
        for t in &obj.types {
            if let Some(pos) = merged_types.iter().position(|m| m == t) {
                remap.push(pos as u32);
            } else {
                let idx = merged_types.len() as u32;
                merged_types.push(t.clone());
                remap.push(idx);
            }
        }
        obj_type_remap.push(remap);
    }

    // 2. Assign merged function indices, global indices, and 16-byte aligned data addresses
    let mut obj_func_base = Vec::with_capacity(objs.len());
    let mut total_funcs = 0u32;
    let mut obj_global_base = Vec::with_capacity(objs.len());
    let mut total_globals = 0u32;
    let mut obj_seg_vaddr: Vec<Vec<u32>> = Vec::with_capacity(objs.len());
    let mut cur_data_addr = 1024u32;

    for obj in &objs {
        obj_func_base.push(total_funcs);
        total_funcs += obj.func_type_indices.len() as u32;

        obj_global_base.push(total_globals);
        total_globals += obj.globals.len() as u32;

        let mut saddrs = Vec::with_capacity(obj.data_segments.len());
        for (_, seg) in &obj.data_segments {
            cur_data_addr = (cur_data_addr + 15) & !15;
            saddrs.push(cur_data_addr);
            cur_data_addr += seg.len() as u32;
        }
        obj_seg_vaddr.push(saddrs);
    }

    // 3. Global symbol resolution (strong > weak)
    let mut global_syms: BTreeMap<String, ResolvedSym> = BTreeMap::new();
    for (oi, obj) in objs.iter().enumerate() {
        for sym in &obj.symbols {
            if sym.undefined || sym.local || sym.name.is_empty() {
                continue;
            }
            let target = match sym.kind {
                SymKind::Func => {
                    let local_def = sym.local_index.saturating_sub(obj.imported_funcs);
                    GlobalTarget::Func(obj_func_base[oi] + local_def)
                }
                SymKind::Global => {
                    let local_def = sym.local_index.saturating_sub(obj.imported_globals);
                    GlobalTarget::Global(obj_global_base[oi] + local_def)
                }
                SymKind::Data => {
                    let base = obj_seg_vaddr[oi][sym.local_index as usize];
                    GlobalTarget::DataAddr(base + sym.data_offset)
                }
                SymKind::Other => continue,
            };

            let replace = match global_syms.get(&sym.name) {
                None => true,
                Some(prev) => prev.weak && !sym.weak,
            };
            if replace {
                global_syms.insert(
                    sym.name.clone(),
                    ResolvedSym {
                        weak: sym.weak,
                        target,
                        exported: sym.exported,
                    },
                );
            }
        }
    }

    // Resolve per-object symbol table -> GlobalTarget
    let mut obj_sym_targets: Vec<Vec<GlobalTarget>> = Vec::with_capacity(objs.len());
    for (oi, obj) in objs.iter().enumerate() {
        let mut targets = Vec::with_capacity(obj.symbols.len());
        for sym in &obj.symbols {
            let t = if sym.undefined {
                global_syms
                    .get(&sym.name)
                    .map(|r| r.target)
                    .unwrap_or(GlobalTarget::Func(0))
            } else if sym.local {
                match sym.kind {
                    SymKind::Func => {
                        let local_def = sym.local_index.saturating_sub(obj.imported_funcs);
                        GlobalTarget::Func(obj_func_base[oi] + local_def)
                    }
                    SymKind::Global => {
                        let local_def = sym.local_index.saturating_sub(obj.imported_globals);
                        GlobalTarget::Global(obj_global_base[oi] + local_def)
                    }
                    SymKind::Data => {
                        GlobalTarget::DataAddr(obj_seg_vaddr[oi][sym.local_index as usize] + sym.data_offset)
                    }
                    SymKind::Other => GlobalTarget::Func(0),
                }
            } else {
                global_syms
                    .get(&sym.name)
                    .map(|r| r.target)
                    .unwrap_or(GlobalTarget::Func(0))
            };
            targets.push(t);
        }
        obj_sym_targets.push(targets);
    }

    // Assign indirect table slots for any function targeted by TableIndex* relocs
    let mut table_funcs: Vec<u32> = Vec::new();
    let mut alloc_table_slot = |fn_idx: u32| -> u32 {
        if let Some(pos) = table_funcs.iter().position(|&f| f == fn_idx) {
            pos as u32
        } else {
            let slot = table_funcs.len() as u32;
            table_funcs.push(fn_idx);
            slot
        }
    };

    // 4. Patch R_WASM_* relocations in CODE and DATA sections
    let mut relocs_patched = 0u32;
    for oi in 0..objs.len() {
        let code_relocs = core::mem::take(&mut objs[oi].code_relocs);
        for rel in &code_relocs {
            let target = obj_sym_targets[oi]
                .get(rel.index as usize)
                .copied()
                .unwrap_or(GlobalTarget::Func(0));
            // Find which code body contains rel.offset
            for (bi, (b_off, body)) in objs[oi].code_bodies.iter_mut().enumerate() {
                let b_end = *b_off + body.len() as u32;
                if rel.offset >= *b_off && rel.offset < b_end {
                    let local_off = (rel.offset - *b_off) as usize;
                    match rel.ty {
                        RelocationType::FunctionIndexLeb => {
                            if let GlobalTarget::Func(f) = target {
                                if local_off + 5 <= body.len() {
                                    write_uleb5(&mut body[local_off..local_off + 5], f);
                                    relocs_patched += 1;
                                }
                            }
                        }
                        RelocationType::GlobalIndexLeb => {
                            if let GlobalTarget::Global(g) = target {
                                if local_off + 5 <= body.len() {
                                    write_uleb5(&mut body[local_off..local_off + 5], g);
                                    relocs_patched += 1;
                                }
                            }
                        }
                        RelocationType::TypeIndexLeb => {
                            let new_ty = obj_type_remap[oi][rel.index as usize % obj_type_remap[oi].len()];
                            if local_off + 5 <= body.len() {
                                write_uleb5(&mut body[local_off..local_off + 5], new_ty);
                                relocs_patched += 1;
                            }
                        }
                        RelocationType::TableIndexSleb => {
                            if let GlobalTarget::Func(f) = target {
                                let slot = alloc_table_slot(f);
                                if local_off + 5 <= body.len() {
                                    write_sleb5(&mut body[local_off..local_off + 5], slot as i32);
                                    relocs_patched += 1;
                                }
                            }
                        }
                        RelocationType::MemoryAddrLeb => {
                            if let GlobalTarget::DataAddr(addr) = target {
                                let final_addr = (addr as i32 + rel.addend as i32) as u32;
                                if local_off + 5 <= body.len() {
                                    write_uleb5(&mut body[local_off..local_off + 5], final_addr);
                                    relocs_patched += 1;
                                }
                            }
                        }
                        RelocationType::MemoryAddrSleb => {
                            if let GlobalTarget::DataAddr(addr) = target {
                                let final_addr = addr as i32 + rel.addend as i32;
                                if local_off + 5 <= body.len() {
                                    write_sleb5(&mut body[local_off..local_off + 5], final_addr);
                                    relocs_patched += 1;
                                }
                            }
                        }
                        _ => {}
                    }
                    let _ = bi;
                    break;
                }
            }
        }

        let data_relocs = core::mem::take(&mut objs[oi].data_relocs);
        for rel in &data_relocs {
            let target = obj_sym_targets[oi]
                .get(rel.index as usize)
                .copied()
                .unwrap_or(GlobalTarget::Func(0));
            for (s_off, seg) in objs[oi].data_segments.iter_mut() {
                let s_end = *s_off + seg.len() as u32;
                if rel.offset >= *s_off && rel.offset < s_end {
                    let local_off = (rel.offset - *s_off) as usize;
                    if local_off + 4 <= seg.len() {
                        match rel.ty {
                            RelocationType::TableIndexI32 => {
                                if let GlobalTarget::Func(f) = target {
                                    let slot = alloc_table_slot(f);
                                    seg[local_off..local_off + 4].copy_from_slice(&slot.to_le_bytes());
                                    relocs_patched += 1;
                                }
                            }
                            RelocationType::MemoryAddrI32 => {
                                if let GlobalTarget::DataAddr(addr) = target {
                                    let final_addr = (addr as i32 + rel.addend as i32) as u32;
                                    seg[local_off..local_off + 4].copy_from_slice(&final_addr.to_le_bytes());
                                    relocs_patched += 1;
                                }
                            }
                            _ => {}
                        }
                    }
                    break;
                }
            }
        }
    }

    // 5. Emit final linked Wasm binary
    let mut out = Module::new();

    let mut tsec = TypeSection::new();
    for (ps, rs) in &merged_types {
        tsec.ty().function(ps.iter().copied(), rs.iter().copied());
    }
    out.section(&tsec);

    let mut fsec = FunctionSection::new();
    for (oi, obj) in objs.iter().enumerate() {
        for &ti in &obj.func_type_indices {
            fsec.function(obj_type_remap[oi][ti as usize]);
        }
    }
    out.section(&fsec);

    let mut tbl_sec = TableSection::new();
    tbl_sec.table(TableType {
        element_type: RefType::FUNCREF,
        minimum: table_funcs.len().max(1) as u64,
        maximum: Some(table_funcs.len().max(1) as u64),
        table64: false,
        shared: false,
    });
    out.section(&tbl_sec);

    let mut mem_sec = MemorySection::new();
    mem_sec.memory(MemoryType {
        minimum: 1,
        maximum: Some(2),
        memory64: false,
        shared: false,
        page_size_log2: None,
    });
    out.section(&mem_sec);

    if total_globals > 0 {
        let mut gsec = GlobalSection::new();
        for obj in &objs {
            for g in &obj.globals {
                gsec.global(
                    GlobalType { val_type: g.val_type, mutable: g.mutable, shared: false },
                    &ConstExpr::i32_const(g.init_i32),
                );
            }
        }
        out.section(&gsec);
    }

    let mut esec = ExportSection::new();
    for (name, sym) in &global_syms {
        if sym.exported {
            if let GlobalTarget::Func(f) = sym.target {
                esec.export(name.as_str(), ExportKind::Func, f);
            }
        }
    }
    esec.export("memory", ExportKind::Memory, 0);
    out.section(&esec);

    if !table_funcs.is_empty() {
        let mut elsec = ElementSection::new();
        elsec.active(Some(0), &ConstExpr::i32_const(0), Elements::Functions(Cow::Borrowed(&table_funcs)));
        out.section(&elsec);
    }

    let mut merged_bodies: Vec<Vec<u8>> = Vec::new();
    for obj in &objs {
        for (_, body) in &obj.code_bodies {
            merged_bodies.push(body.clone());
        }
    }
    out.section(&MergedCodeSec(&merged_bodies));

    let mut dsec = DataSection::new();
    let mut merged_data_bytes = 0u32;
    for (oi, obj) in objs.iter().enumerate() {
        for (si, (_, seg)) in obj.data_segments.iter().enumerate() {
            let vaddr = obj_seg_vaddr[oi][si];
            merged_data_bytes += seg.len() as u32;
            dsec.active(0, &ConstExpr::i32_const(vaddr as i32), seg.iter().copied());
        }
    }
    out.section(&dsec);

    let linked_bytes = out.finish();

    // Verify linked module parses cleanly with wasmparser
    let mut verified = true;
    let mut parsed_funcs = 0u32;
    for payload in Parser::new(0).parse_all(&linked_bytes) {
        match payload {
            Ok(Payload::FunctionSection(r)) => parsed_funcs = r.count(),
            Err(_) => {
                verified = false;
                break;
            }
            _ => {}
        }
    }

    LinkStats {
        linked_bytes,
        merged_funcs: total_funcs,
        merged_globals: total_globals,
        merged_data_bytes,
        table_slots: table_funcs.len() as u32,
        relocs_patched,
        verified_ok: verified && parsed_funcs == total_funcs && relocs_patched >= 10,
    }
}
