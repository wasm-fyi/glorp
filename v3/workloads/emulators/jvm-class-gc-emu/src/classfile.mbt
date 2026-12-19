/// JVM .class binary format parser (JVMS §4)

pub enum CpEntry {
  CpEmpty
  CpUtf8(String)
  CpInt(Int)
  CpLong(Int64)
  CpClass(Int) // name_index
  CpString(Int) // string_index
  CpFieldref(Int, Int) // class_index, name_and_type_index
  CpMethodref(Int, Int)
  CpInterfaceMethodref(Int, Int)
  CpNameAndType(Int, Int) // name_index, descriptor_index
}

pub struct ExHandler {
  start_pc : Int
  end_pc : Int
  handler_pc : Int
  catch_type : Int // constant pool Class index, 0 = catch-all (finally)
}

pub struct CodeAttr {
  max_stack : Int
  max_locals : Int
  code : Array[Int] // byte values 0..255
  handlers : Array[ExHandler]
}

pub struct FieldInfo {
  access_flags : Int
  name : String
  descriptor : String
}

pub struct MethodInfo {
  access_flags : Int
  name : String
  descriptor : String
  code : CodeAttr?
}

pub struct ClassFile {
  minor_version : Int
  major_version : Int
  cp : Array[CpEntry]
  access_flags : Int
  this_class : String
  super_class : String?
  interfaces : Array[String]
  fields : Array[FieldInfo]
  methods : Array[MethodInfo]
}

pub const ACC_PUBLIC : Int = 0x0001
pub const ACC_STATIC : Int = 0x0008
pub const ACC_INTERFACE : Int = 0x0200
pub const ACC_ABSTRACT : Int = 0x0400

priv struct ClassReader {
  data : Array[Int]
  mut pos : Int
}

fn ClassReader::new(data : Array[Int]) -> ClassReader {
  { data, pos: 0 }
}

fn ClassReader::u1(self : ClassReader) -> Int {
  let v = self.data[self.pos] & 0xFF
  self.pos = self.pos + 1
  v
}

fn ClassReader::u2(self : ClassReader) -> Int {
  let hi = self.u1()
  let lo = self.u1()
  (hi << 8) | lo
}

