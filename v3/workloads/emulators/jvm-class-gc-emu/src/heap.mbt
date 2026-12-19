/// WasmGC-native JVM object heap, runtime class descriptors, vtables, and itables

pub enum JvmValue {
  VInt(Int)
  VLong(Int64)
  VRef(JvmObj?)
}

pub enum JvmObj {
  ObjInstance(JvmClass, Array[JvmValue])
  ObjIntArray(Array[Int])
  ObjRefArray(String, Array[JvmObj?])
  ObjString(String)
}

pub struct JvmMethod {
  owner_name : String
  name : String
  descriptor : String
  key : String // "name:descriptor"
  access_flags : Int
  arg_count : Int // excluding `this` for instance methods
  has_return : Bool
  code : CodeAttr?
}

pub enum ResolvedCp {
  REmpty
  RInt(Int)
  RLong(Int64)
  RString(String)
  RClass(String)
  RField(String, String, Int) // owner, name, slot_offset (-1 if unresolved)
  RStaticField(String, String, Int) // owner, name, static_slot
  RMethod(String, String, Int) // owner, key, vtable_slot (-1 for static/special)
  RInterfaceMethod(String, String, Int) // iface_name, key, itable_slot
}

pub struct JvmClass {
  name : String
  access_flags : Int
  super_cls : JvmClass?
  interfaces : Array[JvmClass]
  declared_methods : Map[String, JvmMethod]
  vtable : Array[JvmMethod]
  vtable_index : Map[String, Int]
  // Interface dispatch table: iface_name -> array of concrete JvmMethod indexed by iface slot
  itable : Map[String, Array[JvmMethod]]
  iface_method_slots : Map[String, Int]
  field_offsets : Map[String, Int]
  instance_field_count : Int
  static_offsets : Map[String, Int]
  static_fields : Array[JvmValue]
  resolved_cp : Array[ResolvedCp]
  mut clinit_done : Bool
}

pub fn method_key(name : String, desc : String) -> String {
  name + ":" + desc
}

/// Count JVM method parameter slots from descriptor e.g. "(ILbench/Expr;)I"
pub fn count_descriptor_args(desc : String) -> (Int, Bool) {
  let len = desc.length()
  let mut i = 1 // skip '('
  let mut args = 0
  while i < len {
    let ch = desc[i].to_int()
    if ch == 41 { // ')'
      i = i + 1
      break
    }
    if ch == 76 { // 'L'
      args = args + 1
      while i < len && desc[i].to_int() != 59 { // ';'
        i = i + 1
      }
      i = i + 1
    } else if ch == 91 { // '['
      while i < len && desc[i].to_int() == 91 {
        i = i + 1
      }
      if i < len && desc[i].to_int() == 76 {
        while i < len && desc[i].to_int() != 59 {
          i = i + 1
        }
      }
      args = args + 1
      i = i + 1
    } else {
      args = args + 1
      i = i + 1
    }
  }
  let has_ret = i < len && desc[i].to_int() != 86 // 'V'
  (args, has_ret)
}

pub fn JvmClass::is_interface(self : JvmClass) -> Bool {
  (self.access_flags & ACC_INTERFACE) != 0
}

/// Subtype check across class inheritance chain and all implemented interfaces
pub fn JvmClass::is_assignable_to(self : JvmClass, target : String) -> Bool {
  if self.name == target {
    return true
  }
  for i = 0; i < self.interfaces.length(); i = i + 1 {
    if self.interfaces[i].is_assignable_to(target) {
      return true
    }
  }
  match self.super_cls {
    Some(sup) => sup.is_assignable_to(target)
    None => false
  }
}

pub fn JvmClass::new_instance(self : JvmClass) -> JvmObj {
  let fields : Array[JvmValue] = Array::make(self.instance_field_count, VInt(0))
  ObjInstance(self, fields)
}

pub fn default_val_for_desc(desc : String) -> JvmValue {
  if desc.length() == 0 {
    return VInt(0)
  }
  let c = desc[0].to_int()
  if c == 74 { // 'J'
    VLong(0L)
  } else if c == 76 || c == 91 { // 'L' or '['
    VRef(None)
  } else {
    VInt(0)
  }
}
