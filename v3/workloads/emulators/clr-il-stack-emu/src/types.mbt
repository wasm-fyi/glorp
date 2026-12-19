/// CLR Type System, Generic Instantiation Engine, and WasmGC Boxed/Unboxed Values

pub enum ClrType {
  TVoid
  TInt32
  TInt64
  TBool
  TObject
  TClass(String, Array[ClrType])
  TValueType(String, Array[ClrType])
  TArray(ClrType)
  TGenericParam(Int) // !0, !1 (type generic parameter)
  TMethodGenericParam(Int) // !!0, !!1 (method generic parameter)
}

pub struct ClrFieldDef {
  name : String
  field_type : ClrType
  is_static : Bool
}

pub struct ClrMethodDef {
  name : String
  generic_param_count : Int
  is_static : Bool
  is_virtual : Bool
  is_abstract : Bool
  param_types : Array[ClrType] // excluding `this`
  return_type : ClrType
  local_types : Array[ClrType]
  max_stack : Int
  code : Array[IlOp]
  eh_clauses : Array[EhClause]
}

pub struct ClrTypeDef {
  name : String
  is_value_type : Bool
  is_ref_struct : Bool
  is_interface : Bool
  generic_param_count : Int
  base_type : ClrType?
  interfaces : Array[ClrType]
  fields : Array[ClrFieldDef]
  methods : Array[ClrMethodDef]
}

pub struct InstantiatedField {
  name : String
  concrete_type : ClrType
  slot : Int
}

pub struct InstantiatedMethod {
  key : String
  sig_key : String // "name(p1,p2)<margs>" for virtual/interface slot matching
  owner_type : ClrType
  def : ClrMethodDef
  class_args : Array[ClrType]
  method_args : Array[ClrType]
  concrete_params : Array[ClrType]
  concrete_ret : ClrType
  concrete_locals : Array[ClrType]
  concrete_code : Array[IlOp]
  concrete_eh : Array[EhClause]
  mut vtable_slot : Int
  mut verified : Bool
}

pub struct InstantiatedType {
  key : String
  ty : ClrType
  def : ClrTypeDef
  type_args : Array[ClrType]
  base_inst : InstantiatedType?
  iface_insts : Array[InstantiatedType]
  instance_fields : Array[InstantiatedField]
  field_slot_map : Map[String, Int]
  static_fields : Array[ClrVal]
  static_field_types : Array[ClrType]
  static_slot_map : Map[String, Int]
  methods_by_name : Map[String, InstantiatedMethod]
  vtable : Array[InstantiatedMethod]
  vtable_slot_by_sig : Map[String, Int]
  itables : Map[String, Array[InstantiatedMethod]]
}

pub enum ClrVal {
  VInt32(Int)
  VInt64(Int64)
  VBool(Bool)
  VRef(ClrObj?)
  VStruct(InstantiatedType, Array[ClrVal])
}

pub enum ClrObj {
  ObjInstance(InstantiatedType, Array[ClrVal])
  ObjBoxed(InstantiatedType, ClrVal)
  ObjInt32Array(Array[Int])
  ObjInt64Array(Array[Int64])
  ObjValArray(ClrType, Array[ClrVal])
}

pub fn type_key(ty : ClrType) -> String {
  match ty {
    TVoid => "void"
    TInt32 => "i32"
    TInt64 => "i64"
    TBool => "bool"
    TObject => "System.Object"
    TGenericParam(i) => "!" + i.to_string()
    TMethodGenericParam(i) => "!!" + i.to_string()
    TArray(elem) => type_key(elem) + "[]"
    TClass(name, args) => format_generic_name(name, args)
    TValueType(name, args) => format_generic_name(name, args)
  }
}

fn format_generic_name(name : String, args : Array[ClrType]) -> String {
  if args.length() == 0 {
    return name
  }
  let mut s = name + "<"
  for i = 0; i < args.length(); i = i + 1 {
    if i > 0 {
      s = s + ","
    }
    s = s + type_key(args[i])
  }
  s + ">"
}

