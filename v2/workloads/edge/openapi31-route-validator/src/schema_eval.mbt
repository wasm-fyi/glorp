pub(all) struct SchemaCtx {
  registry : Map[String, Schema]
  mut nodes_visited : Int
  mut first_err : Int
}

pub fn SchemaCtx::new(registry : Map[String, Schema]) -> SchemaCtx {
  { registry, nodes_visited: 0, first_err: 0 }
}

fn SchemaCtx::fail(self : SchemaCtx, code : Int) -> Bool {
  if self.first_err == 0 {
    self.first_err = code
  }
  false
}

fn is_integral_double(d : Double) -> Bool {
  let f = d.floor()
  f == d && d >= -9007199254740992.0 && d <= 9007199254740992.0
}

fn check_multiple(d : Double, mult : Double) -> Bool {
  if mult <= 0.0 {
    return true
  }
  let q = d / mult
  let nearest = (q + 0.5).floor()
  let diff = (q - nearest).abs()
  diff <= 1.0e-7 || (1.0 - diff) <= 1.0e-7
}

fn check_type_mask(mask : Int, val : Json) -> Bool {
  if mask == 0 {
    return true
  }
  match val {
    Null => (mask & ty_null) != 0
    True | False => (mask & ty_bool) != 0
    Number(d, ..) =>
      if (mask & ty_number) != 0 {
        true
      } else if (mask & ty_int) != 0 {
        is_integral_double(d)
      } else {
        false
      }
    String(_) => (mask & ty_string) != 0
    Array(_) => (mask & ty_array) != 0
    Object(_) => (mask & ty_object) != 0
  }
}

pub fn hash_json(h : UInt64, val : Json) -> UInt64 {
  match val {
    Null => fnv1a_u64(h, 0x01UL)
    False => fnv1a_u64(h, 0x02UL)
    True => fnv1a_u64(h, 0x03UL)
    Number(d, ..) => fnv1a_u64(fnv1a_u64(h, 0x04UL), d.reinterpret_as_uint64())
    String(s) => fnv1a_str(fnv1a_u64(h, 0x05UL), s)
    Array(arr) => {
      let mut x = fnv1a_u64(h, 0x06000000UL | arr.length().to_uint64())
      for i = 0; i < arr.length(); i = i + 1 {
        x = hash_json(x, arr[i])
      }
      x
    }
    Object(obj) => {
      let keys : Array[String] = []
      obj.each(fn(k, _v) { keys.push(k) })
      keys.sort()
      let mut x = fnv1a_u64(h, 0x07000000UL | keys.length().to_uint64())
      for i = 0; i < keys.length(); i = i + 1 {
        let k = keys[i]
        x = fnv1a_str(x, k)
        match obj.get(k) {
          Some(v) => x = hash_json(x, v)
          None => ()
        }
      }
      x
    }
  }
}

