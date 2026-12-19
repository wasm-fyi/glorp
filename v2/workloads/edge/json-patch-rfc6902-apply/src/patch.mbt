// RFC 6902 Transactional JSON Patch Engine with Rollback Journal

pub enum UndoOp {
  RestoreRoot(Json)
  ObjRestore(Map[String, Json], String, Json)
  ObjDelete(Map[String, Json], String)
  ArrReplace(Array[Json], Int, Json)
  ArrInsertAt(Array[Json], Int, Json)
  ArrRemoveAt(Array[Json], Int)
}

pub struct PatchResult {
  ok : Bool
  doc : Json
  ops_executed : Int
  rollbacks : Int
}

fn rollback_journal(doc_ref : Ref[Json], journal : Array[UndoOp]) -> Int {
  let mut count = 0
  let mut i = journal.length() - 1
  while i >= 0 {
    match journal[i] {
      RestoreRoot(prev) => doc_ref.val = prev
      ObjRestore(map, key, old_val) => map.set(key, old_val)
      ObjDelete(map, key) => map.remove(key)
      ArrReplace(arr, idx, old_val) => arr[idx] = old_val
      ArrInsertAt(arr, idx, old_val) => ignore(arr.insert(idx, old_val))
      ArrRemoveAt(arr, idx) => ignore(arr.remove(idx))
    }
    count = count + 1
    i = i - 1
  }
  count
}

fn resolve_parent(doc : Json, tokens : Array[String]) -> Json? {
  let mut cur = doc
  let depth = tokens.length() - 1
  for i = 0; i < depth; i = i + 1 {
    let tok = tokens[i]
    match cur {
      Object(map) =>
        match map.get(tok) {
          Some(next) => cur = next
          None => return None
        }
      Array(arr) =>
        match parse_array_index(tok) {
          Some(idx) => {
            if idx < 0 || idx >= arr.length() {
              return None
            }
            cur = arr[idx]
          }
          None => return None
        }
      _ => return None
    }
  }
  Some(cur)
}

fn get_at(doc : Json, tokens : Array[String]) -> Json? {
  if tokens.length() == 0 {
    return Some(doc)
  }
  match resolve_parent(doc, tokens) {
    None => None
    Some(parent) => {
      let last = tokens[tokens.length() - 1]
      match parent {
        Object(map) => map.get(last)
        Array(arr) =>
          match parse_array_index(last) {
            Some(idx) => if idx >= 0 && idx < arr.length() { Some(arr[idx]) } else { None }
            None => None
          }
        _ => None
      }
    }
  }
}

fn exec_add(
  doc_ref : Ref[Json],
  tokens : Array[String],
  value : Json,
  journal : Array[UndoOp]
) -> Bool {
  if tokens.length() == 0 {
    journal.push(RestoreRoot(doc_ref.val))
    doc_ref.val = value
    return true
  }
  match resolve_parent(doc_ref.val, tokens) {
    None => false
    Some(parent) => {
      let last = tokens[tokens.length() - 1]
      match parent {
        Object(map) => {
          match map.get(last) {
            Some(old_val) => journal.push(ObjRestore(map, last, old_val))
            None => journal.push(ObjDelete(map, last))
          }
          map.set(last, value)
          true
        }
        Array(arr) =>
          if last == "-" {
            let idx = arr.length()
            arr.push(value)
            journal.push(ArrRemoveAt(arr, idx))
            true
          } else {
            match parse_array_index(last) {
              Some(idx) => {
                if idx < 0 || idx > arr.length() {
                  return false
                }
                arr.insert(idx, value)
                journal.push(ArrRemoveAt(arr, idx))
                true
              }
              None => false
            }
          }
        _ => false
      }
    }
  }
}

fn exec_remove(
  doc_ref : Ref[Json],
  tokens : Array[String],
  journal : Array[UndoOp]
) -> Json? {
  if tokens.length() == 0 {
    return None
  }
  match resolve_parent(doc_ref.val, tokens) {
    None => None
    Some(parent) => {
      let last = tokens[tokens.length() - 1]
      match parent {
        Object(map) =>
          match map.get(last) {
            Some(old_val) => {
              map.remove(last)
              journal.push(ObjRestore(map, last, old_val))
              Some(old_val)
            }
            None => None
          }
        Array(arr) =>
          match parse_array_index(last) {
            Some(idx) => {
              if idx < 0 || idx >= arr.length() {
                return None
              }
              let old_val = arr.remove(idx)
              journal.push(ArrInsertAt(arr, idx, old_val))
              Some(old_val)
            }
            None => None
          }
        _ => None
      }
    }
  }
}

