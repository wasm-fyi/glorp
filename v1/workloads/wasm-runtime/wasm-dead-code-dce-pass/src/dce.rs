use alloc::collections::VecDeque;
use alloc::vec::Vec;
use core::convert::Infallible;
use fixedbitset::FixedBitSet;
use wasm_encoder::reencode::{utils, Reencode};
use wasm_encoder::{
    CodeSection, DataSection, ElementSection, ExportSection, FunctionSection, GlobalSection,
    MemorySection, Module, StartSection, TableSection, TypeSection,
};
use wasmparser::{ElementKind, Operator, Parser, Payload};

#[allow(dead_code)]
pub struct DceStats {
    pub orig_funcs: u32,
    pub live_funcs: u32,
    pub pruned_funcs: u32,
    pub orig_datas: u32,
    pub live_datas: u32,
    pub pruned_datas: u32,
    pub orig_bytes: u32,
    pub pruned_bytes: u32,
}

pub struct DceOutput {
    pub wasm: Vec<u8>,
    pub stats: DceStats,
}

struct ParsedElement<'a> {
    raw: wasmparser::Element<'a>,
    table_idx: Option<u32>,
    is_active: bool,
    funcs: Vec<u32>,
}

struct ParsedModule<'a> {
    types: Vec<wasmparser::RecGroup>,
    func_type_indices: Vec<u32>,
    tables: Vec<wasmparser::Table<'a>>,
    memories: Vec<wasmparser::MemoryType>,
    globals: Vec<wasmparser::Global<'a>>,
    exports: Vec<wasmparser::Export<'a>>,
    start_func: Option<u32>,
    elements: Vec<ParsedElement<'a>>,
    datas: Vec<wasmparser::Data<'a>>,
    bodies: Vec<wasmparser::FunctionBody<'a>>,
}

struct FuncEdges {
    callees: Vec<u32>,
    call_indirect_tables: Vec<(u32, u32)>, // (table_index, type_index)
    globals_used: Vec<u32>,
    memories_used: Vec<u32>,
    datas_used: Vec<u32>,
    elems_used: Vec<u32>,
}

struct DceReencoder {
    func_map: Vec<Option<u32>>,
    data_map: Vec<Option<u32>>,
    elem_map: Vec<Option<u32>>,
}

impl Reencode for DceReencoder {
    type Error = Infallible;

    fn function_index(&mut self, func: u32) -> Result<u32, wasm_encoder::reencode::Error<Self::Error>> {
        Ok(self.func_map[func as usize].unwrap_or(0))
    }

    fn data_index(&mut self, data: u32) -> Result<u32, wasm_encoder::reencode::Error<Self::Error>> {
        Ok(self.data_map[data as usize].unwrap_or(0))
    }

    fn element_index(&mut self, element: u32) -> Result<u32, wasm_encoder::reencode::Error<Self::Error>> {
        Ok(self.elem_map[element as usize].unwrap_or(0))
    }
}

fn scan_body_edges(body: &wasmparser::FunctionBody<'_>) -> Result<FuncEdges, ()> {
    let mut edges = FuncEdges {
        callees: Vec::new(),
        call_indirect_tables: Vec::new(),
        globals_used: Vec::new(),
        memories_used: Vec::new(),
        datas_used: Vec::new(),
        elems_used: Vec::new(),
    };

    let mut reader = body.get_operators_reader().map_err(|_| ())?;
    while !reader.eof() {
        let op = reader.read().map_err(|_| ())?;
        match op {
            Operator::Call { function_index }
            | Operator::ReturnCall { function_index }
            | Operator::RefFunc { function_index } => {
                edges.callees.push(function_index);
            }
            Operator::CallIndirect {
                type_index,
                table_index,
                ..
            }
            | Operator::ReturnCallIndirect {
                type_index,
                table_index,
            } => {
                edges.call_indirect_tables.push((table_index, type_index));
            }
            Operator::GlobalGet { global_index } | Operator::GlobalSet { global_index } => {
                edges.globals_used.push(global_index);
            }
            Operator::I32Load { memarg }
            | Operator::I64Load { memarg }
            | Operator::F32Load { memarg }
            | Operator::F64Load { memarg }
            | Operator::I32Store { memarg }
            | Operator::I64Store { memarg }
            | Operator::F32Store { memarg }
            | Operator::F64Store { memarg } => {
                edges.memories_used.push(memarg.memory);
            }
            Operator::MemoryGrow { mem } | Operator::MemorySize { mem } => {
                edges.memories_used.push(mem);
            }
            Operator::MemoryInit { data_index, mem } => {
                edges.datas_used.push(data_index);
                edges.memories_used.push(mem);
            }
            Operator::DataDrop { data_index } => {
                edges.datas_used.push(data_index);
            }
            Operator::TableInit { elem_index, table } => {
                edges.elems_used.push(elem_index);
                edges.call_indirect_tables.push((table, u32::MAX));
            }
            Operator::ElemDrop { elem_index } => {
                edges.elems_used.push(elem_index);
            }
            _ => {}
        }
    }
    Ok(edges)
}