pub fn substitute_type(
  ty : ClrType,
  cargs : Array[ClrType],
  margs : Array[ClrType],
) -> ClrType {
  match ty {
    TGenericParam(i) =>
      if i >= 0 && i < cargs.length() { cargs[i] } else { ty }
    TMethodGenericParam(i) =>
      if i >= 0 && i < margs.length() { margs[i] } else { ty }
    TArray(elem) => TArray(substitute_type(elem, cargs, margs))
    TClass(name, args) => {
      let out : Array[ClrType] = []
      for i = 0; i < args.length(); i = i + 1 {
        out.push(substitute_type(args[i], cargs, margs))
      }
      TClass(name, out)
    }
    TValueType(name, args) => {
      let out : Array[ClrType] = []
      for i = 0; i < args.length(); i = i + 1 {
        out.push(substitute_type(args[i], cargs, margs))
      }
      TValueType(name, out)
    }
    _ => ty
  }
}

pub fn default_val_for_type(meta : ClrMetadata, ty : ClrType) -> ClrVal {
  match ty {
    TInt32 => VInt32(0)
    TInt64 => VInt64(0L)
    TBool => VBool(false)
    TValueType(_, _) => {
      let inst = meta.instantiate_type(ty)
      let fields : Array[ClrVal] = []
      for i = 0; i < inst.instance_fields.length(); i = i + 1 {
        fields.push(default_val_for_type(meta, inst.instance_fields[i].concrete_type))
      }
      VStruct(inst, fields)
    }
    _ => VRef(None)
  }
}

pub struct ClrMetadata {
  type_defs : Map[String, ClrTypeDef]
  inst_types : Map[String, InstantiatedType]
  inst_methods : Map[String, InstantiatedMethod]
  mut generic_type_instantiations : Int
  mut generic_method_instantiations : Int
}

pub fn ClrMetadata::new() -> ClrMetadata {
  let m : ClrMetadata = {
    type_defs: Map::from_array([]),
    inst_types: Map::from_array([]),
    inst_methods: Map::from_array([]),
    generic_type_instantiations: 0,
    generic_method_instantiations: 0,
  }
  // Builtin root System.Object and primitive value types
  m.define_type({
    name: "System.Object",
    is_value_type: false,
    is_ref_struct: false,
    is_interface: false,
    generic_param_count: 0,
    base_type: None,
    interfaces: [],
    fields: [],
    methods: [],
  })
  for p in ["System.Int32", "System.Int64", "System.Boolean"] {
    m.define_type({
      name: p,
      is_value_type: true,
      is_ref_struct: false,
      is_interface: false,
      generic_param_count: 0,
      base_type: Some(TClass("System.Object", [])),
      interfaces: [],
      fields: [],
      methods: [],
    })
  }
  m
}

pub fn ClrMetadata::define_type(self : ClrMetadata, def : ClrTypeDef) -> Unit {
  self.type_defs.set(def.name, def)
}

pub fn ClrMetadata::is_ref_struct_type(self : ClrMetadata, ty : ClrType) -> Bool {
  match ty {
    TValueType(name, _) =>
      match self.type_defs.get(name) {
        Some(def) => def.is_ref_struct
        None => false
      }
    _ => false
  }
}

pub fn ClrMetadata::is_value_type(_self : ClrMetadata, ty : ClrType) -> Bool {
  match ty {
    TInt32 | TInt64 | TBool | TValueType(_, _) => true
    _ => false
  }
}

pub fn ClrMetadata::is_assignable_to(
  self : ClrMetadata,
  src : ClrType,
  dst : ClrType,
) -> Bool {
  let sk = type_key(src)
  let dk = type_key(dst)
  if sk == dk {
    return true
  }
  match dst {
    TObject => return true
    _ => ()
  }
  match (src, dst) {
    (TInt32, TBool) | (TBool, TInt32) => true
    (TValueType("System.Int32", _), TInt32) | (TInt32, TValueType("System.Int32", _)) => true
    (TValueType("System.Int64", _), TInt64) | (TInt64, TValueType("System.Int64", _)) => true
    (TValueType("System.Boolean", _), TBool) | (TBool, TValueType("System.Boolean", _)) => true
    (TArray(_), TClass("System.Object", _)) => true
    (TClass(_, _), _) | (TValueType(_, _), _) => {
      let inst = self.instantiate_type(src)
      for i = 0; i < inst.iface_insts.length(); i = i + 1 {
        if self.is_assignable_to(inst.iface_insts[i].ty, dst) {
          return true
        }
      }
      match inst.base_inst {
        Some(b) => self.is_assignable_to(b.ty, dst)
        None => false
      }
    }
    _ => false
  }
}

