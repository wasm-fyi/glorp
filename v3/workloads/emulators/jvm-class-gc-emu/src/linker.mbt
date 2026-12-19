/// Constant-pool linker, vtable/itable builder, and class registry

pub struct JvmLinker {
  raw_files : Map[String, ClassFile]
  load_order : Array[String]
  classes : Map[String, JvmClass]
  mut linked_cp_entries : Int
  mut total_vtable_slots : Int
  mut total_itable_slots : Int
}

pub fn JvmLinker::new() -> JvmLinker {
  {
    raw_files: {},
    load_order: [],
    classes: {},
    linked_cp_entries: 0,
    total_vtable_slots: 0,
    total_itable_slots: 0,
  }
}

pub fn JvmLinker::define_class(self : JvmLinker, bytes : Array[Int]) -> String {
  let cf = parse_classfile(bytes)
  let name = cf.this_class
  self.raw_files.set(name, cf)
  self.load_order.push(name)
  name
}

fn find_method_in_hierarchy(cls : JvmClass, key : String) -> JvmMethod? {
  match cls.declared_methods.get(key) {
    Some(m) => Some(m)
    None =>
      match cls.super_cls {
        Some(sup) => find_method_in_hierarchy(sup, key)
        None => None
      }
  }
}

fn collect_all_interfaces(cls : JvmClass, out : Array[JvmClass], seen : Map[String, Bool]) -> Unit {
  for i = 0; i < cls.interfaces.length(); i = i + 1 {
    let iface = cls.interfaces[i]
    if !seen.contains(iface.name) {
      seen.set(iface.name, true)
      out.push(iface)
      collect_all_interfaces(iface, out, seen)
    }
  }
  match cls.super_cls {
    Some(sup) => collect_all_interfaces(sup, out, seen)
    None => ()
  }
}

fn link_class_hierarchy(linker : JvmLinker, name : String) -> JvmClass {
  match linker.classes.get(name) {
    Some(existing) => return existing
    None => ()
  }
  let cf = match linker.raw_files.get(name) {
    Some(c) => c
    None => abort("missing classfile: " + name)
  }

  let super_cls : JvmClass? = match cf.super_class {
    Some(sname) => Some(link_class_hierarchy(linker, sname))
    None => None
  }

  let interfaces : Array[JvmClass] = []
  for i = 0; i < cf.interfaces.length(); i = i + 1 {
    interfaces.push(link_class_hierarchy(linker, cf.interfaces[i]))
  }

  let declared_methods : Map[String, JvmMethod] = Map([])
  for i = 0; i < cf.methods.length(); i = i + 1 {
    let m = cf.methods[i]
    let (arg_count, has_return) = count_descriptor_args(m.descriptor)
    let key = method_key(m.name, m.descriptor)
    declared_methods.set(key, {
      owner_name: name,
      name: m.name,
      descriptor: m.descriptor,
      key,
      access_flags: m.access_flags,
      arg_count,
      has_return,
      code: m.code,
    })
  }

  // Inherit fields & vtable from superclass
  let field_offsets : Map[String, Int] = Map([])
  let mut instance_field_count = 0
  let vtable : Array[JvmMethod] = []
  let vtable_index : Map[String, Int] = Map([])

  match super_cls {
    Some(sup) => {
      instance_field_count = sup.instance_field_count
      sup.field_offsets.each(fn(k, v) { field_offsets.set(k, v) })
      for i = 0; i < sup.vtable.length(); i = i + 1 {
        let vm = sup.vtable[i]
        vtable.push(vm)
        vtable_index.set(vm.key, i)
      }
    }
    None => ()
  }

  // Assign declared instance and static fields
  let static_offsets : Map[String, Int] = Map([])
  let static_fields : Array[JvmValue] = []
  for i = 0; i < cf.fields.length(); i = i + 1 {
    let f = cf.fields[i]
    if (f.access_flags & ACC_STATIC) != 0 {
      let slot = static_fields.length()
      static_offsets.set(f.name, slot)
      static_fields.push(default_val_for_desc(f.descriptor))
    } else {
      field_offsets.set(f.name, instance_field_count)
      instance_field_count = instance_field_count + 1
    }
  }

  // Populate vtable & interface method slots
  let iface_method_slots : Map[String, Int] = Map([])
  let is_iface = (cf.access_flags & ACC_INTERFACE) != 0
  let mut iface_slot = 0
  for i = 0; i < cf.methods.length(); i = i + 1 {
    let m = cf.methods[i]
    let key = method_key(m.name, m.descriptor)
    let jm = declared_methods.get(key).unwrap()
    if is_iface {
      if (m.access_flags & ACC_STATIC) == 0 && m.name != "<clinit>" {
        iface_method_slots.set(key, iface_slot)
        iface_slot = iface_slot + 1
      }
    } else if (m.access_flags & ACC_STATIC) == 0 &&
      m.name != "<init>" &&
      m.name != "<clinit>" {
      match vtable_index.get(key) {
        Some(slot) => vtable[slot] = jm
        None => {
          let slot = vtable.length()
          vtable.push(jm)
          vtable_index.set(key, slot)
        }
      }
    }
  }

  let cls : JvmClass = {
    name,
    access_flags: cf.access_flags,
    super_cls,
    interfaces,
    declared_methods,
    vtable,
    vtable_index,
    itable: {},
    iface_method_slots,
    field_offsets,
    instance_field_count,
    static_offsets,
    static_fields,
    resolved_cp: Array::make(cf.cp.length(), REmpty),
    clinit_done: false,
  }

  // Build interface dispatch tables (itables) for concrete classes
  if !is_iface {
    let all_ifaces : Array[JvmClass] = []
    let seen : Map[String, Bool] = Map([])
    collect_all_interfaces(cls, all_ifaces, seen)
    for ii = 0; ii < all_ifaces.length(); ii = ii + 1 {
      let iface = all_ifaces[ii]
      let nslots = iface.iface_method_slots.length()
      if nslots > 0 {
        let dummy : JvmMethod = {
          owner_name: "",
          name: "",
          descriptor: "",
          key: "",
          access_flags: 0,
          arg_count: 0,
          has_return: false,
          code: None,
        }
        let table : Array[JvmMethod] = Array::make(nslots, dummy)
        iface.iface_method_slots.each(fn(mkey, slot) {
          match find_method_in_hierarchy(cls, mkey) {
            Some(impl_m) => table[slot] = impl_m
            None => ()
          }
        })
        cls.itable.set(iface.name, table)
        linker.total_itable_slots = linker.total_itable_slots + nslots
      }
    }
  }

  linker.total_vtable_slots = linker.total_vtable_slots + cls.vtable.length()
  linker.classes.set(name, cls)
  cls
}

