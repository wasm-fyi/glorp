module types;

extern (C) @nogc nothrow:

enum uint VOCAB_SIZE = 2048;
enum uint NUM_DOCS = 640;
enum uint BLOCK_SIZE = 32;
enum uint MAX_DOC_TERMS = 48;
enum uint MAX_QUERY_TERMS = 24;
enum uint TOP_K = 10;
enum uint SENTINEL_DOC = 0xFFFFFFFFu;

struct SparseEntry {
    uint term_id;
    ubyte weight; // quantized SPLADE weight in 1..255
}

struct SparseDoc {
    uint doc_id;
    uint len;
    SparseEntry[MAX_DOC_TERMS] terms;
}

struct PostingBlock {
    uint max_doc;
    uint count;
    ubyte block_max;
    uint offset; // index into posting list arrays
}

struct PostingList {
    uint term_id;
    uint num_postings;
    uint num_blocks;
    ubyte global_max;
    uint* doc_ids;
    ubyte* weights;
    PostingBlock* blocks;
}

struct InvertedIndex {
    uint num_docs;
    uint vocab_size;
    PostingList* lists;
}

struct ScoredDoc {
    uint doc_id;
    uint score;
}

struct QueryCursor {
    const(PostingList)* list;
    ubyte q_weight;
    uint block_idx;
    uint pos;
    uint cur_doc;
    ubyte cur_weight;
    uint upper_bound; // q_weight * global_max
}

// External C runtime / shim / SIMD helpers
void glorp_heap_reset();
void* glorp_malloc(size_t size);
void* glorp_calloc(size_t nmemb, size_t size);
void glorp_free(void* ptr);
ulong XXH64(const(void)* input, size_t length, ulong seed);

ubyte splade_block_max_simd(const(ubyte)* weights, uint count);
uint splade_quantized_dot_simd(const(ubyte)* doc_w, const(ubyte)* query_w, uint count);
uint splade_batch_score_u8(const(ubyte)* weights, uint count, uint q_weight, uint* out_scores);