fn exec_replace(
  doc_ref : Ref[Json],
  tokens : Array[String],
  value : Json,
  journal : Array[UndoOp]
) -> Bool {
  if tokens.length() == 0 {
    journal.push(RestoreRoot(doc_ref.val))
    doc_ref.val = value
    return true
  }
  match resolve_parent(doc_ref.val, tokens) {
    None => false
    Some(parent) => {
      let last = tokens[tokens.length() - 1]
      match parent {
        Object(map) =>
          match map.get(last) {
            Some(old_val) => {
              journal.push(ObjRestore(map, last, old_val))
              map.set(last, value)
              true
            }
            None => false
          }
        Array(arr) =>
          match parse_array_index(last) {
            Some(idx) => {
              if idx < 0 || idx >= arr.length() {
                return false
              }
              let old_val = arr[idx]
              journal.push(ArrReplace(arr, idx, old_val))
              arr[idx] = value
              true
            }
            None => false
          }
        _ => false
      }
    }
  }
}

pub fn apply_json_patch(doc : Json, patch_json : Json) -> PatchResult {
  let ops = match patch_json {
    Array(arr) => arr
    _ => return { ok: false, doc, ops_executed: 0, rollbacks: 0 }
  }
  let doc_ref : Ref[Json] = { val: doc }
  let journal : Array[UndoOp] = []
  let mut executed = 0

  for i = 0; i < ops.length(); i = i + 1 {
    let op_obj = match ops[i] {
      Object(m) => m
      _ => {
        let rb = rollback_journal(doc_ref, journal)
        return { ok: false, doc: doc_ref.val, ops_executed: executed, rollbacks: rb }
      }
    }
    let op_name = match op_obj.get("op") {
      Some(String(s)) => s
      _ => {
        let rb = rollback_journal(doc_ref, journal)
        return { ok: false, doc: doc_ref.val, ops_executed: executed, rollbacks: rb }
      }
    }
    let path_str = match op_obj.get("path") {
      Some(String(s)) => s
      _ => {
        let rb = rollback_journal(doc_ref, journal)
        return { ok: false, doc: doc_ref.val, ops_executed: executed, rollbacks: rb }
      }
    }
    let path_tokens = match parse_json_pointer(path_str) {
      Some(t) => t
      None => {
        let rb = rollback_journal(doc_ref, journal)
        return { ok: false, doc: doc_ref.val, ops_executed: executed, rollbacks: rb }
      }
    }

    let step_ok = match op_name {
      "add" =>
        match op_obj.get("value") {
          Some(v) => exec_add(doc_ref, path_tokens, clone_json(v), journal)
          None => false
        }
      "remove" =>
        match exec_remove(doc_ref, path_tokens, journal) {
          Some(_) => true
          None => false
        }
      "replace" =>
        match op_obj.get("value") {
          Some(v) => exec_replace(doc_ref, path_tokens, clone_json(v), journal)
          None => false
        }
      "move" =>
        match op_obj.get("from") {
          Some(String(from_str)) =>
            match parse_json_pointer(from_str) {
              Some(from_tokens) =>
                if is_proper_prefix(from_tokens, path_tokens) {
                  false
                } else if from_str == path_str {
                  // RFC 6902: moving to self succeeds if source exists
                  match get_at(doc_ref.val, from_tokens) {
                    Some(_) => true
                    None => false
                  }
                } else {
                  match exec_remove(doc_ref, from_tokens, journal) {
                    Some(moved_val) => exec_add(doc_ref, path_tokens, moved_val, journal)
                    None => false
                  }
                }
              None => false
            }
          _ => false
        }
      "copy" =>
        match op_obj.get("from") {
          Some(String(from_str)) =>
            match parse_json_pointer(from_str) {
              Some(from_tokens) =>
                match get_at(doc_ref.val, from_tokens) {
                  Some(val) => exec_add(doc_ref, path_tokens, clone_json(val), journal)
                  None => false
                }
              None => false
            }
          _ => false
        }
      "test" =>
        match op_obj.get("value") {
          Some(expected_val) =>
            match get_at(doc_ref.val, path_tokens) {
              Some(actual_val) => json_equal(actual_val, expected_val)
              None => false
            }
          None => false
        }
      _ => false
    }

    if !step_ok {
      let rb = rollback_journal(doc_ref, journal)
      return { ok: false, doc: doc_ref.val, ops_executed: executed, rollbacks: rb }
    }
    executed = executed + 1
  }

  { ok: true, doc: doc_ref.val, ops_executed: executed, rollbacks: 0 }
}
