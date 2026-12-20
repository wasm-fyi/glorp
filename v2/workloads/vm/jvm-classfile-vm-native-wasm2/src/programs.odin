package main

// Synthesizes genuine JVM .class files for a multi-class polymorphic AST evaluator,
// custom exception hierarchy, array quicksort, and GC-stress driver, then loads them
// through the binary classfile parser.

// Opcodes
OP_ACONST_NULL :: u8(0x01)
OP_ICONST_M1   :: u8(0x02)
OP_ICONST_0    :: u8(0x03)
OP_ICONST_1    :: u8(0x04)
OP_ICONST_2    :: u8(0x05)
OP_ICONST_3    :: u8(0x06)
OP_ICONST_4    :: u8(0x07)
OP_ICONST_5    :: u8(0x08)
OP_LCONST_0    :: u8(0x09)
OP_BIPUSH      :: u8(0x10)
OP_SIPUSH      :: u8(0x11)
OP_LDC_W       :: u8(0x13)
OP_LDC2_W      :: u8(0x14)
OP_ILOAD       :: u8(0x15)
OP_LLOAD       :: u8(0x16)
OP_ALOAD       :: u8(0x19)
OP_ILOAD_0     :: u8(0x1a)
OP_ILOAD_1     :: u8(0x1b)
OP_ILOAD_2     :: u8(0x1c)
OP_ILOAD_3     :: u8(0x1d)
OP_ALOAD_0     :: u8(0x2a)
OP_ALOAD_1     :: u8(0x2b)
OP_ALOAD_2     :: u8(0x2c)
OP_ALOAD_3     :: u8(0x2d)
OP_IALOAD      :: u8(0x2e)
OP_AALOAD      :: u8(0x32)
OP_ISTORE      :: u8(0x36)
OP_LSTORE      :: u8(0x37)
OP_ASTORE      :: u8(0x3a)
OP_ISTORE_0    :: u8(0x3b)
OP_ISTORE_1    :: u8(0x3c)
OP_ISTORE_2    :: u8(0x3d)
OP_ISTORE_3    :: u8(0x3e)
OP_ASTORE_0    :: u8(0x4b)
OP_ASTORE_1    :: u8(0x4c)
OP_ASTORE_2    :: u8(0x4d)
OP_ASTORE_3    :: u8(0x4e)
OP_IASTORE     :: u8(0x4f)
OP_AASTORE     :: u8(0x53)
OP_POP         :: u8(0x57)
OP_DUP         :: u8(0x59)
OP_IADD        :: u8(0x60)
OP_LADD        :: u8(0x61)
OP_ISUB        :: u8(0x64)
OP_IMUL        :: u8(0x68)
OP_LMUL        :: u8(0x69)
OP_IDIV        :: u8(0x6c)
OP_IREM        :: u8(0x70)
OP_INEG        :: u8(0x74)
OP_ISHL        :: u8(0x78)
OP_ISHR        :: u8(0x7a)
OP_IUSHR       :: u8(0x7c)
OP_IAND        :: u8(0x7e)
OP_IOR         :: u8(0x80)
OP_IXOR        :: u8(0x82)
OP_LXOR        :: u8(0x83)
OP_IINC        :: u8(0x84)
OP_I2L         :: u8(0x85)
OP_IFEQ        :: u8(0x99)
OP_IFNE        :: u8(0x9a)
OP_IFLT        :: u8(0x9b)
OP_IFGE        :: u8(0x9c)
OP_IFGT        :: u8(0x9d)
OP_IFLE        :: u8(0x9e)
OP_IF_ICMPEQ   :: u8(0x9f)
OP_IF_ICMPNE   :: u8(0xa0)
OP_IF_ICMPLT   :: u8(0xa1)
OP_IF_ICMPGE   :: u8(0xa2)
OP_IF_ICMPGT   :: u8(0xa3)
OP_IF_ICMPLE   :: u8(0xa4)
OP_GOTO        :: u8(0xa7)
OP_TABLESWITCH :: u8(0xaa)
OP_IRETURN     :: u8(0xac)
OP_LRETURN     :: u8(0xad)
OP_ARETURN     :: u8(0xb0)
OP_RETURN      :: u8(0xb1)
OP_GETSTATIC   :: u8(0xb2)
OP_PUTSTATIC   :: u8(0xb3)
OP_GETFIELD    :: u8(0xb4)
OP_PUTFIELD    :: u8(0xb5)
OP_INVOKEVIRT  :: u8(0xb6)
OP_INVOKESPEC  :: u8(0xb7)
OP_INVOKESTAT  :: u8(0xb8)
OP_NEW         :: u8(0xbb)
OP_NEWARRAY    :: u8(0xbc)
OP_ANEWARRAY   :: u8(0xbd)
OP_ARRAYLEN    :: u8(0xbe)
OP_ATHROW      :: u8(0xbf)
OP_CHECKCAST   :: u8(0xc0)
OP_INSTANCEOF  :: u8(0xc1)

g_cw: Class_Writer
g_ob: Out_Buf

load_cw :: proc "contextless" (vm: ^JVM, w: ^Class_Writer, hash_acc: ^u64) -> bool {
	bytes := cw_serialize(w, &g_ob)
	// Fold serialized .class binary bytes into checksum so classfile emission itself is verified
	for b in bytes {
		hash_acc^ ~= u64(b)
		hash_acc^ *= 0x100000001b3
	}
	_, ok := parse_classfile(vm, bytes)
	return ok
}

emit_simple_subclass_ctor :: proc "contextless" (w: ^Class_Writer, super_cls: string) {
	cb: Code_Buf
	mr := cw_methodref(w, super_cls, "<init>", "()V")
	cb_u8(&cb, OP_ALOAD_0)
	cb_op_u16(&cb, OP_INVOKESPEC, mr)
	cb_u8(&cb, OP_RETURN)
	cw_add_method(w, ACC_PUBLIC, "<init>", "()V", 2, 1, &cb)
}

