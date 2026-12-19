///|
fn check_intern_identity(expr : SExpr, syms : SymbolTable) -> Bool {
  match expr {
    Cons(cell) =>
      check_intern_identity(cell.car, syms) &&
      check_intern_identity(cell.cdr, syms)
    Symbol(s) => {
      let canon = syms.intern(s.name)
      canon.id == s.id
    }
    Vector(xs) => {
      for i = 0; i < xs.length(); i = i + 1 {
        if !check_intern_identity(xs[i], syms) {
          return false
        }
      }
      true
    }
    _ => true
  }
}

///|
/// Pure, idempotent Wasm 3.0 GC benchmark entry point.
/// Parses a Lisp/Scheme corpus into true WasmGC `(car, cdr)` cons cells,
/// interns symbols in a hash map, tests in-place `cdr` reversal on a copied
/// chain, and computes a deterministic checksum over the resulting GC graph.
pub fn benchmark() -> UInt64 {
  let corpus = build_lisp_corpus()
  let mut acc = 14695981039346656037UL

  for round = 0; round < 20; round = round + 1 {
    let syms = SymbolTable::new()
    let st : GraphStats = {
      cons_count: 0,
      proper_lists: 0,
      improper_lists: 0,
      max_depth: 0,
      sym_refs: 0,
      vec_count: 0,
      hash: 0xCBF29CE484222325UL ^ round.to_uint64(),
    }

    for i = 0; i < corpus.length(); i = i + 1 {
      let forms = read_all_forms(corpus[i], syms)
      for j = 0; j < forms.length(); j = j + 1 {
        let f = forms[j]
        if !check_intern_identity(f, syms) {
          return 0xDEAD1001UL
        }
        measure_sexpr(f, 0, st)
      }
    }

    // Build a synthetic nested cons list of length 32, mutate car via rplaca, reverse in-place, and measure
    let mut lst : SExpr = Nil
    for k = 0; k < 32; k = k + 1 {
      let tag = syms.intern(if k % 2 == 0 { "even" } else { "odd" })
      let pair : ConsCell = { car: Symbol(tag), cdr: cons(Fixnum((k + round).to_int64()), Nil) }
      if k % 8 == 0 {
        set_car(pair, Symbol(syms.intern("aligned")))
      }
      lst = cons(Cons(pair), lst)
    }
    let rev = nreverse_list(lst)
    measure_sexpr(rev, 0, st)

    acc = mix64(acc, st.hash)
    acc = mix64(acc, st.cons_count.to_uint64())
    acc = mix64(acc, st.proper_lists.to_uint64())
    acc = mix64(acc, st.improper_lists.to_uint64())
    acc = mix64(acc, st.max_depth.to_uint64())
    acc = mix64(acc, st.sym_refs.to_uint64())
    acc = mix64(acc, st.vec_count.to_uint64())
    acc = mix64(acc, syms.next_id.to_uint64())
  }
  acc
}
