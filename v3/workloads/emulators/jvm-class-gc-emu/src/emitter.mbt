/// Standard JVM .class binary emitter (produces real 0xCAFEBABE classfiles)

priv struct ByteBuf {
  data : Array[Int]
}

fn ByteBuf::new() -> ByteBuf {
  { data: [] }
}

fn ByteBuf::u1(self : ByteBuf, v : Int) -> Unit {
  self.data.push(v & 0xFF)
}

fn ByteBuf::u2(self : ByteBuf, v : Int) -> Unit {
  self.u1((v >> 8) & 0xFF)
  self.u1(v & 0xFF)
}

fn ByteBuf::u4(self : ByteBuf, v : Int) -> Unit {
  self.u1((v >> 24) & 0xFF)
  self.u1((v >> 16) & 0xFF)
  self.u1((v >> 8) & 0xFF)
  self.u1(v & 0xFF)
}

fn ByteBuf::u8(self : ByteBuf, v : Int64) -> Unit {
  self.u4(((v >> 32) & 0xFFFFFFFFL).to_int())
  self.u4((v & 0xFFFFFFFFL).to_int())
}

fn ByteBuf::str_bytes(self : ByteBuf, s : String) -> Unit {
  for i = 0; i < s.length(); i = i + 1 {
    self.u1(s[i].to_int())
  }
}

fn ByteBuf::pos(self : ByteBuf) -> Int {
  self.data.length()
}

fn ByteBuf::patch_s2(self : ByteBuf, at : Int, val : Int) -> Unit {
  self.data[at] = (val >> 8) & 0xFF
  self.data[at + 1] = val & 0xFF
}

fn ByteBuf::patch_s4(self : ByteBuf, at : Int, val : Int) -> Unit {
  self.data[at] = (val >> 24) & 0xFF
  self.data[at + 1] = (val >> 16) & 0xFF
  self.data[at + 2] = (val >> 8) & 0xFF
  self.data[at + 3] = val & 0xFF
}

priv struct CpBuilder {
  entries : Array[CpEntry]
  utf8_map : Map[String, Int]
  class_map : Map[String, Int]
  nt_map : Map[String, Int]
}

fn CpBuilder::new() -> CpBuilder {
  {
    entries: [CpEmpty],
    utf8_map: {},
    class_map: {},
    nt_map: {},
  }
}

fn CpBuilder::utf8(self : CpBuilder, s : String) -> Int {
  match self.utf8_map.get(s) {
    Some(i) => i
    None => {
      let i = self.entries.length()
      self.entries.push(CpUtf8(s))
      self.utf8_map.set(s, i)
      i
    }
  }
}

fn CpBuilder::int_const(self : CpBuilder, v : Int) -> Int {
  let i = self.entries.length()
  self.entries.push(CpInt(v))
  i
}

fn CpBuilder::long_const(self : CpBuilder, v : Int64) -> Int {
  let i = self.entries.length()
  self.entries.push(CpLong(v))
  self.entries.push(CpEmpty) // 2 slots
  i
}

fn CpBuilder::cls(self : CpBuilder, name : String) -> Int {
  match self.class_map.get(name) {
    Some(i) => i
    None => {
      let ni = self.utf8(name)
      let i = self.entries.length()
      self.entries.push(CpClass(ni))
      self.class_map.set(name, i)
      i
    }
  }
}

fn CpBuilder::name_type(self : CpBuilder, name : String, desc : String) -> Int {
  let k = name + ":" + desc
  match self.nt_map.get(k) {
    Some(i) => i
    None => {
      let ni = self.utf8(name)
      let di = self.utf8(desc)
      let i = self.entries.length()
      self.entries.push(CpNameAndType(ni, di))
      self.nt_map.set(k, i)
      i
    }
  }
}

fn CpBuilder::fieldref(self : CpBuilder, cls : String, name : String, desc : String) -> Int {
  let ci = self.cls(cls)
  let nti = self.name_type(name, desc)
  let i = self.entries.length()
  self.entries.push(CpFieldref(ci, nti))
  i
}

fn CpBuilder::methodref(self : CpBuilder, cls : String, name : String, desc : String) -> Int {
  let ci = self.cls(cls)
  let nti = self.name_type(name, desc)
  let i = self.entries.length()
  self.entries.push(CpMethodref(ci, nti))
  i
}

fn CpBuilder::iface_methodref(self : CpBuilder, cls : String, name : String, desc : String) -> Int {
  let ci = self.cls(cls)
  let nti = self.name_type(name, desc)
  let i = self.entries.length()
  self.entries.push(CpInterfaceMethodref(ci, nti))
  i
}

priv struct MethodSpec {
  flags : Int
  name : String
  desc : String
  max_stack : Int
  max_locals : Int
  code : Array[Int]?
  handlers : Array[ExHandler]
}

priv struct ClassBuilder {
  cp : CpBuilder
  flags : Int
  this_name : String
  super_name : String?
  ifaces : Array[String]
  fields : Array[(Int, String, String)]
  methods : Array[MethodSpec]
}

fn ClassBuilder::new(
  flags : Int,
  this_name : String,
  super_name : String?,
  ifaces : Array[String],
) -> ClassBuilder {
  let cp = CpBuilder::new()
  let _ = cp.utf8("Code")
  { cp, flags, this_name, super_name, ifaces, fields: [], methods: [] }
}

fn ClassBuilder::add_field(self : ClassBuilder, flags : Int, name : String, desc : String) -> Unit {
  self.fields.push((flags, name, desc))
}

