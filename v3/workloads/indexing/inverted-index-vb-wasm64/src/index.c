#include "index.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

static const char *const k_vocab[VOCAB_SIZE] = {
    "algorithm", "allocator", "alpha", "anchor", "archive", "arena", "array", "ast",
    "atomic", "attribute", "automaton", "avl", "balance", "bandwidth", "barrier", "batch",
    "beacon", "benchmark", "binary", "bitmap", "bitset", "block", "bloom", "branch",
    "bridge", "bucket", "buffer", "build", "bundle", "byte", "cache", "calendar",
    "callback", "canary", "capacity", "cascade", "catalog", "centroid", "chain", "channel",
    "checkpoint", "checksum", "chunk", "cipher", "circuit", "clause", "client", "clock",
    "cluster", "codec", "column", "commit", "compact", "compare", "compile", "compress",
    "compute", "concat", "concurrent", "config", "conflict", "connect", "console", "constant",
    "context", "contour", "control", "convert", "cookie", "corpus", "counter", "cursor",
    "cycle", "daemon", "database", "datagram", "datum", "deadlock", "decode", "default",
    "deflate", "degree", "delta", "dense", "depth", "deque", "derive", "descent",
    "digest", "direct", "dispatch", "distance", "domain", "dominator", "double", "drain",
    "driver", "duplex", "dynamic", "edge", "element", "emit", "encode", "endian",
    "engine", "entity", "entropy", "epoch", "epsilon", "equal", "error", "escape",
    "eval", "event", "exact", "exclude", "execute", "expand", "export", "extend",
    "extract", "factor", "failure", "feature", "filter", "finite", "fixed", "flag",
    "float", "flush", "forest", "format", "forward", "frame", "freeze", "frontier",
    "function", "fusion", "gallop", "garbage", "gateway", "gauge", "gather", "generic",
    "global", "golomb", "gradient", "graph", "greedy", "grid", "group", "guard",
    "handle", "hash", "header", "heap", "height", "helper", "heuristic", "hidden",
    "history", "huffman", "hybrid", "hyper", "index", "indirect", "infer", "inline",
    "input", "insert", "integer", "intent", "intern", "interval", "inverse", "invert",
    "iterate", "jaccard", "journal", "kdtree", "kernel", "key", "keyword", "kmeans",
    "kmp", "label", "lambda", "latency", "lattice", "layer", "layout", "leaf",
    "ledger", "lemma", "length", "lexicon", "linear", "linker", "list", "literal",
    "liveness", "loader", "local", "lock", "lookup", "loop", "lower", "lsh",
    "lz77", "macro", "magic", "malloc", "manifest", "mantissa", "mapper", "margin",
    "marker", "matrix", "median", "memory", "merge", "mesh", "metric", "minhash",
    "mirror", "model", "module", "modulo", "monitor", "monoid", "morph", "murmur",
    "mutex", "narrow", "native", "nearest", "negate", "neighbor", "network", "ngram",
    "node", "noise", "norm", "normal", "null", "number", "object", "offset",
    "opcode", "open", "operand", "operator", "optimal", "oracle", "order", "origin"
};

const char *vocab_word(uint32_t id) {
    return k_vocab[id % VOCAB_SIZE];
}

double bm25_tf_score(double idf, uint32_t tf, uint32_t doc_len, double avg_dl) {
    const double k1 = 1.2;
    const double b = 0.75;
    double dtf = (double)tf;
    double norm = k1 * (1.0 - b + b * ((double)doc_len / avg_dl));
    return idf * (dtf * (k1 + 1.0)) / (dtf + norm);
}

typedef struct {
    uint32_t doc_id;
    uint16_t tf;
} RawPosting;

const TermEntry *lookup_term(const InvertedIndex *idx, const char *term, size_t len) {
    uint32_t h = XXH32(term, len, 0x9E3779B9u);
    uint32_t mask = DICT_CAP - 1u;
    uint32_t slot = h & mask;
    for (uint32_t s = 0; s < DICT_CAP; s++) {
        const TermEntry *e = &idx->dict[slot];
        if (!e->occupied) return NULL;
        if (e->hash == h && e->term_len == (uint16_t)len && memcmp(e->term, term, len) == 0) {
            return e;
        }
        slot = (slot + 1u) & mask;
    }
    return NULL;
}

static TermEntry *insert_term(InvertedIndex *idx, const char *term, size_t len) {
    uint32_t h = XXH32(term, len, 0x9E3779B9u);
    uint32_t mask = DICT_CAP - 1u;
    uint32_t slot = h & mask;
    for (uint32_t s = 0; s < DICT_CAP; s++) {
        TermEntry *e = &idx->dict[slot];
        if (!e->occupied) {
            e->occupied = 1;
            e->hash = h;
            e->term_len = (uint16_t)len;
            memcpy(e->term, term, len);
            e->term[len] = '\0';
            e->df = 0;
            e->blob_off = 0;
            e->blob_len = 0;
            e->idf = 0.0;
            e->upper_bound = 0.0;
            idx->term_count++;
            return e;
        }
        if (e->hash == h && e->term_len == (uint16_t)len && memcmp(e->term, term, len) == 0) {
            return e;
        }
        slot = (slot + 1u) & mask;
    }
    return NULL;
}

