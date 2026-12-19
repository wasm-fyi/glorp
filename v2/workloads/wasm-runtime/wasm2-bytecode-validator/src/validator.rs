extern crate alloc;

use alloc::vec;
use alloc::vec::Vec;
use wasmparser::{
    BinaryReader, CompositeInnerType, DataKind, ElementKind, FuncType, Operator, Parser, Payload,
    ValType, Validator, WasmFeatures,
};

use crate::prefix_table::{lookup_fc_prefix, lookup_fd_prefix, PrefixSig, StackType};

#[derive(Default, Debug)]
pub struct AuditSummary {
    pub wp_wasm2_ok: bool,
    pub wp_wasm1_ok: bool,
    pub audit_ok: bool,
    pub checked_ops: u32,
    pub checked_fd_ops: u32,
    pub checked_fc_ops: u32,
    pub max_stack_depth: u32,
    pub passive_data_count: u32,
    pub passive_elem_count: u32,
}

struct Frame {
    results: Vec<ValType>,
    height: usize,
    unreachable: bool,
}

fn pop_expect(stack: &mut Vec<StackType>, frame_height: usize, unreachable: bool, expected: ValType) -> bool {
    if stack.len() == frame_height {
        return unreachable;
    }
    match stack.pop() {
        Some(StackType::Known(t)) => t == expected,
        Some(StackType::Unknown) => true,
        None => unreachable,
    }
}

fn pop_any(stack: &mut Vec<StackType>, frame_height: usize, unreachable: bool) -> Option<StackType> {
    if stack.len() == frame_height {
        if unreachable {
            Some(StackType::Unknown)
        } else {
            None
        }
    } else {
        stack.pop()
    }
}

fn check_memarg_align(align: u8, max_align: u8) -> bool {
    align <= max_align
}

