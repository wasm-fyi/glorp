// GraphQL AST canonicalizer (fragment expansion, alias stripping, lexicographic sorting) & APQ hash matching

fn norm_value(v : GqlValue) -> GqlValue {
  match v {
    VList(xs) => {
      let out : Array[GqlValue] = []
      for i = 0; i < xs.length(); i = i + 1 {
        out.push(norm_value(xs[i]))
      }
      VList(out)
    }
    VObj(fields) => {
      let out : Array[(String, GqlValue)] = []
      for i = 0; i < fields.length(); i = i + 1 {
        let (k, fv) = fields[i]
        out.push((k, norm_value(fv)))
      }
      out.sort_by(fn(a, b) { a.0.compare(b.0) })
      VObj(out)
    }
    _ => v
  }
}

fn norm_args(args : Array[GqlArg]) -> Array[GqlArg] {
  let out : Array[GqlArg] = []
  for i = 0; i < args.length(); i = i + 1 {
    out.push({ name: args[i].name, val: norm_value(args[i].val) })
  }
  out.sort_by(fn(a, b) { a.name.compare(b.name) })
  out
}

fn norm_directives(dirs : Array[GqlDirective]) -> Array[GqlDirective] {
  let out : Array[GqlDirective] = []
  for i = 0; i < dirs.length(); i = i + 1 {
    out.push({ name: dirs[i].name, args: norm_args(dirs[i].args) })
  }
  out.sort_by(fn(a, b) { a.name.compare(b.name) })
  out
}

fn sel_sort_key(s : Selection) -> String {
  match s {
    Field(f) => "0:" + f.name + ":" + f.alias_name.unwrap_or("")
    InlineFragment(inf) => "1:" + inf.type_cond.unwrap_or("")
    FragmentSpread(sp) => "2:" + sp.name
  }
}

fn child_enclosing_type(
  schema : SupergraphSchema,
  enclosing : String?,
  field_name : String,
) -> String? {
  match enclosing {
    None =>
      match schema.root_fields.get(field_name) {
        Some((_, ret_ty)) => Some(ret_ty)
        None => None
      }
    Some(ty) =>
      match schema.entities.get(ty) {
        Some(spec) =>
          match spec.child_types.get(field_name) {
            Some(cty) => Some(cty)
            None =>
              match spec.ext_fields.get(field_name) {
                Some(_) => None
                None => None
              }
          }
        None => None
      }
  }
}

fn merge_selections(
  schema : SupergraphSchema,
  enclosing_type : String?,
  sels : Array[Selection],
  frag_map : @hashmap.HashMap[String, FragmentDef],
  visiting : @hashset.HashSet[String],
  strip_aliases : Bool,
) -> Array[Selection] {
  let expanded : Array[Selection] = []
  for i = 0; i < sels.length(); i = i + 1 {
    match sels[i] {
      FragmentSpread(sp) =>
        match frag_map.get(sp.name) {
          Some(fdef) =>
            if !visiting.contains(sp.name) {
              visiting.insert(sp.name)
              let inner = merge_selections(
                schema,
                Some(fdef.type_cond),
                fdef.selections,
                frag_map,
                visiting,
                strip_aliases,
              )
              let same_type = match enclosing_type {
                Some(et) => et == fdef.type_cond
                None => false
              }
              if same_type && sp.directives.length() == 0 {
                for j = 0; j < inner.length(); j = j + 1 {
                  expanded.push(inner[j])
                }
              } else {
                expanded.push(
                  InlineFragment({
                    type_cond: Some(fdef.type_cond),
                    directives: norm_directives(sp.directives),
                    selections: inner,
                  }),
                )
              }
              visiting.remove(sp.name)
            }
          None => expanded.push(FragmentSpread(sp))
        }
      InlineFragment(inf) => {
        let next_ty = match inf.type_cond {
          Some(tc) => Some(tc)
          None => enclosing_type
        }
        let inner = merge_selections(
          schema,
          next_ty,
          inf.selections,
          frag_map,
          visiting,
          strip_aliases,
        )
        let same_type = match (enclosing_type, inf.type_cond) {
          (Some(et), Some(tc)) => et == tc
          (_, None) => true
          _ => false
        }
        if same_type && inf.directives.length() == 0 {
          for j = 0; j < inner.length(); j = j + 1 {
            expanded.push(inner[j])
          }
        } else {
          expanded.push(
            InlineFragment({
              type_cond: inf.type_cond,
              directives: norm_directives(inf.directives),
              selections: inner,
            }),
          )
        }
      }
      Field(f) => {
        let child_ty = child_enclosing_type(schema, enclosing_type, f.name)
        let inner = merge_selections(schema, child_ty, f.selections, frag_map, visiting, strip_aliases)
        expanded.push(
          Field({
            alias_name: if strip_aliases { None } else { f.alias_name },
            name: f.name,
            args: norm_args(f.args),
            directives: norm_directives(f.directives),
            selections: inner,
          }),
        )
      }
    }
  }

  // Merge duplicate InlineFragments with the same type_cond & empty directives
  let by_type : @hashmap.HashMap[String, Array[Selection]] = @hashmap.HashMap([])
  let type_order : Array[String] = []
  let result : Array[Selection] = []
  for i = 0; i < expanded.length(); i = i + 1 {
    match expanded[i] {
      InlineFragment(inf) if inf.directives.length() == 0 && inf.type_cond is Some(tc) => {
        match by_type.get(tc) {
          Some(existing) =>
            for j = 0; j < inf.selections.length(); j = j + 1 {
              existing.push(inf.selections[j])
            }
          None => {
            let arr : Array[Selection] = []
            for j = 0; j < inf.selections.length(); j = j + 1 {
              arr.push(inf.selections[j])
            }
            by_type[tc] = arr
            type_order.push(tc)
          }
        }
      }
      other => result.push(other)
    }
  }
  for i = 0; i < type_order.length(); i = i + 1 {
    let tc = type_order[i]
    let merged = by_type.get(tc).unwrap()
    merged.sort_by(fn(a, b) { sel_sort_key(a).compare(sel_sort_key(b)) })
    result.push(InlineFragment({ type_cond: Some(tc), directives: [], selections: merged }))
  }
  result.sort_by(fn(a, b) { sel_sort_key(a).compare(sel_sort_key(b)) })
  result
}

