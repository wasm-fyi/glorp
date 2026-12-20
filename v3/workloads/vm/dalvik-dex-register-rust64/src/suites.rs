use alloc::vec;
use alloc::vec::Vec;
use crate::dex_builder::{
    emit_21c, emit_21s, emit_21t, emit_22c, emit_22t, emit_23x, emit_31t, emit_35c,
    emit_51l, emit_22b, emit_22s, insn_10t, insn_10x, insn_11n, insn_11x, insn_12x, ClassSpec,
    DexAssembler, MethodCodeSpec, TrySpec,
};
use crate::dex_format::NO_INDEX;

pub struct BuiltDexIds {
    pub test_oop_method: u32,
    pub test_switch_array_method: u32,
    pub test_wide_long_method: u32,
    pub test_exceptions_method: u32,
}

pub fn build_workload_dex() -> (Vec<u8>, BuiltDexIds) {
    let mut asm = DexAssembler::new();

    // Types
    let t_int = asm.add_type(b"I");
    let t_obj = asm.add_type(b"Ljava/lang/Object;");
    let t_int_arr = asm.add_type(b"[I");
    let t_obj_arr = asm.add_type(b"[Ljava/lang/Object;");
    let t_shape = asm.add_type(b"Lglorp/Shape;");
    let t_rect = asm.add_type(b"Lglorp/Rect;");
    let t_srect = asm.add_type(b"Lglorp/ScaledRect;");
    let t_base_ex = asm.add_type(b"Lglorp/BaseException;");
    let t_sub_ex = asm.add_type(b"Lglorp/SubException;");
    let t_other_ex = asm.add_type(b"Lglorp/OtherException;");
    let t_runner = asm.add_type(b"Lglorp/Runner;");

    // Fields
    let f_rect_w = asm.add_field(t_rect as u16, t_int as u16, b"w");
    let f_rect_h = asm.add_field(t_rect as u16, t_int as u16, b"h");
    let f_srect_scale = asm.add_field(t_srect as u16, t_int as u16, b"scale");
    let f_ex_code = asm.add_field(t_base_ex as u16, t_int as u16, b"code");

    // Methods
    let m_obj_init = asm.add_method(t_obj as u16, b"<init>");

    let m_shape_init = asm.add_method(t_shape as u16, b"<init>");
    let m_shape_area = asm.add_method(t_shape as u16, b"area");

    let m_rect_init = asm.add_method(t_rect as u16, b"<init>");
    let m_rect_area = asm.add_method(t_rect as u16, b"area");

    let m_srect_init = asm.add_method(t_srect as u16, b"<init>");
    let m_srect_area = asm.add_method(t_srect as u16, b"area");

    let m_ex_init = asm.add_method(t_base_ex as u16, b"<init>");
    let m_subex_init = asm.add_method(t_sub_ex as u16, b"<init>");
    let m_otherex_init = asm.add_method(t_other_ex as u16, b"<init>");

    let m_runner_oop = asm.add_method(t_runner as u16, b"testOop");
    let m_runner_switch = asm.add_method(t_runner as u16, b"testSwitchArray");
    let m_runner_wide = asm.add_method(t_runner as u16, b"testWideLong");
    let m_runner_inner = asm.add_method(t_runner as u16, b"innerThrow");
    let m_runner_middle = asm.add_method(t_runner as u16, b"middleCatch");
    let m_runner_ex = asm.add_method(t_runner as u16, b"testExceptions");

    // Object.<init>()
    asm.add_class(ClassSpec {
        class_idx: t_obj,
        superclass_idx: NO_INDEX,
        num_instance_fields: 0,
        num_static_fields: 0,
        direct_methods: vec![MethodCodeSpec {
            method_idx: m_obj_init,
            access_flags: 1,
            registers_size: 1,
            ins_size: 1,
            outs_size: 0,
            insns: vec![insn_10x(0x0e)], // return-void
            tries: vec![],
        }],
        virtual_methods: vec![],
    });

    // Shape: <init>(), area() -> 1
    asm.add_class(ClassSpec {
        class_idx: t_shape,
        superclass_idx: t_obj,
        num_instance_fields: 0,
        num_static_fields: 0,
        direct_methods: vec![MethodCodeSpec {
            method_idx: m_shape_init,
            access_flags: 1,
            registers_size: 1,
            ins_size: 1,
            outs_size: 1,
            insns: vec![insn_10x(0x0e)],
            tries: vec![],
        }],
        virtual_methods: vec![MethodCodeSpec {
            method_idx: m_shape_area,
            access_flags: 1,
            registers_size: 2,
            ins_size: 1,
            outs_size: 0,
            insns: vec![insn_11n(0x12, 0, 1), insn_11x(0x0f, 0)],
            tries: vec![],
        }],
    });

    // Rect(w, h): <init>(this, w, h) -> regs v0=this, v1=w, v2=h; area() -> w*h
    let mut c_rect_init = Vec::new();
    emit_35c(&mut c_rect_init, 0x70, m_shape_init as u16, &[0]); // invoke-direct Shape.<init>
    emit_22c(&mut c_rect_init, 0x59, 1, 0, f_rect_w as u16); // iput v1, v0, w
    emit_22c(&mut c_rect_init, 0x59, 2, 0, f_rect_h as u16); // iput v2, v0, h
    c_rect_init.push(insn_10x(0x0e));

    let mut c_rect_area = Vec::new();
    // v0, v1 temps, v2 = this
    emit_22c(&mut c_rect_area, 0x52, 0, 2, f_rect_w as u16); // iget v0, v2, w
    emit_22c(&mut c_rect_area, 0x52, 1, 2, f_rect_h as u16); // iget v1, v2, h
    c_rect_area.push(insn_12x(0xb2, 0, 1)); // mul-int/2addr v0, v1
    c_rect_area.push(insn_11x(0x0f, 0)); // return v0

    asm.add_class(ClassSpec {
        class_idx: t_rect,
        superclass_idx: t_shape,
        num_instance_fields: 4,
        num_static_fields: 0,
        direct_methods: vec![MethodCodeSpec {
            method_idx: m_rect_init,
            access_flags: 1,
            registers_size: 3,
            ins_size: 3,
            outs_size: 1,
            insns: c_rect_init,
            tries: vec![],
        }],
        virtual_methods: vec![MethodCodeSpec {
            method_idx: m_rect_area,
            access_flags: 1,
            registers_size: 3,
            ins_size: 1,
            outs_size: 0,
            insns: c_rect_area,
            tries: vec![],
        }],
    });

    // ScaledRect(w, h, scale): <init>(this, w, h, scale) -> regs v0=this, v1=w, v2=h, v3=scale
    let mut c_srect_init = Vec::new();
    emit_35c(&mut c_srect_init, 0x70, m_rect_init as u16, &[0, 1, 2]); // invoke-direct Rect.<init>
    emit_22c(&mut c_srect_init, 0x59, 3, 0, f_srect_scale as u16); // iput v3, v0, scale
    c_srect_init.push(insn_10x(0x0e));

    // ScaledRect.area() -> super.area() * scale
    let mut c_srect_area = Vec::new();
    // v0, v1 temps, v2 = this
    emit_35c(&mut c_srect_area, 0x6f, m_rect_area as u16, &[2]); // invoke-super Rect.area(v2)
    c_srect_area.push(insn_11x(0x0a, 0)); // move-result v0
    emit_22c(&mut c_srect_area, 0x52, 1, 2, f_srect_scale as u16); // iget v1, v2, scale
    c_srect_area.push(insn_12x(0xb2, 0, 1)); // mul-int/2addr v0, v1
    c_srect_area.push(insn_11x(0x0f, 0)); // return v0

    asm.add_class(ClassSpec {
        class_idx: t_srect,
        superclass_idx: t_rect,
        num_instance_fields: 4,
        num_static_fields: 0,
        direct_methods: vec![MethodCodeSpec {
            method_idx: m_srect_init,
            access_flags: 1,
            registers_size: 4,
            ins_size: 4,
            outs_size: 3,
            insns: c_srect_init,
            tries: vec![],
        }],
        virtual_methods: vec![MethodCodeSpec {
            method_idx: m_srect_area,
            access_flags: 1,
            registers_size: 3,
            ins_size: 1,
            outs_size: 1,
            insns: c_srect_area,
            tries: vec![],
        }],
    });

    // Exceptions: BaseException(code), SubException(code) < BaseException, OtherException(code) < Object
    let mut c_ex_init = Vec::new();
    emit_22c(&mut c_ex_init, 0x59, 1, 0, f_ex_code as u16);
    c_ex_init.push(insn_10x(0x0e));

    let mut c_subex_init = Vec::new();
    emit_35c(&mut c_subex_init, 0x70, m_ex_init as u16, &[0, 1]);
    c_subex_init.push(insn_10x(0x0e));

    asm.add_class(ClassSpec {
        class_idx: t_base_ex,
        superclass_idx: t_obj,
        num_instance_fields: 4,
        num_static_fields: 0,
        direct_methods: vec![MethodCodeSpec {
            method_idx: m_ex_init,
            access_flags: 1,
            registers_size: 2,
            ins_size: 2,
            outs_size: 0,
            insns: c_ex_init.clone(),
            tries: vec![],
        }],
        virtual_methods: vec![],
    });
    asm.add_class(ClassSpec {
        class_idx: t_sub_ex,
        superclass_idx: t_base_ex,
        num_instance_fields: 4,
        num_static_fields: 0,
        direct_methods: vec![MethodCodeSpec {
            method_idx: m_subex_init,
            access_flags: 1,
            registers_size: 2,
            ins_size: 2,
            outs_size: 2,
            insns: c_subex_init,
            tries: vec![],
        }],
        virtual_methods: vec![],
    });
    asm.add_class(ClassSpec {
        class_idx: t_other_ex,
        superclass_idx: t_obj,
        num_instance_fields: 4,
        num_static_fields: 0,
        direct_methods: vec![MethodCodeSpec {
            method_idx: m_otherex_init,
            access_flags: 1,
            registers_size: 2,
            ins_size: 2,
            outs_size: 0,
            insns: c_ex_init,
            tries: vec![],
        }],
        virtual_methods: vec![],
    });

    // Runner static methods:
    // 1. testOop(): allocates Shape, Rect(3,4), ScaledRect(5,6,2), stores in Object[3], loops summing shape.area() + instanceof checks
    // regs: v0..v7 (ins=0)
    // v0=arr, v1=i, v2=sum, v3=obj, v4=w, v5=h, v6=sc, v7=tmp
    let mut c_oop = Vec::new();
    c_oop.push(insn_11n(0x12, 7, 3)); // v7 = 3
    emit_22c(&mut c_oop, 0x23, 0, 7, t_obj_arr as u16); // new-array v0, v7, Object[]
    // arr[0] = Shape()
    emit_21c(&mut c_oop, 0x22, 3, t_shape as u16);
    emit_35c(&mut c_oop, 0x70, m_shape_init as u16, &[3]);
    c_oop.push(insn_11n(0x12, 1, 0));
    emit_23x(&mut c_oop, 0x4d, 3, 0, 1); // aput-object v3, v0, v1
    // arr[1] = Rect(7, 5) -> area 35
    emit_21c(&mut c_oop, 0x22, 3, t_rect as u16);
    c_oop.push(insn_11n(0x12, 4, 7));
    c_oop.push(insn_11n(0x12, 5, 5));
    emit_35c(&mut c_oop, 0x70, m_rect_init as u16, &[3, 4, 5]);
    c_oop.push(insn_11n(0x12, 1, 1));
    emit_23x(&mut c_oop, 0x4d, 3, 0, 1);
    // arr[2] = ScaledRect(4, 6, 3) -> area 72
    emit_21c(&mut c_oop, 0x22, 3, t_srect as u16);
    c_oop.push(insn_11n(0x12, 4, 4));
    c_oop.push(insn_11n(0x12, 5, 6));
    c_oop.push(insn_11n(0x12, 6, 3));
    emit_35c(&mut c_oop, 0x70, m_srect_init as u16, &[3, 4, 5, 6]);
    c_oop.push(insn_11n(0x12, 1, 2));
    emit_23x(&mut c_oop, 0x4d, 3, 0, 1);
    // Loop 40 rounds summing virtual area() over all 3 elements
    c_oop.push(insn_11n(0x12, 2, 0)); // v2 = sum = 0
    emit_21s(&mut c_oop, 0x13, 6, 40); // v6 = iter = 40
    let outer_loop = c_oop.len();
    c_oop.push(insn_11n(0x12, 1, 0)); // v1 = i = 0
    let inner_loop = c_oop.len();
    c_oop.push(insn_11n(0x12, 7, 3));
    let br_inner_exit = c_oop.len();
    emit_22t(&mut c_oop, 0x35, 1, 7, 0); // if-ge v1, v7, +exit
    emit_23x(&mut c_oop, 0x46, 3, 0, 1); // aget-object v3, v0, v1
    emit_35c(&mut c_oop, 0x6e, m_shape_area as u16, &[3]); // invoke-virtual Shape.area(v3)
    c_oop.push(insn_11x(0x0a, 4)); // move-result v4
    c_oop.push(insn_12x(0xb0, 2, 4)); // add-int/2addr v2, v4
    // instance-of Rect -> add 10 if true
    emit_22c(&mut c_oop, 0x20, 5, 3, t_rect as u16);
    let br_not_rect = c_oop.len();
    emit_21t(&mut c_oop, 0x38, 5, 0); // if-eqz v5, +skip
    emit_22b(&mut c_oop, 0xd8, 2, 2, 10); // add-int/lit8 v2, v2, 10
    let skip_rect = c_oop.len();
    let off_not_rect = (skip_rect as isize - br_not_rect as isize) as i16;
    c_oop[br_not_rect + 1] = off_not_rect as u16;
    emit_22b(&mut c_oop, 0xd8, 1, 1, 1); // i++
    let back_inner = (inner_loop as isize - c_oop.len() as isize) as i8;
    c_oop.push(insn_10t(0x28, back_inner));
    let inner_exit = c_oop.len();
    c_oop[br_inner_exit + 1] = (inner_exit as isize - br_inner_exit as isize) as i16 as u16;
    emit_22b(&mut c_oop, 0xd8, 6, 6, -1); // iter--
    let back_outer = (outer_loop as isize - c_oop.len() as isize) as i16;
    emit_21t(&mut c_oop, 0x3c, 6, back_outer); // if-gtz v6, outer_loop
    c_oop.push(insn_11x(0x0f, 2)); // return v2 (40 * (1 + 35 + 72 + 20) = 40 * 128 = 5120!)

    // 2. testSwitchArray(): filled-new-array, fill-array-data, packed-switch, sparse-switch
    // regs: v0..v7
    let mut c_sw = Vec::new();
    c_sw.push(insn_11n(0x12, 0, 1));
    c_sw.push(insn_11n(0x12, 1, 2));
    c_sw.push(insn_11n(0x12, 2, 3));
    c_sw.push(insn_11n(0x12, 3, 4));
    c_sw.push(insn_11n(0x12, 4, 5));
    emit_35c(&mut c_sw, 0x24, t_int_arr as u16, &[0, 1, 2, 3, 4]); // filled-new-array {v0..v4}
    c_sw.push(insn_11x(0x0c, 5)); // move-result-object v5
    // Also allocate array of 6 ints & fill-array-data
    c_sw.push(insn_11n(0x12, 6, 6));
    emit_22c(&mut c_sw, 0x23, 6, 6, t_int_arr as u16); // new-array v6, v6
    let fill_pc = c_sw.len();
    emit_31t(&mut c_sw, 0x26, 6, 0); // fill-array-data v6, +payload (patched below)
    // Sum filled array + sparse-switch / packed-switch over fill-array-data elements
    c_sw.push(insn_11n(0x12, 0, 0)); // v0 = acc = 0
    c_sw.push(insn_11n(0x12, 1, 0)); // v1 = idx = 0
    let sw_loop = c_sw.len();
    c_sw.push(insn_11n(0x12, 7, 6));
    let br_sw_exit = c_sw.len();
    emit_22t(&mut c_sw, 0x35, 1, 7, 0); // if-ge v1, 6, exit
    emit_23x(&mut c_sw, 0x44, 2, 6, 1); // aget v2, v6, v1
    // Also read v5[v1 % 5]
    c_sw.push(insn_11n(0x12, 3, 5));
    emit_23x(&mut c_sw, 0x94, 3, 1, 3); // rem-int v3, v1, v3
    emit_23x(&mut c_sw, 0x44, 4, 5, 3); // aget v4, v5, v3
    c_sw.push(insn_12x(0xb0, 0, 4)); // acc += v4
    // sparse-switch on v2 (keys: 10, 42, 1000)
    let sparse_pc = c_sw.len();
    emit_31t(&mut c_sw, 0x2c, 2, 0);
    // default: packed-switch on v1 (0..3)
    let packed_pc = c_sw.len();
    emit_31t(&mut c_sw, 0x2b, 1, 0);
    emit_22b(&mut c_sw, 0xd8, 0, 0, 1); // default packed: acc += 1
    let sw_next = c_sw.len();
    let br_sw_next = c_sw.len();
    c_sw.push(insn_10t(0x28, 0)); // goto next
    // packed cases:
    let p_c0 = c_sw.len();
    emit_22b(&mut c_sw, 0xd8, 0, 0, 11);
    c_sw.push(insn_10t(0x28, 0));
    let p_c1 = c_sw.len();
    emit_22b(&mut c_sw, 0xd8, 0, 0, 22);
    c_sw.push(insn_10t(0x28, 0));
    let p_c2 = c_sw.len();
    emit_22b(&mut c_sw, 0xd8, 0, 0, 33);
    c_sw.push(insn_10t(0x28, 0));
    // sparse cases:
    let s_k10 = c_sw.len();
    emit_22s(&mut c_sw, 0xd0, 0, 0, 100);
    c_sw.push(insn_10t(0x28, 0));
    let s_k42 = c_sw.len();
    emit_22s(&mut c_sw, 0xd0, 0, 0, 200);
    c_sw.push(insn_10t(0x28, 0));
    let s_k1000 = c_sw.len();
    emit_22s(&mut c_sw, 0xd0, 0, 0, 300);

    let after_cases = c_sw.len();
    // Patch case gotos to `after_cases`
    let patch_goto = |code: &mut Vec<u16>, g_idx: usize, target: usize| {
        let rel = (target as isize - g_idx as isize) as i8;
        code[g_idx] = insn_10t(0x28, rel);
    };
    let _ = sw_next;
    patch_goto(&mut c_sw, br_sw_next, after_cases);
    patch_goto(&mut c_sw, p_c0 + 2, after_cases);
    patch_goto(&mut c_sw, p_c1 + 2, after_cases);
    patch_goto(&mut c_sw, p_c2 + 2, after_cases);
    patch_goto(&mut c_sw, s_k10 + 2, after_cases);
    patch_goto(&mut c_sw, s_k42 + 2, after_cases);

    emit_22b(&mut c_sw, 0xd8, 1, 1, 1); // idx++
    let back_sw = (sw_loop as isize - c_sw.len() as isize) as i8;
    c_sw.push(insn_10t(0x28, back_sw));

    let sw_exit = c_sw.len();
    c_sw[br_sw_exit + 1] = (sw_exit as isize - br_sw_exit as isize) as i16 as u16;
    c_sw.push(insn_11x(0x0f, 0)); // return v0

    // Payloads after return
    let fill_pay = c_sw.len();
    let rel_fill = (fill_pay as isize - fill_pc as isize) as i32;
    c_sw[fill_pc + 1] = (rel_fill & 0xFFFF) as u16;
    c_sw[fill_pc + 2] = ((rel_fill >> 16) & 0xFFFF) as u16;
    c_sw.push(0x0300); // fill-array-data-payload
    c_sw.push(4); // elem_width = 4 bytes
    c_sw.push(6);
    c_sw.push(0); // size = 6
    for v in [10i32, 7, 42, 9, 1000, 3] {
        let u = v as u32;
        c_sw.push((u & 0xFFFF) as u16);
        c_sw.push((u >> 16) as u16);
    }

    let packed_pay = c_sw.len();
    let rel_p = (packed_pay as isize - packed_pc as isize) as i32;
    c_sw[packed_pc + 1] = (rel_p & 0xFFFF) as u16;
    c_sw[packed_pc + 2] = ((rel_p >> 16) & 0xFFFF) as u16;
    c_sw.push(0x0100);
    c_sw.push(3); // size = 3
    c_sw.push(0);
    c_sw.push(0); // first_key = 0
    for tgt in [p_c0, p_c1, p_c2] {
        let r = (tgt as isize - packed_pc as isize) as i32;
        c_sw.push((r & 0xFFFF) as u16);
        c_sw.push(((r >> 16) & 0xFFFF) as u16);
    }

    let sparse_pay = c_sw.len();
    let rel_s = (sparse_pay as isize - sparse_pc as isize) as i32;
    c_sw[sparse_pc + 1] = (rel_s & 0xFFFF) as u16;
    c_sw[sparse_pc + 2] = ((rel_s >> 16) & 0xFFFF) as u16;
    c_sw.push(0x0200);
    c_sw.push(3); // size = 3
    for k in [10i32, 42, 1000] {
        let u = k as u32;
        c_sw.push((u & 0xFFFF) as u16);
        c_sw.push((u >> 16) as u16);
    }
    for tgt in [s_k10, s_k42, s_k1000] {
        let r = (tgt as isize - sparse_pc as isize) as i32;
        c_sw.push((r & 0xFFFF) as u16);
        c_sw.push(((r >> 16) & 0xFFFF) as u16);
    }

    // 3. testWideLong(): 64-bit wide-register pairs (const-wide, move-wide, add-long, mul-long, xor-long, cmp-long)
    // v0..v1 = state, v2..v3 = mult, v4..v5 = inc, v6..v7 = threshold, v8 = iter, v9 = cmp
    let mut c_wide = Vec::new();
    emit_51l(&mut c_wide, 0x18, 0, 0x1234_5678_9ABC_DEF0u64 as i64); // const-wide v0
    emit_51l(&mut c_wide, 0x18, 2, 6364136223846793005u64 as i64); // const-wide v2
    emit_51l(&mut c_wide, 0x18, 4, 1442695040888963407u64 as i64); // const-wide v4
    emit_21s(&mut c_wide, 0x16, 6, 0); // const-wide/16 v6, 0
    emit_21s(&mut c_wide, 0x13, 8, 128); // v8 = 128
    let w_loop = c_wide.len();
    emit_23x(&mut c_wide, 0x9d, 0, 0, 2); // mul-long v0, v0, v2
    emit_23x(&mut c_wide, 0x9b, 0, 0, 4); // add-long v0, v0, v4
    emit_23x(&mut c_wide, 0x31, 9, 0, 6); // cmp-long v9, v0, v6
    let br_pos = c_wide.len();
    emit_21t(&mut c_wide, 0x3c, 9, 0); // if-gtz v9, skip
    emit_23x(&mut c_wide, 0xa2, 0, 0, 4); // xor-long v0, v0, v4
    let skip_pos = c_wide.len();
    c_wide[br_pos + 1] = (skip_pos as isize - br_pos as isize) as i16 as u16;
    emit_22b(&mut c_wide, 0xd8, 8, 8, -1);
    let back_w = (w_loop as isize - c_wide.len() as isize) as i16;
    emit_21t(&mut c_wide, 0x3c, 8, back_w);
    c_wide.push(insn_11x(0x10, 0)); // return-wide v0

    // 4. Multi-frame try/catch unwinding:
    // innerThrow(kind: v3): if kind == 1 throw SubException(111); if kind == 2 throw OtherException(222); else return 333
    let mut c_inner = Vec::new();
    // regs: v0=ex, v1=code, v2=cmp, v3=kind (ins=1)
    c_inner.push(insn_11n(0x12, 2, 1));
    let br_not1 = c_inner.len();
    emit_22t(&mut c_inner, 0x33, 3, 2, 0); // if-ne v3, 1
    emit_21c(&mut c_inner, 0x22, 0, t_sub_ex as u16);
    emit_21s(&mut c_inner, 0x13, 1, 111);
    emit_35c(&mut c_inner, 0x70, m_subex_init as u16, &[0, 1]);
    c_inner.push(insn_11x(0x27, 0)); // throw v0
    let not1_pc = c_inner.len();
    c_inner[br_not1 + 1] = (not1_pc as isize - br_not1 as isize) as i16 as u16;
    c_inner.push(insn_11n(0x12, 2, 2));
    let br_not2 = c_inner.len();
    emit_22t(&mut c_inner, 0x33, 3, 2, 0); // if-ne v3, 2
    emit_21c(&mut c_inner, 0x22, 0, t_other_ex as u16);
    emit_21s(&mut c_inner, 0x13, 1, 222);
    emit_35c(&mut c_inner, 0x70, m_otherex_init as u16, &[0, 1]);
    c_inner.push(insn_11x(0x27, 0)); // throw v0
    let not2_pc = c_inner.len();
    c_inner[br_not2 + 1] = (not2_pc as isize - br_not2 as isize) as i16 as u16;
    emit_21s(&mut c_inner, 0x13, 0, 333);
    c_inner.push(insn_11x(0x0f, 0));

    // middleCatch(kind: v2): try { return innerThrow(kind) } catch (BaseException e) { return e.code + 1000 }
    // (Note: SubException < BaseException is caught here, OtherException unwinds past middleCatch to testExceptions!)
    let mut c_mid = Vec::new();
    let try_mid_start = c_mid.len() as u32;
    emit_35c(&mut c_mid, 0x71, m_runner_inner as u16, &[2]); // invoke-static innerThrow(v2)
    c_mid.push(insn_11x(0x0f, 0)); // unreachable when thrown, else move-result? Wait: return directly after move-result!
    // Wait: let's insert move-result v0 before return v0!
    c_mid.pop();
    let try_mid_end = c_mid.len() as u32; // try covers invoke-static at [0..3)
    c_mid.push(insn_11x(0x0a, 0));
    c_mid.push(insn_11x(0x0f, 0));
    let catch_mid_addr = c_mid.len() as u32;
    c_mid.push(insn_11x(0x0d, 0)); // move-exception v0
    emit_22c(&mut c_mid, 0x52, 1, 0, f_ex_code as u16); // iget v1, v0, code
    emit_22s(&mut c_mid, 0xd0, 1, 1, 1000); // add-int/lit16 v1, v1, 1000
    c_mid.push(insn_11x(0x0f, 1));

    // testExceptions(): calls middleCatch(0), middleCatch(1), and middleCatch(2) inside try/catch-all
    // regs: v0=sum, v1=arg, v2=tmp, v3=ex
    let mut c_ex = Vec::new();
    c_ex.push(insn_11n(0x12, 0, 0)); // sum = 0
    // Call middleCatch(0) -> 333
    c_ex.push(insn_11n(0x12, 1, 0));
    emit_35c(&mut c_ex, 0x71, m_runner_middle as u16, &[1]);
    c_ex.push(insn_11x(0x0a, 2));
    c_ex.push(insn_12x(0xb0, 0, 2));
    // Call middleCatch(1) -> caught in middle -> 1111
    c_ex.push(insn_11n(0x12, 1, 1));
    emit_35c(&mut c_ex, 0x71, m_runner_middle as u16, &[1]);
    c_ex.push(insn_11x(0x0a, 2));
    c_ex.push(insn_12x(0xb0, 0, 2));
    // Call middleCatch(2) inside try { ... } catch-all { e.code + 2000 } -> 2222
    c_ex.push(insn_11n(0x12, 1, 2));
    let try_ex_start = c_ex.len() as u32;
    emit_35c(&mut c_ex, 0x71, m_runner_middle as u16, &[1]);
    let try_ex_end = c_ex.len() as u32;
    c_ex.push(insn_11x(0x0a, 2));
    c_ex.push(insn_12x(0xb0, 0, 2));
    let br_ex_done = c_ex.len();
    c_ex.push(insn_10t(0x28, 0));
    let catch_ex_addr = c_ex.len() as u32;
    c_ex.push(insn_11x(0x0d, 3)); // move-exception v3
    emit_22c(&mut c_ex, 0x52, 2, 3, f_ex_code as u16); // iget v2, v3, code
    emit_22s(&mut c_ex, 0xd0, 2, 2, 2000);
    c_ex.push(insn_12x(0xb0, 0, 2));
    let ex_done = c_ex.len();
    c_ex[br_ex_done] = insn_10t(0x28, (ex_done as isize - br_ex_done as isize) as i8);
    c_ex.push(insn_11x(0x0f, 0)); // return sum (333 + 1111 + 2222 = 3666!)

    asm.add_class(ClassSpec {
        class_idx: t_runner,
        superclass_idx: t_obj,
        num_instance_fields: 0,
        num_static_fields: 0,
        direct_methods: vec![
            MethodCodeSpec {
                method_idx: m_runner_oop,
                access_flags: 9,
                registers_size: 8,
                ins_size: 0,
                outs_size: 4,
                insns: c_oop,
                tries: vec![],
            },
            MethodCodeSpec {
                method_idx: m_runner_switch,
                access_flags: 9,
                registers_size: 8,
                ins_size: 0,
                outs_size: 5,
                insns: c_sw,
                tries: vec![],
            },
            MethodCodeSpec {
                method_idx: m_runner_wide,
                access_flags: 9,
                registers_size: 10,
                ins_size: 0,
                outs_size: 0,
                insns: c_wide,
                tries: vec![],
            },
            MethodCodeSpec {
                method_idx: m_runner_inner,
                access_flags: 9,
                registers_size: 4,
                ins_size: 1,
                outs_size: 2,
                insns: c_inner,
                tries: vec![],
            },
            MethodCodeSpec {
                method_idx: m_runner_middle,
                access_flags: 9,
                registers_size: 3,
                ins_size: 1,
                outs_size: 1,
                insns: c_mid,
                tries: vec![TrySpec {
                    start_addr: try_mid_start,
                    insn_count: (try_mid_end - try_mid_start) as u16,
                    catches: vec![(t_base_ex, catch_mid_addr)],
                    catch_all: None,
                }],
            },
            MethodCodeSpec {
                method_idx: m_runner_ex,
                access_flags: 9,
                registers_size: 4,
                ins_size: 0,
                outs_size: 1,
                insns: c_ex,
                tries: vec![TrySpec {
                    start_addr: try_ex_start,
                    insn_count: (try_ex_end - try_ex_start) as u16,
                    catches: vec![],
                    catch_all: Some(catch_ex_addr),
                }],
            },
        ],
        virtual_methods: vec![],
    });

    let bin = asm.build_binary();
    (
        bin,
        BuiltDexIds {
            test_oop_method: m_runner_oop,
            test_switch_array_method: m_runner_switch,
            test_wide_long_method: m_runner_wide,
            test_exceptions_method: m_runner_ex,
        },
    )
}
