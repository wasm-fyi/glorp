// Deterministic synthetic corpora for FM-Index testing (DNA, structured JSON logs, source AST tokens)

fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

pub fn build_dna_corpus(len : Int, seed : UInt64) -> Array[Int] {
  let rng : Ref[UInt64] = { val: seed }
  let bases : Array[Int] = [65, 67, 71, 84] // 'A', 'C', 'G', 'T'
  let motifs : Array[Array[Int]] = [
    [65, 67, 71, 84, 65, 67, 71, 84], // ACGTACGT
    [71, 65, 84, 67, 71, 65, 84, 67, 65, 65], // GATCGATCAA
    [67, 67, 71, 71, 65, 84, 65, 84], // CCGGATAT
    [84, 84, 65, 65, 67, 71, 67, 71, 78], // TTAACGCGN
  ]
  let out : Array[Int] = Array(capacity=len + 1)
  while out.length() < len {
    let r = splitmix64(rng)
    if (r & 7UL) < 5UL {
      let m = motifs[(r >> 3).to_int() & 3]
      for i = 0; i < m.length() && out.length() < len; i = i + 1 {
        out.push(m[i])
      }
    } else {
      let run = 4 + ((r >> 6).to_int() & 7)
      for _j = 0; _j < run && out.length() < len; _j = _j + 1 {
        let b = bases[(splitmix64(rng) & 3UL).to_int()]
        out.push(b)
      }
    }
  }
  out.push(0) // unique sentinel
  out
}

pub fn build_json_log_corpus(records : Int, seed : UInt64) -> Array[Int] {
  let rng : Ref[UInt64] = { val: seed }
  let buf = Buffer(size_hint=records * 48)
  let regions = ["us-east", "eu-west", "ap-south", "us-west"]
  let levels = ["INFO", "WARN", "ERR!", "DBG "]
  for i = 0; i < records; i = i + 1 {
    let r = splitmix64(rng)
    let reg = regions[(r & 3UL).to_int()]
    let lvl = levels[((r >> 2) & 3UL).to_int()]
    let code = 200 + (((r >> 4) & 7UL).to_int() * 10)
    let line = "{\"lvl\":\"\{lvl}\",\"reg\":\"\{reg}\",\"code\":\{code},\"seq\":\{i}}\n"
    for j = 0; j < line.length(); j = j + 1 {
      buf.write_byte(line[j].to_byte())
    }
  }
  let bytes = buf.to_bytes()
  let out : Array[Int] = Array(capacity=bytes.length() + 1)
  for i = 0; i < bytes.length(); i = i + 1 {
    let b = bytes[i].to_int()
    out.push(if b == 0 { 1 } else { b })
  }
  out.push(0)
  out
}

pub fn build_code_corpus(funcs : Int, seed : UInt64) -> Array[Int] {
  let rng : Ref[UInt64] = { val: seed }
  let buf = Buffer(size_hint=funcs * 64)
  let ops = ["add", "sub", "mul", "xor", "shl", "shr", "and", "cmp"]
  for i = 0; i < funcs; i = i + 1 {
    let r = splitmix64(rng)
    let op1 = ops[(r & 7UL).to_int()]
    let op2 = ops[((r >> 3) & 7UL).to_int()]
    let k = (r >> 6).to_int() & 31
    let fn_txt = "fn f_\{i % 16}(x,y){let t=\{op1}(x,y);return \{op2}(t,\{k});}\n"
    for j = 0; j < fn_txt.length(); j = j + 1 {
      buf.write_byte(fn_txt[j].to_byte())
    }
  }
  let bytes = buf.to_bytes()
  let out : Array[Int] = Array(capacity=bytes.length() + 1)
  for i = 0; i < bytes.length(); i = i + 1 {
    let b = bytes[i].to_int()
    out.push(if b == 0 { 1 } else { b })
  }
  out.push(0)
  out
}