fn ClassBuilder::add_method(
  self : ClassBuilder,
  flags : Int,
  name : String,
  desc : String,
  max_stack : Int,
  max_locals : Int,
  code : Array[Int]?,
  handlers : Array[ExHandler],
) -> Unit {
  self.methods.push({ flags, name, desc, max_stack, max_locals, code, handlers })
}

fn ClassBuilder::to_bytes(self : ClassBuilder) -> Array[Int] {
  let this_idx = self.cp.cls(self.this_name)
  let super_idx = match self.super_name {
    Some(s) => self.cp.cls(s)
    None => 0
  }
  let iface_idxs : Array[Int] = []
  for i = 0; i < self.ifaces.length(); i = i + 1 {
    iface_idxs.push(self.cp.cls(self.ifaces[i]))
  }
  let field_idxs : Array[(Int, Int, Int)] = []
  for i = 0; i < self.fields.length(); i = i + 1 {
    let (fl, nm, ds) = self.fields[i]
    field_idxs.push((fl, self.cp.utf8(nm), self.cp.utf8(ds)))
  }
  let code_attr_idx = self.cp.utf8("Code")
  let meth_idxs : Array[(Int, Int, Int, MethodSpec)] = []
  for i = 0; i < self.methods.length(); i = i + 1 {
    let m = self.methods[i]
    meth_idxs.push((m.flags, self.cp.utf8(m.name), self.cp.utf8(m.desc), m))
  }

  let out = ByteBuf::new()
  out.u4(0xCAFEBABE)
  out.u2(0) // minor
  out.u2(52) // major (Java 8)
  out.u2(self.cp.entries.length())
  let mut i = 1
  while i < self.cp.entries.length() {
    match self.cp.entries[i] {
      CpUtf8(s) => {
        out.u1(1)
        out.u2(s.length())
        out.str_bytes(s)
      }
      CpInt(v) => {
        out.u1(3)
        out.u4(v)
      }
      CpLong(v) => {
        out.u1(5)
        out.u8(v)
        i = i + 1
      }
      CpClass(ni) => {
        out.u1(7)
        out.u2(ni)
      }
      CpString(si) => {
        out.u1(8)
        out.u2(si)
      }
      CpFieldref(ci, nti) => {
        out.u1(9)
        out.u2(ci)
        out.u2(nti)
      }
      CpMethodref(ci, nti) => {
        out.u1(10)
        out.u2(ci)
        out.u2(nti)
      }
      CpInterfaceMethodref(ci, nti) => {
        out.u1(11)
        out.u2(ci)
        out.u2(nti)
      }
      CpNameAndType(ni, di) => {
        out.u1(12)
        out.u2(ni)
        out.u2(di)
      }
      CpEmpty => ()
    }
    i = i + 1
  }

  out.u2(self.flags)
  out.u2(this_idx)
  out.u2(super_idx)
  out.u2(iface_idxs.length())
  for k = 0; k < iface_idxs.length(); k = k + 1 {
    out.u2(iface_idxs[k])
  }
  out.u2(field_idxs.length())
  for k = 0; k < field_idxs.length(); k = k + 1 {
    let (fl, ni, di) = field_idxs[k]
    out.u2(fl)
    out.u2(ni)
    out.u2(di)
    out.u2(0) // field attributes
  }
  out.u2(meth_idxs.length())
  for k = 0; k < meth_idxs.length(); k = k + 1 {
    let (fl, ni, di, spec) = meth_idxs[k]
    out.u2(fl)
    out.u2(ni)
    out.u2(di)
    match spec.code {
      None => out.u2(0)
      Some(cbytes) => {
        out.u2(1) // 1 attribute: Code
        out.u2(code_attr_idx)
        let attr_len = 2 + 2 + 4 + cbytes.length() + 2 + spec.handlers.length() * 8 + 2
        out.u4(attr_len)
        out.u2(spec.max_stack)
        out.u2(spec.max_locals)
        out.u4(cbytes.length())
        for bi = 0; bi < cbytes.length(); bi = bi + 1 {
          out.u1(cbytes[bi])
        }
        out.u2(spec.handlers.length())
        for hi = 0; hi < spec.handlers.length(); hi = hi + 1 {
          let h = spec.handlers[hi]
          out.u2(h.start_pc)
          out.u2(h.end_pc)
          out.u2(h.handler_pc)
          out.u2(h.catch_type)
        }
        out.u2(0) // Code sub-attributes
      }
    }
  }
  out.u2(0) // class attributes
  out.data
}

/// Emit minimal base exception class with default <init>()V
fn build_simple_class(name : String, super_name : String?) -> Array[Int] {
  let cb = ClassBuilder::new(ACC_PUBLIC, name, super_name, [])
  let code = ByteBuf::new()
  match super_name {
    Some(sup) => {
      let sup_init = cb.cp.methodref(sup, "<init>", "()V")
      code.u1(0x2A) // aload_0
      code.u1(0xB7); code.u2(sup_init) // invokespecial super.<init>
    }
    None => ()
  }
  code.u1(0xB1) // return
  cb.add_method(ACC_PUBLIC, "<init>", "()V", 2, 1, Some(code.data), [])
  cb.to_bytes()
}

