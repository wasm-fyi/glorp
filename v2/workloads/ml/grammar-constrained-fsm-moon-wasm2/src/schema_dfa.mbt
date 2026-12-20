///|
/// JSON Schema AST and Character-Level DFA Compiler for Constrained Decoding

pub enum SchemaNode {
  SObject(Array[(String, SchemaNode, Bool)])
  SArray(SchemaNode, Int, Int)
  SStringEnum(Array[String])
  SStringIdent(Int) // [a-z0-9_-]{1,max_len}
  SIntBounded(Int)  // 1..max_digits digits
  SBool
  SNull
}

pub struct DfaState {
  id : Int
  trans : FixedArray[Int] // ASCII 0..127 -> next state (-1 = dead)
  mut is_accept : Bool
}

pub struct CompiledDfa {
  states : Array[DfaState]
  start_state : Int
}

fn new_state(states : Array[DfaState]) -> Int {
  let id = states.length()
  states.push({ id, trans: FixedArray::make(128, -1), is_accept: false })
  id
}

fn add_char(states : Array[DfaState], from : Int, ch : Int, to : Int) -> Unit {
  if ch >= 0 && ch < 128 {
    states[from].trans[ch] = to
  }
}

fn add_ws_self_loop(states : Array[DfaState], s : Int) -> Unit {
  add_char(states, s, 32, s) // ' '
}

fn compile_literal(
  states : Array[DfaState],
  entry : Int,
  lit : String,
) -> Int {
  let mut cur = entry
  for i = 0; i < lit.length(); i = i + 1 {
    let ch = lit[i].to_int()
    let existing = states[cur].trans[ch]
    if existing >= 0 {
      cur = existing
    } else {
      let nxt = new_state(states)
      add_char(states, cur, ch, nxt)
      cur = nxt
    }
  }
  cur
}

fn compile_string_enum(
  states : Array[DfaState],
  entry : Int,
  choices : Array[String],
) -> Int {
  let q_open = new_state(states)
  add_char(states, entry, 34, q_open) // '"'
  let q_close = new_state(states)
  // Build prefix trie inside quotes so DFA remains strictly deterministic
  let trie_root = q_open
  for ci = 0; ci < choices.length(); ci = ci + 1 {
    let word = choices[ci]
    let mut cur = trie_root
    for i = 0; i < word.length(); i = i + 1 {
      let ch = word[i].to_int()
      let existing = states[cur].trans[ch]
      if existing >= 0 {
        cur = existing
      } else {
        let nxt = new_state(states)
        add_char(states, cur, ch, nxt)
        cur = nxt
      }
    }
    add_char(states, cur, 34, q_close) // '"'
  }
  q_close
}

fn compile_ident_string(
  states : Array[DfaState],
  entry : Int,
  max_len : Int,
) -> Int {
  let q_open = new_state(states)
  add_char(states, entry, 34, q_open) // '"'
  let q_close = new_state(states)
  let mut prev = q_open
  for step = 0; step < max_len; step = step + 1 {
    let nxt = new_state(states)
    // Lowercase letters a-z
    for ch = 97; ch <= 122; ch = ch + 1 {
      add_char(states, prev, ch, nxt)
    }
    // Digits 0-9
    for ch = 48; ch <= 57; ch = ch + 1 {
      add_char(states, prev, ch, nxt)
    }
    // '_' (95) and '-' (45)
    add_char(states, prev, 95, nxt)
    add_char(states, prev, 45, nxt)
    if step >= 0 {
      // Allow closing quote after >=1 char
      add_char(states, nxt, 34, q_close)
    }
    prev = nxt
  }
  q_close
}

fn compile_int_bounded(
  states : Array[DfaState],
  entry : Int,
  max_digits : Int,
) -> Int {
  let exit_s = new_state(states)
  // Support 0 or [1-9][0-9]{0,max_digits-1}
  // Using intermediate digit chain where exit_s is reachable via epsilon-free lookahead:
  // Actually in JSON, numbers are followed by ',' or '}' or ']' or ' ', so we track
  // digit states directly and let caller connect transitions or mark digit states as exits.
  // To compose cleanly without epsilon edges, compile_node returns an Array of exit states!
  ignore(exit_s)
  ignore(entry)
  ignore(max_digits)
  0
}

