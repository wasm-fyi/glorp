// ============================================================================
// SEC EDGAR XBRL-JSON Instance Parser via moonbitlang/core/json
// ============================================================================

fn json_obj_str(obj : Map[String, Json], key : String) -> String raise XbrlError {
  match obj.get(key) {
    Some(String(s)) => s
    _ => raise InvalidJson("missing string field: " + key)
  }
}

fn json_obj_num(obj : Map[String, Json], key : String) -> Double raise XbrlError {
  match obj.get(key) {
    Some(Number(n, ..)) => n
    _ => raise InvalidJson("missing number field: " + key)
  }
}

fn parse_unit_kind(u : String) -> UnitKind raise XbrlError {
  match u {
    "USD" => USD
    "shares" => Shares
    "USD/shares" => UsdPerShare
    _ => raise UnitMismatch("unknown unit", u)
  }
}

fn parse_xbrl_json(raw : String) -> XbrlInstance raise XbrlError {
  let root = try @json.parse(raw) catch {
    _ => raise InvalidJson("malformed JSON document")
  }
  let top = match root {
    Object(m) => m
    _ => raise InvalidJson("expected JSON object root")
  }
  let cik = json_obj_str(top, "cik")

  let ctx_arr = match top.get("contexts") {
    Some(Array(arr)) => arr
    _ => raise InvalidJson("missing contexts array")
  }

  let contexts : @hashmap.HashMap[String, XbrlContext] = @hashmap.HashMap::new()
  for i = 0; i < ctx_arr.length(); i = i + 1 {
    let cm = match ctx_arr[i] {
      Object(m) => m
      _ => raise InvalidJson("context element not object")
    }
    let id = json_obj_str(cm, "id")
    let ptype = json_obj_str(cm, "periodType")
    let period = if ptype == "instant" {
      PeriodKind::Instant(json_obj_str(cm, "instant"))
    } else if ptype == "duration" {
      PeriodKind::Duration(json_obj_str(cm, "start"), json_obj_str(cm, "end"))
    } else {
      raise InvalidJson("invalid periodType: " + ptype)
    }

    let dims : Array[DimensionMember] = []
    match cm.get("dims") {
      Some(Array(darr)) =>
        for j = 0; j < darr.length(); j = j + 1 {
          match darr[j] {
            Object(dm) =>
              dims.push({
                axis: json_obj_str(dm, "axis"),
                member: json_obj_str(dm, "member"),
              })
            _ => raise InvalidJson("dim not object")
          }
        }
      _ => ()
    }
    contexts.set(id, { id, cik, period, dims })
  }

  let facts_arr = match top.get("facts") {
    Some(Array(arr)) => arr
    _ => raise InvalidJson("missing facts array")
  }
  let facts : Array[XbrlFact] = []
  for i = 0; i < facts_arr.length(); i = i + 1 {
    let fm = match facts_arr[i] {
      Object(m) => m
      _ => raise InvalidJson("fact element not object")
    }
    let concept = json_obj_str(fm, "concept")
    let context_ref = json_obj_str(fm, "contextRef")
    let unit = parse_unit_kind(json_obj_str(fm, "unit"))
    let value = json_obj_num(fm, "value")
    facts.push({ concept, context_ref, unit, value })
  }

  { cik, contexts, facts }
}
