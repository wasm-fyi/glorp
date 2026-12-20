///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = (h ^ v) * 0x9e3779b97f4a7c15UL
  x = x ^ (x >> 30)
  x * 0xbf58476d1ce4e5b9UL
}

///|
fn hash_str(s : String) -> UInt64 {
  let mut h = 14695981039346656037UL
  for i = 0; i < s.length(); i = i + 1 {
    h = (h ^ s[i].to_uint64()) * 1099511628211UL
  }
  h
}

///|
/// Pure, idempotent Wasm 3.0 GC benchmark entry point.
/// Runs monadic WasmGC `Parser<T>` combinator grammars (`expr`, `json`, `ini`, `csv`),
/// evaluates parsed expressions, and hashes all parse results deterministically.
pub fn benchmark() -> UInt64 {
  let exprs : Array[(String, Int64)] = [
    ("let x = 3 + 4 * 2 in x ^ 2 - 5", 116L),
    ("let f = fn n => if n == 0 then 1 else n * 2 + 3 in (f 7) + (f 0)", 18L),
    ("2 ^ 3 ^ 2 + (10 - 3) * 4", 540L),
    ("let compose = fn f => fn g => fn x => f (g x) in compose (fn a => a + 10) (fn b => b * 3) 7", 31L),
  ]

  let json_doc =
    #|{
    #|  "engine": "parsec-gc",
    #|  "version": 3,
    #|  "features": ["gc", "typed-function-references", "call_ref"],
    #|  "nested": {
    #|    "ok": true,
    #|    "empty": null,
    #|    "weights": [1, 2, 3, 5, 8, -13]
    #|  }
    #|}

  let ini_doc =
    #|# WasmGC configuration
    #|[runtime]
    #|tier=v3
    #|gc_heap_mb=64
    #|
    #|[combinators]
    #|strategy=monadic
    #|backtrack=bounded
    #|

  let csv_doc =
    #|id,name,notes,score
    #|1,"alpha, inc","ok ""quoted""",98
    #|2,beta,clean,87
    #|3,"gamma\nline",fast,95
    #|

  let mut acc = 14695981039346656037UL

  for round = 0; round < 20; round = round + 1 {
    for i = 0; i < exprs.length(); i = i + 1 {
      let (src, expected) = exprs[i]
      match parse_expr_program(src) {
        Ok(ast, _) =>
          match eval_expr(ast, None, 64) {
            VInt(v) => {
              if v != expected {
                return (0xDEAD3001UL << 16) | i.to_uint64()
              }
              acc = mix64(acc, v.reinterpret_as_uint64() ^ round.to_uint64())
            }
            VClosure(_, _, _) => return 0xDEAD3002UL << 16
          }
        Err(pos, _) => return (0xDEAD3003UL << 16) | pos.to_uint64()
      }
    }

    // Backtracking failure test case
    match parse_expr_program("let x = 1 + in x") {
      Ok(_, _) => return 0xDEAD3004UL << 16
      Err(pos, _) => acc = mix64(acc, 0xBAD0UL ^ pos.to_uint64())
    }

    match parse_json_doc(json_doc) {
      Ok(jv, _) => acc = hash_jval(jv, acc)
      Err(pos, _) => return (0xDEAD3005UL << 16) | pos.to_uint64()
    }

    let ip = ini_parser()
    match ip.parse(ini_doc) {
      Ok(secs, _) => {
        acc = mix64(acc, secs.length().to_uint64())
        for si = 0; si < secs.length(); si = si + 1 {
          let s = secs[si]
          acc = mix64(acc, hash_str(s.name))
          for ei = 0; ei < s.entries.length(); ei = ei + 1 {
            acc = mix64(acc, hash_str(s.entries[ei].key) ^ hash_str(s.entries[ei].val))
          }
        }
      }
      Err(pos, _) => return (0xDEAD3006UL << 16) | pos.to_uint64()
    }

    let cp = csv_parser()
    match cp.parse(csv_doc) {
      Ok(rows, _) => {
        acc = mix64(acc, rows.length().to_uint64())
        for ri = 0; ri < rows.length(); ri = ri + 1 {
          let r = rows[ri]
          for ci = 0; ci < r.length(); ci = ci + 1 {
            acc = mix64(acc, hash_str(r[ci]))
          }
        }
      }
      Err(pos, _) => return (0xDEAD3007UL << 16) | pos.to_uint64()
    }
  }
  acc
}