/// Interface bench/Expr { int eval(); int weight(); }
fn build_expr_iface() -> Array[Int] {
  let cb = ClassBuilder::new(
    ACC_PUBLIC | ACC_INTERFACE | ACC_ABSTRACT,
    "bench/Expr",
    Some("java/lang/Object"),
    [],
  )
  cb.add_method(ACC_PUBLIC | ACC_ABSTRACT, "eval", "()I", 0, 0, None, [])
  cb.add_method(ACC_PUBLIC | ACC_ABSTRACT, "weight", "()I", 0, 0, None, [])
  cb.to_bytes()
}

/// Interface bench/Filter { int apply(int x); }
fn build_filter_iface() -> Array[Int] {
  let cb = ClassBuilder::new(
    ACC_PUBLIC | ACC_INTERFACE | ACC_ABSTRACT,
    "bench/Filter",
    Some("java/lang/Object"),
    [],
  )
  cb.add_method(ACC_PUBLIC | ACC_ABSTRACT, "apply", "(I)I", 0, 0, None, [])
  cb.to_bytes()
}

/// class bench/ConstExpr implements bench/Expr { int val; }
fn build_const_expr() -> Array[Int] {
  let cb = ClassBuilder::new(ACC_PUBLIC, "bench/ConstExpr", Some("java/lang/Object"), ["bench/Expr"])
  cb.add_field(ACC_PUBLIC, "val", "I")
  let obj_init = cb.cp.methodref("java/lang/Object", "<init>", "()V")
  let f_val = cb.cp.fieldref("bench/ConstExpr", "val", "I")

  // <init>(I)V
  let init_c = ByteBuf::new()
  init_c.u1(0x2A); init_c.u1(0xB7); init_c.u2(obj_init)
  init_c.u1(0x2A); init_c.u1(0x1B); init_c.u1(0xB5); init_c.u2(f_val)
  init_c.u1(0xB1)
  cb.add_method(ACC_PUBLIC, "<init>", "(I)V", 2, 2, Some(init_c.data), [])

  // eval()I -> return this.val
  let eval_c = ByteBuf::new()
  eval_c.u1(0x2A); eval_c.u1(0xB4); eval_c.u2(f_val); eval_c.u1(0xAC)
  cb.add_method(ACC_PUBLIC, "eval", "()I", 2, 1, Some(eval_c.data), [])

  // weight()I -> return 1
  let wt_c = ByteBuf::new()
  wt_c.u1(0x04); wt_c.u1(0xAC)
  cb.add_method(ACC_PUBLIC, "weight", "()I", 1, 1, Some(wt_c.data), [])

  cb.to_bytes()
}

/// abstract class bench/BinExpr implements bench/Expr { Expr lhs; Expr rhs; }
fn build_bin_expr() -> Array[Int] {
  let cb = ClassBuilder::new(
    ACC_PUBLIC | ACC_ABSTRACT,
    "bench/BinExpr",
    Some("java/lang/Object"),
    ["bench/Expr"],
  )
  cb.add_field(ACC_PUBLIC, "lhs", "Lbench/Expr;")
  cb.add_field(ACC_PUBLIC, "rhs", "Lbench/Expr;")
  let obj_init = cb.cp.methodref("java/lang/Object", "<init>", "()V")
  let f_lhs = cb.cp.fieldref("bench/BinExpr", "lhs", "Lbench/Expr;")
  let f_rhs = cb.cp.fieldref("bench/BinExpr", "rhs", "Lbench/Expr;")
  let m_wt = cb.cp.iface_methodref("bench/Expr", "weight", "()I")

  // <init>(Lbench/Expr;Lbench/Expr;)V
  let init_c = ByteBuf::new()
  init_c.u1(0x2A); init_c.u1(0xB7); init_c.u2(obj_init)
  init_c.u1(0x2A); init_c.u1(0x2B); init_c.u1(0xB5); init_c.u2(f_lhs)
  init_c.u1(0x2A); init_c.u1(0x2C); init_c.u1(0xB5); init_c.u2(f_rhs)
  init_c.u1(0xB1)
  cb.add_method(ACC_PUBLIC, "<init>", "(Lbench/Expr;Lbench/Expr;)V", 3, 3, Some(init_c.data), [])

  // virtual eval()I placeholder overridden by subclasses
  let eval_c = ByteBuf::new()
  eval_c.u1(0x03); eval_c.u1(0xAC)
  cb.add_method(ACC_PUBLIC, "eval", "()I", 1, 1, Some(eval_c.data), [])

  // weight()I -> 1 + lhs.weight() + rhs.weight()
  let wt_c = ByteBuf::new()
  wt_c.u1(0x04) // iconst_1
  wt_c.u1(0x2A); wt_c.u1(0xB4); wt_c.u2(f_lhs)
  wt_c.u1(0xB9); wt_c.u2(m_wt); wt_c.u1(1); wt_c.u1(0)
  wt_c.u1(0x60) // iadd
  wt_c.u1(0x2A); wt_c.u1(0xB4); wt_c.u2(f_rhs)
  wt_c.u1(0xB9); wt_c.u2(m_wt); wt_c.u1(1); wt_c.u1(0)
  wt_c.u1(0x60) // iadd
  wt_c.u1(0xAC)
  cb.add_method(ACC_PUBLIC, "weight", "()I", 4, 1, Some(wt_c.data), [])

  cb.to_bytes()
}