fn build_sig_key(
  name : String,
  params : Array[ClrType],
  margs : Array[ClrType],
) -> String {
  let mut s = name
  if margs.length() > 0 {
    s = s + "<"
    for i = 0; i < margs.length(); i = i + 1 {
      if i > 0 {
        s = s + ","
      }
      s = s + type_key(margs[i])
    }
    s = s + ">"
  }
  s = s + "("
  for i = 0; i < params.length(); i = i + 1 {
    if i > 0 {
      s = s + ","
    }
    s = s + type_key(params[i])
  }
  s + ")"
}

fn instantiate_method_obj(
  owner_ty : ClrType,
  def : ClrMethodDef,
  cargs : Array[ClrType],
  margs : Array[ClrType],
) -> InstantiatedMethod {
  let cparams : Array[ClrType] = []
  for i = 0; i < def.param_types.length(); i = i + 1 {
    cparams.push(substitute_type(def.param_types[i], cargs, margs))
  }
  let cret = substitute_type(def.return_type, cargs, margs)
  let clocals : Array[ClrType] = []
  for i = 0; i < def.local_types.length(); i = i + 1 {
    clocals.push(substitute_type(def.local_types[i], cargs, margs))
  }
  let ccode : Array[IlOp] = []
  for i = 0; i < def.code.length(); i = i + 1 {
    ccode.push(substitute_op(def.code[i], cargs, margs))
  }
  let ceh : Array[EhClause] = []
  for i = 0; i < def.eh_clauses.length(); i = i + 1 {
    ceh.push(substitute_eh(def.eh_clauses[i], cargs, margs))
  }
  let sig_key = build_sig_key(def.name, cparams, margs)
  let key = type_key(owner_ty) + "::" + sig_key
  {
    key,
    sig_key,
    owner_type: owner_ty,
    def,
    class_args: cargs,
    method_args: margs,
    concrete_params: cparams,
    concrete_ret: cret,
    concrete_locals: clocals,
    concrete_code: ccode,
    concrete_eh: ceh,
    vtable_slot: -1,
    verified: false,
  }
}