pub fn validate_schema(
  ctx : SchemaCtx,
  schema : Schema,
  val : Json,
  depth : Int,
) -> Bool {
  if depth > 32 {
    return true
  }
  ctx.nodes_visited = ctx.nodes_visited + 1

  // Resolve component $ref
  if schema.ref_name.length() > 0 {
    match ctx.registry.get(schema.ref_name) {
      Some(target) => {
        if !validate_schema(ctx, target, val, depth + 1) {
          return false
        }
      }
      None => return ctx.fail(101)
    }
  }

  // Discriminator dispatch (OpenAPI 3.1 polymorphic objects)
  if schema.disc_prop.length() > 0 {
    match val {
      Object(obj) =>
        match obj.get(schema.disc_prop) {
          Some(String(tag)) => {
            let mut matched_ref = ""
            for i = 0; i < schema.disc_map.length(); i = i + 1 {
              if schema.disc_map[i].tag == tag {
                matched_ref = schema.disc_map[i].ref_name
                break
              }
            }
            if matched_ref.length() == 0 {
              return ctx.fail(102)
            }
            match ctx.registry.get(matched_ref) {
              Some(target) =>
                if !validate_schema(ctx, target, val, depth + 1) {
                  return false
                }
              None => return ctx.fail(103)
            }
          }
          _ => return ctx.fail(104)
        }
      _ => return ctx.fail(105)
    }
  }

  // Type mask check
  if !check_type_mask(schema.type_mask, val) {
    return ctx.fail(110)
  }

  // String constraints
  match val {
    String(s) => {
      let slen = s.length()
      if schema.min_len >= 0 && slen < schema.min_len {
        return ctx.fail(120)
      }
      if schema.max_len >= 0 && slen > schema.max_len {
        return ctx.fail(121)
      }
      if schema.const_str.length() > 0 && s != schema.const_str {
        return ctx.fail(122)
      }
      if schema.enum_strs.length() > 0 {
        let mut found = false
        for i = 0; i < schema.enum_strs.length(); i = i + 1 {
          if schema.enum_strs[i] == s {
            found = true
            break
          }
        }
        if !found {
          return ctx.fail(123)
        }
      }
      if schema.format != FmtNone && !validate_format(schema.format, s) {
        return ctx.fail(124)
      }
    }
    Number(d, ..) => {
      if schema.has_min {
        if schema.excl_min {
          if d <= schema.minimum {
            return ctx.fail(130)
          }
        } else if d < schema.minimum {
          return ctx.fail(131)
        }
      }
      if schema.has_max {
        if schema.excl_max {
          if d >= schema.maximum {
            return ctx.fail(132)
          }
        } else if d > schema.maximum {
          return ctx.fail(133)
        }
      }
      if schema.multiple_of > 0.0 && !check_multiple(d, schema.multiple_of) {
        return ctx.fail(134)
      }
    }
    Array(arr) => {
      let n = arr.length()
      if schema.min_items >= 0 && n < schema.min_items {
        return ctx.fail(140)
      }
      if schema.max_items >= 0 && n > schema.max_items {
        return ctx.fail(141)
      }
      if schema.unique_items && n > 1 {
        for i = 0; i < n; i = i + 1 {
          for j = i + 1; j < n; j = j + 1 {
            if arr[i] == arr[j] {
              return ctx.fail(142)
            }
          }
        }
      }
      let pcount = schema.prefix_items.length()
      let plim = if pcount < n { pcount } else { n }
      for i = 0; i < plim; i = i + 1 {
        if !validate_schema(ctx, schema.prefix_items[i], arr[i], depth + 1) {
          return false
        }
      }
      match schema.items {
        Some(item_sch) =>
          for i = pcount; i < n; i = i + 1 {
            if !validate_schema(ctx, item_sch, arr[i], depth + 1) {
              return false
            }
          }
        None => ()
      }
    }
    Object(obj) => {
      for i = 0; i < schema.required.length(); i = i + 1 {
        if obj.get(schema.required[i]) is None {
          return ctx.fail(150)
        }
      }
      let known : Map[String, Schema] = Map::new()
      for i = 0; i < schema.properties.length(); i = i + 1 {
        known.set(schema.properties[i].name, schema.properties[i].schema)
      }
      let mut obj_ok = true
      obj.each(fn(k, v) {
        if !obj_ok {
          return
        }
        match known.get(k) {
          Some(psch) =>
            if !validate_schema(ctx, psch, v, depth + 1) {
              obj_ok = false
            }
          None =>
            if !schema.allow_additional {
              obj_ok = ctx.fail(151)
            } else {
              match schema.additional_schema {
                Some(asch) =>
                  if !validate_schema(ctx, asch, v, depth + 1) {
                    obj_ok = false
                  }
                None => ()
              }
            }
        }
      })
      if !obj_ok {
        return false
      }
    }
    _ => ()
  }

  // Combinators: allOf, anyOf, oneOf
  for i = 0; i < schema.all_of.length(); i = i + 1 {
    if !validate_schema(ctx, schema.all_of[i], val, depth + 1) {
      return false
    }
  }
  if schema.any_of.length() > 0 {
    let mut matched = false
    let saved_err = ctx.first_err
    for i = 0; i < schema.any_of.length(); i = i + 1 {
      ctx.first_err = 0
      if validate_schema(ctx, schema.any_of[i], val, depth + 1) {
        matched = true
        break
      }
    }
    ctx.first_err = saved_err
    if !matched {
      return ctx.fail(160)
    }
  }
  if schema.one_of.length() > 0 {
    let mut matches = 0
    let saved_err = ctx.first_err
    for i = 0; i < schema.one_of.length(); i = i + 1 {
      ctx.first_err = 0
      if validate_schema(ctx, schema.one_of[i], val, depth + 1) {
        matches = matches + 1
      }
    }
    ctx.first_err = saved_err
    if matches != 1 {
      return ctx.fail(161)
    }
  }
  true
}