/// Concrete BinExpr subclass (AddExpr=0x60, MulExpr=0x68, DivExpr=0x6C)
fn build_bin_sub(name : String, op_byte : Int) -> Array[Int] {
  let cb = ClassBuilder::new(ACC_PUBLIC, name, Some("bench/BinExpr"), [])
  let sup_init = cb.cp.methodref("bench/BinExpr", "<init>", "(Lbench/Expr;Lbench/Expr;)V")
  let f_lhs = cb.cp.fieldref("bench/BinExpr", "lhs", "Lbench/Expr;")
  let f_rhs = cb.cp.fieldref("bench/BinExpr", "rhs", "Lbench/Expr;")
  let m_eval = cb.cp.iface_methodref("bench/Expr", "eval", "()I")

  let init_c = ByteBuf::new()
  init_c.u1(0x2A); init_c.u1(0x2B); init_c.u1(0x2C)
  init_c.u1(0xB7); init_c.u2(sup_init)
  init_c.u1(0xB1)
  cb.add_method(ACC_PUBLIC, "<init>", "(Lbench/Expr;Lbench/Expr;)V", 3, 3, Some(init_c.data), [])

  let eval_c = ByteBuf::new()
  eval_c.u1(0x2A); eval_c.u1(0xB4); eval_c.u2(f_lhs)
  eval_c.u1(0xB9); eval_c.u2(m_eval); eval_c.u1(1); eval_c.u1(0)
  eval_c.u1(0x2A); eval_c.u1(0xB4); eval_c.u2(f_rhs)
  eval_c.u1(0xB9); eval_c.u2(m_eval); eval_c.u1(1); eval_c.u1(0)
  eval_c.u1(op_byte) // iadd / imul / idiv (idiv throws ArithmeticException on /0!)
  eval_c.u1(0xAC)
  cb.add_method(ACC_PUBLIC, "eval", "()I", 4, 1, Some(eval_c.data), [])

  cb.to_bytes()
}

/// class bench/MixFilter implements bench/Filter
/// Uses tableswitch (0..3) and lookupswitch (10, 20, 30) to scramble integers!
fn build_mix_filter() -> Array[Int] {
  let cb = ClassBuilder::new(ACC_PUBLIC, "bench/MixFilter", Some("java/lang/Object"), ["bench/Filter"])
  let obj_init = cb.cp.methodref("java/lang/Object", "<init>", "()V")
  let k_prime = cb.cp.int_const(0x45D9F3B)

  let init_c = ByteBuf::new()
  init_c.u1(0x2A); init_c.u1(0xB7); init_c.u2(obj_init); init_c.u1(0xB1)
  cb.add_method(ACC_PUBLIC, "<init>", "()V", 2, 1, Some(init_c.data), [])

  // apply(I)I: local 1 = x
  let c = ByteBuf::new()
  // x = (x ^ (x >>> 16)) * 0x45D9F3B
  c.u1(0x1B); c.u1(0x1B); c.u1(0x10); c.u1(16); c.u1(0x7C); c.u1(0x82)
  c.u1(0x13); c.u2(k_prime); c.u1(0x68); c.u1(0x3C)

  // tableswitch on (x & 3)
  c.u1(0x1B); c.u1(0x06); c.u1(0x7E) // iload_1; iconst_3; iand
  let ts_pc = c.pos()
  c.u1(0xAA) // tableswitch
  while (c.pos() & 3) != 0 { c.u1(0) }
  let def_at = c.pos(); c.u4(0)
  c.u4(0) // low = 0
  c.u4(3) // high = 3
  let c0_at = c.pos(); c.u4(0)
  let c1_at = c.pos(); c.u4(0)
  let c2_at = c.pos(); c.u4(0)
  let c3_at = c.pos(); c.u4(0)

  let p0 = c.pos()
  c.u1(0x1B); c.u1(0x10); c.u1(17); c.u1(0x60); c.u1(0xAC) // x + 17
  let p1 = c.pos()
  c.u1(0x1B); c.u1(0x10); c.u1(3); c.u1(0x78); c.u1(0x1B); c.u1(0x82); c.u1(0xAC) // (x << 3) ^ x
  let p2 = c.pos()
  c.u1(0x1B); c.u1(0x10); c.u1(5); c.u1(0x7C); c.u1(0x1B); c.u1(0x60); c.u1(0xAC) // (x >>> 5) + x
  let p3 = c.pos()
  c.u1(0x1B); c.u1(0x11); c.u2(0x1337); c.u1(0x82); c.u1(0xAC) // x ^ 0x1337

  c.patch_s4(def_at, p0 - ts_pc)
  c.patch_s4(c0_at, p0 - ts_pc)
  c.patch_s4(c1_at, p1 - ts_pc)
  c.patch_s4(c2_at, p2 - ts_pc)
  c.patch_s4(c3_at, p3 - ts_pc)

  cb.add_method(ACC_PUBLIC, "apply", "(I)I", 4, 2, Some(c.data), [])
  cb.to_bytes()
}

