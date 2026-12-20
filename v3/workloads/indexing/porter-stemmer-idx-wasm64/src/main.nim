{.push checks: off.}

import stemmer, lexicon

proc glorp_heap_reset() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}

var g_lex: Lexicon

const CANONICAL_VECTORS = [
  ("caresses", "caress"), ("ponies", "poni"), ("ties", "ti"), ("caress", "caress"),
  ("cats", "cat"), ("feed", "feed"), ("agreed", "agre"), ("plastered", "plaster"),
  ("bled", "bled"), ("motoring", "motor"), ("sing", "sing"), ("conflated", "conflat"),
  ("troubled", "troubl"), ("sized", "size"), ("hopping", "hop"), ("tanned", "tan"),
  ("falling", "fall"), ("hissing", "hiss"), ("fizzed", "fizz"), ("failing", "fail"),
  ("filing", "file"), ("happy", "happi"), ("sky", "sky"), ("relational", "relat"),
  ("conditional", "condit"), ("rational", "ration"), ("valenci", "valenc"),
  ("hesitanci", "hesit"), ("digitizer", "digit"), ("conformabli", "conform"),
  ("radicalli", "radic"), ("differentli", "differ"), ("vileli", "vile"),
  ("analogousli", "analog"), ("vietnamization", "vietnam"), ("predication", "predic"),
  ("operator", "oper"), ("feudalism", "feudal"), ("decisiveness", "decis"),
  ("hopefulness", "hope"), ("callousness", "callous"), ("formaliti", "formal"),
  ("sensitiviti", "sensit"), ("sensibiliti", "sensibl"), ("triplicate", "triplic"),
  ("formative", "form"), ("formalize", "formal"), ("electriciti", "electr"),
  ("electrical", "electr"), ("hopeful", "hope"), ("goodness", "good"),
  ("revival", "reviv"), ("allowance", "allow"), ("inference", "infer"),
  ("airliner", "airlin"), ("gyroscopic", "gyroscop"), ("adjustable", "adjust"),
  ("defensible", "defens"), ("irritant", "irrit"), ("replacement", "replac"),
  ("adjustment", "adjust"), ("dependent", "depend"), ("adoption", "adopt"),
  ("homologou", "homolog"), ("communism", "commun"), ("activate", "activ"),
  ("angulariti", "angular"), ("homologous", "homolog"), ("effective", "effect"),
  ("bowdlerize", "bowdler"), ("probate", "probat"), ("rate", "rate"),
  ("cease", "ceas"), ("controll", "control"), ("roll", "roll")
]

const CORPUS_DOCS = [
  "Computational indexing organizes inverted postings and compresses sequential differences efficiently.",
  "Optimizing retrieval engines requires balancing compression ratios against random access decoding latencies.",
  "Morphological normalization conflates inflected derivatives into canonical root stems before indexing.",
  "Stemming algorithms remove plurals, participles, and derivational suffixes across English vocabularies.",
  "Relational databases evaluate predicates over sorted dictionaries and compressed columnar blocks.",
  "Distributed search clusters partition collections across shards while maintaining global term statistics.",
  "Tokenizers split punctuation boundaries and normalize uppercase characters prior to stemming passes.",
  "Lexicon lookups hash stemmed identifiers into compact open addressing tables with linear probing.",
  "Evaluating query relevance combines term frequencies with inverse document frequencies during ranking.",
  "Linguistic analyzers normalize capitalization, diacritics, and irregular morphological transformations.",
  "Incremental indexers merge immutable segments through background compaction and deduplication.",
  "Operational monitoring observes query latencies, cache hits, allocation rates, and throughput.",
  "Engineers construct deterministic benchmarks to validate correctness across heterogeneous runtimes.",
  "Structural transformations convert nested expressions into canonical representations for optimization.",
  "Compressors exploit skewed Zipfian distributions where frequent terms exhibit tiny posting gaps.",
  "Randomized hashing distributes keys uniformly across buckets without pathological clustering."
]

proc fnv1aU64(hIn: uint64, v: uint64): uint64 {.inline.} =
  var h = hIn
  for b in 0 ..< 8:
    h = (h xor ((v shr uint64(b * 8)) and 0xFF'u64)) * 1099511628211'u64
  h

proc isAlpha(ch: char): bool {.inline.} =
  (ch >= 'a' and ch <= 'z') or (ch >= 'A' and ch <= 'Z')

proc toLower(ch: char): char {.inline.} =
  if ch >= 'A' and ch <= 'Z': char(ord(ch) + 32) else: ch

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  initLexicon(g_lex)

  var h = 14695981039346656037'u64
  var w: StemWord

  # 1. Verify canonical Porter 1980 test vectors
  for i in 0 ..< CANONICAL_VECTORS.len:
    setWord(w, CANONICAL_VECTORS[i][0])
    porterStem(w)
    if not eqStr(w, CANONICAL_VECTORS[i][1]):
      return 0'u64
    h = fnv1aU64(h, hashWord(w))

  # 2. Stream token corpus across 64 synthesized docs (4 passes with variations)
  for rep in 0 ..< 4:
    for d in 0 ..< CORPUS_DOCS.len:
      let docId = int32(rep * CORPUS_DOCS.len + d)
      let text = CORPUS_DOCS[d]
      var tokLen = 0
      for i in 0 .. text.len:
        let ch = if i < text.len: text[i] else: ' '
        if isAlpha(ch):
          if tokLen < MAX_WORD_LEN:
            w.chars[tokLen] = toLower(ch)
            inc tokLen
        else:
          if tokLen > 0:
            w.len = tokLen
            porterStem(w)
            insertToken(g_lex, w, docId)
            tokLen = 0

  # Also stem every canonical vector into lexicon
  for i in 0 ..< CANONICAL_VECTORS.len:
    setWord(w, CANONICAL_VECTORS[i][0])
    porterStem(w)
    insertToken(g_lex, w, int32(64 + (i and 7)))

  h = fnv1aU64(h, uint64(g_lex.uniqueStems))
  h = fnv1aU64(h, uint64(g_lex.totalTokens))

  for i in 0 ..< LEX_CAP:
    if g_lex.entries[i].occupied:
      h = fnv1aU64(h, uint64(i))
      h = fnv1aU64(h, g_lex.entries[i].hash)
      h = fnv1aU64(h, uint64(g_lex.entries[i].totalFreq) or (uint64(g_lex.entries[i].docFreq) shl 32))

  h
