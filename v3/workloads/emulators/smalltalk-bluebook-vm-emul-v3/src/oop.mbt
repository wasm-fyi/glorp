/// WasmGC Smalltalk-80 OOP representations, lexical environments, block closures,
/// and class descriptors with inheritance and method dictionaries.

pub struct LexicalEnv {
  slots : Array[StOop]
  parent : LexicalEnv?
}

pub fn LexicalEnv::new(num_slots : Int, parent : LexicalEnv?) -> LexicalEnv {
  { slots: Array::make(num_slots, StNil), parent }
}

pub fn LexicalEnv::get(self : LexicalEnv, depth : Int, idx : Int) -> StOop {
  let mut cur = self
  let mut d = depth
  while d > 0 {
    match cur.parent {
      Some(p) => {
        cur = p
        d = d - 1
      }
      None => abort("lexical depth out of bounds")
    }
  }
  cur.slots[idx]
}

pub fn LexicalEnv::set(
  self : LexicalEnv,
  depth : Int,
  idx : Int,
  val : StOop,
) -> Unit {
  let mut cur = self
  let mut d = depth
  while d > 0 {
    match cur.parent {
      Some(p) => {
        cur = p
        d = d - 1
      }
      None => abort("lexical depth out of bounds")
    }
  }
  cur.slots[idx] = val
}

pub struct BlockContext {
  home_id : Int
  home_receiver : StOop
  home_class : StClass
  method_ref : CompiledMethod
  captured_env : LexicalEnv
  start_pc : Int
  argc : Int
  num_locals : Int
}

pub enum StOop {
  SmallInt(Int64)
  StBool(Bool)
  StNil
  StObj(StClass, Array[StOop])
  StArray(Array[StOop])
  StString(String)
  StBlock(BlockContext)
}

pub struct StClass {
  id : Int
  name : String
  super_class : StClass?
  inst_var_names : Array[String]
  inst_var_count : Int
  methods : Map[String, CompiledMethod]
}

pub fn StClass::new(
  id : Int,
  name : String,
  super_class : StClass?,
  own_inst_vars : Array[String],
) -> StClass {
  let all_vars : Array[String] = []
  match super_class {
    Some(sup) => {
      for i = 0; i < sup.inst_var_names.length(); i = i + 1 {
        all_vars.push(sup.inst_var_names[i])
      }
    }
    None => ()
  }
  for i = 0; i < own_inst_vars.length(); i = i + 1 {
    all_vars.push(own_inst_vars[i])
  }
  {
    id,
    name,
    super_class,
    inst_var_names: all_vars,
    inst_var_count: all_vars.length(),
    methods: Map([]),
  }
}

pub fn StClass::add_method(
  self : StClass,
  selector : String,
  meth : CompiledMethod,
) -> Unit {
  self.methods.set(selector, meth)
}

pub fn StClass::inst_var_index(self : StClass, name : String) -> Int {
  for i = 0; i < self.inst_var_names.length(); i = i + 1 {
    if self.inst_var_names[i] == name {
      return i
    }
  }
  abort("unknown instance variable: " + name + " on " + self.name)
}

pub fn StClass::new_instance(self : StClass) -> StOop {
  StObj(self, Array::make(self.inst_var_count, StNil))
}

/// Walk the superclass chain to locate a compiled method and its defining class.
pub fn StClass::lookup_method(
  self : StClass,
  selector : String,
) -> (CompiledMethod, StClass)? {
  let mut cur : StClass? = Some(self)
  while true {
    match cur {
      Some(cls) => {
        match cls.methods.get(selector) {
          Some(m) => return Some((m, cls))
          None => cur = cls.super_class
        }
      }
      None => return None
    }
  }
  None
}

/// Super-send lookup starting from the superclass of the defining class.
pub fn StClass::lookup_super(
  self : StClass,
  selector : String,
) -> (CompiledMethod, StClass)? {
  match self.super_class {
    Some(sup) => sup.lookup_method(selector)
    None => None
  }
}