void build_inverted_index(InvertedIndex *idx) {
    memset(idx->dict, 0, sizeof(idx->dict));
    idx->term_count = 0;
    idx->blob_cap = 262144u;
    idx->blob_arena = (uint8_t *)glorp_malloc(idx->blob_cap);
    idx->blob_used = 0;

    /* Per-term raw posting buffers */
    RawPosting *postings[VOCAB_SIZE];
    uint32_t counts[VOCAB_SIZE];
    uint32_t caps[VOCAB_SIZE];
    for (uint32_t t = 0; t < VOCAB_SIZE; t++) {
        caps[t] = 64;
        counts[t] = 0;
        postings[t] = (RawPosting *)glorp_malloc(caps[t] * sizeof(RawPosting));
    }

    uint64_t rng = 0x564259544557414EULL;
    uint32_t total_dl = 0;

    for (uint32_t d = 0; d < NUM_DOCS; d++) {
        uint32_t cluster = (d >> 5) & 7u; /* 8 topic clusters */
        uint32_t n_unique = 18u + (uint32_t)(glorp_splitmix64(&rng) % 24u);
        uint32_t dl = 0;
        uint16_t seen_tf[VOCAB_SIZE];
        memset(seen_tf, 0, sizeof(seen_tf));

        for (uint32_t k = 0; k < n_unique; k++) {
            uint64_t r = glorp_splitmix64(&rng);
            uint32_t tid;
            if ((r & 3u) != 0) {
                /* Topic-biased Zipfian draw within cluster */
                uint32_t base = cluster * 32u;
                uint32_t off = (uint32_t)((r >> 2) % 32u);
                if (((r >> 8) & 1u) != 0) off &= 7u;
                tid = (base + off) % VOCAB_SIZE;
            } else {
                /* Global skewed draw */
                uint32_t u = (uint32_t)((r >> 2) % 256u);
                tid = ((u * u) >> 8) % VOCAB_SIZE;
            }
            uint16_t tf = 1u + (uint16_t)((r >> 16) % 5u);
            if (seen_tf[tid] == 0) {
                seen_tf[tid] = tf;
                dl += tf;
            }
        }
        idx->doc_len[d] = (uint16_t)dl;
        total_dl += dl;

        for (uint32_t t = 0; t < VOCAB_SIZE; t++) {
            if (seen_tf[t] > 0) {
                if (counts[t] >= caps[t]) {
                    caps[t] *= 2;
                    postings[t] = (RawPosting *)glorp_realloc(postings[t], caps[t] * sizeof(RawPosting));
                }
                postings[t][counts[t]].doc_id = d;
                postings[t][counts[t]].tf = seen_tf[t];
                counts[t]++;
            }
        }
    }

    idx->avg_dl = (double)total_dl / (double)NUM_DOCS;

    /* Encode VByte delta-gap blobs and compute BM25 IDF & upper bounds */
    for (uint32_t t = 0; t < VOCAB_SIZE; t++) {
        const char *w = k_vocab[t];
        TermEntry *te = insert_term(idx, w, strlen(w));
        if (!te) continue;

        uint32_t n = counts[t];
        te->df = n;
        if (n == 0) {
            te->idf = 0.0;
            te->upper_bound = 0.0;
            continue;
        }
        double idf = log(((double)NUM_DOCS - (double)n + 0.5) / ((double)n + 0.5) + 1.0);
        te->idf = idf;

        te->blob_off = idx->blob_used;
        uint32_t prev_doc = 0;
        double max_score = 0.0;

        for (uint32_t i = 0; i < n; i++) {
            uint32_t doc_id = postings[t][i].doc_id;
            uint32_t tf = postings[t][i].tf;
            uint32_t delta = (i == 0) ? doc_id : (doc_id - prev_doc - 1u);
            prev_doc = doc_id;

            if (idx->blob_used + 16u > idx->blob_cap) {
                idx->blob_cap *= 2u;
                idx->blob_arena = (uint8_t *)glorp_realloc(idx->blob_arena, idx->blob_cap);
            }
            idx->blob_used += vbyte_encode_u32(idx->blob_arena + idx->blob_used, delta);
            idx->blob_used += vbyte_encode_u32(idx->blob_arena + idx->blob_used, tf);

            double s = bm25_tf_score(idf, tf, idx->doc_len[doc_id], idx->avg_dl);
            if (s > max_score) max_score = s;
        }
        te->blob_len = idx->blob_used - te->blob_off;
        te->upper_bound = max_score;
    }

    for (uint32_t t = 0; t < VOCAB_SIZE; t++) {
        glorp_free(postings[t]);
    }
}
