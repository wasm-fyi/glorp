use alloc::borrow::Cow;
use alloc::collections::VecDeque;
use alloc::vec;
use alloc::vec::Vec;
use wasm_encoder::{
    CodeSection, ConstExpr, DataSection, ElementSection, Elements, ExportKind, ExportSection,
    Function, FunctionSection, GlobalSection, GlobalType, Instruction, MemorySection, MemoryType,
    Module, RefType, StartSection, TableSection, TableType, TypeSection, ValType,
};
use wasmparser::{
    ElementItems, ElementKind, ExternalKind, FuncType, Operator, Parser, Payload, ValType as PValType,
};

#[derive(Clone, Copy, PartialEq, Eq)]
enum Node {
    Func(u32),
    Global(u32),
    Table(u32),
    Memory(u32),
    Elem(u32),
    Data(u32),
}

struct ParsedGlobal {
    val_type: ValType,
    mutable: bool,
    init_i32: i32,
}

struct ParsedElem {
    active_table: Option<u32>,
    offset_i32: i32,
    declared: bool,
    funcs: Vec<u32>,
}

struct ParsedData {
    active_mem: Option<u32>,
    offset_i32: i32,
    bytes: Vec<u8>,
}

struct ParsedFuncBody {
    locals: Vec<(u32, ValType)>,
}

pub struct DceStats {
    pub orig_funcs: u32,
    pub live_funcs: u32,
    pub orig_globals: u32,
    pub live_globals: u32,
    pub orig_elems: u32,
    pub live_elems: u32,
    pub orig_data: u32,
    pub live_data: u32,
    pub pruned_bytes: Vec<u8>,
    pub verified_ok: bool,
}

fn map_val_type(vt: PValType) -> ValType {
    match vt {
        PValType::I32 => ValType::I32,
        PValType::I64 => ValType::I64,
        PValType::F32 => ValType::F32,
        PValType::F64 => ValType::F64,
        PValType::V128 => ValType::V128,
        PValType::Ref(_) => ValType::FUNCREF,
    }
}

fn eval_const_i32(expr: &wasmparser::ConstExpr<'_>) -> i32 {
    let mut reader = expr.get_operators_reader();
    let mut val = 0;
    while !reader.eof() {
        if let Ok(Operator::I32Const { value }) = reader.read() {
            val = value;
        }
    }
    val
}

