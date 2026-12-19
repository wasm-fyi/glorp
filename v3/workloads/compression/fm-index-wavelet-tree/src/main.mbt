// Exported Benchmark Entrypoint: FM-Index over WasmGC Wavelet Tree + RRR Rank Tables

fn fnv_u32(h : UInt, v : UInt) -> UInt {
  (h ^ v) * 16777619U
}

fn naive_locate(text : Array[Int], pat : Array[Int]) -> Array[Int] {
  let out : Array[Int] = Array()
  let n = text.length()
  let m = pat.length()
  if m == 0 || m > n {
    return out
  }
  for i = 0; i <= n - m; i = i + 1 {
    let mut ok = true
    for j = 0; j < m; j = j + 1 {
      if text[i + j] != pat[j] {
        ok = false
        break
      }
    }
    if ok {
      out.push(i)
    }
  }
  out
}

fn verify_corpus(
  tbl : RRRTable,
  text : Array[Int],
  patterns : Array[Array[Int]],
  seed_h : UInt,
) -> UInt {
  let mut h = seed_h
  let fm = FMIndex::build(tbl, text, 8)

  // 1. Test count & locate against naive ground truth
  for p = 0; p < patterns.length(); p = p + 1 {
    let pat = patterns[p]
    let cnt = fm.count(pat)
    let locs = fm.locate(pat)
    let expected = naive_locate(text, pat)
    if cnt != expected.length() || locs.length() != expected.length() {
      return 0xDEAD0001U ^ p.reinterpret_as_uint()
    }
    for k = 0; k < locs.length(); k = k + 1 {
      if locs[k] != expected[k] {
        return 0xDEAD0002U ^ k.reinterpret_as_uint()
      }
      h = fnv_u32(h, locs[k].reinterpret_as_uint())
    }
    h = fnv_u32(h, cnt.reinterpret_as_uint())
  }

  // 2. Test extract(start, len) at 16 positions across corpus
  let n = text.length()
  for s = 0; s < 16; s = s + 1 {
    let start = (s * 97) % (n - 40)
    let len = 17 + (s % 13)
    let got = fm.extract(start, len)
    if got.length() != len {
      return 0xDEAD0003U
    }
    for k = 0; k < len; k = k + 1 {
      if got[k] != text[start + k] {
        return 0xDEAD0004U ^ k.reinterpret_as_uint()
      }
      h = fnv_u32(h, got[k].reinterpret_as_uint())
    }
  }

  // 3. Test 2D Wavelet Tree range counting via typed-function-references closure
  let range_acc : Ref[UInt] = { val: 0U }
  let visitor = fn(sym : Int, cnt : Int) {
    range_acc.val = fnv_u32(range_acc.val, (sym * 131 + cnt).reinterpret_as_uint())
  }
  let rc1 = wt_range_count(fm.wt, 0, n / 2, 65, 90, visitor)
  let rc2 = wt_range_count(fm.wt, n / 4, (3 * n) / 4, 48, 57, visitor)
  h = fnv_u32(h, rc1.reinterpret_as_uint())
  h = fnv_u32(h, rc2.reinterpret_as_uint())
  h = fnv_u32(h, range_acc.val)
  h
}

fn str_to_ints(s : String) -> Array[Int] {
  let out = Array(capacity=s.length())
  for i = 0; i < s.length(); i = i + 1 {
    out.push(s[i].to_int())
  }
  out
}

pub fn benchmark() -> UInt {
  let tbl = RRRTable::new()
  let mut h = 2166136261U

  // Corpus 1: DNA sequence (2200 bp)
  let dna = build_dna_corpus(2200, 0xFA01_2026_0001_0001UL)
  let dna_pats = [
    str_to_ints("ACGTACGT"),
    str_to_ints("GATCGATC"),
    str_to_ints("CCGG"),
    str_to_ints("TTTT"),
    str_to_ints("ACGTZZZZ"), // absent
  ]
  h = verify_corpus(tbl, dna, dna_pats, h)

  // Corpus 2: Structured JSON logs (48 records -> ~2600 bytes)
  let logs = build_json_log_corpus(48, 0xFA01_2026_0002_0002UL)
  let log_pats = [
    str_to_ints("\"lvl\":\"INFO\""),
    str_to_ints("\"reg\":\"eu-west\""),
    str_to_ints("\"code\":2"),
    str_to_ints("\"seq\":1"),
    str_to_ints("\"lvl\":\"FATAL\""), // absent
  ]
  h = verify_corpus(tbl, logs, log_pats, h)

  // Corpus 3: Mini-DSL source code (42 functions -> ~2300 bytes)
  let code = build_code_corpus(42, 0xFA01_2026_0003_0003UL)
  let code_pats = [
    str_to_ints("return "),
    str_to_ints("add(x,y)"),
    str_to_ints("fn f_1"),
    str_to_ints("xor("),
    str_to_ints("div_zero"), // absent
  ]
  h = verify_corpus(tbl, code, code_pats, h)

  h
}
