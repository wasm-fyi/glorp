pub(all) struct CoerceResult {
  ok : Bool
  status : Int // 200 if ok, 400 if coercion/missing error, 422 if schema error
  err_code : Int
  coerced : Map[String, Json]
  nodes_visited : Int
}

pub fn parse_query_pairs(raw_query : String) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  if raw_query.length() == 0 {
    return out
  }
  let parts = split_char(raw_query, 38) // '&'
  for i = 0; i < parts.length(); i = i + 1 {
    let p = parts[i]
    if p.length() == 0 {
      continue
    }
    let eq = index_of_char(p, 61) // '='
    if eq >= 0 {
      let k = percent_decode(str_slice(p, 0, eq))
      let v = percent_decode(str_slice(p, eq + 1, p.length()))
      out.push((k, v))
    } else {
      out.push((percent_decode(p), ""))
    }
  }
  out
}

pub fn parse_cookie_map(headers : Array[HeaderPair]) -> Map[String, String] {
  let out : Map[String, String] = Map::new()
  for i = 0; i < headers.length(); i = i + 1 {
    if ascii_lower(headers[i].name) == "cookie" {
      let parts = split_char(headers[i].value, 59) // ';'
      for j = 0; j < parts.length(); j = j + 1 {
        let kv = str_trim_ascii(parts[j])
        let eq = index_of_char(kv, 61)
        if eq > 0 {
          let k = str_trim_ascii(str_slice(kv, 0, eq))
          let v = str_trim_ascii(str_slice(kv, eq + 1, kv.length()))
          out.set(k, v)
        }
      }
    }
  }
  out
}

pub fn find_header_ci(headers : Array[HeaderPair], target_lower : String) -> String? {
  for i = 0; i < headers.length(); i = i + 1 {
    if ascii_lower(headers[i].name) == target_lower {
      return Some(headers[i].value)
    }
  }
  None
}

fn coerce_scalar(raw : String, schema : Schema) -> Json? {
  let m = schema.type_mask
  if (m & ty_null) != 0 && (raw == "null" || raw.length() == 0) {
    return Some(Json::null())
  }
  if (m & ty_int) != 0 {
    let parsed : Int64? = try {
      Some(@string.parse_int64(raw))
    } catch {
      _ => None
    }
    match parsed {
      Some(iv) => return Some(Json::number(iv.to_double()))
      None => return None
    }
  }
  if (m & ty_number) != 0 {
    let parsed : Double? = try {
      Some(@string.parse_double(raw))
    } catch {
      _ => None
    }
    match parsed {
      Some(dv) => return Some(Json::number(dv))
      None => return None
    }
  }
  if (m & ty_bool) != 0 {
    let lo = ascii_lower(raw)
    if lo == "true" || lo == "1" {
      return Some(Json::boolean(true))
    } else if lo == "false" || lo == "0" {
      return Some(Json::boolean(false))
    } else {
      return None
    }
  }
  Some(Json::string(raw))
}

fn coerce_array_values(
  raw_items : Array[String],
  item_schema : Schema,
) -> Json? {
  let arr : Array[Json] = []
  for i = 0; i < raw_items.length(); i = i + 1 {
    match coerce_scalar(raw_items[i], item_schema) {
      Some(v) => arr.push(v)
      None => return None
    }
  }
  Some(Json::array(arr))
}

fn extract_deep_object(
  param_name : String,
  qpairs : Array[(String, String)],
  schema : Schema,
) -> Json? {
  let prefix = param_name + "["
  let plen = prefix.length()
  let obj : Map[String, Json] = Map::new()
  let prop_map : Map[String, Schema] = Map::new()
  for i = 0; i < schema.properties.length(); i = i + 1 {
    prop_map.set(schema.properties[i].name, schema.properties[i].schema)
  }
  let mut found_any = false
  for i = 0; i < qpairs.length(); i = i + 1 {
    let (k, v) = qpairs[i]
    if starts_with_str(k, prefix) && k.length() > plen + 1 &&
       k.code_unit_at(k.length() - 1).to_int() == 93 { // ']'
      let field = str_slice(k, plen, k.length() - 1)
      found_any = true
      let target_sch = match prop_map.get(field) {
        Some(s) => s
        None => schema_string()
      }
      match coerce_scalar(v, target_sch) {
        Some(cv) => obj.set(field, cv)
        None => return None
      }
    }
  }
  if !found_any {
    return None
  }
  Some(Json::object(obj))
}

