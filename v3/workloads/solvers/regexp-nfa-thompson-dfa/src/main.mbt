fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn string_to_syms(s : String) -> Array[Int] {
  let chars = s.to_array()
  Array::makei(chars.length(), fn(i) { char_to_sym(chars[i]) })
}

fn compile_min(pat : String) -> (Regex, Nfa, Dfa, Dfa, Int) {
  let r = parse_regex(pat)
  let nfa = nfa_from_regex(r)
  let dfa = nfa_to_dfa(nfa)
  let (min_dfa, splits) = minimize_dfa_hopcroft(dfa)
  // Verify canonical equivalence between raw DFA and minimized DFA
  let (eq, _) = dfa_are_equivalent(dfa, min_dfa)
  if !eq {
    panic()
  }
  (r, nfa, dfa, min_dfa, splits)
}

fn check_pair(
  p1 : String,
  p2 : String,
  expect_eq : Bool,
  samples : Array[String],
  h : UInt64,
) -> UInt64 {
  let (r1, nfa1, _, min1, sp1) = compile_min(p1)
  let (r2, nfa2, _, min2, sp2) = compile_min(p2)
  let (eq, wlen) = dfa_are_equivalent(min1, min2)
  if eq != expect_eq {
    panic()
  }
  if expect_eq && min1.num_states != min2.num_states {
    panic()
  }

  let mut acc = fnv1a_u64(h, min1.num_states.to_uint64())
  acc = fnv1a_u64(acc, min2.num_states.to_uint64())
  acc = fnv1a_u64(acc, sp1.to_uint64())
  acc = fnv1a_u64(acc, sp2.to_uint64())
  acc = fnv1a_u64(acc, wlen.to_uint64())

  for i = 0; i < samples.length(); i = i + 1 {
    let syms = string_to_syms(samples[i])
    let m_br1 = brzozowski_matches(r1, syms)
    let m_nfa1 = nfa_matches(nfa1, syms)
    let m_dfa1 = dfa_matches(min1, syms)
    if m_br1 != m_nfa1 || m_nfa1 != m_dfa1 {
      panic()
    }
    let m_br2 = brzozowski_matches(r2, syms)
    let m_nfa2 = nfa_matches(nfa2, syms)
    let m_dfa2 = dfa_matches(min2, syms)
    if m_br2 != m_nfa2 || m_nfa2 != m_dfa2 {
      panic()
    }
    if expect_eq && m_dfa1 != m_dfa2 {
      panic()
    }
    acc = fnv1a_u64(acc, if m_dfa1 { 1UL } else { 0UL })
    acc = fnv1a_u64(acc, if m_dfa2 { 2UL } else { 0UL })
  }
  acc
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  let samples_ab = [
    "", "a", "b", "ab", "ba", "abb", "aabb", "babb", "ababab", "aaabbb",
    "bababb", "bbbabb", "abbb", "abba", "bbba",
  ]
  let samples_num = [
    "", "0", "1", "10", "11", "110", "1001", "1100", "1111", "000", "1010",
    "0.5", "12.34", "12.", ".34", "007", "9.01", "abc", "_foo_9", "9_foo",
  ]

  // 1. Classic Dragon Book (a|b)*abb == (a*b*)*abb
  h = check_pair("(a|b)*abb", "(a*b*)*abb", true, samples_ab, h)

  // 2. Kleene star idempotence & denesting: ((a|b)*)* == (a*b*)*
  h = check_pair("((a|b)*)*", "(a*b*)*", true, samples_ab, h)

  // 3. Identifier regex equivalence: [a-e_][a-e0-4_]* vs [a-e_]([a-e]|[0-4]|_)*
  h = check_pair("[a-e_][a-e0-4_]*", "[a-e_]([a-e]|[0-4]|_)*", true, samples_num, h)

  // 4. Decimal literal equivalence: [0-9]+(\.[0-9]+)? vs [0-9][0-9]*(\.[0-9][0-9]*)?
  h = check_pair("[0-9]+(\\.[0-9]+)?", "[0-9][0-9]*(\\.[0-9][0-9]*)?", true, samples_num, h)

  // 5. Optional-plus equivalence: ((a|b)?)+ == (a|b)*
  h = check_pair("((a|b)?)+", "(a|b)*", true, samples_ab, h)

  // 6. Non-equivalent pair: (ab|ba)* != (a|b)* (shortest witness length = 1)
  h = check_pair("(ab|ba)*", "(a|b)*", false, samples_ab, h)

  // 7. Binary multiples of 3: (0|1(01*0)*1)* intersected with 1[01]*0 (even >= 2)
  //    Shortest binary multiple of 3 that is >= 2 and even is "110" (length 3 = 6 in decimal)!
  let (_, _, _, d_div3, sp_d3) = compile_min("(0|1(01*0)*1)*")
  let (_, _, _, d_even, sp_ev) = compile_min("1(0|1)*0")
  let (d_inter, sp_in) = minimize_dfa_hopcroft(dfa_product(d_div3, d_even, 0))
  let shortest_m3_even = dfa_shortest_accepted_len(d_inter)
  if shortest_m3_even != 3 {
    panic()
  }
  h = fnv1a_u64(h, d_div3.num_states.to_uint64())
  h = fnv1a_u64(h, d_inter.num_states.to_uint64())
  h = fnv1a_u64(h, sp_d3.to_uint64() + sp_ev.to_uint64() + sp_in.to_uint64())

  // 8. De Morgan law via complement & union: ~(A & B) == (~A | ~B)
  let (_, _, _, d_a, _) = compile_min("(a|b)*ab(a|b)*")
  let (_, _, _, d_b, _) = compile_min("a(a|b)*b")
  let lhs = dfa_complement(dfa_product(d_a, d_b, 0))
  let rhs = dfa_product(dfa_complement(d_a), dfa_complement(d_b), 1)
  let (min_lhs, _) = minimize_dfa_hopcroft(lhs)
  let (min_rhs, _) = minimize_dfa_hopcroft(rhs)
  let (dm_eq, _) = dfa_are_equivalent(min_lhs, min_rhs)
  if !dm_eq {
    panic()
  }
  h = fnv1a_u64(h, min_lhs.num_states.to_uint64())

  // 9. Disjoint languages intersection MUST be empty!
  let (_, _, _, d_x, _) = compile_min("a(b|c)*d")
  let (_, _, _, d_y, _) = compile_min("a(c|e)*f")
  let inter_empty = dfa_product(d_x, d_y, 0)
  if dfa_shortest_accepted_len(inter_empty) != -1 {
    panic()
  }

  // 10. Structured comment-like pattern & negated class
  h = check_pair("#([^#])*#", "#([0-9a-r_.\\/])*#", true, ["##", "#abc#", "#a.b/0#", "#a#b#"], h)

  h
}
