module corpus;

import ir;

/// 0: Asymmetric diamond CFG:
/// b0 -> br(x < y, b1, b2)
/// b1 computes (x * y) + 7 -> jmp b3
/// b2 does NOT compute (x * y) + 7 -> jmp b3
/// b3 computes (x * y) + 7 + z -> GVN-PRE hoists (x * y) and (x * y) + 7 onto b2,
/// inserts PHIs in b3, and eliminates both redundant ops in b3!
fn void build_asymmetric_diamond(ir::Function* f) {
    ir::reset_function(f);
    short b0 = ir::new_block(f);
    short b1 = ir::new_block(f);
    short b2 = ir::new_block(f);
    short b3 = ir::new_block(f);

    short x = ir::alloc_val(f, b0, -1);
    short y = ir::alloc_val(f, b0, -1);
    f.entry_args[0] = x;
    f.entry_args[1] = y;

    short c7 = ir::add_inst(f, b0, ir::Op.CONST_I, -1, -1, 7, 0.0f);
    short c3 = ir::add_inst(f, b0, ir::Op.CONST_I, -1, -1, 3, 0.0f);
    short cond = ir::add_inst(f, b0, ir::Op.CMP_LT, x, y, 0, 0.0f);
    ir::emit_br(f, b0, cond, b1, b2);

    // b1: computes p1 = x * y, s1 = p1 + 7
    short p1 = ir::add_inst(f, b1, ir::Op.MUL, x, y, 0, 0.0f);
    short s1 = ir::add_inst(f, b1, ir::Op.ADD, p1, c7, 0, 0.0f);
    ir::emit_jmp(f, b1, b3);

    // b2: computes something else (x + 3)
    short alt = ir::add_inst(f, b2, ir::Op.ADD, x, c3, 0, 0.0f);
    ir::emit_jmp(f, b2, b3);

    // b3: phi(b1: s1, b2: alt), then partially redundant (x * y) + 7!
    short m = ir::add_phi(f, b3, b1, s1, b2, alt);
    short p_dup = ir::add_inst(f, b3, ir::Op.MUL, x, y, 0, 0.0f);
    short s_dup = ir::add_inst(f, b3, ir::Op.ADD, p_dup, c7, 0, 0.0f);
    short fin = ir::add_inst(f, b3, ir::Op.ADD, m, s_dup, 0, 0.0f);
    ir::emit_ret(f, b3, fin);
}

/// 1: Critical-edge diamond (`if (x < y) { x*y + 5 }`, false edge goes directly b0 -> b2!)
/// Hoisting onto edge b0 -> b2 MUST split the critical edge!
fn void build_critical_edge_diamond(ir::Function* f) {
    ir::reset_function(f);
    short b0 = ir::new_block(f);
    short b1 = ir::new_block(f);
    short b2 = ir::new_block(f);

    short x = ir::alloc_val(f, b0, -1);
    short y = ir::alloc_val(f, b0, -1);
    f.entry_args[0] = x;
    f.entry_args[1] = y;

    short c5 = ir::add_inst(f, b0, ir::Op.CONST_I, -1, -1, 5, 0.0f);
    short c1 = ir::add_inst(f, b0, ir::Op.CONST_I, -1, -1, 1, 0.0f);
    short cond = ir::add_inst(f, b0, ir::Op.CMP_LT, x, y, 0, 0.0f);
    ir::emit_br(f, b0, cond, b1, b2); // b0 -> b2 is a critical edge!

    short p1 = ir::add_inst(f, b1, ir::Op.MUL, x, y, 0, 0.0f);
    short s1 = ir::add_inst(f, b1, ir::Op.ADD, p1, c5, 0, 0.0f);
    ir::emit_jmp(f, b1, b2);

    short phi_v = ir::add_phi(f, b2, b0, c1, b1, s1);
    short p2 = ir::add_inst(f, b2, ir::Op.MUL, x, y, 0, 0.0f);
    short s2 = ir::add_inst(f, b2, ir::Op.ADD, p2, c5, 0, 0.0f);
    short res = ir::add_inst(f, b2, ir::Op.XOR, phi_v, s2, 0, 0.0f);
    ir::emit_ret(f, b2, res);
}

