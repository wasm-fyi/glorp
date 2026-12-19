/// Cleanroom JVM Bytecode Interpreter executing on WasmGC with native
/// Wasm 3.0 exception unwinding (`suberror JvmThrow` + `try/catch`).

pub suberror JvmThrow {
  JvmThrow(JvmObj)
}

pub struct JvmVm {
  linker : JvmLinker
  mut instr_count : Int64
  mut virtual_calls : Int
  mut interface_calls : Int
  mut static_calls : Int
  mut special_calls : Int
  mut exceptions_thrown : Int
  mut exceptions_caught : Int
  mut objects_allocated : Int
  mut arrays_allocated : Int
  mut checkcasts : Int
  mut instanceofs : Int
}

pub fn JvmVm::new(linker : JvmLinker) -> JvmVm {
  {
    linker,
    instr_count: 0L,
    virtual_calls: 0,
    interface_calls: 0,
    static_calls: 0,
    special_calls: 0,
    exceptions_thrown: 0,
    exceptions_caught: 0,
    objects_allocated: 0,
    arrays_allocated: 0,
    checkcasts: 0,
    instanceofs: 0,
  }
}

fn read_s1(code : Array[Int], pc : Int) -> Int {
  let b = code[pc] & 0xFF
  if b >= 128 { b - 256 } else { b }
}

fn read_u2(code : Array[Int], pc : Int) -> Int {
  ((code[pc] & 0xFF) << 8) | (code[pc + 1] & 0xFF)
}

fn read_s2(code : Array[Int], pc : Int) -> Int {
  let u = read_u2(code, pc)
  if u >= 32768 { u - 65536 } else { u }
}

fn read_s4(code : Array[Int], pc : Int) -> Int {
  ((code[pc] & 0xFF) << 24) |
  ((code[pc + 1] & 0xFF) << 16) |
  ((code[pc + 2] & 0xFF) << 8) |
  (code[pc + 3] & 0xFF)
}

fn as_int(v : JvmValue) -> Int {
  match v {
    VInt(n) => n
    _ => 0
  }
}

fn as_long(v : JvmValue) -> Int64 {
  match v {
    VLong(n) => n
    _ => 0L
  }
}

fn as_ref(v : JvmValue) -> JvmObj? {
  match v {
    VRef(o) => o
    _ => None
  }
}

fn JvmVm::make_exception(self : JvmVm, name : String) -> JvmObj {
  self.objects_allocated = self.objects_allocated + 1
  let cls = self.linker.classes.get(name).unwrap()
  cls.new_instance()
}

pub fn JvmVm::ensure_clinit(self : JvmVm, cls : JvmClass) -> Unit raise JvmThrow {
  if cls.clinit_done {
    return
  }
  cls.clinit_done = true
  match cls.super_cls {
    Some(sup) => self.ensure_clinit(sup)
    None => ()
  }
  match cls.declared_methods.get("<clinit>:()V") {
    Some(m) => {
      let _ = self.exec_method(cls, m, [])
    }
    None => ()
  }
}

fn JvmVm::find_handler(
  self : JvmVm,
  cls : JvmClass,
  handlers : Array[ExHandler],
  throw_pc : Int,
  ex_obj : JvmObj,
) -> Int {
  let _ = self
  let ex_cls : JvmClass? = match ex_obj {
    ObjInstance(c, _) => Some(c)
    _ => None
  }
  for i = 0; i < handlers.length(); i = i + 1 {
    let h = handlers[i]
    if throw_pc >= h.start_pc && throw_pc < h.end_pc {
      if h.catch_type == 0 {
        return h.handler_pc
      }
      match cls.resolved_cp[h.catch_type] {
        RClass(catch_name) =>
          match ex_cls {
            Some(c) =>
              if c.is_assignable_to(catch_name) {
                return h.handler_pc
              }
            None => ()
          }
        _ => ()
      }
    }
  }
  -1
}