emit_throwable_subclass :: proc "contextless" (vm: ^JVM, name: string, hash_acc: ^u64) -> bool {
	cw_init(&g_cw, ACC_PUBLIC, name, "java/lang/Throwable")
	// <init>(I)V -> super(code)
	cb: Code_Buf
	mr := cw_methodref(&g_cw, "java/lang/Throwable", "<init>", "(I)V")
	cb_u8(&cb, OP_ALOAD_0)
	cb_u8(&cb, OP_ILOAD_1)
	cb_op_u16(&cb, OP_INVOKESPEC, mr)
	cb_u8(&cb, OP_RETURN)
	cw_add_method(&g_cw, ACC_PUBLIC, "<init>", "(I)V", 3, 2, &cb)
	return load_cw(vm, &g_cw, hash_acc)
}

load_all_program_classes :: proc "contextless" (vm: ^JVM, hash_acc: ^u64) -> bool {
	// 1. java/lang/Object
	{
		cw_init(&g_cw, ACC_PUBLIC, "java/lang/Object", "")
		cb: Code_Buf
		cb_u8(&cb, OP_RETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "<init>", "()V", 1, 1, &cb)

		cb2: Code_Buf
		cb_u8(&cb2, OP_BIPUSH); cb_u8(&cb2, 17)
		cb_u8(&cb2, OP_IRETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "hashCode", "()I", 1, 1, &cb2)
		if !load_cw(vm, &g_cw, hash_acc) do return false
	}

	// 2. java/lang/Throwable (field code:I, <init>(I)V, getCode()I)
	{
		cw_init(&g_cw, ACC_PUBLIC, "java/lang/Throwable", "java/lang/Object")
		cw_add_field(&g_cw, ACC_PUBLIC, "code", "I")
		obj_init := cw_methodref(&g_cw, "java/lang/Object", "<init>", "()V")
		f_code := cw_fieldref(&g_cw, "java/lang/Throwable", "code", "I")

		cb: Code_Buf
		cb_u8(&cb, OP_ALOAD_0)
		cb_op_u16(&cb, OP_INVOKESPEC, obj_init)
		cb_u8(&cb, OP_ALOAD_0)
		cb_u8(&cb, OP_ILOAD_1)
		cb_op_u16(&cb, OP_PUTFIELD, f_code)
		cb_u8(&cb, OP_RETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "<init>", "(I)V", 3, 2, &cb)

		cb2: Code_Buf
		cb_u8(&cb2, OP_ALOAD_0)
		cb_op_u16(&cb2, OP_GETFIELD, f_code)
		cb_u8(&cb2, OP_IRETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "getCode", "()I", 2, 1, &cb2)
		if !load_cw(vm, &g_cw, hash_acc) do return false
	}

	// 3..7. Exception hierarchy
	if !emit_throwable_subclass(vm, "java/lang/ArithmeticException", hash_acc) do return false
	if !emit_throwable_subclass(vm, "java/lang/NullPointerException", hash_acc) do return false
	if !emit_throwable_subclass(vm, "java/lang/ArrayIndexOutOfBoundsException", hash_acc) do return false
	if !emit_throwable_subclass(vm, "java/lang/ClassCastException", hash_acc) do return false
	if !emit_throwable_subclass(vm, "app/EvalException", hash_acc) do return false

	// 8. app/Expr (base class with virtual eval(I)I and weight()I)
	{
		cw_init(&g_cw, ACC_PUBLIC | ACC_ABSTRACT, "app/Expr", "java/lang/Object")
		emit_simple_subclass_ctor(&g_cw, "java/lang/Object")

		cb_eval: Code_Buf
		cb_u8(&cb_eval, OP_ICONST_0)
		cb_u8(&cb_eval, OP_IRETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "eval", "(I)I", 2, 2, &cb_eval)

		cb_w: Code_Buf
		cb_u8(&cb_w, OP_ICONST_1)
		cb_u8(&cb_w, OP_IRETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "weight", "()I", 2, 1, &cb_w)
		if !load_cw(vm, &g_cw, hash_acc) do return false
	}

	// 9. app/ConstExpr extends app/Expr (field val:I)
	{
		cw_init(&g_cw, ACC_PUBLIC, "app/ConstExpr", "app/Expr")
		cw_add_field(&g_cw, ACC_PUBLIC, "val", "I")
		sup_init := cw_methodref(&g_cw, "app/Expr", "<init>", "()V")
		f_val := cw_fieldref(&g_cw, "app/ConstExpr", "val", "I")

		cb: Code_Buf
		cb_u8(&cb, OP_ALOAD_0)
		cb_op_u16(&cb, OP_INVOKESPEC, sup_init)
		cb_u8(&cb, OP_ALOAD_0)
		cb_u8(&cb, OP_ILOAD_1)
		cb_op_u16(&cb, OP_PUTFIELD, f_val)
		cb_u8(&cb, OP_RETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "<init>", "(I)V", 3, 2, &cb)

		// eval(x) -> this.val
		cb_e: Code_Buf
		cb_u8(&cb_e, OP_ALOAD_0)
		cb_op_u16(&cb_e, OP_GETFIELD, f_val)
		cb_u8(&cb_e, OP_IRETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "eval", "(I)I", 2, 2, &cb_e)

		// weight() -> 1
		cb_w: Code_Buf
		cb_u8(&cb_w, OP_ICONST_1)
		cb_u8(&cb_w, OP_IRETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "weight", "()I", 2, 1, &cb_w)
		if !load_cw(vm, &g_cw, hash_acc) do return false
	}

	// 10. app/VarExpr extends app/Expr (fields scale:I, bias:I; eval(x) -> x * scale + bias)
	{
		cw_init(&g_cw, ACC_PUBLIC, "app/VarExpr", "app/Expr")
		cw_add_field(&g_cw, ACC_PUBLIC, "scale", "I")
		cw_add_field(&g_cw, ACC_PUBLIC, "bias", "I")
		sup_init := cw_methodref(&g_cw, "app/Expr", "<init>", "()V")
		f_scale := cw_fieldref(&g_cw, "app/VarExpr", "scale", "I")
		f_bias := cw_fieldref(&g_cw, "app/VarExpr", "bias", "I")

		cb: Code_Buf
		cb_u8(&cb, OP_ALOAD_0)
		cb_op_u16(&cb, OP_INVOKESPEC, sup_init)
		cb_u8(&cb, OP_ALOAD_0); cb_u8(&cb, OP_ILOAD_1); cb_op_u16(&cb, OP_PUTFIELD, f_scale)
		cb_u8(&cb, OP_ALOAD_0); cb_u8(&cb, OP_ILOAD_2); cb_op_u16(&cb, OP_PUTFIELD, f_bias)
		cb_u8(&cb, OP_RETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "<init>", "(II)V", 3, 3, &cb)

		// eval(x) -> x * this.scale + this.bias
		cb_e: Code_Buf
		cb_u8(&cb_e, OP_ILOAD_1)
		cb_u8(&cb_e, OP_ALOAD_0); cb_op_u16(&cb_e, OP_GETFIELD, f_scale)
		cb_u8(&cb_e, OP_IMUL)
		cb_u8(&cb_e, OP_ALOAD_0); cb_op_u16(&cb_e, OP_GETFIELD, f_bias)
		cb_u8(&cb_e, OP_IADD)
		cb_u8(&cb_e, OP_IRETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "eval", "(I)I", 4, 2, &cb_e)

		// weight() -> 2
		cb_w: Code_Buf
		cb_u8(&cb_w, OP_ICONST_2)
		cb_u8(&cb_w, OP_IRETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "weight", "()I", 2, 1, &cb_w)
		if !load_cw(vm, &g_cw, hash_acc) do return false
	}

	// 11. app/BinExpr extends app/Expr (fields left:Lapp/Expr;, right:Lapp/Expr;, op:I)
	//     eval(x) uses invokevirtual on left & right, then tableswitch(op):
	//       0: l + r
	//       1: l - r
	//       2: l * r
	//       3: l / r  (can throw ArithmeticException on r == 0!)
	//       4: if r == -13 -> athrow new EvalException(l ^ 0x55), else (l ^ r) + (l % (r | 1))
	{
		cw_init(&g_cw, ACC_PUBLIC, "app/BinExpr", "app/Expr")
		cw_add_field(&g_cw, ACC_PUBLIC, "left", "Lapp/Expr;")
		cw_add_field(&g_cw, ACC_PUBLIC, "right", "Lapp/Expr;")
		cw_add_field(&g_cw, ACC_PUBLIC, "op", "I")
		sup_init := cw_methodref(&g_cw, "app/Expr", "<init>", "()V")
		f_left  := cw_fieldref(&g_cw, "app/BinExpr", "left", "Lapp/Expr;")
		f_right := cw_fieldref(&g_cw, "app/BinExpr", "right", "Lapp/Expr;")
		f_op    := cw_fieldref(&g_cw, "app/BinExpr", "op", "I")
		m_eval  := cw_methodref(&g_cw, "app/Expr", "eval", "(I)I")
		m_w     := cw_methodref(&g_cw, "app/Expr", "weight", "()I")
		c_evexc := cw_class(&g_cw, "app/EvalException")
		m_evexc := cw_methodref(&g_cw, "app/EvalException", "<init>", "(I)V")

		// <init>(Lapp/Expr;Lapp/Expr;I)V
		cb: Code_Buf
		cb_u8(&cb, OP_ALOAD_0); cb_op_u16(&cb, OP_INVOKESPEC, sup_init)
		cb_u8(&cb, OP_ALOAD_0); cb_u8(&cb, OP_ALOAD_1); cb_op_u16(&cb, OP_PUTFIELD, f_left)
		cb_u8(&cb, OP_ALOAD_0); cb_u8(&cb, OP_ALOAD_2); cb_op_u16(&cb, OP_PUTFIELD, f_right)
		cb_u8(&cb, OP_ALOAD_0); cb_u8(&cb, OP_ILOAD_3); cb_op_u16(&cb, OP_PUTFIELD, f_op)
		cb_u8(&cb, OP_RETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "<init>", "(Lapp/Expr;Lapp/Expr;I)V", 4, 4, &cb)

		// eval(I)I: locals 0=this, 1=x, 2=lv, 3=rv
		cbe: Code_Buf
		cb_u8(&cbe, OP_ALOAD_0); cb_op_u16(&cbe, OP_GETFIELD, f_left)
		cb_u8(&cbe, OP_ILOAD_1); cb_op_u16(&cbe, OP_INVOKEVIRT, m_eval)
		cb_u8(&cbe, OP_ISTORE_2)
		cb_u8(&cbe, OP_ALOAD_0); cb_op_u16(&cbe, OP_GETFIELD, f_right)
		cb_u8(&cbe, OP_ILOAD_1); cb_op_u16(&cbe, OP_INVOKEVIRT, m_eval)
		cb_u8(&cbe, OP_ISTORE_3)

		// tableswitch(this.op) over 0..4
		cb_u8(&cbe, OP_ALOAD_0); cb_op_u16(&cbe, OP_GETFIELD, f_op)
		sw_pc := cbe.len
		cb_u8(&cbe, OP_TABLESWITCH)
		for (cbe.len & 3) != 0 {
			cb_u8(&cbe, 0)
		}
		hdr_pos := cbe.len
		cb_i32(&cbe, 0) // default placeholder
		cb_i32(&cbe, 0) // low = 0
		cb_i32(&cbe, 4) // high = 4
		for _ in 0..<5 {
			cb_i32(&cbe, 0) // 5 case placeholders
		}

		// case 0: lv + rv
		c0 := cbe.len
		cb_u8(&cbe, OP_ILOAD_2); cb_u8(&cbe, OP_ILOAD_3); cb_u8(&cbe, OP_IADD); cb_u8(&cbe, OP_IRETURN)

		// case 1: lv - rv
		c1 := cbe.len
		cb_u8(&cbe, OP_ILOAD_2); cb_u8(&cbe, OP_ILOAD_3); cb_u8(&cbe, OP_ISUB); cb_u8(&cbe, OP_IRETURN)

		// case 2: lv * rv
		c2 := cbe.len
		cb_u8(&cbe, OP_ILOAD_2); cb_u8(&cbe, OP_ILOAD_3); cb_u8(&cbe, OP_IMUL); cb_u8(&cbe, OP_IRETURN)

		// case 3: lv / rv (triggers ArithmeticException when rv == 0!)
		c3 := cbe.len
		cb_u8(&cbe, OP_ILOAD_2); cb_u8(&cbe, OP_ILOAD_3); cb_u8(&cbe, OP_IDIV); cb_u8(&cbe, OP_IRETURN)

		// case 4: if (rv & 7) == 0 -> throw new EvalException(lv ^ 0x55) else (lv ^ rv)
		c4 := cbe.len
		cb_u8(&cbe, OP_ILOAD_3); cb_u8(&cbe, OP_BIPUSH); cb_u8(&cbe, 7); cb_u8(&cbe, OP_IAND)
		br_ok := cb_branch(&cbe, OP_IFNE)
		cb_op_u16(&cbe, OP_NEW, c_evexc)
		cb_u8(&cbe, OP_DUP)
		cb_u8(&cbe, OP_ILOAD_2); cb_u8(&cbe, OP_BIPUSH); cb_u8(&cbe, 0x55); cb_u8(&cbe, OP_IXOR)
		cb_op_u16(&cbe, OP_INVOKESPEC, m_evexc)
		cb_u8(&cbe, OP_ATHROW)
		l_ok := cbe.len
		cb_patch_branch(&cbe, br_ok, l_ok)
		cb_u8(&cbe, OP_ILOAD_2); cb_u8(&cbe, OP_ILOAD_3); cb_u8(&cbe, OP_IXOR); cb_u8(&cbe, OP_IRETURN)

		// default: lv ^ (rv << 1)
		cdef := cbe.len
		cb_u8(&cbe, OP_ILOAD_2); cb_u8(&cbe, OP_ILOAD_3); cb_u8(&cbe, OP_ICONST_1); cb_u8(&cbe, OP_ISHL)
		cb_u8(&cbe, OP_IXOR); cb_u8(&cbe, OP_IRETURN)

		// Patch tableswitch offsets
		patch_i32 :: proc "contextless" (cb: ^Code_Buf, pos: u32, val: i32) {
			u := u32(val)
			cb.buf[pos]     = u8(u >> 24)
			cb.buf[pos + 1] = u8((u >> 16) & 0xff)
			cb.buf[pos + 2] = u8((u >> 8) & 0xff)
			cb.buf[pos + 3] = u8(u & 0xff)
		}
		patch_i32(&cbe, hdr_pos,      i32(cdef) - i32(sw_pc))
		patch_i32(&cbe, hdr_pos + 12, i32(c0)   - i32(sw_pc))
		patch_i32(&cbe, hdr_pos + 16, i32(c1)   - i32(sw_pc))
		patch_i32(&cbe, hdr_pos + 20, i32(c2)   - i32(sw_pc))
		patch_i32(&cbe, hdr_pos + 24, i32(c3)   - i32(sw_pc))
		patch_i32(&cbe, hdr_pos + 28, i32(c4)   - i32(sw_pc))

		cw_add_method(&g_cw, ACC_PUBLIC, "eval", "(I)I", 6, 4, &cbe)

		// weight() -> 1 + left.weight() + right.weight()
		cbw: Code_Buf
		cb_u8(&cbw, OP_ICONST_1)
		cb_u8(&cbw, OP_ALOAD_0); cb_op_u16(&cbw, OP_GETFIELD, f_left);  cb_op_u16(&cbw, OP_INVOKEVIRT, m_w)
		cb_u8(&cbw, OP_IADD)
		cb_u8(&cbw, OP_ALOAD_0); cb_op_u16(&cbw, OP_GETFIELD, f_right); cb_op_u16(&cbw, OP_INVOKEVIRT, m_w)
		cb_u8(&cbw, OP_IADD)
		cb_u8(&cbw, OP_IRETURN)
		cw_add_method(&g_cw, ACC_PUBLIC, "weight", "()I", 4, 1, &cbw)

		if !load_cw(vm, &g_cw, hash_acc) do return false
	}

	// 12. app/Driver — builds polymorphic ASTs, runs multi-frame exception-catching evals,
	//     exercises instanceof/checkcast, sorts int[] via insertion/shell sort, and hashes in 64-bit long!
	{
		cw_init(&g_cw, ACC_PUBLIC, "app/Driver", "java/lang/Object")
		cw_add_field(&g_cw, ACC_PUBLIC | ACC_STATIC, "evalCount", "I")

		c_expr   := cw_class(&g_cw, "app/Expr")
		c_const  := cw_class(&g_cw, "app/ConstExpr")
		c_var    := cw_class(&g_cw, "app/VarExpr")
		c_bin    := cw_class(&g_cw, "app/BinExpr")
		c_arith  := cw_class(&g_cw, "java/lang/ArithmeticException")
		c_evexc  := cw_class(&g_cw, "app/EvalException")
		c_oob    := cw_class(&g_cw, "java/lang/ArrayIndexOutOfBoundsException")

		m_const_init := cw_methodref(&g_cw, "app/ConstExpr", "<init>", "(I)V")
		m_var_init   := cw_methodref(&g_cw, "app/VarExpr", "<init>", "(II)V")
		m_bin_init   := cw_methodref(&g_cw, "app/BinExpr", "<init>", "(Lapp/Expr;Lapp/Expr;I)V")
		m_eval       := cw_methodref(&g_cw, "app/Expr", "eval", "(I)I")
		m_weight     := cw_methodref(&g_cw, "app/Expr", "weight", "()I")
		m_getcode    := cw_methodref(&g_cw, "java/lang/Throwable", "getCode", "()I")
		f_ecnt       := cw_fieldref(&g_cw, "app/Driver", "evalCount", "I")

		m_build      := cw_methodref(&g_cw, "app/Driver", "buildTree", "(II)Lapp/Expr;")
		m_deep       := cw_methodref(&g_cw, "app/Driver", "deepEval", "(Lapp/Expr;II)I")
		m_safe       := cw_methodref(&g_cw, "app/Driver", "safeEval", "(Lapp/Expr;I)I")
		m_sort       := cw_methodref(&g_cw, "app/Driver", "sortAndChecksum", "(I)J")

		cp_lcg_mul   := cw_int(&g_cw, 1664525)
		cp_lcg_add   := cw_int(&g_cw, 1013904223)
		cp_fnv_prime := cw_long(&g_cw, 0x100000001b3)
		cp_fnv_init  := cw_long(&g_cw, -3750763034362895579) // 0xcbf29ce484222325

		// Method 0: static buildTree(depth: I, seed: I) -> Lapp/Expr;
		// locals: 0=depth, 1=seed, 2=next_seed, 3=left, 4=right
		{
			cb: Code_Buf
			// if depth <= 0 -> return leaf (ConstExpr or VarExpr depending on seed & 1)
			cb_u8(&cb, OP_ILOAD_0)
			br_rec := cb_branch(&cb, OP_IFGT)

			cb_u8(&cb, OP_ILOAD_1); cb_u8(&cb, OP_ICONST_1); cb_u8(&cb, OP_IAND)
			br_var := cb_branch(&cb, OP_IFNE)

			// new ConstExpr((seed % 19) - 9)
			cb_op_u16(&cb, OP_NEW, c_const); cb_u8(&cb, OP_DUP)
			cb_u8(&cb, OP_ILOAD_1); cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 19); cb_u8(&cb, OP_IREM)
			cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 9); cb_u8(&cb, OP_ISUB)
			cb_op_u16(&cb, OP_INVOKESPEC, m_const_init)
			cb_u8(&cb, OP_ARETURN)

			// new VarExpr((seed & 7) - 3, ((seed >> 3) & 15) - 7)
			l_var := cb.len
			cb_patch_branch(&cb, br_var, l_var)
			cb_op_u16(&cb, OP_NEW, c_var); cb_u8(&cb, OP_DUP)
			cb_u8(&cb, OP_ILOAD_1); cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 7); cb_u8(&cb, OP_IAND)
			cb_u8(&cb, OP_ICONST_3); cb_u8(&cb, OP_ISUB)
			cb_u8(&cb, OP_ILOAD_1); cb_u8(&cb, OP_ICONST_3); cb_u8(&cb, OP_IUSHR)
			cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 15); cb_u8(&cb, OP_IAND)
			cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 7); cb_u8(&cb, OP_ISUB)
			cb_op_u16(&cb, OP_INVOKESPEC, m_var_init)
			cb_u8(&cb, OP_ARETURN)

			// Recursive BinExpr
			l_rec := cb.len
			cb_patch_branch(&cb, br_rec, l_rec)
			// s1 = seed * 1664525 + 1013904223
			cb_u8(&cb, OP_ILOAD_1); cb_op_u16(&cb, OP_LDC_W, cp_lcg_mul); cb_u8(&cb, OP_IMUL)
			cb_op_u16(&cb, OP_LDC_W, cp_lcg_add); cb_u8(&cb, OP_IADD)
			cb_u8(&cb, OP_ISTORE_2)

			// left = buildTree(depth - 1, s1)
			cb_u8(&cb, OP_ILOAD_0); cb_u8(&cb, OP_ICONST_1); cb_u8(&cb, OP_ISUB)
			cb_u8(&cb, OP_ILOAD_2)
			cb_op_u16(&cb, OP_INVOKESTAT, m_build)
			cb_u8(&cb, OP_ASTORE_3)

			// s2 = s1 * 1664525 + 1013904223
			cb_u8(&cb, OP_ILOAD_2); cb_op_u16(&cb, OP_LDC_W, cp_lcg_mul); cb_u8(&cb, OP_IMUL)
			cb_op_u16(&cb, OP_LDC_W, cp_lcg_add); cb_u8(&cb, OP_IADD)
			cb_u8(&cb, OP_ISTORE_2)

			// right = buildTree(depth - 1, s2)
			cb_u8(&cb, OP_ILOAD_0); cb_u8(&cb, OP_ICONST_1); cb_u8(&cb, OP_ISUB)
			cb_u8(&cb, OP_ILOAD_2)
			cb_op_u16(&cb, OP_INVOKESTAT, m_build)
			cb_u8(&cb, OP_ASTORE); cb_u8(&cb, 4)

			// op = (seed >>> 5) % 5
			cb_op_u16(&cb, OP_NEW, c_bin); cb_u8(&cb, OP_DUP)
			cb_u8(&cb, OP_ALOAD_3)
			cb_u8(&cb, OP_ALOAD); cb_u8(&cb, 4)
			cb_u8(&cb, OP_ILOAD_1); cb_u8(&cb, OP_ICONST_5); cb_u8(&cb, OP_IUSHR)
			cb_u8(&cb, OP_ICONST_5); cb_u8(&cb, OP_IREM)
			cb_op_u16(&cb, OP_INVOKESPEC, m_bin_init)
			cb_u8(&cb, OP_ARETURN)

			cw_add_method(&g_cw, ACC_PUBLIC | ACC_STATIC, "buildTree", "(II)Lapp/Expr;", 8, 5, &cb)
		}

		// Method 1: static deepEval(e: Expr, x: I, depth: I) -> I
		// Recurses depth times before calling e.eval(x) so exceptions unwind across multiple frames!
		{
			cb: Code_Buf
			cb_u8(&cb, OP_ILOAD_2)
			br_base := cb_branch(&cb, OP_IFLE)
			cb_u8(&cb, OP_ALOAD_0)
			cb_u8(&cb, OP_ILOAD_1); cb_u8(&cb, OP_ICONST_1); cb_u8(&cb, OP_IADD)
			cb_u8(&cb, OP_ILOAD_2); cb_u8(&cb, OP_ICONST_1); cb_u8(&cb, OP_ISUB)
			cb_op_u16(&cb, OP_INVOKESTAT, m_deep)
			cb_u8(&cb, OP_ICONST_3); cb_u8(&cb, OP_IXOR)
			cb_u8(&cb, OP_IRETURN)

			l_base := cb.len
			cb_patch_branch(&cb, br_base, l_base)
			// evalCount++
			cb_op_u16(&cb, OP_GETSTATIC, f_ecnt); cb_u8(&cb, OP_ICONST_1); cb_u8(&cb, OP_IADD)
			cb_op_u16(&cb, OP_PUTSTATIC, f_ecnt)
			cb_u8(&cb, OP_ALOAD_0); cb_u8(&cb, OP_ILOAD_1)
			cb_op_u16(&cb, OP_INVOKEVIRT, m_eval)
			cb_u8(&cb, OP_IRETURN)
			cw_add_method(&g_cw, ACC_PUBLIC | ACC_STATIC, "deepEval", "(Lapp/Expr;II)I", 6, 3, &cb)
		}

		// Method 2: static safeEval(e: Expr, x: I) -> I
		// try { return deepEval(e, x, 3); }
		// catch (ArithmeticException ex) { return ex.getCode() * 7 + x; }
		// catch (EvalException ex)       { return ex.getCode() * 13 - x; }
		{
			cb: Code_Buf
			try_start := cb.len
			cb_u8(&cb, OP_ALOAD_0)
			cb_u8(&cb, OP_ILOAD_1)
			cb_u8(&cb, OP_ICONST_3)
			cb_op_u16(&cb, OP_INVOKESTAT, m_deep)
			cb_u8(&cb, OP_IRETURN)
			try_end := cb.len

			// Handler 1: ArithmeticException
			h_arith := cb.len
			cb_op_u16(&cb, OP_INVOKEVIRT, m_getcode)
			cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 7); cb_u8(&cb, OP_IMUL)
			cb_u8(&cb, OP_ILOAD_1); cb_u8(&cb, OP_IADD)
			cb_u8(&cb, OP_IRETURN)

			// Handler 2: EvalException
			h_eval := cb.len
			cb_op_u16(&cb, OP_INVOKEVIRT, m_getcode)
			cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 13); cb_u8(&cb, OP_IMUL)
			cb_u8(&cb, OP_ILOAD_1); cb_u8(&cb, OP_ISUB)
			cb_u8(&cb, OP_IRETURN)

			cb_add_exc(&cb, try_start, try_end, h_arith, c_arith)
			cb_add_exc(&cb, try_start, try_end, h_eval, c_evexc)
			cw_add_method(&g_cw, ACC_PUBLIC | ACC_STATIC, "safeEval", "(Lapp/Expr;I)I", 6, 3, &cb)
		}

		// Method 3: static sortAndChecksum(n: I) -> J
		// Allocates int[n], fills with LCG, runs Shell sort in JVM bytecode, tests OOB catch, folds 64-bit FNV-1a!
		// locals: 0=n, 1=arr, 2=i, 3=seed, 4=gap, 5=j, 6=tmp, 7..8=hash(long)
		{
			cb: Code_Buf
			// arr = new int[n]
			cb_u8(&cb, OP_ILOAD_0); cb_u8(&cb, OP_NEWARRAY); cb_u8(&cb, 10)
			cb_u8(&cb, OP_ASTORE_1)
			// seed = n * 97 + 13
			cb_u8(&cb, OP_ILOAD_0); cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 97); cb_u8(&cb, OP_IMUL)
			cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 13); cb_u8(&cb, OP_IADD); cb_u8(&cb, OP_ISTORE_3)

			// for i = 0; i < n; i++
			cb_u8(&cb, OP_ICONST_0); cb_u8(&cb, OP_ISTORE_2)
			l_fill_cond := cb.len
			cb_u8(&cb, OP_ILOAD_2); cb_u8(&cb, OP_ILOAD_0)
			br_fill_done := cb_branch(&cb, OP_IF_ICMPGE)
			// seed = seed * 1664525 + 1013904223
			cb_u8(&cb, OP_ILOAD_3); cb_op_u16(&cb, OP_LDC_W, cp_lcg_mul); cb_u8(&cb, OP_IMUL)
			cb_op_u16(&cb, OP_LDC_W, cp_lcg_add); cb_u8(&cb, OP_IADD); cb_u8(&cb, OP_ISTORE_3)
			// arr[i] = seed >> 12
			cb_u8(&cb, OP_ALOAD_1); cb_u8(&cb, OP_ILOAD_2)
			cb_u8(&cb, OP_ILOAD_3); cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 12); cb_u8(&cb, OP_ISHR)
			cb_u8(&cb, OP_IASTORE)
			cb_u8(&cb, OP_IINC); cb_u8(&cb, 2); cb_u8(&cb, 1)
			br_fill_back := cb_branch(&cb, OP_GOTO)
			cb_patch_branch(&cb, br_fill_back, l_fill_cond)

			// Shell sort: for (gap = n >> 1; gap > 0; gap >>= 1)
			l_sort := cb.len
			cb_patch_branch(&cb, br_fill_done, l_sort)
			cb_u8(&cb, OP_ILOAD_0); cb_u8(&cb, OP_ICONST_1); cb_u8(&cb, OP_ISHR)
			cb_u8(&cb, OP_ISTORE); cb_u8(&cb, 4)

			l_gap_cond := cb.len
			cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 4)
			br_sort_done := cb_branch(&cb, OP_IFLE)

			// i = gap
			cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 4); cb_u8(&cb, OP_ISTORE_2)
			l_i_cond := cb.len
			cb_u8(&cb, OP_ILOAD_2); cb_u8(&cb, OP_ILOAD_0)
			br_i_done := cb_branch(&cb, OP_IF_ICMPGE)

			// tmp = arr[i]; j = i
			cb_u8(&cb, OP_ALOAD_1); cb_u8(&cb, OP_ILOAD_2); cb_u8(&cb, OP_IALOAD)
			cb_u8(&cb, OP_ISTORE); cb_u8(&cb, 6)
			cb_u8(&cb, OP_ILOAD_2); cb_u8(&cb, OP_ISTORE); cb_u8(&cb, 5)

			l_j_cond := cb.len
			// while j >= gap && arr[j - gap] > tmp
			cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 5); cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 4)
			br_j_done1 := cb_branch(&cb, OP_IF_ICMPLT)
			cb_u8(&cb, OP_ALOAD_1)
			cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 5); cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 4); cb_u8(&cb, OP_ISUB)
			cb_u8(&cb, OP_IALOAD)
			cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 6)
			br_j_done2 := cb_branch(&cb, OP_IF_ICMPLE)

			// arr[j] = arr[j - gap]; j -= gap
			cb_u8(&cb, OP_ALOAD_1); cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 5)
			cb_u8(&cb, OP_ALOAD_1)
			cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 5); cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 4); cb_u8(&cb, OP_ISUB)
			cb_u8(&cb, OP_IALOAD)
			cb_u8(&cb, OP_IASTORE)
			cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 5); cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 4); cb_u8(&cb, OP_ISUB)
			cb_u8(&cb, OP_ISTORE); cb_u8(&cb, 5)
			br_j_back := cb_branch(&cb, OP_GOTO)
			cb_patch_branch(&cb, br_j_back, l_j_cond)

			l_j_after := cb.len
			cb_patch_branch(&cb, br_j_done1, l_j_after)
			cb_patch_branch(&cb, br_j_done2, l_j_after)
			// arr[j] = tmp; i++
			cb_u8(&cb, OP_ALOAD_1); cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 5)
			cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 6); cb_u8(&cb, OP_IASTORE)
			cb_u8(&cb, OP_IINC); cb_u8(&cb, 2); cb_u8(&cb, 1)
			br_i_back := cb_branch(&cb, OP_GOTO)
			cb_patch_branch(&cb, br_i_back, l_i_cond)

			l_i_after := cb.len
			cb_patch_branch(&cb, br_i_done, l_i_after)
			// gap >>= 1
			cb_u8(&cb, OP_ILOAD); cb_u8(&cb, 4); cb_u8(&cb, OP_ICONST_1); cb_u8(&cb, OP_ISHR)
			cb_u8(&cb, OP_ISTORE); cb_u8(&cb, 4)
			br_gap_back := cb_branch(&cb, OP_GOTO)
			cb_patch_branch(&cb, br_gap_back, l_gap_cond)

			// Fold sorted array into 64-bit FNV-1a hash + test ArrayIndexOutOfBoundsException catch!
			l_hash := cb.len
			cb_patch_branch(&cb, br_sort_done, l_hash)
			cb_op_u16(&cb, OP_LDC2_W, cp_fnv_init)
			cb_u8(&cb, OP_LSTORE); cb_u8(&cb, 7)

			cb_u8(&cb, OP_ICONST_0); cb_u8(&cb, OP_ISTORE_2)
			l_h_cond := cb.len
			cb_u8(&cb, OP_ILOAD_2); cb_u8(&cb, OP_ALOAD_1); cb_u8(&cb, OP_ARRAYLEN)
			br_h_done := cb_branch(&cb, OP_IF_ICMPGE)

			cb_u8(&cb, OP_LLOAD); cb_u8(&cb, 7)
			cb_u8(&cb, OP_ALOAD_1); cb_u8(&cb, OP_ILOAD_2); cb_u8(&cb, OP_IALOAD); cb_u8(&cb, OP_I2L)
			cb_u8(&cb, OP_LXOR)
			cb_op_u16(&cb, OP_LDC2_W, cp_fnv_prime)
			cb_u8(&cb, OP_LMUL)
			cb_u8(&cb, OP_LSTORE); cb_u8(&cb, 7)

			cb_u8(&cb, OP_IINC); cb_u8(&cb, 2); cb_u8(&cb, 1)
			br_h_back := cb_branch(&cb, OP_GOTO)
			cb_patch_branch(&cb, br_h_back, l_h_cond)

			// Deliberate OOB read caught by exception table
			l_oob_try := cb.len
			cb_patch_branch(&cb, br_h_done, l_oob_try)
			cb_u8(&cb, OP_ALOAD_1); cb_u8(&cb, OP_ILOAD_0); cb_u8(&cb, OP_IALOAD); cb_u8(&cb, OP_POP)
			l_oob_end := cb.len
			br_ret := cb_branch(&cb, OP_GOTO)

			l_oob_catch := cb.len
			cb_op_u16(&cb, OP_INVOKEVIRT, m_getcode)
			cb_u8(&cb, OP_I2L)
			cb_u8(&cb, OP_LLOAD); cb_u8(&cb, 7); cb_u8(&cb, OP_LXOR)
			cb_u8(&cb, OP_LSTORE); cb_u8(&cb, 7)
			cb_add_exc(&cb, l_oob_try, l_oob_end, l_oob_catch, c_oob)

			l_ret := cb.len
			cb_patch_branch(&cb, br_ret, l_ret)
			cb_u8(&cb, OP_LLOAD); cb_u8(&cb, 7)
			cb_u8(&cb, OP_LRETURN)

			cw_add_method(&g_cw, ACC_PUBLIC | ACC_STATIC, "sortAndChecksum", "(I)J", 8, 10, &cb)
		}

		// Method 4: static runAll(rounds: I) -> J
		// Orchestrates Expr[] array, polymorphic invokevirtual (eval + weight), instanceof, checkcast,
		// GC stress across rounds, and sortAndChecksum!
		// locals: 0=rounds, 1=r, 2=arr(Expr[]), 3=i, 4=e(Expr), 5..6=acc(long)
		{
			cb: Code_Buf
			cb_op_u16(&cb, OP_LDC2_W, cp_fnv_init)
			cb_u8(&cb, OP_LSTORE); cb_u8(&cb, 5)

			// for r = 0; r < rounds; r++
			cb_u8(&cb, OP_ICONST_0); cb_u8(&cb, OP_ISTORE_1)
			l_r_cond := cb.len
			cb_u8(&cb, OP_ILOAD_1); cb_u8(&cb, OP_ILOAD_0)
			br_r_done := cb_branch(&cb, OP_IF_ICMPGE)

			// arr = new Expr[12]
			cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 12); cb_op_u16(&cb, OP_ANEWARRAY, c_expr)
			cb_u8(&cb, OP_ASTORE_2)

			// Populate arr[0..11] with polymorphic trees of depth 4 (triggers GC cycles!)
			cb_u8(&cb, OP_ICONST_0); cb_u8(&cb, OP_ISTORE_3)
			l_b_cond := cb.len
			cb_u8(&cb, OP_ILOAD_3); cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 12)
			br_b_done := cb_branch(&cb, OP_IF_ICMPGE)

			cb_u8(&cb, OP_ALOAD_2); cb_u8(&cb, OP_ILOAD_3)
			cb_u8(&cb, OP_ICONST_4) // depth = 4 (31 AST nodes per tree -> 372 objects per round!)
			cb_u8(&cb, OP_ILOAD_1); cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 37); cb_u8(&cb, OP_IMUL)
			cb_u8(&cb, OP_ILOAD_3); cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 13); cb_u8(&cb, OP_IMUL)
			cb_u8(&cb, OP_IADD); cb_u8(&cb, OP_ICONST_5); cb_u8(&cb, OP_IADD)
			cb_op_u16(&cb, OP_INVOKESTAT, m_build)
			cb_u8(&cb, OP_AASTORE)

			cb_u8(&cb, OP_IINC); cb_u8(&cb, 3); cb_u8(&cb, 1)
			br_b_back := cb_branch(&cb, OP_GOTO)
			cb_patch_branch(&cb, br_b_back, l_b_cond)

			// Evaluate every tree in arr[0..11] across multiple x values, check instanceof & checkcast & weight
			l_ev := cb.len
			cb_patch_branch(&cb, br_b_done, l_ev)
			cb_u8(&cb, OP_ICONST_0); cb_u8(&cb, OP_ISTORE_3)
			l_e_cond := cb.len
			cb_u8(&cb, OP_ILOAD_3); cb_u8(&cb, OP_ALOAD_2); cb_u8(&cb, OP_ARRAYLEN)
			br_e_done := cb_branch(&cb, OP_IF_ICMPGE)

			cb_u8(&cb, OP_ALOAD_2); cb_u8(&cb, OP_ILOAD_3); cb_u8(&cb, OP_AALOAD)
			cb_op_u16(&cb, OP_CHECKCAST, c_expr)
			cb_u8(&cb, OP_ASTORE); cb_u8(&cb, 4)

			// Mix safeEval(e, r + i - 5) and e.weight() and (e instanceof BinExpr)
			cb_u8(&cb, OP_LLOAD); cb_u8(&cb, 5)
			cb_u8(&cb, OP_ALOAD); cb_u8(&cb, 4)
			cb_u8(&cb, OP_ILOAD_1); cb_u8(&cb, OP_ILOAD_3); cb_u8(&cb, OP_IADD); cb_u8(&cb, OP_ICONST_5); cb_u8(&cb, OP_ISUB)
			cb_op_u16(&cb, OP_INVOKESTAT, m_safe)
			cb_u8(&cb, OP_ALOAD); cb_u8(&cb, 4); cb_op_u16(&cb, OP_INVOKEVIRT, m_weight)
			cb_u8(&cb, OP_IADD)
			cb_u8(&cb, OP_ALOAD); cb_u8(&cb, 4); cb_op_u16(&cb, OP_INSTANCEOF, c_bin)
			cb_u8(&cb, OP_IXOR)
			cb_u8(&cb, OP_I2L)
			cb_u8(&cb, OP_LXOR)
			cb_op_u16(&cb, OP_LDC2_W, cp_fnv_prime)
			cb_u8(&cb, OP_LMUL)
			cb_u8(&cb, OP_LSTORE); cb_u8(&cb, 5)

			cb_u8(&cb, OP_IINC); cb_u8(&cb, 3); cb_u8(&cb, 1)
			br_e_back := cb_branch(&cb, OP_GOTO)
			cb_patch_branch(&cb, br_e_back, l_e_cond)

			// Mix sortAndChecksum(64 + (r & 31))
			l_after_e := cb.len
			cb_patch_branch(&cb, br_e_done, l_after_e)
			cb_u8(&cb, OP_LLOAD); cb_u8(&cb, 5)
			cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 64)
			cb_u8(&cb, OP_ILOAD_1); cb_u8(&cb, OP_BIPUSH); cb_u8(&cb, 31); cb_u8(&cb, OP_IAND)
			cb_u8(&cb, OP_IADD)
			cb_op_u16(&cb, OP_INVOKESTAT, m_sort)
			cb_u8(&cb, OP_LXOR)
			cb_op_u16(&cb, OP_LDC2_W, cp_fnv_prime)
			cb_u8(&cb, OP_LMUL)
			cb_u8(&cb, OP_LSTORE); cb_u8(&cb, 5)

			cb_u8(&cb, OP_IINC); cb_u8(&cb, 1); cb_u8(&cb, 1)
			br_r_back := cb_branch(&cb, OP_GOTO)
			cb_patch_branch(&cb, br_r_back, l_r_cond)

			l_done := cb.len
			cb_patch_branch(&cb, br_r_done, l_done)
			cb_u8(&cb, OP_LLOAD); cb_u8(&cb, 5)
			cb_op_u16(&cb, OP_GETSTATIC, f_ecnt); cb_u8(&cb, OP_I2L)
			cb_u8(&cb, OP_LXOR)
			cb_u8(&cb, OP_LRETURN)

			cw_add_method(&g_cw, ACC_PUBLIC | ACC_STATIC, "runAll", "(I)J", 10, 8, &cb)
		}

		if !load_cw(vm, &g_cw, hash_acc) do return false
	}

	return link_all_classes(vm)
}