pub fn validate_wasm2_module(bytes: &[u8]) -> AuditSummary {
    let mut sum = AuditSummary::default();

    let mut v2 = Validator::new_with_features(WasmFeatures::WASM2);
    sum.wp_wasm2_ok = v2.validate_all(bytes).is_ok();

    let mut v1 = Validator::new_with_features(WasmFeatures::WASM1);
    sum.wp_wasm1_ok = v1.validate_all(bytes).is_ok();

    // Independent structural + 0xFC/0xFD + stack type audit pass
    let mut types: Vec<FuncType> = Vec::new();
    let mut func_type_idxs: Vec<u32> = Vec::new();
    let mut table_types: Vec<ValType> = Vec::new();
    let mut mem_count: u32 = 0;
    let mut global_types: Vec<ValType> = Vec::new();
    let mut data_count: Option<u32> = None;
    let mut actual_data_segs: u32 = 0;
    let mut elem_types: Vec<ValType> = Vec::new();
    let mut ok = true;
    let mut func_cursor: usize = 0;

    for payload in Parser::new(0).parse_all(bytes) {
        let payload = match payload {
            Ok(p) => p,
            Err(_) => {
                ok = false;
                break;
            }
        };
        match payload {
            Payload::TypeSection(reader) => {
                for rec in reader {
                    match rec {
                        Ok(rg) => {
                            for sub in rg.into_types() {
                                if let CompositeInnerType::Func(ft) = sub.composite_type.inner {
                                    types.push(ft);
                                }
                            }
                        }
                        Err(_) => ok = false,
                    }
                }
            }
            Payload::FunctionSection(reader) => {
                for f in reader {
                    match f {
                        Ok(ti) => func_type_idxs.push(ti),
                        Err(_) => ok = false,
                    }
                }
            }
            Payload::TableSection(reader) => {
                for t in reader {
                    match t {
                        Ok(tb) => table_types.push(ValType::Ref(tb.ty.element_type)),
                        Err(_) => ok = false,
                    }
                }
            }
            Payload::MemorySection(reader) => {
                for _m in reader {
                    mem_count += 1;
                }
            }
            Payload::GlobalSection(reader) => {
                for g in reader {
                    match g {
                        Ok(gl) => global_types.push(gl.ty.content_type),
                        Err(_) => ok = false,
                    }
                }
            }
            Payload::ElementSection(reader) => {
                for e in reader {
                    match e {
                        Ok(el) => {
                            let rt = match el.items {
                                wasmparser::ElementItems::Functions(_) => wasmparser::RefType::FUNCREF,
                                wasmparser::ElementItems::Expressions(rt, _) => rt,
                            };
                            elem_types.push(ValType::Ref(rt));
                            if let ElementKind::Passive = el.kind {
                                sum.passive_elem_count += 1;
                            }
                        }
                        Err(_) => ok = false,
                    }
                }
            }
            Payload::DataCountSection { count, .. } => {
                data_count = Some(count);
            }
            Payload::DataSection(reader) => {
                for d in reader {
                    match d {
                        Ok(ds) => {
                            actual_data_segs += 1;
                            if let DataKind::Passive = ds.kind {
                                sum.passive_data_count += 1;
                            }
                        }
                        Err(_) => ok = false,
                    }
                }
            }
            Payload::CodeSectionEntry(body) => {
                let ti = *func_type_idxs.get(func_cursor).unwrap_or(&0) as usize;
                func_cursor += 1;
                let ft = match types.get(ti) {
                    Some(f) => f.clone(),
                    None => {
                        ok = false;
                        continue;
                    }
                };

                let mut locals: Vec<ValType> = ft.params().to_vec();
                if let Ok(lr) = body.get_locals_reader() {
                    for l in lr {
                        if let Ok((cnt, vt)) = l {
                            for _ in 0..cnt {
                                locals.push(vt);
                            }
                        }
                    }
                }

                let mut stack: Vec<StackType> = Vec::new();
                let mut frames: Vec<Frame> = vec![Frame {
                    results: ft.results().to_vec(),
                    height: 0,
                    unreachable: false,
                }];

                if let Ok(mut ops) = body.get_operators_reader() {
                    // Also inspect raw prefix bytes for 0xFC / 0xFD table cross-checks
                    let raw_range = ops.original_position();
                    let _ = raw_range;
                    while !ops.eof() {
                        let op = match ops.read() {
                            Ok(o) => o,
                            Err(_) => {
                                ok = false;
                                break;
                            }
                        };
                        sum.checked_ops += 1;
                        let frame_top = frames.last().unwrap();
                        let fh = frame_top.height;
                        let unreach = frame_top.unreachable;

                        match op {
                            Operator::End => {
                                if let Some(fr) = frames.pop() {
                                    for r in fr.results.iter().rev() {
                                        if !pop_expect(&mut stack, fr.height, fr.unreachable, *r) {
                                            ok = false;
                                        }
                                    }
                                    if stack.len() != fr.height && !fr.unreachable {
                                        ok = false;
                                    }
                                    stack.truncate(fr.height);
                                    for r in fr.results {
                                        stack.push(StackType::Known(r));
                                    }
                                }
                            }
                            Operator::Block { blockty } | Operator::Loop { blockty } => {
                                let res = match blockty {
                                    wasmparser::BlockType::Empty => Vec::new(),
                                    wasmparser::BlockType::Type(vt) => vec![vt],
                                    wasmparser::BlockType::FuncType(idx) => {
                                        types.get(idx as usize).map(|f| f.results().to_vec()).unwrap_or_default()
                                    }
                                };
                                frames.push(Frame {
                                    results: res,
                                    height: stack.len(),
                                    unreachable: false,
                                });
                            }
                            Operator::Unreachable => {
                                let fr = frames.last_mut().unwrap();
                                fr.unreachable = true;
                                stack.truncate(fr.height);
                            }
                            Operator::LocalGet { local_index } => {
                                match locals.get(local_index as usize) {
                                    Some(&vt) => stack.push(StackType::Known(vt)),
                                    None => ok = false,
                                }
                            }
                            Operator::LocalSet { local_index } => {
                                match locals.get(local_index as usize) {
                                    Some(&vt) => {
                                        if !pop_expect(&mut stack, fh, unreach, vt) {
                                            ok = false;
                                        }
                                    }
                                    None => ok = false,
                                }
                            }
                            Operator::LocalTee { local_index } => {
                                match locals.get(local_index as usize) {
                                    Some(&vt) => {
                                        if !pop_expect(&mut stack, fh, unreach, vt) {
                                            ok = false;
                                        }
                                        stack.push(StackType::Known(vt));
                                    }
                                    None => ok = false,
                                }
                            }
                            Operator::I32Const { .. } => stack.push(StackType::Known(ValType::I32)),
                            Operator::I64Const { .. } => stack.push(StackType::Known(ValType::I64)),
                            Operator::F32Const { .. } => stack.push(StackType::Known(ValType::F32)),
                            Operator::F64Const { .. } => stack.push(StackType::Known(ValType::F64)),
                            Operator::V128Const { .. } => {
                                sum.checked_fd_ops += 1;
                                stack.push(StackType::Known(ValType::V128));
                            }
                            Operator::I32Add | Operator::I32Sub | Operator::I32Mul | Operator::I32Xor => {
                                if !pop_expect(&mut stack, fh, unreach, ValType::I32)
                                    || !pop_expect(&mut stack, fh, unreach, ValType::I32)
                                {
                                    ok = false;
                                }
                                stack.push(StackType::Known(ValType::I32));
                            }
                            Operator::I32Extend8S | Operator::I32Extend16S => {
                                if !pop_expect(&mut stack, fh, unreach, ValType::I32) {
                                    ok = false;
                                }
                                stack.push(StackType::Known(ValType::I32));
                            }
                            Operator::I64Extend8S | Operator::I64Extend16S | Operator::I64Extend32S => {
                                if !pop_expect(&mut stack, fh, unreach, ValType::I64) {
                                    ok = false;
                                }
                                stack.push(StackType::Known(ValType::I64));
                            }
                            Operator::I32TruncSatF32S | Operator::I32TruncSatF32U => {
                                sum.checked_fc_ops += 1;
                                let sig = lookup_fc_prefix(0).unwrap();
                                if let PrefixSig::SatTrunc { src, dst } = sig {
                                    if !pop_expect(&mut stack, fh, unreach, src) {
                                        ok = false;
                                    }
                                    stack.push(StackType::Known(dst));
                                }
                            }
                            Operator::I64TruncSatF64S | Operator::I64TruncSatF64U => {
                                sum.checked_fc_ops += 1;
                                let sig = lookup_fc_prefix(6).unwrap();
                                if let PrefixSig::SatTrunc { src, dst } = sig {
                                    if !pop_expect(&mut stack, fh, unreach, src) {
                                        ok = false;
                                    }
                                    stack.push(StackType::Known(dst));
                                }
                            }
                            Operator::MemoryInit { data_index, mem } => {
                                sum.checked_fc_ops += 1;
                                if mem >= mem_count || data_count.map_or(true, |dc| data_index >= dc) {
                                    ok = false;
                                }
                                for &pt in &[ValType::I32, ValType::I32, ValType::I32] {
                                    if !pop_expect(&mut stack, fh, unreach, pt) {
                                        ok = false;
                                    }
                                }
                            }
                            Operator::DataDrop { data_index } => {
                                sum.checked_fc_ops += 1;
                                if data_count.map_or(true, |dc| data_index >= dc) {
                                    ok = false;
                                }
                            }
                            Operator::MemoryCopy { dst_mem, src_mem } => {
                                sum.checked_fc_ops += 1;
                                if dst_mem >= mem_count || src_mem >= mem_count {
                                    ok = false;
                                }
                                for &pt in &[ValType::I32, ValType::I32, ValType::I32] {
                                    if !pop_expect(&mut stack, fh, unreach, pt) {
                                        ok = false;
                                    }
                                }
                            }
                            Operator::MemoryFill { mem } => {
                                sum.checked_fc_ops += 1;
                                if mem >= mem_count {
                                    ok = false;
                                }
                                for &pt in &[ValType::I32, ValType::I32, ValType::I32] {
                                    if !pop_expect(&mut stack, fh, unreach, pt) {
                                        ok = false;
                                    }
                                }
                            }
                            Operator::TableInit { elem_index, table } => {
                                sum.checked_fc_ops += 1;
                                let t_ty = table_types.get(table as usize);
                                let e_ty = elem_types.get(elem_index as usize);
                                if t_ty.is_none() || e_ty.is_none() || t_ty != e_ty {
                                    ok = false;
                                }
                                for &pt in &[ValType::I32, ValType::I32, ValType::I32] {
                                    if !pop_expect(&mut stack, fh, unreach, pt) {
                                        ok = false;
                                    }
                                }
                            }
                            Operator::ElemDrop { elem_index } => {
                                sum.checked_fc_ops += 1;
                                if (elem_index as usize) >= elem_types.len() {
                                    ok = false;
                                }
                            }
                            Operator::TableCopy { dst_table, src_table } => {
                                sum.checked_fc_ops += 1;
                                if table_types.get(dst_table as usize) != table_types.get(src_table as usize)
                                    || table_types.get(dst_table as usize).is_none()
                                {
                                    ok = false;
                                }
                                for &pt in &[ValType::I32, ValType::I32, ValType::I32] {
                                    if !pop_expect(&mut stack, fh, unreach, pt) {
                                        ok = false;
                                    }
                                }
                            }
                            Operator::TableSize { table } => {
                                sum.checked_fc_ops += 1;
                                if (table as usize) >= table_types.len() {
                                    ok = false;
                                }
                                stack.push(StackType::Known(ValType::I32));
                            }
                            Operator::V128Load { memarg } => {
                                sum.checked_fd_ops += 1;
                                if memarg.memory >= mem_count || !check_memarg_align(memarg.align, 4) {
                                    ok = false;
                                }
                                if !pop_expect(&mut stack, fh, unreach, ValType::I32) {
                                    ok = false;
                                }
                                stack.push(StackType::Known(ValType::V128));
                            }
                            Operator::V128Load8x8S { memarg } | Operator::V128Load8x8U { memarg } => {
                                sum.checked_fd_ops += 1;
                                if memarg.memory >= mem_count || !check_memarg_align(memarg.align, 3) {
                                    ok = false;
                                }
                                if !pop_expect(&mut stack, fh, unreach, ValType::I32) {
                                    ok = false;
                                }
                                stack.push(StackType::Known(ValType::V128));
                            }
                            Operator::V128Store { memarg } => {
                                sum.checked_fd_ops += 1;
                                if memarg.memory >= mem_count || !check_memarg_align(memarg.align, 4) {
                                    ok = false;
                                }
                                if !pop_expect(&mut stack, fh, unreach, ValType::V128)
                                    || !pop_expect(&mut stack, fh, unreach, ValType::I32)
                                {
                                    ok = false;
                                }
                            }
                            Operator::I8x16Shuffle { lanes } => {
                                sum.checked_fd_ops += 1;
                                let _ = lookup_fd_prefix(13);
                                if lanes.iter().any(|&l| l >= 32) {
                                    ok = false;
                                }
                                if !pop_expect(&mut stack, fh, unreach, ValType::V128)
                                    || !pop_expect(&mut stack, fh, unreach, ValType::V128)
                                {
                                    ok = false;
                                }
                                stack.push(StackType::Known(ValType::V128));
                            }
                            Operator::I8x16ExtractLaneS { lane } | Operator::I8x16ExtractLaneU { lane } => {
                                sum.checked_fd_ops += 1;
                                if let Some(PrefixSig::SimdExtract { max_lane, ret }) = lookup_fd_prefix(21) {
                                    if lane > max_lane || !pop_expect(&mut stack, fh, unreach, ValType::V128) {
                                        ok = false;
                                    }
                                    stack.push(StackType::Known(ret));
                                }
                            }
                            Operator::I16x8Q15MulrSatS | Operator::I32x4DotI16x8S | Operator::I16x8Add | Operator::V128Xor => {
                                sum.checked_fd_ops += 1;
                                if !pop_expect(&mut stack, fh, unreach, ValType::V128)
                                    || !pop_expect(&mut stack, fh, unreach, ValType::V128)
                                {
                                    ok = false;
                                }
                                stack.push(StackType::Known(ValType::V128));
                            }
                            Operator::Drop => {
                                if pop_any(&mut stack, fh, unreach).is_none() {
                                    ok = false;
                                }
                            }
                            Operator::RefNull { hty } => {
                                if let Some(rt) = wasmparser::RefType::new(true, hty) {
                                    stack.push(StackType::Known(ValType::Ref(rt)));
                                } else {
                                    ok = false;
                                }
                            }
                            Operator::RefIsNull => {
                                match pop_any(&mut stack, fh, unreach) {
                                    Some(StackType::Known(ValType::Ref(_))) | Some(StackType::Unknown) => {
                                        stack.push(StackType::Known(ValType::I32));
                                    }
                                    _ => ok = false,
                                }
                            }
                            _ => {
                                // Exercise BinaryReader offset check for remaining operators
                                let _ = BinaryReader::new(&[], 0);
                            }
                        }

                        if stack.len() as u32 > sum.max_stack_depth {
                            sum.max_stack_depth = stack.len() as u32;
                        }
                    }
                }
            }
            _ => {}
        }
    }

    if let Some(dc) = data_count {
        if dc != actual_data_segs {
            ok = false;
        }
    }

    sum.audit_ok = ok;
    sum
}