///|
/// Connect a node starting at `entry` and return all exit states from which
/// the parent grammar construct can continue.
fn compile_node(
  states : Array[DfaState],
  entry : Int,
  node : SchemaNode,
) -> Array[Int] {
  match node {
    SStringEnum(choices) => [compile_string_enum(states, entry, choices)]
    SStringIdent(max_len) => [compile_ident_string(states, entry, max_len)]
    SBool => {
      // 't' -> "rue", 'f' -> "alse"
      let t_end = compile_literal(states, entry, "true")
      let f_end = compile_literal(states, entry, "false")
      [t_end, f_end]
    }
    SNull => [compile_literal(states, entry, "null")]
    SIntBounded(max_digits) => {
      let exits : Array[Int] = []
      // '0'
      let s_zero = new_state(states)
      add_char(states, entry, 48, s_zero)
      exits.push(s_zero)
      // [1-9] followed by up to max_digits-1 digits [0-9]
      let mut prev = new_state(states)
      for d = 49; d <= 57; d = d + 1 {
        add_char(states, entry, d, prev)
      }
      exits.push(prev)
      for k = 1; k < max_digits; k = k + 1 {
        let nxt = new_state(states)
        for d = 48; d <= 57; d = d + 1 {
          add_char(states, prev, d, nxt)
        }
        exits.push(nxt)
        prev = nxt
      }
      exits
    }
    SArray(elem_schema, min_items, max_items) => {
      let s_open = new_state(states)
      add_char(states, entry, 91, s_open) // '['
      let s_close = new_state(states)
      if min_items == 0 {
        add_char(states, s_open, 93, s_close) // ']'
      }
      let mut cur_entries : Array[Int] = [s_open]
      for idx = 0; idx < max_items; idx = idx + 1 {
        let item_entry = if idx == 0 {
          s_open
        } else {
          let comma_s = new_state(states)
          for ei = 0; ei < cur_entries.length(); ei = ei + 1 {
            add_char(states, cur_entries[ei], 44, comma_s) // ','
          }
          add_ws_self_loop(states, comma_s)
          comma_s
        }
        let item_exits = compile_node(states, item_entry, elem_schema)
        if idx + 1 >= min_items {
          for ei = 0; ei < item_exits.length(); ei = ei + 1 {
            add_char(states, item_exits[ei], 93, s_close) // ']'
          }
        }
        cur_entries = item_exits
      }
      [s_close]
    }
    SObject(fields) => {
      let s_open = new_state(states)
      add_char(states, entry, 123, s_open) // '{'
      add_ws_self_loop(states, s_open)
      let s_close = new_state(states)
      if fields.length() == 0 {
        add_char(states, s_open, 125, s_close) // '}'
        return [s_close]
      }
      let mut frontier : Array[Int] = [s_open]
      for fi = 0; fi < fields.length(); fi = fi + 1 {
        let (key, val_schema, required) = fields[fi]
        let next_frontier : Array[Int] = []
        if !required {
          // Can skip optional field
          for ei = 0; ei < frontier.length(); ei = ei + 1 {
            next_frontier.push(frontier[ei])
          }
        }
        // Emit key from a shared join state if fi > 0 (comma), else s_open
        let key_entry = if fi == 0 {
          s_open
        } else {
          let comma_s = new_state(states)
          for ei = 0; ei < frontier.length(); ei = ei + 1 {
            add_char(states, frontier[ei], 44, comma_s) // ','
          }
          add_ws_self_loop(states, comma_s)
          comma_s
        }
        let quoted_key = "\"" + key + "\":"
        let after_colon = compile_literal(states, key_entry, quoted_key)
        add_ws_self_loop(states, after_colon)
        let val_exits = compile_node(states, after_colon, val_schema)
        for vi = 0; vi < val_exits.length(); vi = vi + 1 {
          next_frontier.push(val_exits[vi])
        }
        frontier = next_frontier
      }
      for ei = 0; ei < frontier.length(); ei = ei + 1 {
        add_char(states, frontier[ei], 125, s_close) // '}'
      }
      [s_close]
    }
  }
}

pub fn compile_schema_dfa(root : SchemaNode) -> CompiledDfa {
  let states : Array[DfaState] = []
  let start = new_state(states)
  let exits = compile_node(states, start, root)
  for i = 0; i < exits.length(); i = i + 1 {
    states[exits[i]].is_accept = true
  }
  ignore(compile_int_bounded)
  { states, start_state: start }
}

pub fn build_test_schemas() -> Array[(String, SchemaNode)] {
  // Schema 1: Tool-Call Action Payload
  let s1 = SchemaNode::SObject([
    ("action", SchemaNode::SStringEnum(["search", "fetch", "compute", "route"]), true),
    (
      "params",
      SchemaNode::SObject([
        ("query", SchemaNode::SStringIdent(10), true),
        ("limit", SchemaNode::SIntBounded(2), true),
        ("strict", SchemaNode::SBool, true),
      ]),
      true,
    ),
    ("tags", SchemaNode::SArray(SchemaNode::SStringEnum(["alpha", "beta", "gamma", "delta"]), 1, 3), true),
  ])

  // Schema 2: Inference Telemetry Frame
  let s2 = SchemaNode::SObject([
    ("model", SchemaNode::SStringEnum(["qwen3", "llama4", "gemma3", "mistral"]), true),
    ("batch", SchemaNode::SIntBounded(2), true),
    (
      "metrics",
      SchemaNode::SObject([
        ("latency", SchemaNode::SIntBounded(3), true),
        ("tokens", SchemaNode::SIntBounded(3), true),
        ("cached", SchemaNode::SBool, true),
      ]),
      true,
    ),
    ("status", SchemaNode::SStringEnum(["ok", "warn", "retry"]), true),
  ])

  // Schema 3: Compiler Pass Pipeline Config
  let s3 = SchemaNode::SObject([
    ("target", SchemaNode::SStringEnum(["wasm32", "wasm64", "wasm-gc"]), true),
    (
      "passes",
      SchemaNode::SArray(SchemaNode::SStringEnum(["inline", "dce", "gvn", "licm", "simd"]), 2, 4),
      true,
    ),
    ("opt", SchemaNode::SIntBounded(1), true),
    ("verify", SchemaNode::SBool, true),
    ("note", SchemaNode::SNull, false),
  ])

  [("tool_call", s1), ("telemetry", s2), ("compiler_cfg", s3)]
}
