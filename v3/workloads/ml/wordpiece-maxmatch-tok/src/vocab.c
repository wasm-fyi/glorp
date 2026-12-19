#include "wp.h"
#include "xxhash.h"
#include <string.h>

static uint32_t wp_insert_raw(WpVocab *v, const char *tok, size_t len) {
    if (v->vocab_size >= WP_MAX_VOCAB || v->arena_used + len + 1 > sizeof(v->arena)) {
        return WP_UNK_ID;
    }
    uint32_t id = v->vocab_size++;
    char *dst = v->arena + v->arena_used;
    memcpy(dst, tok, len);
    dst[len] = '\0';
    v->arena_used += (uint32_t)(len + 1);
    v->tokens[id] = dst;
    v->token_lens[id] = (uint8_t)len;

    uint64_t h = XXH64(dst, len, 0xB3A75001ULL);
    uint32_t mask = WP_HASH_CAP - 1u;
    uint32_t idx = (uint32_t)h & mask;
    for (uint32_t p = 0; p < WP_HASH_CAP; p++) {
        WpSlot *s = &v->slots[(idx + p) & mask];
        if (!s->occupied) {
            s->occupied = 1;
            s->hash = h;
            s->token_id = id;
            s->offset = (uint16_t)(dst - v->arena);
            s->len = (uint8_t)len;
            return id;
        }
        if (s->hash == h && s->len == len && memcmp(v->arena + s->offset, dst, len) == 0) {
            v->vocab_size--;
            return s->token_id;
        }
    }
    return WP_UNK_ID;
}

static const char *const BASE_TOKENS[] = {
    "[PAD]", "[UNK]", "[CLS]", "[SEP]", "[MASK]",
    ".", ",", "!", "?", ":", ";", "-", "_", "/", "(", ")", "[", "]", "\"", "'",
    "the", "of", "and", "to", "a", "in", "is", "it", "that", "for", "on", "with",
    "as", "was", "are", "by", "this", "from", "or", "an", "be", "at", "which",
    "have", "not", "we", "can", "use", "using", "used", "into", "over", "under",
    "model", "models", "token", "tokens", "sub", "word", "words", "text", "split",
    "encode", "decode", "prefix", "suffix", "match", "longest", "greedy", "table",
    "hash", "open", "address", "trie", "bert", "transform", "encode", "embed",
    "attention", "layer", "norm", "linear", "weight", "bias", "matrix", "vector",
    "simd", "wasm", "tail", "call", "runtime", "engine", "memory", "buffer",
    "cache", "index", "search", "query", "score", "rank", "beam", "prob", "log",
    "state", "graph", "node", "edge", "path", "tree", "root", "leaf", "branch",
    "packet", "frame", "stream", "byte", "bit", "mask", "shift", "fold", "check",
    "fast", "light", "clean", "pure", "zero", "import", "export", "multi", "value",
    "pre", "un", "re", "dis", "inter", "trans", "super", "anti", "auto", "micro",
    "macro", "hyper", "ultra", "meta", "infra", "proto", "net", "work", "compute",
    "system", "kernel", "driver", "port", "route", "switch", "flow", "rule",
    "parse", "lex", "ast", "eval", "compile", "opt", "code", "data", "struct",
    "type", "func", "loop", "iter", "next", "prev", "first", "last", "high", "low",
    "max", "min", "sum", "avg", "count", "size", "len", "cap", "offset", "stride",
    "real", "world", "bench", "verify", "exact", "match", "valid", "error", "safe",
    "vocab", "normal", "lower", "case", "space", "punct", "continu", "spec",
    "play", "back", "audio", "speech", "mel", "spec", "window", "hann", "fft",
    "##s", "##es", "##ed", "##ing", "##er", "##ers", "##est", "##ly", "##tion",
    "##ation", "##sion", "##ment", "##ness", "##able", "##ible", "##ity", "##ty",
    "##al", "##ial", "##ic", "##ical", "##ous", "##ive", "##ize", "##ise",
    "##ism", "##ist", "##ful", "##less", "##ward", "##hood", "##ship", "##ology",
    "##graph", "##gram", "##scope", "##meter", "##form", "##ware", "##work",
    "##base", "##net", "##code", "##data", "##token", "##word", "##piece",
    "##model", "##layer", "##norm", "##head", "##grad", "##loss", "##step",
    "##eval", "##train", "##test", "##bench", "##izer", "##izing", "##ized",
    "##ation", "##ator", "##ators", "##less", "##like", "##wise", "##fold",
    "##up", "##out", "##in", "##on", "##off", "##over", "##under", "##able",
    "##th", "##nd", "##rd", "##st", "##en", "##an", "##ian", "##ern", "##ary",
    "##ory", "##ive", "##ous", "##ious", "##eous", "##uous", "##ent", "##ant",
    "##ence", "##ance", "##ency", "##ancy", "##age", "##ure", "##ture", "##sure",
    "##dom", "##ling", "##let", "##ette", "##ish", "##y", "##ey", "##ie"
};

void wp_vocab_init(WpVocab *v) {
    memset(v, 0, sizeof(*v));
    size_t n_base = sizeof(BASE_TOKENS) / sizeof(BASE_TOKENS[0]);
    for (size_t i = 0; i < n_base; i++) {
        wp_insert_raw(v, BASE_TOKENS[i], strlen(BASE_TOKENS[i]));
    }
    // Single-character standalone tokens a-z and 0-9
    char buf[4];
    for (char c = 'a'; c <= 'z'; c++) {
        buf[0] = c;
        wp_insert_raw(v, buf, 1);
    }
    for (char c = '0'; c <= '9'; c++) {
        buf[0] = c;
        wp_insert_raw(v, buf, 1);
    }
    // Single-character ## continuation tokens ##a-##z and ##0-##9
    buf[0] = '#';
    buf[1] = '#';
    for (char c = 'a'; c <= 'z'; c++) {
        buf[2] = c;
        wp_insert_raw(v, buf, 3);
    }
    for (char c = '0'; c <= '9'; c++) {
        buf[2] = c;
        wp_insert_raw(v, buf, 3);
    }
}

int32_t wp_vocab_lookup(const WpVocab *v, const char *s, size_t len, bool is_cont) {
    if (len == 0 || len > WP_MAX_TOKEN_LEN) return -1;
    char tmp[WP_MAX_TOKEN_LEN + 4];
    size_t key_len = len;
    const char *key = s;
    if (is_cont) {
        tmp[0] = '#';
        tmp[1] = '#';
        memcpy(tmp + 2, s, len);
        key = tmp;
        key_len = len + 2;
    }

    uint64_t h = XXH64(key, key_len, 0xB3A75001ULL);
    uint32_t mask = WP_HASH_CAP - 1u;
    uint32_t idx = (uint32_t)h & mask;
    for (uint32_t p = 0; p < WP_HASH_CAP; p++) {
        const WpSlot *slot = &v->slots[(idx + p) & mask];
        if (!slot->occupied) return -1;
        if (slot->hash == h && slot->len == key_len &&
            memcmp(v->arena + slot->offset, key, key_len) == 0) {
            return (int32_t)slot->token_id;
        }
    }
    return -1;
}

const char *wp_vocab_token(const WpVocab *v, uint32_t id, uint8_t *out_len) {
    if (id >= v->vocab_size) {
        if (out_len) *out_len = 5;
        return "[UNK]";
    }
    if (out_len) *out_len = v->token_lens[id];
    return v->tokens[id];
}