pub fn JvmVm::exec_method(
  self : JvmVm,
  cls : JvmClass,
  meth : JvmMethod,
  args : Array[JvmValue],
) -> JvmValue? raise JvmThrow {
  let code_attr = match meth.code {
    Some(ca) => ca
    None => return None
  }
  let code = code_attr.code
  let locals : Array[JvmValue] = Array::make(code_attr.max_locals + 2, VInt(0))
  for i = 0; i < args.length(); i = i + 1 {
    locals[i] = args[i]
  }
  let stack : Array[JvmValue] = Array::make(code_attr.max_stack + 4, VInt(0))
  let mut sp = 0
  let mut pc = 0

  while true {
    let cur_pc = pc
    let op = code[pc] & 0xFF
    pc = pc + 1
    self.instr_count = self.instr_count + 1L

    try {
      match op {
        0x00 => () // nop
        0x01 => { stack[sp] = VRef(None); sp = sp + 1 } // aconst_null
        0x02 => { stack[sp] = VInt(-1); sp = sp + 1 } // iconst_m1
        0x03 => { stack[sp] = VInt(0); sp = sp + 1 } // iconst_0
        0x04 => { stack[sp] = VInt(1); sp = sp + 1 } // iconst_1
        0x05 => { stack[sp] = VInt(2); sp = sp + 1 } // iconst_2
        0x06 => { stack[sp] = VInt(3); sp = sp + 1 } // iconst_3
        0x07 => { stack[sp] = VInt(4); sp = sp + 1 } // iconst_4
        0x08 => { stack[sp] = VInt(5); sp = sp + 1 } // iconst_5
        0x09 => { stack[sp] = VLong(0L); sp = sp + 1 } // lconst_0
        0x0A => { stack[sp] = VLong(1L); sp = sp + 1 } // lconst_1
        0x10 => {
          // bipush
          let v = read_s1(code, pc)
          pc = pc + 1
          stack[sp] = VInt(v)
          sp = sp + 1
        }
        0x11 => {
          // sipush
          let v = read_s2(code, pc)
          pc = pc + 2
          stack[sp] = VInt(v)
          sp = sp + 1
        }
        0x12 => {
          // ldc
          let idx = code[pc] & 0xFF
          pc = pc + 1
          match cls.resolved_cp[idx] {
            RInt(v) => { stack[sp] = VInt(v); sp = sp + 1 }
            RString(s) => { stack[sp] = VRef(Some(ObjString(s))); sp = sp + 1 }
            _ => { stack[sp] = VInt(0); sp = sp + 1 }
          }
        }
        0x13 => {
          // ldc_w
          let idx = read_u2(code, pc)
          pc = pc + 2
          match cls.resolved_cp[idx] {
            RInt(v) => { stack[sp] = VInt(v); sp = sp + 1 }
            RString(s) => { stack[sp] = VRef(Some(ObjString(s))); sp = sp + 1 }
            _ => { stack[sp] = VInt(0); sp = sp + 1 }
          }
        }
        0x14 => {
          // ldc2_w
          let idx = read_u2(code, pc)
          pc = pc + 2
          match cls.resolved_cp[idx] {
            RLong(v) => { stack[sp] = VLong(v); sp = sp + 1 }
            _ => { stack[sp] = VLong(0L); sp = sp + 1 }
          }
        }
        0x15 | 0x16 | 0x19 => {
          // iload / lload / aload
          let idx = code[pc] & 0xFF
          pc = pc + 1
          stack[sp] = locals[idx]
          sp = sp + 1
        }
        0x1A | 0x1E | 0x2A => { stack[sp] = locals[0]; sp = sp + 1 }
        0x1B | 0x1F | 0x2B => { stack[sp] = locals[1]; sp = sp + 1 }
        0x1C | 0x20 | 0x2C => { stack[sp] = locals[2]; sp = sp + 1 }
        0x1D | 0x21 | 0x2D => { stack[sp] = locals[3]; sp = sp + 1 }
        0x2E => {
          // iaload
          sp = sp - 1
          let idx = as_int(stack[sp])
          sp = sp - 1
          match as_ref(stack[sp]) {
            Some(ObjIntArray(arr)) =>
              if idx < 0 || idx >= arr.length() {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise JvmThrow(self.make_exception("java/lang/ArrayIndexOutOfBoundsException"))
              } else {
                stack[sp] = VInt(arr[idx])
                sp = sp + 1
              }
            _ => {
              self.exceptions_thrown = self.exceptions_thrown + 1
              raise JvmThrow(self.make_exception("java/lang/NullPointerException"))
            }
          }
        }
        0x32 => {
          // aaload
          sp = sp - 1
          let idx = as_int(stack[sp])
          sp = sp - 1
          match as_ref(stack[sp]) {
            Some(ObjRefArray(_, arr)) =>
              if idx < 0 || idx >= arr.length() {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise JvmThrow(self.make_exception("java/lang/ArrayIndexOutOfBoundsException"))
              } else {
                stack[sp] = VRef(arr[idx])
                sp = sp + 1
              }
            _ => {
              self.exceptions_thrown = self.exceptions_thrown + 1
              raise JvmThrow(self.make_exception("java/lang/NullPointerException"))
            }
          }
        }
        0x36 | 0x37 | 0x3A => {
          // istore / lstore / astore
          let idx = code[pc] & 0xFF
          pc = pc + 1
          sp = sp - 1
          locals[idx] = stack[sp]
        }
        0x3B | 0x3F | 0x4B => { sp = sp - 1; locals[0] = stack[sp] }
        0x3C | 0x40 | 0x4C => { sp = sp - 1; locals[1] = stack[sp] }
        0x3D | 0x41 | 0x4D => { sp = sp - 1; locals[2] = stack[sp] }
        0x3E | 0x42 | 0x4E => { sp = sp - 1; locals[3] = stack[sp] }
        0x4F => {
          // iastore
          sp = sp - 1
          let val = as_int(stack[sp])
          sp = sp - 1
          let idx = as_int(stack[sp])
          sp = sp - 1
          match as_ref(stack[sp]) {
            Some(ObjIntArray(arr)) =>
              if idx < 0 || idx >= arr.length() {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise JvmThrow(self.make_exception("java/lang/ArrayIndexOutOfBoundsException"))
              } else {
                arr[idx] = val
              }
            _ => {
              self.exceptions_thrown = self.exceptions_thrown + 1
              raise JvmThrow(self.make_exception("java/lang/NullPointerException"))
            }
          }
        }
        0x53 => {
          // aastore
          sp = sp - 1
          let val = as_ref(stack[sp])
          sp = sp - 1
          let idx = as_int(stack[sp])
          sp = sp - 1
          match as_ref(stack[sp]) {
            Some(ObjRefArray(_, arr)) =>
              if idx < 0 || idx >= arr.length() {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise JvmThrow(self.make_exception("java/lang/ArrayIndexOutOfBoundsException"))
              } else {
                arr[idx] = val
              }
            _ => {
              self.exceptions_thrown = self.exceptions_thrown + 1
              raise JvmThrow(self.make_exception("java/lang/NullPointerException"))
            }
          }
        }
        0x57 => sp = sp - 1 // pop
        0x58 => sp = sp - 2 // pop2
        0x59 => {
          // dup
          stack[sp] = stack[sp - 1]
          sp = sp + 1
        }
        0x5A => {
          // dup_x1
          let v1 = stack[sp - 1]
          let v2 = stack[sp - 2]
          stack[sp - 2] = v1
          stack[sp - 1] = v2
          stack[sp] = v1
          sp = sp + 1
        }
        0x5F => {
          // swap
          let tmp = stack[sp - 1]
          stack[sp - 1] = stack[sp - 2]
          stack[sp - 2] = tmp
        }
        // Int arithmetic
        0x60 => { sp = sp - 1; stack[sp - 1] = VInt(as_int(stack[sp - 1]) + as_int(stack[sp])) }
        0x61 => { sp = sp - 1; stack[sp - 1] = VLong(as_long(stack[sp - 1]) + as_long(stack[sp])) }
        0x64 => { sp = sp - 1; stack[sp - 1] = VInt(as_int(stack[sp - 1]) - as_int(stack[sp])) }
        0x65 => { sp = sp - 1; stack[sp - 1] = VLong(as_long(stack[sp - 1]) - as_long(stack[sp])) }
        0x68 => { sp = sp - 1; stack[sp - 1] = VInt(as_int(stack[sp - 1]) * as_int(stack[sp])) }
        0x69 => { sp = sp - 1; stack[sp - 1] = VLong(as_long(stack[sp - 1]) * as_long(stack[sp])) }
        0x6C => {
          // idiv
          sp = sp - 1
          let b = as_int(stack[sp])
          let a = as_int(stack[sp - 1])
          if b == 0 {
            self.exceptions_thrown = self.exceptions_thrown + 1
            raise JvmThrow(self.make_exception("java/lang/ArithmeticException"))
          }
          stack[sp - 1] = VInt(a / b)
        }
        0x6D => {
          // ldiv
          sp = sp - 1
          let b = as_long(stack[sp])
          let a = as_long(stack[sp - 1])
          if b == 0L {
            self.exceptions_thrown = self.exceptions_thrown + 1
            raise JvmThrow(self.make_exception("java/lang/ArithmeticException"))
          }
          stack[sp - 1] = VLong(a / b)
        }
        0x70 => {
          // irem
          sp = sp - 1
          let b = as_int(stack[sp])
          let a = as_int(stack[sp - 1])
          if b == 0 {
            self.exceptions_thrown = self.exceptions_thrown + 1
            raise JvmThrow(self.make_exception("java/lang/ArithmeticException"))
          }
          stack[sp - 1] = VInt(a % b)
        }
        0x71 => {
          // lrem
          sp = sp - 1
          let b = as_long(stack[sp])
          let a = as_long(stack[sp - 1])
          if b == 0L {
            self.exceptions_thrown = self.exceptions_thrown + 1
            raise JvmThrow(self.make_exception("java/lang/ArithmeticException"))
          }
          stack[sp - 1] = VLong(a % b)
        }
        0x74 => stack[sp - 1] = VInt(-as_int(stack[sp - 1]))
        0x75 => stack[sp - 1] = VLong(-as_long(stack[sp - 1]))
        0x78 => { sp = sp - 1; stack[sp - 1] = VInt(as_int(stack[sp - 1]) << (as_int(stack[sp]) & 31)) }
        0x79 => { sp = sp - 1; stack[sp - 1] = VLong(as_long(stack[sp - 1]) << (as_int(stack[sp]) & 63)) }
        0x7A => { sp = sp - 1; stack[sp - 1] = VInt(as_int(stack[sp - 1]) >> (as_int(stack[sp]) & 31)) }
        0x7B => { sp = sp - 1; stack[sp - 1] = VLong(as_long(stack[sp - 1]) >> (as_int(stack[sp]) & 63)) }
        0x7C => {
          sp = sp - 1
          let a = as_int(stack[sp - 1]).reinterpret_as_uint()
          let s = as_int(stack[sp]) & 31
          stack[sp - 1] = VInt((a >> s).reinterpret_as_int())
        }
        0x7D => {
          sp = sp - 1
          let a = as_long(stack[sp - 1]).reinterpret_as_uint64()
          let s = as_int(stack[sp]) & 63
          stack[sp - 1] = VLong((a >> s).reinterpret_as_int64())
        }
        0x7E => { sp = sp - 1; stack[sp - 1] = VInt(as_int(stack[sp - 1]) & as_int(stack[sp])) }
        0x7F => { sp = sp - 1; stack[sp - 1] = VLong(as_long(stack[sp - 1]) & as_long(stack[sp])) }
        0x80 => { sp = sp - 1; stack[sp - 1] = VInt(as_int(stack[sp - 1]) | as_int(stack[sp])) }
        0x81 => { sp = sp - 1; stack[sp - 1] = VLong(as_long(stack[sp - 1]) | as_long(stack[sp])) }
        0x82 => { sp = sp - 1; stack[sp - 1] = VInt(as_int(stack[sp - 1]) ^ as_int(stack[sp])) }
        0x83 => { sp = sp - 1; stack[sp - 1] = VLong(as_long(stack[sp - 1]) ^ as_long(stack[sp])) }
        0x84 => {
          // iinc
          let idx = code[pc] & 0xFF
          let delta = read_s1(code, pc + 1)
          pc = pc + 2
          locals[idx] = VInt(as_int(locals[idx]) + delta)
        }
        0x85 => stack[sp - 1] = VLong(as_int(stack[sp - 1]).to_int64()) // i2l
        0x88 => stack[sp - 1] = VInt(as_long(stack[sp - 1]).to_int()) // l2i
        0x94 => {
          // lcmp
          sp = sp - 1
          let b = as_long(stack[sp])
          let a = as_long(stack[sp - 1])
          let r = if a > b { 1 } else if a < b { -1 } else { 0 }
          stack[sp - 1] = VInt(r)
        }
        // Single-value conditional branches
        0x99 | 0x9A | 0x9B | 0x9C | 0x9D | 0x9E => {
          let off = read_s2(code, pc)
          pc = pc + 2
          sp = sp - 1
          let v = as_int(stack[sp])
          let take = match op {
            0x99 => v == 0
            0x9A => v != 0
            0x9B => v < 0
            0x9C => v >= 0
            0x9D => v > 0
            _ => v <= 0
          }
          if take { pc = cur_pc + off }
        }
        // Two-value conditional branches
        0x9F | 0xA0 | 0xA1 | 0xA2 | 0xA3 | 0xA4 => {
          let off = read_s2(code, pc)
          pc = pc + 2
          sp = sp - 1
          let b = as_int(stack[sp])
          sp = sp - 1
          let a = as_int(stack[sp])
          let take = match op {
            0x9F => a == b
            0xA0 => a != b
            0xA1 => a < b
            0xA2 => a >= b
            0xA3 => a > b
            _ => a <= b
          }
          if take { pc = cur_pc + off }
        }
        0xA7 => {
          // goto
          let off = read_s2(code, pc)
          pc = cur_pc + off
        }
        0xAA => {
          // tableswitch
          let pad = (4 - (pc & 3)) & 3
          pc = pc + pad
          let def_off = read_s4(code, pc)
          let low = read_s4(code, pc + 4)
          let high = read_s4(code, pc + 8)
          pc = pc + 12
          sp = sp - 1
          let key = as_int(stack[sp])
          if key >= low && key <= high {
            let off = read_s4(code, pc + (key - low) * 4)
            pc = cur_pc + off
          } else {
            pc = cur_pc + def_off
          }
        }
        0xAB => {
          // lookupswitch
          let pad = (4 - (pc & 3)) & 3
          pc = pc + pad
          let def_off = read_s4(code, pc)
          let npairs = read_s4(code, pc + 4)
          pc = pc + 8
          sp = sp - 1
          let key = as_int(stack[sp])
          let mut target = cur_pc + def_off
          for pi = 0; pi < npairs; pi = pi + 1 {
            let mkey = read_s4(code, pc + pi * 8)
            if mkey == key {
              target = cur_pc + read_s4(code, pc + pi * 8 + 4)
              break
            }
          }
          pc = target
        }
        0xAC | 0xAD | 0xB0 => {
          // ireturn / lreturn / areturn
          return Some(stack[sp - 1])
        }
        0xB1 => return None // return
        0xB2 => {
          // getstatic
          let idx = read_u2(code, pc)
          pc = pc + 2
          match cls.resolved_cp[idx] {
            RStaticField(owner, _, slot) => {
              let ocls = self.linker.classes.get(owner).unwrap()
              self.ensure_clinit(ocls)
              stack[sp] = ocls.static_fields[slot]
              sp = sp + 1
            }
            _ => ()
          }
        }
        0xB3 => {
          // putstatic
          let idx = read_u2(code, pc)
          pc = pc + 2
          sp = sp - 1
          let v = stack[sp]
          match cls.resolved_cp[idx] {
            RStaticField(owner, _, slot) => {
              let ocls = self.linker.classes.get(owner).unwrap()
              self.ensure_clinit(ocls)
              ocls.static_fields[slot] = v
            }
            _ => ()
          }
        }
        0xB4 => {
          // getfield
          let idx = read_u2(code, pc)
          pc = pc + 2
          sp = sp - 1
          match (as_ref(stack[sp]), cls.resolved_cp[idx]) {
            (Some(ObjInstance(_, fields)), RField(_, _, slot)) => {
              stack[sp] = fields[slot]
              sp = sp + 1
            }
            _ => {
              self.exceptions_thrown = self.exceptions_thrown + 1
              raise JvmThrow(self.make_exception("java/lang/NullPointerException"))
            }
          }
        }
        0xB5 => {
          // putfield
          let idx = read_u2(code, pc)
          pc = pc + 2
          sp = sp - 1
          let val = stack[sp]
          sp = sp - 1
          match (as_ref(stack[sp]), cls.resolved_cp[idx]) {
            (Some(ObjInstance(_, fields)), RField(_, _, slot)) =>
              fields[slot] = val
            _ => {
              self.exceptions_thrown = self.exceptions_thrown + 1
              raise JvmThrow(self.make_exception("java/lang/NullPointerException"))
            }
          }
        }
        0xB6 => {
          // invokevirtual (vtable O(1) dispatch!)
          let idx = read_u2(code, pc)
          pc = pc + 2
          self.virtual_calls = self.virtual_calls + 1
          match cls.resolved_cp[idx] {
            RMethod(owner, mkey, vslot) => {
              let decl_cls = self.linker.classes.get(owner).unwrap()
              let decl_m = if vslot >= 0 {
                decl_cls.vtable[vslot]
              } else {
                find_method_in_hierarchy(decl_cls, mkey).unwrap()
              }
              let nargs = decl_m.arg_count + 1
              let call_args : Array[JvmValue] = Array::make(nargs, VInt(0))
              for ai = nargs - 1; ai >= 0; ai = ai - 1 {
                sp = sp - 1
                call_args[ai] = stack[sp]
              }
              match as_ref(call_args[0]) {
                Some(ObjInstance(recv_cls, _)) => {
                  let target_m = if vslot >= 0 {
                    recv_cls.vtable[vslot]
                  } else {
                    find_method_in_hierarchy(recv_cls, mkey).unwrap()
                  }
                  let target_cls = self.linker.classes.get(target_m.owner_name).unwrap()
                  match self.exec_method(target_cls, target_m, call_args) {
                    Some(rv) => { stack[sp] = rv; sp = sp + 1 }
                    None => ()
                  }
                }
                _ => {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise JvmThrow(self.make_exception("java/lang/NullPointerException"))
                }
              }
            }
            _ => ()
          }
        }
        0xB7 => {
          // invokespecial
          let idx = read_u2(code, pc)
          pc = pc + 2
          self.special_calls = self.special_calls + 1
          match cls.resolved_cp[idx] {
            RMethod(owner, mkey, _) => {
              let target_cls = self.linker.classes.get(owner).unwrap()
              let target_m = find_method_in_hierarchy(target_cls, mkey).unwrap()
              let nargs = target_m.arg_count + 1
              let call_args : Array[JvmValue] = Array::make(nargs, VInt(0))
              for ai = nargs - 1; ai >= 0; ai = ai - 1 {
                sp = sp - 1
                call_args[ai] = stack[sp]
              }
              let owner_cls = self.linker.classes.get(target_m.owner_name).unwrap()
              match self.exec_method(owner_cls, target_m, call_args) {
                Some(rv) => { stack[sp] = rv; sp = sp + 1 }
                None => ()
              }
            }
            _ => ()
          }
        }
        0xB8 => {
          // invokestatic
          let idx = read_u2(code, pc)
          pc = pc + 2
          self.static_calls = self.static_calls + 1
          match cls.resolved_cp[idx] {
            RMethod(owner, mkey, _) => {
              let target_cls = self.linker.classes.get(owner).unwrap()
              self.ensure_clinit(target_cls)
              let target_m = target_cls.declared_methods.get(mkey).unwrap()
              let nargs = target_m.arg_count
              let call_args : Array[JvmValue] = Array::make(nargs, VInt(0))
              for ai = nargs - 1; ai >= 0; ai = ai - 1 {
                sp = sp - 1
                call_args[ai] = stack[sp]
              }
              match self.exec_method(target_cls, target_m, call_args) {
                Some(rv) => { stack[sp] = rv; sp = sp + 1 }
                None => ()
              }
            }
            _ => ()
          }
        }
        0xB9 => {
          // invokeinterface (itable dispatch!)
          let idx = read_u2(code, pc)
          let _count = code[pc + 2] & 0xFF
          let _zero = code[pc + 3] & 0xFF
          pc = pc + 4
          self.interface_calls = self.interface_calls + 1
          match cls.resolved_cp[idx] {
            RInterfaceMethod(iface_name, mkey, islot) => {
              let iface_cls = self.linker.classes.get(iface_name).unwrap()
              let iface_m = iface_cls.declared_methods.get(mkey).unwrap()
              let nargs = iface_m.arg_count + 1
              let call_args : Array[JvmValue] = Array::make(nargs, VInt(0))
              for ai = nargs - 1; ai >= 0; ai = ai - 1 {
                sp = sp - 1
                call_args[ai] = stack[sp]
              }
              match as_ref(call_args[0]) {
                Some(ObjInstance(recv_cls, _)) => {
                  let itab = recv_cls.itable.get(iface_name).unwrap()
                  let impl_m = itab[islot]
                  let owner_cls = self.linker.classes.get(impl_m.owner_name).unwrap()
                  match self.exec_method(owner_cls, impl_m, call_args) {
                    Some(rv) => { stack[sp] = rv; sp = sp + 1 }
                    None => ()
                  }
                }
                _ => {
                  self.exceptions_thrown = self.exceptions_thrown + 1
                  raise JvmThrow(self.make_exception("java/lang/NullPointerException"))
                }
              }
            }
            _ => ()
          }
        }
        0xBB => {
          // new
          let idx = read_u2(code, pc)
          pc = pc + 2
          match cls.resolved_cp[idx] {
            RClass(tname) => {
              let tcls = self.linker.classes.get(tname).unwrap()
              self.ensure_clinit(tcls)
              self.objects_allocated = self.objects_allocated + 1
              stack[sp] = VRef(Some(tcls.new_instance()))
              sp = sp + 1
            }
            _ => ()
          }
        }
        0xBC => {
          // newarray (int[])
          let _atype = code[pc] & 0xFF
          pc = pc + 1
          sp = sp - 1
          let len = as_int(stack[sp])
          self.arrays_allocated = self.arrays_allocated + 1
          stack[sp] = VRef(Some(ObjIntArray(Array::make(len, 0))))
          sp = sp + 1
        }
        0xBD => {
          // anewarray
          let idx = read_u2(code, pc)
          pc = pc + 2
          sp = sp - 1
          let len = as_int(stack[sp])
          let ename = match cls.resolved_cp[idx] {
            RClass(n) => n
            _ => "java/lang/Object"
          }
          self.arrays_allocated = self.arrays_allocated + 1
          stack[sp] = VRef(Some(ObjRefArray(ename, Array::make(len, None))))
          sp = sp + 1
        }
        0xBE => {
          // arraylength
          sp = sp - 1
          match as_ref(stack[sp]) {
            Some(ObjIntArray(a)) => { stack[sp] = VInt(a.length()); sp = sp + 1 }
            Some(ObjRefArray(_, a)) => { stack[sp] = VInt(a.length()); sp = sp + 1 }
            _ => {
              self.exceptions_thrown = self.exceptions_thrown + 1
              raise JvmThrow(self.make_exception("java/lang/NullPointerException"))
            }
          }
        }
        0xBF => {
          // athrow
          sp = sp - 1
          self.exceptions_thrown = self.exceptions_thrown + 1
          match as_ref(stack[sp]) {
            Some(ex_obj) => raise JvmThrow(ex_obj)
            None => raise JvmThrow(self.make_exception("java/lang/NullPointerException"))
          }
        }
        0xC0 => {
          // checkcast
          let idx = read_u2(code, pc)
          pc = pc + 2
          self.checkcasts = self.checkcasts + 1
          match (as_ref(stack[sp - 1]), cls.resolved_cp[idx]) {
            (None, _) => ()
            (Some(ObjInstance(c, _)), RClass(target)) =>
              if !c.is_assignable_to(target) {
                self.exceptions_thrown = self.exceptions_thrown + 1
                raise JvmThrow(self.make_exception("java/lang/ClassCastException"))
              }
            _ => ()
          }
        }
        0xC1 => {
          // instanceof
          let idx = read_u2(code, pc)
          pc = pc + 2
          self.instanceofs = self.instanceofs + 1
          sp = sp - 1
          let ok = match (as_ref(stack[sp]), cls.resolved_cp[idx]) {
            (Some(ObjInstance(c, _)), RClass(target)) => c.is_assignable_to(target)
            _ => false
          }
          stack[sp] = VInt(if ok { 1 } else { 0 })
          sp = sp + 1
        }
        0xC6 => {
          // ifnull
          let off = read_s2(code, pc)
          pc = pc + 2
          sp = sp - 1
          match as_ref(stack[sp]) {
            None => pc = cur_pc + off
            Some(_) => ()
          }
        }
        0xC7 => {
          // ifnonnull
          let off = read_s2(code, pc)
          pc = pc + 2
          sp = sp - 1
          match as_ref(stack[sp]) {
            Some(_) => pc = cur_pc + off
            None => ()
          }
        }
        _ => abort("unsupported JVM opcode")
      }
    } catch {
      JvmThrow(ex_obj) => {
        let hpc = self.find_handler(cls, code_attr.handlers, cur_pc, ex_obj)
        if hpc >= 0 {
          self.exceptions_caught = self.exceptions_caught + 1
          sp = 0
          stack[0] = VRef(Some(ex_obj))
          sp = 1
          pc = hpc
        } else {
          // Propagate exception up the call stack via native Wasm 3.0 exception!
          raise JvmThrow(ex_obj)
        }
      }
    }
  }
  None
}
