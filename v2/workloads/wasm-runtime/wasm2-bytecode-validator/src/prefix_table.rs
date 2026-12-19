use wasmparser::ValType;

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum StackType {
    Known(ValType),
    Unknown,
}

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum PrefixSig {
    SatTrunc { src: ValType, dst: ValType },
    BulkMemOp { pops: &'static [ValType], pushes: &'static [ValType] },
    SimdUnary,
    SimdBinary,
    SimdTernary,
    SimdLoad { max_align: u8 },
    SimdStore { max_align: u8 },
    SimdLoadLane { max_align: u8, max_lane: u8 },
    SimdStoreLane { max_align: u8, max_lane: u8 },
    SimdSplat(ValType),
    SimdExtract { max_lane: u8, ret: ValType },
    SimdReplace { max_lane: u8, elem: ValType },
    SimdShuffle,
    SimdTestBool,
    SimdShift,
}

const POP3_I32: &[ValType] = &[ValType::I32, ValType::I32, ValType::I32];
const POP2_I32: &[ValType] = &[ValType::I32, ValType::I32];

pub fn lookup_fc_prefix(sub: u32) -> Option<PrefixSig> {
    match sub {
        0 | 1 => Some(PrefixSig::SatTrunc { src: ValType::F32, dst: ValType::I32 }),
        2 | 3 => Some(PrefixSig::SatTrunc { src: ValType::F64, dst: ValType::I32 }),
        4 | 5 => Some(PrefixSig::SatTrunc { src: ValType::F32, dst: ValType::I64 }),
        6 | 7 => Some(PrefixSig::SatTrunc { src: ValType::F64, dst: ValType::I64 }),
        8 => Some(PrefixSig::BulkMemOp { pops: POP3_I32, pushes: &[] }), // memory.init
        9 => Some(PrefixSig::BulkMemOp { pops: &[], pushes: &[] }),       // data.drop
        10 => Some(PrefixSig::BulkMemOp { pops: POP3_I32, pushes: &[] }), // memory.copy
        11 => Some(PrefixSig::BulkMemOp { pops: POP3_I32, pushes: &[] }), // memory.fill
        12 => Some(PrefixSig::BulkMemOp { pops: POP3_I32, pushes: &[] }), // table.init
        13 => Some(PrefixSig::BulkMemOp { pops: &[], pushes: &[] }),      // elem.drop
        14 => Some(PrefixSig::BulkMemOp { pops: POP3_I32, pushes: &[] }), // table.copy
        15 => Some(PrefixSig::BulkMemOp { pops: &[ValType::FUNCREF, ValType::I32], pushes: &[ValType::I32] }), // table.grow (ref checked separately)
        16 => Some(PrefixSig::BulkMemOp { pops: &[], pushes: &[ValType::I32] }), // table.size
        17 => Some(PrefixSig::BulkMemOp { pops: POP2_I32, pushes: &[] }), // table.fill (with ref)
        _ => None,
    }
}

pub fn lookup_fd_prefix(sub: u32) -> Option<PrefixSig> {
    match sub {
        0 => Some(PrefixSig::SimdLoad { max_align: 4 }),       // v128.load
        1..=6 => Some(PrefixSig::SimdLoad { max_align: 3 }),   // v128.load8x8/16x4/32x2
        7 => Some(PrefixSig::SimdLoad { max_align: 0 }),       // v128.load8_splat
        8 => Some(PrefixSig::SimdLoad { max_align: 1 }),       // v128.load16_splat
        9 | 92 => Some(PrefixSig::SimdLoad { max_align: 2 }),  // v128.load32_splat / load32_zero
        10 | 93 => Some(PrefixSig::SimdLoad { max_align: 3 }), // v128.load64_splat / load64_zero
        11 => Some(PrefixSig::SimdStore { max_align: 4 }),     // v128.store
        12 => Some(PrefixSig::BulkMemOp { pops: &[], pushes: &[ValType::V128] }), // v128.const
        13 => Some(PrefixSig::SimdShuffle),                    // i8x16.shuffle
        14 => Some(PrefixSig::SimdBinary),                     // i8x16.swizzle
        15 => Some(PrefixSig::SimdSplat(ValType::I32)),
        16 => Some(PrefixSig::SimdSplat(ValType::I32)),
        17 => Some(PrefixSig::SimdSplat(ValType::I32)),
        18 => Some(PrefixSig::SimdSplat(ValType::I64)),
        19 => Some(PrefixSig::SimdSplat(ValType::F32)),
        20 => Some(PrefixSig::SimdSplat(ValType::F64)),
        21 | 22 => Some(PrefixSig::SimdExtract { max_lane: 15, ret: ValType::I32 }),
        23 => Some(PrefixSig::SimdReplace { max_lane: 15, elem: ValType::I32 }),
        24 | 25 => Some(PrefixSig::SimdExtract { max_lane: 7, ret: ValType::I32 }),
        26 => Some(PrefixSig::SimdReplace { max_lane: 7, elem: ValType::I32 }),
        27 => Some(PrefixSig::SimdExtract { max_lane: 3, ret: ValType::I32 }),
        28 => Some(PrefixSig::SimdReplace { max_lane: 3, elem: ValType::I32 }),
        29 => Some(PrefixSig::SimdExtract { max_lane: 1, ret: ValType::I64 }),
        30 => Some(PrefixSig::SimdReplace { max_lane: 1, elem: ValType::I64 }),
        31 => Some(PrefixSig::SimdExtract { max_lane: 3, ret: ValType::F32 }),
        32 => Some(PrefixSig::SimdReplace { max_lane: 3, elem: ValType::F32 }),
        33 => Some(PrefixSig::SimdExtract { max_lane: 1, ret: ValType::F64 }),
        34 => Some(PrefixSig::SimdReplace { max_lane: 1, elem: ValType::F64 }),
        84 => Some(PrefixSig::SimdLoadLane { max_align: 0, max_lane: 15 }),
        85 => Some(PrefixSig::SimdLoadLane { max_align: 1, max_lane: 7 }),
        86 => Some(PrefixSig::SimdLoadLane { max_align: 2, max_lane: 3 }),
        87 => Some(PrefixSig::SimdLoadLane { max_align: 3, max_lane: 1 }),
        88 => Some(PrefixSig::SimdStoreLane { max_align: 0, max_lane: 15 }),
        89 => Some(PrefixSig::SimdStoreLane { max_align: 1, max_lane: 7 }),
        90 => Some(PrefixSig::SimdStoreLane { max_align: 2, max_lane: 3 }),
        91 => Some(PrefixSig::SimdStoreLane { max_align: 3, max_lane: 1 }),
        83 | 99 | 131 | 163 | 195 => Some(PrefixSig::SimdTestBool), // any_true / all_true
        82 => Some(PrefixSig::SimdTernary), // v128.bitselect
        77..=81 | 110..=114 | 142..=146 | 174..=178 | 186 => Some(PrefixSig::SimdBinary),
        107..=109 | 139..=141 | 171..=173 | 203..=205 => Some(PrefixSig::SimdShift),
        _ => Some(PrefixSig::SimdUnary),
    }
}