/// 2: Phi-translation PRE + saturating float-to-int conversion (`FPTOSI_SAT`)
fn void build_phi_translate_fptosi(ir::Function* f) {
    ir::reset_function(f);
    short b0 = ir::new_block(f);
    short b1 = ir::new_block(f);
    short b2 = ir::new_block(f);
    short b3 = ir::new_block(f);

    short x = ir::alloc_val(f, b0, -1);
    short y = ir::alloc_val(f, b0, -1);
    f.entry_args[0] = x;
    f.entry_args[1] = y;

    short f_a = ir::add_inst(f, b0, ir::Op.CONST_F, -1, -1, 0, 12.75f);
    short f_b = ir::add_inst(f, b0, ir::Op.CONST_F, -1, -1, 0, -4.5f);
    short f_scale = ir::add_inst(f, b0, ir::Op.CONST_F, -1, -1, 0, 3.25f);
    short c_zero = ir::add_inst(f, b0, ir::Op.CONST_I, -1, -1, 0, 0.0f);
    short cond = ir::add_inst(f, b0, ir::Op.CMP_LT, x, y, 0, 0.0f);
    ir::emit_br(f, b0, cond, b1, b2);

    // b1: computes f_a * f_scale -> fptosi_sat
    short m1 = ir::add_inst(f, b1, ir::Op.FMUL, f_a, f_scale, 0, 0.0f);
    short q1 = ir::add_inst(f, b1, ir::Op.FPTOSI_SAT, m1, -1, 0, 0.0f);
    ir::emit_jmp(f, b1, b3);

    // b2: does NOT compute f_b * f_scale yet
    ir::emit_jmp(f, b2, b3);

    // b3: phi(b1: f_a, b2: f_b) -> computes (f_phi * f_scale) -> fptosi_sat!
    // Phi-translation turns f_phi * f_scale into f_a * f_scale (available in b1!) and f_b * f_scale (hoisted to b2!)
    short f_phi = ir::add_phi(f, b3, b1, f_a, b2, f_b);
    short q_phi = ir::add_phi(f, b3, b1, q1, b2, c_zero);
    short m_join = ir::add_inst(f, b3, ir::Op.FMUL, f_phi, f_scale, 0, 0.0f);
    short q_join = ir::add_inst(f, b3, ir::Op.FPTOSI_SAT, m_join, -1, 0, 0.0f);
    short sum = ir::add_inst(f, b3, ir::Op.ADD, q_phi, q_join, 0, 0.0f);
    ir::emit_ret(f, b3, sum);
}

/// 3..8: Procedural multi-diamond CFGs with nested partial redundancies
fn void build_procedural_pre(ir::Function* f, uint seed) {
    ir::reset_function(f);
    short b0 = ir::new_block(f);
    short b1 = ir::new_block(f);
    short b2 = ir::new_block(f);
    short b3 = ir::new_block(f);
    short b4 = ir::new_block(f);
    short b5 = ir::new_block(f);

    short x = ir::alloc_val(f, b0, -1);
    short y = ir::alloc_val(f, b0, -1);
    f.entry_args[0] = x;
    f.entry_args[1] = y;

    short k0 = ir::add_inst(f, b0, ir::Op.CONST_I, -1, -1, (int)(seed * 7 + 3), 0.0f);
    short k1 = ir::add_inst(f, b0, ir::Op.CONST_I, -1, -1, (int)(seed * 13 + 11), 0.0f);
    short c0 = ir::add_inst(f, b0, ir::Op.CMP_LT, x, y, 0, 0.0f);
    ir::emit_br(f, b0, c0, b1, b2);

    // b1: computes (x + k0) * y
    short t1a = ir::add_inst(f, b1, ir::Op.ADD, x, k0, 0, 0.0f);
    short t1b = ir::add_inst(f, b1, ir::Op.MUL, t1a, y, 0, 0.0f);
    ir::emit_jmp(f, b1, b3);

    // b2: computes (x + k0) only, skips * y
    short t2a = ir::add_inst(f, b2, ir::Op.ADD, x, k0, 0, 0.0f);
    short t2b = ir::add_inst(f, b2, ir::Op.XOR, t2a, k1, 0, 0.0f);
    ir::emit_jmp(f, b2, b3);

    // b3: computes (x + k0) * y -> partially redundant, then branches to b4/b5
    short p3 = ir::add_phi(f, b3, b1, t1b, b2, t2b);
    short d3a = ir::add_inst(f, b3, ir::Op.ADD, x, k0, 0, 0.0f);
    short d3b = ir::add_inst(f, b3, ir::Op.MUL, d3a, y, 0, 0.0f);
    short c1 = ir::add_inst(f, b3, ir::Op.CMP_LT, p3, d3b, 0, 0.0f);
    ir::emit_br(f, b3, c1, b4, b5); // b3 -> b5 is critical edge!

    // b4: computes (p3 - k1)
    short d4 = ir::add_inst(f, b4, ir::Op.SUB, p3, k1, 0, 0.0f);
    ir::emit_jmp(f, b4, b5);

    // b5: computes (p3 - k1) + d3b
    short p5 = ir::add_phi(f, b5, b3, d3b, b4, d4);
    short d5 = ir::add_inst(f, b5, ir::Op.SUB, p3, k1, 0, 0.0f);
    short fin = ir::add_inst(f, b5, ir::Op.ADD, p5, d5, 0, 0.0f);
    ir::emit_ret(f, b5, fin);
}