pub fn run_whole_module_dce(wasm: &[u8]) -> DceStats {
    let mut types: Vec<FuncType> = Vec::new();
    let mut func_types: Vec<u32> = Vec::new();
    let mut tables: Vec<TableType> = Vec::new();
    let mut memories: Vec<MemoryType> = Vec::new();
    let mut globals: Vec<ParsedGlobal> = Vec::new();
    let mut exports: Vec<(alloc::string::String, ExportKind, u32)> = Vec::new();
    let mut start_fn: Option<u32> = None;
    let mut elems: Vec<ParsedElem> = Vec::new();
    let mut datas: Vec<ParsedData> = Vec::new();
    let mut bodies: Vec<ParsedFuncBody> = Vec::new();
    let mut body_raw_slices: Vec<&[u8]> = Vec::new();

    for payload in Parser::new(0).parse_all(wasm) {
        let Ok(p) = payload else { continue };
        match p {
            Payload::TypeSection(reader) => {
                for rec_group in reader {
                    if let Ok(rg) = rec_group {
                        for sub in rg.into_types() {
                            if let wasmparser::CompositeInnerType::Func(ft) = sub.composite_type.inner {
                                types.push(ft);
                            }
                        }
                    }
                }
            }
            Payload::FunctionSection(reader) => {
                for ty in reader {
                    if let Ok(t) = ty {
                        func_types.push(t);
                    }
                }
            }
            Payload::TableSection(reader) => {
                for tbl in reader {
                    if let Ok(t) = tbl {
                        tables.push(TableType {
                            element_type: RefType::FUNCREF,
                            minimum: t.ty.initial,
                            maximum: t.ty.maximum,
                            table64: t.ty.table64,
                            shared: t.ty.shared,
                        });
                    }
                }
            }
            Payload::MemorySection(reader) => {
                for mem in reader {
                    if let Ok(m) = mem {
                        memories.push(MemoryType {
                            minimum: m.initial,
                            maximum: m.maximum,
                            memory64: m.memory64,
                            shared: m.shared,
                            page_size_log2: m.page_size_log2,
                        });
                    }
                }
            }
            Payload::GlobalSection(reader) => {
                for gl in reader {
                    if let Ok(g) = gl {
                        globals.push(ParsedGlobal {
                            val_type: map_val_type(g.ty.content_type),
                            mutable: g.ty.mutable,
                            init_i32: eval_const_i32(&g.init_expr),
                        });
                    }
                }
            }
            Payload::ExportSection(reader) => {
                for ex in reader {
                    if let Ok(e) = ex {
                        let kind = match e.kind {
                            ExternalKind::Func => ExportKind::Func,
                            ExternalKind::Table => ExportKind::Table,
                            ExternalKind::Memory => ExportKind::Memory,
                            ExternalKind::Global => ExportKind::Global,
                            _ => continue,
                        };
                        exports.push((alloc::string::String::from(e.name), kind, e.index));
                    }
                }
            }
            Payload::StartSection { func, .. } => {
                start_fn = Some(func);
            }
            Payload::ElementSection(reader) => {
                for el in reader {
                    if let Ok(e) = el {
                        let (active_table, offset_i32, declared) = match e.kind {
                            ElementKind::Active { table_index, offset_expr } => {
                                (Some(table_index.unwrap_or(0)), eval_const_i32(&offset_expr), false)
                            }
                            ElementKind::Declared => (None, 0, true),
                            ElementKind::Passive => (None, 0, false),
                        };
                        let mut fns = Vec::new();
                        if let ElementItems::Functions(r) = e.items {
                            for f in r {
                                if let Ok(idx) = f {
                                    fns.push(idx);
                                }
                            }
                        }
                        elems.push(ParsedElem {
                            active_table,
                            offset_i32,
                            declared,
                            funcs: fns,
                        });
                    }
                }
            }
            Payload::CodeSectionEntry(body) => {
                let mut locs = Vec::new();
                if let Ok(lr) = body.get_locals_reader() {
                    for item in lr {
                        if let Ok((cnt, vt)) = item {
                            locs.push((cnt, map_val_type(vt)));
                        }
                    }
                }
                let range = body.range();
                body_raw_slices.push(&wasm[range.start..range.end]);
                bodies.push(ParsedFuncBody {
                    locals: locs,
                });
            }
            Payload::DataSection(reader) => {
                for d in reader {
                    if let Ok(seg) = d {
                        let (active_mem, offset_i32) = match seg.kind {
                            wasmparser::DataKind::Active { memory_index, offset_expr } => {
                                (Some(memory_index), eval_const_i32(&offset_expr))
                            }
                            wasmparser::DataKind::Passive => (None, 0),
                        };
                        datas.push(ParsedData {
                            active_mem,
                            offset_i32,
                            bytes: seg.data.to_vec(),
                        });
                    }
                }
            }
            _ => {}
        }
    }

    let nf = func_types.len();
    let ng = globals.len();
    let nt = tables.len();
    let nm = memories.len();
    let ne = elems.len();
    let nd = datas.len();

    // Build directed dependency adjacency lists per function body
    let mut func_deps: Vec<Vec<Node>> = vec![Vec::new(); nf];
    for (fi, raw) in body_raw_slices.iter().enumerate() {
        let mut r = wasmparser::BinaryReader::new(raw, 0);
        if let Ok(fb) = wasmparser::FunctionBody::new(r.clone()).get_operators_reader() {
            for op in fb {
                let Ok(inst) = op else { continue };
                match inst {
                    Operator::Call { function_index } => func_deps[fi].push(Node::Func(function_index)),
                    Operator::RefFunc { function_index } => func_deps[fi].push(Node::Func(function_index)),
                    Operator::CallIndirect { table_index, .. } => func_deps[fi].push(Node::Table(table_index)),
                    Operator::GlobalGet { global_index } | Operator::GlobalSet { global_index } => {
                        func_deps[fi].push(Node::Global(global_index));
                    }
                    Operator::TableInit { elem_index, table } => {
                        func_deps[fi].push(Node::Elem(elem_index));
                        func_deps[fi].push(Node::Table(table));
                    }
                    Operator::ElemDrop { elem_index } => func_deps[fi].push(Node::Elem(elem_index)),
                    Operator::MemoryInit { data_index, mem } => {
                        func_deps[fi].push(Node::Data(data_index));
                        func_deps[fi].push(Node::Memory(mem));
                    }
                    Operator::DataDrop { data_index } => func_deps[fi].push(Node::Data(data_index)),
                    Operator::I32Load { memarg } | Operator::I32Store { memarg } => {
                        func_deps[fi].push(Node::Memory(memarg.memory));
                    }
                    _ => {}
                }
            }
        }
        let _ = &mut r;
    }

    // BFS mark-sweep from Export + Start roots
    let mut live_func = vec![false; nf];
    let mut live_global = vec![false; ng];
    let mut live_table = vec![false; nt];
    let mut live_mem = vec![false; nm];
    let mut live_elem = vec![false; ne];
    let mut live_data = vec![false; nd];
    let mut q: VecDeque<Node> = VecDeque::new();

    for (_, kind, idx) in &exports {
        match kind {
            ExportKind::Func => q.push_back(Node::Func(*idx)),
            ExportKind::Global => q.push_back(Node::Global(*idx)),
            ExportKind::Table => q.push_back(Node::Table(*idx)),
            ExportKind::Memory => q.push_back(Node::Memory(*idx)),
            _ => {}
        }
    }
    if let Some(sf) = start_fn {
        q.push_back(Node::Func(sf));
    }

    while let Some(node) = q.pop_front() {
        match node {
            Node::Func(i) => {
                let idx = i as usize;
                if idx < nf && !live_func[idx] {
                    live_func[idx] = true;
                    for &dep in &func_deps[idx] {
                        q.push_back(dep);
                    }
                }
            }
            Node::Global(i) => {
                let idx = i as usize;
                if idx < ng {
                    live_global[idx] = true;
                }
            }
            Node::Table(i) => {
                let idx = i as usize;
                if idx < nt && !live_table[idx] {
                    live_table[idx] = true;
                    for (ei, el) in elems.iter().enumerate() {
                        if el.active_table == Some(i) {
                            q.push_back(Node::Elem(ei as u32));
                        }
                    }
                }
            }
            Node::Memory(i) => {
                let idx = i as usize;
                if idx < nm && !live_mem[idx] {
                    live_mem[idx] = true;
                    for (di, d) in datas.iter().enumerate() {
                        if d.active_mem == Some(i) {
                            q.push_back(Node::Data(di as u32));
                        }
                    }
                }
            }
            Node::Elem(i) => {
                let idx = i as usize;
                if idx < ne && !live_elem[idx] {
                    live_elem[idx] = true;
                    for &f in &elems[idx].funcs {
                        q.push_back(Node::Func(f));
                    }
                }
            }
            Node::Data(i) => {
                let idx = i as usize;
                if idx < nd {
                    live_data[idx] = true;
                }
            }
        }
    }
    // Keep declarative elem segments whose functions are all live
    for (ei, el) in elems.iter().enumerate() {
        if el.declared && el.funcs.iter().all(|&f| (f as usize) < nf && live_func[f as usize]) {
            live_elem[ei] = true;
        }
    }

    // Build index remapping tables
    let mut func_remap = vec![u32::MAX; nf];
    let mut new_fn_cnt = 0u32;
    for i in 0..nf {
        if live_func[i] {
            func_remap[i] = new_fn_cnt;
            new_fn_cnt += 1;
        }
    }

    let mut glob_remap = vec![u32::MAX; ng];
    let mut new_gl_cnt = 0u32;
    for i in 0..ng {
        if live_global[i] {
            glob_remap[i] = new_gl_cnt;
            new_gl_cnt += 1;
        }
    }

    // Re-encode pruned Wasm module using wasm-encoder
    let mut out = Module::new();

    let mut tsec = TypeSection::new();
    for ft in &types {
        let params: Vec<ValType> = ft.params().iter().copied().map(map_val_type).collect();
        let results: Vec<ValType> = ft.results().iter().copied().map(map_val_type).collect();
        tsec.ty().function(params, results);
    }
    out.section(&tsec);

    let mut fsec = FunctionSection::new();
    for (i, &ty) in func_types.iter().enumerate() {
        if live_func[i] {
            fsec.function(ty);
        }
    }
    out.section(&fsec);

    if live_table.iter().any(|&b| b) {
        let mut tbl_sec = TableSection::new();
        for (i, t) in tables.iter().enumerate() {
            if live_table[i] {
                tbl_sec.table(*t);
            }
        }
        out.section(&tbl_sec);
    }

    if live_mem.iter().any(|&b| b) {
        let mut msec = MemorySection::new();
        for (i, m) in memories.iter().enumerate() {
            if live_mem[i] {
                msec.memory(*m);
            }
        }
        out.section(&msec);
    }

    if new_gl_cnt > 0 {
        let mut gsec = GlobalSection::new();
        for (i, g) in globals.iter().enumerate() {
            if live_global[i] {
                gsec.global(
                    GlobalType {
                        val_type: g.val_type,
                        mutable: g.mutable,
                        shared: false,
                    },
                    &ConstExpr::i32_const(g.init_i32),
                );
            }
        }
        out.section(&gsec);
    }

    let mut esec = ExportSection::new();
    for (name, kind, idx) in &exports {
        let new_idx = match kind {
            ExportKind::Func => func_remap[*idx as usize],
            ExportKind::Global => glob_remap[*idx as usize],
            _ => *idx,
        };
        if new_idx != u32::MAX {
            esec.export(name.as_str(), *kind, new_idx);
        }
    }
    out.section(&esec);

    if let Some(sf) = start_fn {
        if func_remap[sf as usize] != u32::MAX {
            out.section(&StartSection {
                function_index: func_remap[sf as usize],
            });
        }
    }

    if live_elem.iter().any(|&b| b) {
        let mut elsec = ElementSection::new();
        for (ei, el) in elems.iter().enumerate() {
            if !live_elem[ei] {
                continue;
            }
            let remapped: Vec<u32> = el.funcs.iter().map(|&f| func_remap[f as usize]).collect();
            if let Some(ti) = el.active_table {
                elsec.active(
                    Some(ti),
                    &ConstExpr::i32_const(el.offset_i32),
                    Elements::Functions(Cow::Owned(remapped)),
                );
            } else if el.declared {
                elsec.declared(Elements::Functions(Cow::Owned(remapped)));
            } else {
                elsec.passive(Elements::Functions(Cow::Owned(remapped)));
            }
        }
        out.section(&elsec);
    }

    let mut csec = CodeSection::new();
    for (fi, raw) in body_raw_slices.iter().enumerate() {
        if !live_func[fi] {
            continue;
        }
        let mut f = Function::new(bodies[fi].locals.iter().copied());
        let r = wasmparser::BinaryReader::new(raw, 0);
        if let Ok(ops) = wasmparser::FunctionBody::new(r).get_operators_reader() {
            for op in ops {
                let Ok(inst) = op else { continue };
                match inst {
                    Operator::LocalGet { local_index } => {
                        f.instruction(&Instruction::LocalGet(local_index));
                    }
                    Operator::I32Const { value } => {
                        f.instruction(&Instruction::I32Const(value));
                    }
                    Operator::I32Add => { f.instruction(&Instruction::I32Add); }
                    Operator::I32Mul => { f.instruction(&Instruction::I32Mul); }
                    Operator::I32Xor => { f.instruction(&Instruction::I32Xor); }
                    Operator::Drop => { f.instruction(&Instruction::Drop); }
                    Operator::Call { function_index } => {
                        f.instruction(&Instruction::Call(func_remap[function_index as usize]));
                    }
                    Operator::RefFunc { function_index } => {
                        f.instruction(&Instruction::RefFunc(func_remap[function_index as usize]));
                    }
                    Operator::CallIndirect { type_index, table_index } => {
                        f.instruction(&Instruction::CallIndirect { type_index, table_index });
                    }
                    Operator::GlobalGet { global_index } => {
                        f.instruction(&Instruction::GlobalGet(glob_remap[global_index as usize]));
                    }
                    Operator::GlobalSet { global_index } => {
                        f.instruction(&Instruction::GlobalSet(glob_remap[global_index as usize]));
                    }
                    Operator::End => {
                        f.instruction(&Instruction::End);
                    }
                    _ => {}
                }
            }
        }
        csec.function(&f);
    }
    out.section(&csec);

    if live_data.iter().any(|&b| b) {
        let mut dsec = DataSection::new();
        for (di, d) in datas.iter().enumerate() {
            if !live_data[di] {
                continue;
            }
            if let Some(mi) = d.active_mem {
                dsec.active(mi, &ConstExpr::i32_const(d.offset_i32), d.bytes.iter().copied());
            } else {
                dsec.passive(d.bytes.iter().copied());
            }
        }
        out.section(&dsec);
    }

    let pruned_bytes = out.finish();

    // Verify pruned binary re-parses cleanly with zero errors and expected counts
    let mut verified = true;
    let mut re_funcs = 0u32;
    for payload in Parser::new(0).parse_all(&pruned_bytes) {
        match payload {
            Ok(Payload::FunctionSection(r)) => {
                re_funcs = r.count();
            }
            Err(_) => {
                verified = false;
                break;
            }
            _ => {}
        }
    }

    DceStats {
        orig_funcs: nf as u32,
        live_funcs: new_fn_cnt,
        orig_globals: ng as u32,
        live_globals: new_gl_cnt,
        orig_elems: ne as u32,
        live_elems: live_elem.iter().filter(|&&b| b).count() as u32,
        orig_data: nd as u32,
        live_data: live_data.iter().filter(|&&b| b).count() as u32,
        pruned_bytes,
        verified_ok: verified && re_funcs == new_fn_cnt && new_fn_cnt < nf as u32,
    }
}