fn scan_const_expr_funcs(expr: &wasmparser::ConstExpr<'_>, out_funcs: &mut Vec<u32>) {
    let mut reader = expr.get_operators_reader();
    while let Ok(op) = reader.read() {
        if let Operator::RefFunc { function_index } = op {
            out_funcs.push(function_index);
        }
    }
}

pub fn run_dce_pass(wasm_bytes: &[u8]) -> Result<DceOutput, ()> {
    let mut parsed = ParsedModule {
        types: Vec::new(),
        func_type_indices: Vec::new(),
        tables: Vec::new(),
        memories: Vec::new(),
        globals: Vec::new(),
        exports: Vec::new(),
        start_func: None,
        elements: Vec::new(),
        datas: Vec::new(),
        bodies: Vec::new(),
    };

    for payload in Parser::new(0).parse_all(wasm_bytes) {
        let payload = payload.map_err(|_| ())?;
        match payload {
            Payload::TypeSection(reader) => {
                for rec in reader {
                    parsed.types.push(rec.map_err(|_| ())?);
                }
            }
            Payload::ImportSection(reader) => {
                if reader.count() > 0 {
                    return Err(()); // Pure core modules have zero imports
                }
            }
            Payload::FunctionSection(reader) => {
                for f in reader {
                    parsed.func_type_indices.push(f.map_err(|_| ())?);
                }
            }
            Payload::TableSection(reader) => {
                for t in reader {
                    parsed.tables.push(t.map_err(|_| ())?);
                }
            }
            Payload::MemorySection(reader) => {
                for m in reader {
                    parsed.memories.push(m.map_err(|_| ())?);
                }
            }
            Payload::GlobalSection(reader) => {
                for g in reader {
                    parsed.globals.push(g.map_err(|_| ())?);
                }
            }
            Payload::ExportSection(reader) => {
                for e in reader {
                    parsed.exports.push(e.map_err(|_| ())?);
                }
            }
            Payload::StartSection { func, .. } => {
                parsed.start_func = Some(func);
            }
            Payload::ElementSection(reader) => {
                for elem in reader {
                    let elem = elem.map_err(|_| ())?;
                    let mut funcs = Vec::new();
                    match &elem.items {
                        wasmparser::ElementItems::Functions(freader) => {
                            for f in freader.clone() {
                                funcs.push(f.map_err(|_| ())?);
                            }
                        }
                        wasmparser::ElementItems::Expressions(_ty, ereader) => {
                            for expr in ereader.clone() {
                                let expr = expr.map_err(|_| ())?;
                                scan_const_expr_funcs(&expr, &mut funcs);
                            }
                        }
                    }
                    let (is_active, table_idx) = match elem.kind {
                        ElementKind::Active { table_index, .. } => {
                            (true, Some(table_index.unwrap_or(0)))
                        }
                        ElementKind::Passive | ElementKind::Declared => (false, None),
                    };
                    parsed.elements.push(ParsedElement {
                        raw: elem,
                        table_idx,
                        is_active,
                        funcs,
                    });
                }
            }
            Payload::DataSection(reader) => {
                for d in reader {
                    parsed.datas.push(d.map_err(|_| ())?);
                }
            }
            Payload::CodeSectionEntry(body) => {
                parsed.bodies.push(body);
            }
            _ => {}
        }
    }

    let n_funcs = parsed.func_type_indices.len();
    if n_funcs != parsed.bodies.len() {
        return Err(());
    }

    let mut body_edges = Vec::with_capacity(n_funcs);
    for body in &parsed.bodies {
        body_edges.push(scan_body_edges(body)?);
    }

    let mut live_funcs = FixedBitSet::with_capacity(n_funcs);
    let mut live_tables = FixedBitSet::with_capacity(parsed.tables.len());
    let mut live_memories = FixedBitSet::with_capacity(parsed.memories.len());
    let mut live_elems = FixedBitSet::with_capacity(parsed.elements.len());
    let mut live_datas = FixedBitSet::with_capacity(parsed.datas.len());

    let mut queue = VecDeque::new();

    // Seed BFS from exports and start function
    for exp in &parsed.exports {
        match exp.kind {
            wasmparser::ExternalKind::Func | wasmparser::ExternalKind::FuncExact => {
                let f = exp.index as usize;
                if f < n_funcs && !live_funcs.contains(f) {
                    live_funcs.insert(f);
                    queue.push_back(f);
                }
            }
            wasmparser::ExternalKind::Table => {
                let t = exp.index as usize;
                if t < parsed.tables.len() {
                    live_tables.insert(t);
                }
            }
            wasmparser::ExternalKind::Memory => {
                let m = exp.index as usize;
                if m < parsed.memories.len() {
                    live_memories.insert(m);
                }
            }
            _ => {}
        }
    }
    if let Some(sf) = parsed.start_func {
        let s = sf as usize;
        if s < n_funcs && !live_funcs.contains(s) {
            live_funcs.insert(s);
            queue.push_back(s);
        }
    }

    // BFS propagation over direct calls + indirect elem table calls
    while let Some(fidx) = queue.pop_front() {
        let edges = &body_edges[fidx];
        for &callee in &edges.callees {
            let c = callee as usize;
            if c < n_funcs && !live_funcs.contains(c) {
                live_funcs.insert(c);
                queue.push_back(c);
            }
        }
        for &(tbl, _ty) in &edges.call_indirect_tables {
            let t = tbl as usize;
            if t < parsed.tables.len() && !live_tables.contains(t) {
                live_tables.insert(t);
            }
        }
        for &mem in &edges.memories_used {
            let m = mem as usize;
            if m < parsed.memories.len() {
                live_memories.insert(m);
            }
        }
        for &di in &edges.datas_used {
            let d = di as usize;
            if d < parsed.datas.len() {
                live_datas.insert(d);
            }
        }
        for &ei in &edges.elems_used {
            let e = ei as usize;
            if e < parsed.elements.len() && !live_elems.contains(e) {
                live_elems.insert(e);
                for &tf in &parsed.elements[e].funcs {
                    let f = tf as usize;
                    if f < n_funcs && !live_funcs.contains(f) {
                        live_funcs.insert(f);
                        queue.push_back(f);
                    }
                }
            }
        }

        // If any newly discovered table is live, activate its active element segments
        for (eidx, elem) in parsed.elements.iter().enumerate() {
            if elem.is_active && !live_elems.contains(eidx) {
                if let Some(tidx) = elem.table_idx {
                    if (tidx as usize) < parsed.tables.len() && live_tables.contains(tidx as usize)
                    {
                        live_elems.insert(eidx);
                        for &tf in &elem.funcs {
                            let f = tf as usize;
                            if f < n_funcs && !live_funcs.contains(f) {
                                live_funcs.insert(f);
                                queue.push_back(f);
                            }
                        }
                    }
                }
            }
        }
    }

    // Active data segments on live memories are live; passive unreferenced data segments are pruned
    for (didx, d) in parsed.datas.iter().enumerate() {
        if let wasmparser::DataKind::Active { memory_index, .. } = d.kind {
            if (memory_index as usize) < parsed.memories.len()
                && live_memories.contains(memory_index as usize)
            {
                live_datas.insert(didx);
            }
        }
    }

    // Build index remapping tables
    let mut func_map = alloc::vec![None; n_funcs];
    let mut next_func = 0u32;
    for i in 0..n_funcs {
        if live_funcs.contains(i) {
            func_map[i] = Some(next_func);
            next_func += 1;
        }
    }

    let mut data_map = alloc::vec![None; parsed.datas.len()];
    let mut next_data = 0u32;
    for i in 0..parsed.datas.len() {
        if live_datas.contains(i) {
            data_map[i] = Some(next_data);
            next_data += 1;
        }
    }

    let mut elem_map = alloc::vec![None; parsed.elements.len()];
    let mut next_elem = 0u32;
    for i in 0..parsed.elements.len() {
        if live_elems.contains(i) {
            elem_map[i] = Some(next_elem);
            next_elem += 1;
        }
    }

    let mut reenc = DceReencoder {
        func_map,
        data_map,
        elem_map,
    };

    // Re-encode pruned module
    let mut out_mod = Module::new();

    if !parsed.types.is_empty() {
        let mut types = TypeSection::new();
        for rec in parsed.types {
            utils::parse_recursive_type_group(&mut reenc, types.ty(), rec).map_err(|_| ())?;
        }
        out_mod.section(&types);
    }

    if next_func > 0 {
        let mut funcs = FunctionSection::new();
        for (i, &ty_idx) in parsed.func_type_indices.iter().enumerate() {
            if live_funcs.contains(i) {
                funcs.function(ty_idx);
            }
        }
        out_mod.section(&funcs);
    }

    if !parsed.tables.is_empty() {
        let mut tables = TableSection::new();
        for t in parsed.tables {
            utils::parse_table(&mut reenc, &mut tables, t).map_err(|_| ())?;
        }
        out_mod.section(&tables);
    }

    if !parsed.memories.is_empty() {
        let mut mems = MemorySection::new();
        for m in parsed.memories {
            mems.memory(reenc.memory_type(m).map_err(|_| ())?);
        }
        out_mod.section(&mems);
    }

    if !parsed.globals.is_empty() {
        let mut globals = GlobalSection::new();
        for g in parsed.globals {
            utils::parse_global(&mut reenc, &mut globals, g).map_err(|_| ())?;
        }
        out_mod.section(&globals);
    }

    if !parsed.exports.is_empty() {
        let mut exports = ExportSection::new();
        for e in parsed.exports {
            utils::parse_export(&mut reenc, &mut exports, e).map_err(|_| ())?;
        }
        out_mod.section(&exports);
    }

    if let Some(sf) = parsed.start_func {
        if let Some(mapped) = reenc.func_map[sf as usize] {
            out_mod.section(&StartSection {
                function_index: mapped,
            });
        }
    }

    if next_elem > 0 {
        let mut elems = ElementSection::new();
        for (i, e) in parsed.elements.into_iter().enumerate() {
            if live_elems.contains(i) {
                utils::parse_element(&mut reenc, &mut elems, e.raw).map_err(|_| ())?;
            }
        }
        out_mod.section(&elems);
    }

    if next_func > 0 {
        let mut code = CodeSection::new();
        for (i, body) in parsed.bodies.into_iter().enumerate() {
            if live_funcs.contains(i) {
                utils::parse_function_body(&mut reenc, &mut code, body).map_err(|_| ())?;
            }
        }
        out_mod.section(&code);
    }

    if next_data > 0 {
        let mut data = DataSection::new();
        for (i, d) in parsed.datas.into_iter().enumerate() {
            if live_datas.contains(i) {
                utils::parse_data(&mut reenc, &mut data, d).map_err(|_| ())?;
            }
        }
        out_mod.section(&data);
    }

    let pruned_wasm = out_mod.finish();
    let pruned_len = pruned_wasm.len() as u32;
    let orig_datas = reenc.data_map.len() as u32;

    // Post-DCE structural verification pass with wasmparser
    let mut verified_funcs = 0u32;
    let mut verified_bodies = 0u32;
    let mut verified_datas = 0u32;
    for payload in Parser::new(0).parse_all(&pruned_wasm) {
        let payload = payload.map_err(|_| ())?;
        match payload {
            Payload::FunctionSection(r) => {
                for f in r {
                    f.map_err(|_| ())?;
                    verified_funcs += 1;
                }
            }
            Payload::CodeSectionEntry(b) => {
                let mut ops = b.get_operators_reader().map_err(|_| ())?;
                while !ops.eof() {
                    let op = ops.read().map_err(|_| ())?;
                    if let Operator::Call { function_index } = op {
                        if function_index >= next_func {
                            return Err(());
                        }
                    }
                }
                verified_bodies += 1;
            }
            Payload::DataSection(r) => {
                for d in r {
                    d.map_err(|_| ())?;
                    verified_datas += 1;
                }
            }
            _ => {}
        }
    }
    if verified_funcs != next_func || verified_bodies != next_func || verified_datas != next_data {
        return Err(());
    }

    Ok(DceOutput {
        wasm: pruned_wasm,
        stats: DceStats {
            orig_funcs: n_funcs as u32,
            live_funcs: next_func,
            pruned_funcs: (n_funcs as u32) - next_func,
            orig_datas,
            live_datas: next_data,
            pruned_datas: orig_datas - next_data,
            orig_bytes: wasm_bytes.len() as u32,
            pruned_bytes: pruned_len,
        },
    })
}