pub fn normalize_document(
  schema : SupergraphSchema,
  doc : Document,
  strip_aliases~ : Bool = true,
) -> OperationDef {
  let frag_map : @hashmap.HashMap[String, FragmentDef] = @hashmap.HashMap([])
  for i = 0; i < doc.fragments.length(); i = i + 1 {
    frag_map[doc.fragments[i].name] = doc.fragments[i]
  }
  let op = doc.operations[0]
  let visiting : @hashset.HashSet[String] = @hashset.HashSet([])
  let norm_sels = merge_selections(schema, None, op.selections, frag_map, visiting, strip_aliases)
  let vars : Array[VarDef] = []
  for i = 0; i < op.vars.length(); i = i + 1 {
    let v = op.vars[i]
    vars.push({
      name: v.name,
      type_name: v.type_name,
      default_val: match v.default_val {
        Some(dv) => Some(norm_value(dv))
        None => None
      },
    })
  }
  vars.sort_by(fn(a, b) { a.name.compare(b.name) })
  {
    op_type: op.op_type,
    name: None,
    vars,
    directives: norm_directives(op.directives),
    selections: norm_sels,
  }
}

fn write_value(sb : StringBuilder, v : GqlValue) -> Unit {
  match v {
    VNull => sb.write_string("null")
    VBool(b) => sb.write_string(if b { "true" } else { "false" })
    VInt(n) => sb.write_string(n.to_string())
    VStr(s) => {
      sb.write_char('"')
      sb.write_string(s)
      sb.write_char('"')
    }
    VEnum(e) => sb.write_string(e)
    VVar(name) => {
      sb.write_char('$')
      sb.write_string(name)
    }
    VList(xs) => {
      sb.write_char('[')
      for i = 0; i < xs.length(); i = i + 1 {
        if i > 0 { sb.write_char(',') }
        write_value(sb, xs[i])
      }
      sb.write_char(']')
    }
    VObj(fs) => {
      sb.write_char('{')
      for i = 0; i < fs.length(); i = i + 1 {
        if i > 0 { sb.write_char(',') }
        sb.write_string(fs[i].0)
        sb.write_char(':')
        write_value(sb, fs[i].1)
      }
      sb.write_char('}')
    }
  }
}

fn write_args(sb : StringBuilder, args : Array[GqlArg]) -> Unit {
  if args.length() == 0 { return }
  sb.write_char('(')
  for i = 0; i < args.length(); i = i + 1 {
    if i > 0 { sb.write_char(',') }
    sb.write_string(args[i].name)
    sb.write_char(':')
    write_value(sb, args[i].val)
  }
  sb.write_char(')')
}

fn write_dirs(sb : StringBuilder, dirs : Array[GqlDirective]) -> Unit {
  for i = 0; i < dirs.length(); i = i + 1 {
    sb.write_char('@')
    sb.write_string(dirs[i].name)
    write_args(sb, dirs[i].args)
  }
}

fn write_selections(sb : StringBuilder, sels : Array[Selection]) -> Unit {
  if sels.length() == 0 { return }
  sb.write_char('{')
  for i = 0; i < sels.length(); i = i + 1 {
    if i > 0 { sb.write_char(' ') }
    match sels[i] {
      Field(f) => {
        if f.alias_name is Some(a) {
          sb.write_string(a)
          sb.write_char(':')
        }
        sb.write_string(f.name)
        write_args(sb, f.args)
        write_dirs(sb, f.directives)
        write_selections(sb, f.selections)
      }
      InlineFragment(inf) => {
        sb.write_string("...")
        if inf.type_cond is Some(tc) {
          sb.write_string(" on ")
          sb.write_string(tc)
        }
        write_dirs(sb, inf.directives)
        write_selections(sb, inf.selections)
      }
      FragmentSpread(sp) => {
        sb.write_string("...")
        sb.write_string(sp.name)
        write_dirs(sb, sp.directives)
      }
    }
  }
  sb.write_char('}')
}

pub fn format_canonical_op(op : OperationDef) -> String {
  let sb = StringBuilder()
  sb.write_string(op.op_type)
  if op.vars.length() > 0 {
    sb.write_char('(')
    for i = 0; i < op.vars.length(); i = i + 1 {
      if i > 0 { sb.write_char(',') }
      sb.write_char('$')
      sb.write_string(op.vars[i].name)
      sb.write_char(':')
      sb.write_string(op.vars[i].type_name)
    }
    sb.write_char(')')
  }
  write_dirs(sb, op.directives)
  write_selections(sb, op.selections)
  sb.to_string()
}

pub fn apq_hash(canonical : String) -> UInt64 {
  hash_str(0xcbf29ce484222325UL, canonical)
}