/// class bench/Driver: builds expression trees, runs polymorphic virtual + interface
/// dispatch, triggers & catches ArithmeticException, ArrayIndexOutOfBoundsException,
/// and ClassCastException across call frames, runs in-place QuickSort on int[],
/// and hashes all results into an Int64 digest!
fn build_driver() -> Array[Int] {
  let cb = ClassBuilder::new(ACC_PUBLIC, "bench/Driver", Some("java/lang/Object"), [])
  cb.add_field(ACC_PUBLIC | ACC_STATIC, "SEED", "I")
  cb.add_field(ACC_PUBLIC | ACC_STATIC, "ERR_ACC", "I")

  let f_seed = cb.cp.fieldref("bench/Driver", "SEED", "I")
  let f_err = cb.cp.fieldref("bench/Driver", "ERR_ACC", "I")
  let c_const = cb.cp.cls("bench/ConstExpr")
  let c_add = cb.cp.cls("bench/AddExpr")
  let c_mul = cb.cp.cls("bench/MulExpr")
  let c_div = cb.cp.cls("bench/DivExpr")
  let c_bin = cb.cp.cls("bench/BinExpr")
  let c_filter = cb.cp.cls("bench/MixFilter")
  let c_arith_ex = cb.cp.cls("java/lang/ArithmeticException")
  let c_oob_ex = cb.cp.cls("java/lang/ArrayIndexOutOfBoundsException")
  let c_cast_ex = cb.cp.cls("java/lang/ClassCastException")
  let c_eval_ex = cb.cp.cls("bench/EvalException")

  let m_const_init = cb.cp.methodref("bench/ConstExpr", "<init>", "(I)V")
  let m_add_init = cb.cp.methodref("bench/AddExpr", "<init>", "(Lbench/Expr;Lbench/Expr;)V")
  let m_mul_init = cb.cp.methodref("bench/MulExpr", "<init>", "(Lbench/Expr;Lbench/Expr;)V")
  let m_div_init = cb.cp.methodref("bench/DivExpr", "<init>", "(Lbench/Expr;Lbench/Expr;)V")
  let m_filter_init = cb.cp.methodref("bench/MixFilter", "<init>", "()V")
  let m_eval_ex_init = cb.cp.methodref("bench/EvalException", "<init>", "()V")

  let m_bin_eval = cb.cp.methodref("bench/BinExpr", "eval", "()I")
  let m_iface_eval = cb.cp.iface_methodref("bench/Expr", "eval", "()I")
  let m_iface_wt = cb.cp.iface_methodref("bench/Expr", "weight", "()I")
  let m_iface_apply = cb.cp.iface_methodref("bench/Filter", "apply", "(I)I")

  let m_build_tree = cb.cp.methodref("bench/Driver", "buildTree", "(II)Lbench/Expr;")
  let m_safe_eval = cb.cp.methodref("bench/Driver", "safeEval", "(Lbench/Expr;Lbench/Filter;)I")
  let m_qsort = cb.cp.methodref("bench/Driver", "qsort", "([III)V")
  let m_probe_ex = cb.cp.methodref("bench/Driver", "probeExceptions", "([II)I")

  let k_seed = cb.cp.int_const(0x1234567)
  let k_fnv_off = cb.cp.long_const(-3750763034362895579L) // 0xCBF29CE484222325
  let k_fnv_prime = cb.cp.long_const(1099511628211L)

  // 1. <clinit>()V
  let clinit = ByteBuf::new()
  clinit.u1(0x13); clinit.u2(k_seed); clinit.u1(0xB3); clinit.u2(f_seed)
  clinit.u1(0x03); clinit.u1(0xB3); clinit.u2(f_err)
  clinit.u1(0xB1)
  cb.add_method(ACC_PUBLIC | ACC_STATIC, "<clinit>", "()V", 2, 0, Some(clinit.data), [])

  // 2. static buildTree(int depth, int seed) -> bench/Expr
  // locals: 0=depth, 1=seed, 2=left, 3=right, 4=kind
  let bt = ByteBuf::new()
  // if (depth > 0) goto make_bin
  bt.u1(0x1A) // iload_0
  let br_bin = bt.pos(); bt.u1(0x9D); bt.u2(0) // ifgt
  // return new ConstExpr((seed % 11) - 3)  -- occasionally produces 0 for DivExpr!
  bt.u1(0xBB); bt.u2(c_const); bt.u1(0x59) // new ConstExpr; dup
  bt.u1(0x1B); bt.u1(0x10); bt.u1(11); bt.u1(0x70); bt.u1(0x06); bt.u1(0x64) // (seed % 11) - 3
  bt.u1(0xB7); bt.u2(m_const_init)
  bt.u1(0xB0) // areturn

  let make_bin_pc = bt.pos()
  bt.patch_s2(br_bin + 1, make_bin_pc - br_bin)
  // left = buildTree(depth - 1, seed * 3 + 7)
  bt.u1(0x1A); bt.u1(0x04); bt.u1(0x64)
  bt.u1(0x1B); bt.u1(0x06); bt.u1(0x68); bt.u1(0x10); bt.u1(7); bt.u1(0x60)
  bt.u1(0xB8); bt.u2(m_build_tree)
  bt.u1(0x4D) // astore_2
  // right = buildTree(depth - 1, seed * 5 + 13)
  bt.u1(0x1A); bt.u1(0x04); bt.u1(0x64)
  bt.u1(0x1B); bt.u1(0x08); bt.u1(0x68); bt.u1(0x10); bt.u1(13); bt.u1(0x60)
  bt.u1(0xB8); bt.u2(m_build_tree)
  bt.u1(0x4E) // astore_3

  // kind = (seed & 3)
  bt.u1(0x1B); bt.u1(0x06); bt.u1(0x7E); bt.u1(0x36); bt.u1(4)
  // if (kind == 0) -> DivExpr
  bt.u1(0x15); bt.u1(4)
  let br_not_div = bt.pos(); bt.u1(0x9A); bt.u2(0) // ifne
  bt.u1(0xBB); bt.u2(c_div); bt.u1(0x59); bt.u1(0x2C); bt.u1(0x2D)
  bt.u1(0xB7); bt.u2(m_div_init); bt.u1(0xB0)

  let not_div_pc = bt.pos()
  bt.patch_s2(br_not_div + 1, not_div_pc - br_not_div)
  // if (kind == 1) -> MulExpr
  bt.u1(0x15); bt.u1(4); bt.u1(0x04)
  let br_not_mul = bt.pos(); bt.u1(0xA0); bt.u2(0) // if_icmpne
  bt.u1(0xBB); bt.u2(c_mul); bt.u1(0x59); bt.u1(0x2C); bt.u1(0x2D)
  bt.u1(0xB7); bt.u2(m_mul_init); bt.u1(0xB0)

  let not_mul_pc = bt.pos()
  bt.patch_s2(br_not_mul + 1, not_mul_pc - br_not_mul)
  // else -> AddExpr
  bt.u1(0xBB); bt.u2(c_add); bt.u1(0x59); bt.u1(0x2C); bt.u1(0x2D)
  bt.u1(0xB7); bt.u2(m_add_init); bt.u1(0xB0)
  cb.add_method(ACC_PUBLIC | ACC_STATIC, "buildTree", "(II)Lbench/Expr;", 6, 5, Some(bt.data), [])

  // 3. static safeEval(Expr e, Filter f) -> int
  // Exercises instanceof, checkcast, invokevirtual (BinExpr.eval), invokeinterface (Expr.eval/weight, Filter.apply)
  // and catches ArithmeticException unwinding from deep inside DivExpr.eval()!
  // locals: 0=e, 1=f, 2=res
  let se = ByteBuf::new()
  let try_start = se.pos()
  // if (e instanceof BinExpr) { res = ((BinExpr)e).eval(); } else { res = e.eval(); }
  se.u1(0x2A); se.u1(0xC1); se.u2(c_bin) // instanceof BinExpr
  let br_not_bin = se.pos(); se.u1(0x99); se.u2(0) // ifeq
  se.u1(0x2A); se.u1(0xC0); se.u2(c_bin) // checkcast BinExpr
  se.u1(0xB6); se.u2(m_bin_eval) // invokevirtual BinExpr.eval()I
  se.u1(0x3D) // istore_2
  let br_after_eval = se.pos(); se.u1(0xA7); se.u2(0) // goto

  let else_eval = se.pos()
  se.patch_s2(br_not_bin + 1, else_eval - br_not_bin)
  se.u1(0x2A); se.u1(0xB9); se.u2(m_iface_eval); se.u1(1); se.u1(0) // invokeinterface Expr.eval
  se.u1(0x3D)

  let after_eval = se.pos()
  se.patch_s2(br_after_eval + 1, after_eval - br_after_eval)
  // res = f.apply(res) + e.weight()
  se.u1(0x2B); se.u1(0x1C); se.u1(0xB9); se.u2(m_iface_apply); se.u1(2); se.u1(0)
  se.u1(0x2A); se.u1(0xB9); se.u2(m_iface_wt); se.u1(1); se.u1(0)
  se.u1(0x60) // iadd
  se.u1(0xAC) // ireturn
  let try_end = se.pos()

  // catch (ArithmeticException ex): ERR_ACC += 1; return e.weight() * 31 + 7
  let catch_pc = se.pos()
  se.u1(0x57) // pop ex
  se.u1(0xB2); se.u2(f_err); se.u1(0x04); se.u1(0x60); se.u1(0xB3); se.u2(f_err)
  se.u1(0x2A); se.u1(0xB9); se.u2(m_iface_wt); se.u1(1); se.u1(0)
  se.u1(0x10); se.u1(31); se.u1(0x68); se.u1(0x10); se.u1(7); se.u1(0x60)
  se.u1(0xAC)

  cb.add_method(
    ACC_PUBLIC | ACC_STATIC,
    "safeEval",
    "(Lbench/Expr;Lbench/Filter;)I",
    5,
    3,
    Some(se.data),
    [{ start_pc: try_start, end_pc: try_end, handler_pc: catch_pc, catch_type: c_arith_ex }],
  )

  // 4. static probeExceptions(int[] arr, int idx) -> int
  // Triggers & catches ArrayIndexOutOfBoundsException, ClassCastException, and explicit athrow EvalException!
  let pe = ByteBuf::new()
  // try { return arr[idx]; } catch (AIOOBE) { ... }
  let pe_t1_s = pe.pos()
  pe.u1(0x2A); pe.u1(0x1B); pe.u1(0x2E) // arr[idx] -> throws AIOOBE when idx == arr.length
  pe.u1(0xAC)
  let pe_t1_e = pe.pos()

  let pe_h1 = pe.pos()
  pe.u1(0x57) // pop AIOOBE
  // try { Object x = new ConstExpr(idx); ((BinExpr)x).eval(); } catch (ClassCastException) { ... }
  let pe_t2_s = pe.pos()
  pe.u1(0xBB); pe.u2(c_const); pe.u1(0x59); pe.u1(0x1B); pe.u1(0xB7); pe.u2(m_const_init)
  pe.u1(0xC0); pe.u2(c_bin) // throws ClassCastException!
  pe.u1(0x57); pe.u1(0x03); pe.u1(0xAC)
  let pe_t2_e = pe.pos()

  let pe_h2 = pe.pos()
  pe.u1(0x57) // pop ClassCastException
  // try { throw new EvalException(); } catch (EvalException) { return idx * 13 + 99; }
  let pe_t3_s = pe.pos()
  pe.u1(0xBB); pe.u2(c_eval_ex); pe.u1(0x59); pe.u1(0xB7); pe.u2(m_eval_ex_init)
  pe.u1(0xBF) // athrow!
  let pe_t3_e = pe.pos()

  let pe_h3 = pe.pos()
  pe.u1(0x57) // pop EvalException
  pe.u1(0x1B); pe.u1(0x10); pe.u1(13); pe.u1(0x68); pe.u1(0x10); pe.u1(99); pe.u1(0x60)
  pe.u1(0xAC)

  cb.add_method(
    ACC_PUBLIC | ACC_STATIC,
    "probeExceptions",
    "([II)I",
    4,
    2,
    Some(pe.data),
    [
      { start_pc: pe_t1_s, end_pc: pe_t1_e, handler_pc: pe_h1, catch_type: c_oob_ex },
      { start_pc: pe_t2_s, end_pc: pe_t2_e, handler_pc: pe_h2, catch_type: c_cast_ex },
      { start_pc: pe_t3_s, end_pc: pe_t3_e, handler_pc: pe_h3, catch_type: c_eval_ex },
    ],
  )

  // 5. static qsort(int[] a, int lo, int hi) -> void (Lomuto partition in-place quicksort)
  // locals: 0=a, 1=lo, 2=hi, 3=pivot, 4=i, 5=j, 6=tmp
  let qs = ByteBuf::new()
  // if (lo >= hi) return;
  qs.u1(0x1B); qs.u1(0x1C)
  let br_q_cont = qs.pos(); qs.u1(0xA1); qs.u2(0) // if_icmplt
  qs.u1(0xB1) // return

  let q_cont = qs.pos()
  qs.patch_s2(br_q_cont + 1, q_cont - br_q_cont)
  // pivot = a[hi]
  qs.u1(0x2A); qs.u1(0x1C); qs.u1(0x2E); qs.u1(0x3E) // istore_3
  // i = lo; j = lo
  qs.u1(0x1B); qs.u1(0x36); qs.u1(4)
  qs.u1(0x1B); qs.u1(0x36); qs.u1(5)

  let q_loop = qs.pos()
  // if (j >= hi) goto q_after_loop
  qs.u1(0x15); qs.u1(5); qs.u1(0x1C)
  let br_q_end = qs.pos(); qs.u1(0xA2); qs.u2(0) // if_icmpge
  // if (a[j] > pivot) goto q_next
  qs.u1(0x2A); qs.u1(0x15); qs.u1(5); qs.u1(0x2E); qs.u1(0x1D)
  let br_q_skip = qs.pos(); qs.u1(0xA3); qs.u2(0) // if_icmpgt
  // swap a[i], a[j]
  qs.u1(0x2A); qs.u1(0x15); qs.u1(4); qs.u1(0x2E); qs.u1(0x36); qs.u1(6) // tmp = a[i]
  qs.u1(0x2A); qs.u1(0x15); qs.u1(4); qs.u1(0x2A); qs.u1(0x15); qs.u1(5); qs.u1(0x2E); qs.u1(0x4F) // a[i] = a[j]
  qs.u1(0x2A); qs.u1(0x15); qs.u1(5); qs.u1(0x15); qs.u1(6); qs.u1(0x4F) // a[j] = tmp
  qs.u1(0x84); qs.u1(4); qs.u1(1) // i++

  let q_next = qs.pos()
  qs.patch_s2(br_q_skip + 1, q_next - br_q_skip)
  qs.u1(0x84); qs.u1(5); qs.u1(1) // j++
  let br_back = qs.pos(); qs.u1(0xA7); qs.u2(q_loop - br_back)

  let q_after = qs.pos()
  qs.patch_s2(br_q_end + 1, q_after - br_q_end)
  // swap a[i], a[hi]
  qs.u1(0x2A); qs.u1(0x15); qs.u1(4); qs.u1(0x2E); qs.u1(0x36); qs.u1(6)
  qs.u1(0x2A); qs.u1(0x15); qs.u1(4); qs.u1(0x2A); qs.u1(0x1C); qs.u1(0x2E); qs.u1(0x4F)
  qs.u1(0x2A); qs.u1(0x1C); qs.u1(0x15); qs.u1(6); qs.u1(0x4F)

  // qsort(a, lo, i - 1)
  qs.u1(0x2A); qs.u1(0x1B); qs.u1(0x15); qs.u1(4); qs.u1(0x04); qs.u1(0x64)
  qs.u1(0xB8); qs.u2(m_qsort)
  // qsort(a, i + 1, hi)
  qs.u1(0x2A); qs.u1(0x15); qs.u1(4); qs.u1(0x04); qs.u1(0x60); qs.u1(0x1C)
  qs.u1(0xB8); qs.u2(m_qsort)
  qs.u1(0xB1)
  cb.add_method(ACC_PUBLIC | ACC_STATIC, "qsort", "([III)V", 6, 7, Some(qs.data), [])

  // 6. static runAll() -> long
  // locals: 0=arr (int[128]), 1=filter, 2=i, 3=hash (long), 5=n
  let run = ByteBuf::new()
  // n = 128; arr = new int[n]
  run.u1(0x11); run.u2(128); run.u1(0x36); run.u1(5)
  run.u1(0x15); run.u1(5); run.u1(0xBC); run.u1(10); run.u1(0x4B) // astore_0
  // filter = new MixFilter()
  run.u1(0xBB); run.u2(c_filter); run.u1(0x59); run.u1(0xB7); run.u2(m_filter_init); run.u1(0x4C) // astore_1

  // Fill arr[0..128] by constructing depth-4 Expr trees and evaluating via safeEval()
  run.u1(0x03); run.u1(0x3D) // i = 0
  let fill_loop = run.pos()
  run.u1(0x1C); run.u1(0x15); run.u1(5)
  let br_fill_done = run.pos(); run.u1(0xA2); run.u2(0) // if_icmpge
  // arr[i] = safeEval(buildTree(4, SEED + i * 19), filter)
  run.u1(0x2A); run.u1(0x1C) // arr, i
  run.u1(0x07) // depth = 4
  run.u1(0xB2); run.u2(f_seed); run.u1(0x1C); run.u1(0x10); run.u1(19); run.u1(0x68); run.u1(0x60)
  run.u1(0xB8); run.u2(m_build_tree)
  run.u1(0x2B) // filter
  run.u1(0xB8); run.u2(m_safe_eval)
  run.u1(0x4F) // iastore
  run.u1(0x84); run.u1(2); run.u1(1) // i++
  let br_fill_back = run.pos(); run.u1(0xA7); run.u2(fill_loop - br_fill_back)

  let fill_done = run.pos()
  run.patch_s2(br_fill_done + 1, fill_done - br_fill_done)

  // qsort(arr, 0, arr.length - 1)
  run.u1(0x2A); run.u1(0x03); run.u1(0x2A); run.u1(0xBE); run.u1(0x04); run.u1(0x64)
  run.u1(0xB8); run.u2(m_qsort)

  // Fold sorted array + exception probes into FNV-1a 64-bit hash
  run.u1(0x14); run.u2(k_fnv_off); run.u1(0x42) // lstore_3
  run.u1(0x03); run.u1(0x3D) // i = 0
  let hash_loop = run.pos()
  run.u1(0x1C); run.u1(0x15); run.u1(5)
  let br_hash_done = run.pos(); run.u1(0xA2); run.u2(0)
  // hash = (hash ^ (long)arr[i]) * FNV_PRIME
  run.u1(0x21) // lload_3
  run.u1(0x2A); run.u1(0x1C); run.u1(0x2E); run.u1(0x85) // (long)arr[i]
  run.u1(0x83) // lxor
  run.u1(0x14); run.u2(k_fnv_prime); run.u1(0x69) // lmul
  run.u1(0x42) // lstore_3
  run.u1(0x84); run.u1(2); run.u1(1)
  let br_hash_back = run.pos(); run.u1(0xA7); run.u2(hash_loop - br_hash_back)

  let hash_done = run.pos()
  run.patch_s2(br_hash_done + 1, hash_done - br_hash_done)

  // Run 8 out-of-bounds + ClassCast + athrow probes and mix into hash
  run.u1(0x03); run.u1(0x3D) // i = 0
  let pr_loop = run.pos()
  run.u1(0x1C); run.u1(0x10); run.u1(8)
  let br_pr_done = run.pos(); run.u1(0xA2); run.u2(0)
  run.u1(0x21) // lload_3
  run.u1(0x2A); run.u1(0x15); run.u1(5); run.u1(0x1C); run.u1(0x60) // arr, n + i (out of bounds!)
  run.u1(0xB8); run.u2(m_probe_ex); run.u1(0x85)
  run.u1(0x83); run.u1(0x14); run.u2(k_fnv_prime); run.u1(0x69)
  run.u1(0x42)
  run.u1(0x84); run.u1(2); run.u1(1)
  let br_pr_back = run.pos(); run.u1(0xA7); run.u2(pr_loop - br_pr_back)

  let pr_done = run.pos()
  run.patch_s2(br_pr_done + 1, pr_done - br_pr_done)

  // Mix ERR_ACC static field into final hash and lreturn
  run.u1(0x21)
  run.u1(0xB2); run.u2(f_err); run.u1(0x85)
  run.u1(0x83)
  run.u1(0x14); run.u2(k_fnv_prime); run.u1(0x69)
  run.u1(0xAD) // lreturn

  cb.add_method(ACC_PUBLIC | ACC_STATIC, "runAll", "()J", 8, 7, Some(run.data), [])
  cb.to_bytes()
}

pub fn emit_all_benchmark_classes() -> Array[Array[Int]] {
  [
    build_simple_class("java/lang/Object", None),
    build_simple_class("java/lang/Throwable", Some("java/lang/Object")),
    build_simple_class("java/lang/RuntimeException", Some("java/lang/Throwable")),
    build_simple_class("java/lang/ArithmeticException", Some("java/lang/RuntimeException")),
    build_simple_class("java/lang/NullPointerException", Some("java/lang/RuntimeException")),
    build_simple_class("java/lang/ArrayIndexOutOfBoundsException", Some("java/lang/RuntimeException")),
    build_simple_class("java/lang/ClassCastException", Some("java/lang/RuntimeException")),
    build_simple_class("bench/EvalException", Some("java/lang/RuntimeException")),
    build_expr_iface(),
    build_filter_iface(),
    build_const_expr(),
    build_bin_expr(),
    build_bin_sub("bench/AddExpr", 0x60),
    build_bin_sub("bench/MulExpr", 0x68),
    build_bin_sub("bench/DivExpr", 0x6C),
    build_mix_filter(),
    build_driver(),
  ]
}
