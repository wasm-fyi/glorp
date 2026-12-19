// ============================================================================
// Training & Evaluation Multilingual/Code/JSON UTF-8 Corpus
// ============================================================================

fn build_train_corpus() -> Array[String] {
  [
    "The quick brown fox jumps over the lazy dog, and it's not stopping yet!",
    "We've verified that byte-level BPE tokenizers handle contractions: I'm, don't, we'll, they're, couldn't.",
    "fn compute_attention(query: Array[Double], key: Array[Double]) -> Double { let mut acc = 0.0; acc }",
    "fn tree_search(node: Int, depth: Int) -> Int { if depth == 0 { node } else { tree_search(node + 1, depth - 1) } }",
    "{\"model\":\"gpt-bpe\",\"version\":4,\"vocab_size\":512,\"unicode\":true,\"tokens\":[\"hello\",\"world\"]}",
    "{\"status\":200,\"latency_ms\":12.45,\"region\":\"us-west-2\",\"cache_hit\":true}",
    "Attention is all you need: query, key, value projections and softmax normalization over sequence lengths.",
    "Café, résumé, naïve, façade — UTF-8 multibyte normalization and lossless round-trip verification.",
    "東京・大阪・京都の自然言語処理パイプラインとトークナイザー評価。",
    "Diagnostics: 🚀 latency=4ms, 🧠 tokens=128, 🔬 accuracy=99.98%, ✅ checksum_ok!",
  ]
}

fn build_eval_corpus() -> Array[String] {
  [
    "I'm sure we'll decode every UTF-8 byte without loss, won't we?",
    "fn benchmark_bpe(input: String, merges: Int) -> UInt64 { let ids = encode(input); ids.length().to_uint64() }",
    "{\"event\":\"tokenize\",\"bytes\":256,\"roundtrip\":true,\"emoji\":\"🚀🧠🔬\"}",
    "Les modèles de langage utilisent le codage par paires d'octets: café, naïve, résumé!",
    "東京のモデル評価: byte-level BPE preserves 100% of arbitrary bytes including \n\t  whitespace.",
    "Numbers 1234567890, contractions you're/she'd/he's, symbols @#$%^&*()_+[]{}|;:',.<>/?!",
  ]
}
