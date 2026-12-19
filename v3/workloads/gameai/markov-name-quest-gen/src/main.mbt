///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn build_chains() -> Array[MarkovChain3] {
  let elvish = [
    "aelindor", "thalorien", "lirael", "galadorn", "sylvaris", "vaelora", "eldarin",
    "nymeriel", "caladrel", "eryndor", "miravel", "falarion", "ithilien", "seraphine",
    "orielis", "celeborn", "voronwe", "anariel", "laurelin", "valarion",
  ]
  let nordic = [
    "bjornulf", "sigrid", "torvald", "astrid", "halvard", "freydis", "leifrik", "ulfric",
    "ragnhild", "gunnar", "skadi", "eirika", "harald", "svanhild", "kaldor", "thorkell",
    "ingrid", "rolfgar", "gudrun", "haakon",
  ]
  let draconic = [
    "ignarok", "vorthak", "zareth", "malakor", "pyraxia", "drakmor", "kalthar", "xarathis",
    "vorgrath", "syrak", "balerion", "vermith", "korvash", "azgalor", "mordrak", "nepharim",
    "rhazgor", "talonir", "zyrakis", "kaelthas",
  ]
  let imperial = [
    "aurelius", "cassian", "valeria", "octavian", "marcellus", "liviana", "tiberius",
    "claudius", "cornelia", "severus", "hadrian", "juliana", "maximus", "antonius",
    "flavia", "domitian", "serena", "vespasian", "lucienne", "corvinus",
  ]
  [
    MarkovChain3::train(elvish),
    MarkovChain3::train(nordic),
    MarkovChain3::train(draconic),
    MarkovChain3::train(imperial),
  ]
}

///|
pub fn benchmark() -> UInt64 {
  let chains = build_chains()
  let grammar = QuestGrammar::build()
  let rng = Rng::new(0x9E57_6E04_51A2_D3B4UL)
  let mut digest = 14695981039346656037UL

  // 1. Synthesize 64 phonotactically valid names across 4 cultures
  for i = 0; i < 64; i = i + 1 {
    let name = chains[i % chains.length()].generate(rng)
    digest = fnv_mix(digest, name.length().to_uint64())
    for j = 0; j < name.length(); j = j + 1 {
      digest = fnv_mix(digest, name[j].to_int().to_uint64())
    }
  }

  // 2. Expand 24 multi-stage procedural quests via weighted CFG + Markov names
  for q = 0; q < 24; q = q + 1 {
    let out = grammar.expand_quest(chains, rng)
    digest = fnv_mix(digest, out.difficulty.to_uint64())
    digest = fnv_mix(digest, out.rule_trace)
    digest = fnv_mix(digest, out.text.length().to_uint64())
    for j = 0; j < out.text.length(); j = j + 1 {
      digest = fnv_mix(digest, out.text[j].to_uint64())
    }
  }

  digest
}