pub fn ClrMetadata::instantiate_type(
  self : ClrMetadata,
  raw_ty : ClrType,
) -> InstantiatedType {
  let norm_ty = match raw_ty {
    TObject => TClass("System.Object", [])
    _ => raw_ty
  }
  let key = type_key(norm_ty)
  match self.inst_types.get(key) {
    Some(existing) => return existing
    None => ()
  }
  let (name, args) = match norm_ty {
    TClass(n, a) => (n, a)
    TValueType(n, a) => (n, a)
    _ => abort("cannot instantiate non-class/struct type: " + key)
  }
  let def = match self.type_defs.get(name) {
    Some(d) => d
    None => abort("missing CLR type definition: " + name)
  }
  if args.length() != def.generic_param_count {
    abort("generic arity mismatch for " + name)
  }
  if args.length() > 0 {
    self.generic_type_instantiations = self.generic_type_instantiations + 1
  }

  let base_inst : InstantiatedType? = match def.base_type {
    Some(bt) => Some(self.instantiate_type(substitute_type(bt, args, [])))
    None => None
  }
  let iface_insts : Array[InstantiatedType] = []
  for i = 0; i < def.interfaces.length(); i = i + 1 {
    iface_insts.push(self.instantiate_type(substitute_type(def.interfaces[i], args, [])))
  }

  // Instance & static fields
  let instance_fields : Array[InstantiatedField] = []
  let field_slot_map : Map[String, Int] = Map::from_array([])
  match base_inst {
    Some(bi) =>
      for i = 0; i < bi.instance_fields.length(); i = i + 1 {
        let f = bi.instance_fields[i]
        instance_fields.push(f)
        field_slot_map.set(f.name, f.slot)
      }
    None => ()
  }
  let static_fields : Array[ClrVal] = []
  let static_field_types : Array[ClrType] = []
  let static_slot_map : Map[String, Int] = Map::from_array([])
  for i = 0; i < def.fields.length(); i = i + 1 {
    let fd = def.fields[i]
    let cty = substitute_type(fd.field_type, args, [])
    if fd.is_static {
      let slot = static_fields.length()
      // Placeholder initialized on first type instantiation
      static_fields.push(VInt32(0))
      static_field_types.push(cty)
      static_slot_map.set(fd.name, slot)
    } else {
      let slot = instance_fields.length()
      instance_fields.push({ name: fd.name, concrete_type: cty, slot })
      field_slot_map.set(fd.name, slot)
    }
  }

  // Build vtable inheriting base vtable
  let vtable : Array[InstantiatedMethod] = []
  let vtable_slot_by_sig : Map[String, Int] = Map::from_array([])
  match base_inst {
    Some(bi) =>
      for i = 0; i < bi.vtable.length(); i = i + 1 {
        let bm = bi.vtable[i]
        vtable.push(bm)
        vtable_slot_by_sig.set(bm.sig_key, i)
      }
    None => ()
  }

  let methods_by_name : Map[String, InstantiatedMethod] = Map::from_array([])
  for i = 0; i < def.methods.length(); i = i + 1 {
    let md = def.methods[i]
    if md.generic_param_count == 0 {
      let im = instantiate_method_obj(norm_ty, md, args, [])
      methods_by_name.set(md.name, im)
      self.inst_methods.set(im.key, im)
      if md.is_virtual {
        match vtable_slot_by_sig.get(im.sig_key) {
          Some(slot) => {
            im.vtable_slot = slot
            vtable[slot] = im
          }
          None => {
            let slot = vtable.length()
            im.vtable_slot = slot
            vtable.push(im)
            vtable_slot_by_sig.set(im.sig_key, slot)
          }
        }
      }
    }
  }

  // Build itables for every implemented interface
  let itables : Map[String, Array[InstantiatedMethod]] = Map::from_array([])
  for i = 0; i < iface_insts.length(); i = i + 1 {
    let ii = iface_insts[i]
    let slots : Array[InstantiatedMethod] = []
    for s = 0; s < ii.vtable.length(); s = s + 1 {
      let iface_m = ii.vtable[s]
      let impl_m = match vtable_slot_by_sig.get(iface_m.sig_key) {
        Some(vslot) => vtable[vslot]
        None =>
          match methods_by_name.get(iface_m.def.name) {
            Some(m) => m
            None => abort("missing interface method impl " + iface_m.sig_key + " on " + key)
          }
      }
      slots.push(impl_m)
    }
    itables.set(ii.key, slots)
  }

  let inst : InstantiatedType = {
    key,
    ty: norm_ty,
    def,
    type_args: args,
    base_inst,
    iface_insts,
    instance_fields,
    field_slot_map,
    static_fields,
    static_field_types,
    static_slot_map,
    methods_by_name,
    vtable,
    vtable_slot_by_sig,
    itables,
  }
  self.inst_types.set(key, inst)
  // Initialize static fields with proper defaults now that inst is registered
  for i = 0; i < static_field_types.length(); i = i + 1 {
    inst.static_fields[i] = default_val_for_type(self, static_field_types[i])
  }
  inst
}

pub fn ClrMetadata::resolve_method(
  self : ClrMetadata,
  mr : MethodRef,
) -> InstantiatedMethod {
  let inst = self.instantiate_type(mr.owner)
  let mkey = if mr.method_args.length() == 0 {
    match inst.methods_by_name.get(mr.name) {
      Some(m) => return m
      None => ()
    }
    ""
  } else {
    type_key(inst.ty) + "::" + mr.name + "<" + format_generic_name("", mr.method_args)
  }
  let _ = mkey
  // Find method definition (walking base types if inherited)
  let mut cur : InstantiatedType? = Some(inst)
  while cur is Some(ci) {
    for i = 0; i < ci.def.methods.length(); i = i + 1 {
      let md = ci.def.methods[i]
      if md.name == mr.name && md.generic_param_count == mr.method_args.length() {
        let im = instantiate_method_obj(ci.ty, md, ci.type_args, mr.method_args)
        match self.inst_methods.get(im.key) {
          Some(cached) => return cached
          None => {
            if mr.method_args.length() > 0 {
              self.generic_method_instantiations = self.generic_method_instantiations + 1
            }
            self.inst_methods.set(im.key, im)
            return im
          }
        }
      }
    }
    cur = ci.base_inst
  }
  abort("unresolved CLR method " + type_key(mr.owner) + "::" + mr.name)
}