fn ClassReader::u4(self : ClassReader) -> Int {
  let b0 = self.u1()
  let b1 = self.u1()
  let b2 = self.u1()
  let b3 = self.u1()
  (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
}

fn ClassReader::u8(self : ClassReader) -> Int64 {
  let hi = self.u4().to_int64() & 0xFFFFFFFFL
  let lo = self.u4().to_int64() & 0xFFFFFFFFL
  (hi << 32) | lo
}

fn ClassReader::utf8(self : ClassReader, len : Int) -> String {
  let buf = StringBuilder()
  for _i = 0; _i < len; _i = _i + 1 {
    let b = self.u1()
    buf.write_char(b.unsafe_to_char())
  }
  buf.to_string()
}

fn ClassReader::skip(self : ClassReader, n : Int) -> Unit {
  self.pos = self.pos + n
}

fn cp_utf8(cp : Array[CpEntry], idx : Int) -> String {
  match cp[idx] {
    CpUtf8(s) => s
    _ => ""
  }
}

fn cp_class_name(cp : Array[CpEntry], idx : Int) -> String {
  match cp[idx] {
    CpClass(ni) => cp_utf8(cp, ni)
    _ => ""
  }
}

pub fn parse_classfile(bytes : Array[Int]) -> ClassFile {
  let r = ClassReader::new(bytes)
  let magic = r.u4()
  if magic != 0xCAFEBABE {
    abort("invalid classfile magic")
  }
  let minor_version = r.u2()
  let major_version = r.u2()
  let cp_count = r.u2()
  let cp : Array[CpEntry] = Array::make(cp_count, CpEmpty)
  let mut i = 1
  while i < cp_count {
    let tag = r.u1()
    match tag {
      1 => {
        let len = r.u2()
        cp[i] = CpUtf8(r.utf8(len))
      }
      3 => cp[i] = CpInt(r.u4())
      5 => {
        cp[i] = CpLong(r.u8())
        i = i + 1 // Long occupies two CP slots
      }
      7 => cp[i] = CpClass(r.u2())
      8 => cp[i] = CpString(r.u2())
      9 => {
        let c = r.u2()
        let nt = r.u2()
        cp[i] = CpFieldref(c, nt)
      }
      10 => {
        let c = r.u2()
        let nt = r.u2()
        cp[i] = CpMethodref(c, nt)
      }
      11 => {
        let c = r.u2()
        let nt = r.u2()
        cp[i] = CpInterfaceMethodref(c, nt)
      }
      12 => {
        let n = r.u2()
        let d = r.u2()
        cp[i] = CpNameAndType(n, d)
      }
      _ => abort("unsupported constant pool tag")
    }
    i = i + 1
  }

  let access_flags = r.u2()
  let this_idx = r.u2()
  let super_idx = r.u2()
  let this_class = cp_class_name(cp, this_idx)
  let super_class : String? = if super_idx == 0 {
    None
  } else {
    Some(cp_class_name(cp, super_idx))
  }

  let iface_count = r.u2()
  let interfaces : Array[String] = []
  for _k = 0; _k < iface_count; _k = _k + 1 {
    interfaces.push(cp_class_name(cp, r.u2()))
  }

  let field_count = r.u2()
  let fields : Array[FieldInfo] = []
  for _k = 0; _k < field_count; _k = _k + 1 {
    let af = r.u2()
    let name = cp_utf8(cp, r.u2())
    let desc = cp_utf8(cp, r.u2())
    let ac = r.u2()
    for _a = 0; _a < ac; _a = _a + 1 {
      let _an = r.u2()
      let alen = r.u4()
      r.skip(alen)
    }
    fields.push({ access_flags: af, name, descriptor: desc })
  }

  let method_count = r.u2()
  let methods : Array[MethodInfo] = []
  for _k = 0; _k < method_count; _k = _k + 1 {
    let af = r.u2()
    let name = cp_utf8(cp, r.u2())
    let desc = cp_utf8(cp, r.u2())
    let ac = r.u2()
    let mut code_attr : CodeAttr? = None
    for _a = 0; _a < ac; _a = _a + 1 {
      let attr_name = cp_utf8(cp, r.u2())
      let attr_len = r.u4()
      if attr_name == "Code" {
        let max_stack = r.u2()
        let max_locals = r.u2()
        let code_len = r.u4()
        let code : Array[Int] = Array::make(code_len, 0)
        for ci = 0; ci < code_len; ci = ci + 1 {
          code[ci] = r.u1()
        }
        let ex_len = r.u2()
        let handlers : Array[ExHandler] = []
        for _ei = 0; _ei < ex_len; _ei = _ei + 1 {
          let spc = r.u2()
          let epc = r.u2()
          let hpc = r.u2()
          let ctype = r.u2()
          handlers.push({
            start_pc: spc,
            end_pc: epc,
            handler_pc: hpc,
            catch_type: ctype,
          })
        }
        let sub_ac = r.u2()
        for _sa = 0; _sa < sub_ac; _sa = _sa + 1 {
          let _san = r.u2()
          let salen = r.u4()
          r.skip(salen)
        }
        code_attr = Some({ max_stack, max_locals, code, handlers })
      } else {
        r.skip(attr_len)
      }
    }
    methods.push({ access_flags: af, name, descriptor: desc, code: code_attr })
  }

  // Class attributes
  let cls_ac = r.u2()
  for _a = 0; _a < cls_ac; _a = _a + 1 {
    let _an = r.u2()
    let alen = r.u4()
    r.skip(alen)
  }

  {
    minor_version,
    major_version,
    cp,
    access_flags,
    this_class,
    super_class,
    interfaces,
    fields,
    methods,
  }
}