/// Phase 1: Link class hierarchies, fields, vtables, itables.
/// Phase 2: Resolve every symbolic constant-pool entry into direct indices.
pub fn JvmLinker::link_all(self : JvmLinker) -> Unit {
  for i = 0; i < self.load_order.length(); i = i + 1 {
    let _ = link_class_hierarchy(self, self.load_order[i])
  }

  // Resolve constant pools across all loaded classes
  for i = 0; i < self.load_order.length(); i = i + 1 {
    let cname = self.load_order[i]
    let cf = self.raw_files.get(cname).unwrap()
    let cls = self.classes.get(cname).unwrap()
    let cp = cf.cp
    for idx = 1; idx < cp.length(); idx = idx + 1 {
      match cp[idx] {
        CpInt(v) => {
          cls.resolved_cp[idx] = RInt(v)
          self.linked_cp_entries = self.linked_cp_entries + 1
        }
        CpLong(v) => {
          cls.resolved_cp[idx] = RLong(v)
          self.linked_cp_entries = self.linked_cp_entries + 1
        }
        CpString(sidx) => {
          let s = cp_utf8(cp, sidx)
          cls.resolved_cp[idx] = RString(s)
          self.linked_cp_entries = self.linked_cp_entries + 1
        }
        CpClass(nidx) => {
          let target = cp_utf8(cp, nidx)
          cls.resolved_cp[idx] = RClass(target)
          self.linked_cp_entries = self.linked_cp_entries + 1
        }
        CpFieldref(cidx, ntidx) => {
          let owner = cp_class_name(cp, cidx)
          match cp[ntidx] {
            CpNameAndType(ni, _di) => {
              let fname = cp_utf8(cp, ni)
              let owner_cls = self.classes.get(owner).unwrap()
              match owner_cls.static_offsets.get(fname) {
                Some(sslot) =>
                  cls.resolved_cp[idx] = RStaticField(owner, fname, sslot)
                None => {
                  let fslot = owner_cls.field_offsets.get(fname).unwrap_or(-1)
                  cls.resolved_cp[idx] = RField(owner, fname, fslot)
                }
              }
              self.linked_cp_entries = self.linked_cp_entries + 1
            }
            _ => ()
          }
        }
        CpMethodref(cidx, ntidx) => {
          let owner = cp_class_name(cp, cidx)
          match cp[ntidx] {
            CpNameAndType(ni, di) => {
              let mname = cp_utf8(cp, ni)
              let mdesc = cp_utf8(cp, di)
              let mkey = method_key(mname, mdesc)
              let owner_cls = self.classes.get(owner).unwrap()
              let vslot = owner_cls.vtable_index.get(mkey).unwrap_or(-1)
              cls.resolved_cp[idx] = RMethod(owner, mkey, vslot)
              self.linked_cp_entries = self.linked_cp_entries + 1
            }
            _ => ()
          }
        }
        CpInterfaceMethodref(cidx, ntidx) => {
          let iface_name = cp_class_name(cp, cidx)
          match cp[ntidx] {
            CpNameAndType(ni, di) => {
              let mname = cp_utf8(cp, ni)
              let mdesc = cp_utf8(cp, di)
              let mkey = method_key(mname, mdesc)
              let iface_cls = self.classes.get(iface_name).unwrap()
              let islot = iface_cls.iface_method_slots.get(mkey).unwrap_or(0)
              cls.resolved_cp[idx] = RInterfaceMethod(iface_name, mkey, islot)
              self.linked_cp_entries = self.linked_cp_entries + 1
            }
            _ => ()
          }
        }
        _ => ()
      }
    }
  }
}
