pub const MAX_REFS = 8;
pub const MAX_OPS = 12;
pub const MAX_ARRAYS = 6;
pub const ARR_LEN = 256;

pub const ElemType = enum(u8) {
    i32_ty = 0,
    f32_ty = 1,
};

pub const RefKind = enum(u8) {
    read = 0,
    write = 1,
};

/// Affine array subscript: base_array[stride * i + offset]
pub const ArrayRef = struct {
    array_id: u8,
    kind: RefKind,
    elem_ty: ElemType,
    stride: i32,
    offset: i32,
};

pub const OpKind = enum(u8) {
    load_a = 0, // src0 = ref_idx
    load_b = 1, // src0 = ref_idx
    const_f = 2, // imm_f
    const_i = 3, // imm_i
    add_f = 4, // src0 + src1
    sub_f = 5, // src0 - src1
    mul_f = 6, // src0 * src1
    fma_f = 7, // src0 * src1 + src2
    add_i = 8, // src0 + src1
    mul_i = 9, // src0 * src1
    clamp_f = 10, // clamp(src0, -1000.0, 1000.0)
    fptosi_sat = 11, // saturating f32 -> i32
    sitofp = 12, // i32 -> f32
    store = 13, // dst ref_idx in src0, value reg in src1
};

pub const LoopOp = struct {
    op: OpKind,
    dst: u8,
    src0: u8,
    src1: u8,
    src2: u8,
    imm_i: i32,
    imm_f: f32,
};

pub const LoopIR = struct {
    lo: i32,
    hi: i32, // exclusive upper bound
    refs: [MAX_REFS]ArrayRef,
    num_refs: u8,
    ops: [MAX_OPS]LoopOp,
    num_ops: u8,
    has_reduction: bool,
};

pub const VecOpKind = enum(u8) {
    v_load = 0,
    v_splat_f = 1,
    v_splat_i = 2,
    v_add_f = 3,
    v_sub_f = 4,
    v_mul_f = 5,
    v_fma_f = 6,
    v_add_i = 7,
    v_mul_i = 8,
    v_clamp_f = 9,
    v_trunc_sat_f2i = 10,
    v_convert_i2f = 11,
    v_store = 12,
};

pub const VecOp = struct {
    op: VecOpKind,
    dst: u8,
    src0: u8,
    src1: u8,
    src2: u8,
    imm_i: i32,
    imm_f: f32,
};

pub const VectorPlan = struct {
    vector_width: u8, // 4 = simd128, 1 = scalar fallback
    vec_lo: i32,
    vec_end: i32,
    epilogue_lo: i32,
    epilogue_hi: i32,
    min_positive_dist: i32, // 0 if independent, >0 if carried dep
    disproved_by_gcd: bool,
    disproved_by_banerjee: bool,
    unit_stride_all: bool,
    vec_ops: [MAX_OPS]VecOp,
    num_vec_ops: u8,
};