pub fn extract_and_validate_params(
  op : OperationSpec,
  path_params : Map[String, String],
  qpairs : Array[(String, String)],
  headers : Array[HeaderPair],
  cookies : Map[String, String],
  registry : Map[String, Schema],
) -> CoerceResult {
  let coerced : Map[String, Json] = Map::new()
  let ctx = SchemaCtx::new(registry)

  for i = 0; i < op.params.length(); i = i + 1 {
    let p = op.params[i]
    let mut val_opt : Json? = None
    let mut missing = false

    match p.location {
      Path =>
        match path_params.get(p.name) {
          Some(raw_v) => {
            let decoded = percent_decode(raw_v)
            let cleaned = match p.style {
              Label =>
                if decoded.length() > 0 && decoded.code_unit_at(0).to_int() == 46 {
                  str_slice(decoded, 1, decoded.length())
                } else {
                  decoded
                }
              Matrix => {
                let mpref = ";" + p.name + "="
                if starts_with_str(decoded, mpref) {
                  str_slice(decoded, mpref.length(), decoded.length())
                } else {
                  decoded
                }
              }
              _ => decoded
            }
            if (p.schema.type_mask & ty_array) != 0 {
              let sep = match p.style {
                Label => 46
                _ => 44
              }
              let parts = split_char(cleaned, sep)
              let item_s = match p.schema.items {
                Some(s) => s
                None => schema_string()
              }
              val_opt = coerce_array_values(parts, item_s)
            } else {
              val_opt = coerce_scalar(cleaned, p.schema)
            }
          }
          None => missing = true
        }
      Query =>
        if p.style == DeepObject {
          let mut has_any_key = false
          let prefix = p.name + "["
          for q = 0; q < qpairs.length(); q = q + 1 {
            if starts_with_str(qpairs[q].0, prefix) {
              has_any_key = true
              break
            }
          }
          if !has_any_key {
            missing = true
          } else {
            val_opt = extract_deep_object(p.name, qpairs, p.schema)
          }
        } else {
          let raw_vals : Array[String] = []
          for q = 0; q < qpairs.length(); q = q + 1 {
            if qpairs[q].0 == p.name {
              raw_vals.push(qpairs[q].1)
            }
          }
          if raw_vals.length() == 0 {
            missing = true
          } else if (p.schema.type_mask & ty_array) != 0 {
            let expanded : Array[String] = []
            if p.explode {
              for r = 0; r < raw_vals.length(); r = r + 1 {
                expanded.push(raw_vals[r])
              }
            } else {
              let sep = match p.style {
                PipeDelimited => 124 // '|'
                SpaceDelimited => 32 // ' '
                _ => 44 // ','
              }
              for r = 0; r < raw_vals.length(); r = r + 1 {
                let sp = split_char(raw_vals[r], sep)
                for s = 0; s < sp.length(); s = s + 1 {
                  if sp[s].length() > 0 {
                    expanded.push(sp[s])
                  }
                }
              }
            }
            let item_s = match p.schema.items {
              Some(s) => s
              None => schema_string()
            }
            val_opt = coerce_array_values(expanded, item_s)
          } else {
            val_opt = coerce_scalar(raw_vals[0], p.schema)
          }
        }
      Header => {
        let lower_name = ascii_lower(p.name)
        match find_header_ci(headers, lower_name) {
          Some(hv) =>
            if (p.schema.type_mask & ty_array) != 0 {
              let parts = split_char(hv, 44)
              let trimmed : Array[String] = []
              for k = 0; k < parts.length(); k = k + 1 {
                trimmed.push(str_trim_ascii(parts[k]))
              }
              let item_s = match p.schema.items {
                Some(s) => s
                None => schema_string()
              }
              val_opt = coerce_array_values(trimmed, item_s)
            } else {
              val_opt = coerce_scalar(str_trim_ascii(hv), p.schema)
            }
          None => missing = true
        }
      }
      Cookie =>
        match cookies.get(p.name) {
          Some(cv) => val_opt = coerce_scalar(cv, p.schema)
          None => missing = true
        }
    }

    if missing {
      if p.required {
        return {
          ok: false,
          status: 400,
          err_code: 201,
          coerced,
          nodes_visited: ctx.nodes_visited,
        }
      }
      continue
    }

    match val_opt {
      None =>
        return {
          ok: false,
          status: 400,
          err_code: 202,
          coerced,
          nodes_visited: ctx.nodes_visited,
        }
      Some(jv) => {
        if !validate_schema(ctx, p.schema, jv, 0) {
          return {
            ok: false,
            status: 422,
            err_code: ctx.first_err,
            coerced,
            nodes_visited: ctx.nodes_visited,
          }
        }
        coerced.set(p.name, jv)
      }
    }
  }

  { ok: true, status: 200, err_code: 0, coerced, nodes_visited: ctx.nodes_visited }
}
