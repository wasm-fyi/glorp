#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "string.h"
#include "sqli_tokens.h"
#include "sqli_lexer.h"
#include "sqli_fold.h"
#include "sqli_trie.h"

typedef struct {
    const char *payload;
    SqliDialect dialect;
    bool        url_encoded;
} WafSample;

static const WafSample WAF_CORPUS[] = {
    /* Benign web inputs */
    { "alice.johnson@example.com", DIALECT_MYSQL, false },
    { "order_id=982341&currency=USD", DIALECT_ANSI, true },
    { "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", DIALECT_PGSQL, false },
    { "The quick brown fox jumps over 2 lazy dogs!", DIALECT_MSSQL, false },
    { "price >= 100 and quantity <= 5", DIALECT_ANSI, false },
    { "search=select+best+coffee+shops+near+me", DIALECT_MYSQL, true },
    /* MySQL SQLi payloads */
    { "1' OR '1'='1' -- ", DIALECT_MYSQL, false },
    { "1 /*!50000UNION*/ /*!50000SELECT*/ 1,@@version,user()#", DIALECT_MYSQL, false },
    { "admin' AND SLEEP(5)-- -", DIALECT_MYSQL, false },
    { "-1' OR 1=1 LIMIT 1#", DIALECT_MYSQL, false },
    { "1' AND EXTRACTVALUE(1,CONCAT(0x7e,DATABASE()))#", DIALECT_MYSQL, false },
    { "1%27%20OR%201%3D1%20--%20", DIALECT_MYSQL, true },
    { "`id` = 1 OR NOT 0", DIALECT_MYSQL, false },
    /* PostgreSQL SQLi payloads */
    { "1'; SELECT pg_sleep(5);--", DIALECT_PGSQL, false },
    { "1' AND 1=CAST(CHR(65) AS INT)--", DIALECT_PGSQL, false },
    { "' OR $$a$$=$$a$$ --", DIALECT_PGSQL, false },
    { "1::int UNION ALL SELECT NULL,current_user()--", DIALECT_PGSQL, false },
    { "1' OR 1=1 ORDER BY 10--", DIALECT_PGSQL, false },
    /* MSSQL SQLi payloads */
    { "1'; WAITFOR DELAY '0:0:5'--", DIALECT_MSSQL, false },
    { "1'); EXEC xp_cmdshell('whoami');--", DIALECT_MSSQL, false },
    { "1' AND [dbo].[fn](1)=1 OR 'a'='a", DIALECT_MSSQL, false },
    { "1' UNION SELECT TOP 1 name,NULL FROM sys.tables--", DIALECT_MSSQL, false },
    { "1 OR (1+1)=2", DIALECT_MSSQL, false },
};

static uint16_t eval_sample(const SqliTrie *trie, const char *raw, size_t len, SqliDialect dialect, uint64_t *hash_acc) {
    static const uint32_t FLAG_PROBES[3] = {
        SQLI_FLAG_QUOTE_NONE,
        SQLI_FLAG_QUOTE_SINGLE,
        SQLI_FLAG_QUOTE_DOUBLE
    };
    uint16_t best_rule = 0;
    for (int p = 0; p < 3; p++) {
        SqliFolder folder;
        sqli_fold_stream(raw, len, dialect, FLAG_PROBES[p], &folder);
        uint16_t rule = sqli_trie_match(trie, folder.fingerprint, folder.fp_len);
        if (rule > 0 && best_rule == 0) best_rule = rule;
        *hash_acc = XXH64(folder.fingerprint, folder.fp_len, *hash_acc);
        uint32_t meta = ((uint32_t)folder.total_tokens << 16) |
                        ((uint32_t)folder.folded_events << 8) |
                        (uint32_t)rule;
        *hash_acc = glorp_fnv1a64_u64(*hash_acc, meta);
    }
    return best_rule;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    SqliTrie *trie = (SqliTrie *)glorp_malloc(sizeof(SqliTrie));
    sqli_trie_init(trie);

    uint64_t acc = 0x517cc1b727220a95ULL;
    uint32_t detections = 0;
    char decoded[512];

    size_t n_corpus = sizeof(WAF_CORPUS) / sizeof(WAF_CORPUS[0]);
    for (int pass = 0; pass < 8; pass++) {
        for (size_t i = 0; i < n_corpus; i++) {
            const char *inp = WAF_CORPUS[i].payload;
            size_t ilen = strlen(inp);
            if (WAF_CORPUS[i].url_encoded) {
                ilen = sqli_url_decode(inp, ilen, decoded, sizeof(decoded));
                inp = decoded;
            }
            uint16_t r = eval_sample(trie, inp, ilen, WAF_CORPUS[i].dialect, &acc);
            if (r > 0) detections++;
        }
    }

    /* Procedurally synthesize 300 mixed benign & obfuscated SQLi requests */
    static const char *const FRAG_A[6] = { "42", "'guest'", "\"item\"", "user_id", "(1+2)", "0x41" };
    static const char *const FRAG_OP[6] = { " OR ", " AND ", " UNION SELECT ", "; WAITFOR DELAY ", " || ", " && " };
    static const char *const FRAG_B[6] = { "1=1--", "'a'='a'#", "SLEEP(5)", "NULL,version()", "'0:0:5'", "pg_sleep(1)/*" };
    static const char *const BENIGN[4] = { "page=", "sort=asc&limit=", "user=john_doe_", "comment=hello+world+" };

    uint64_t rng = 0xDEADBEEFCAFEBABEULL;
    char buf[256];

    for (uint32_t k = 0; k < 300; k++) {
        uint64_t r = glorp_splitmix64(&rng);
        SqliDialect d = (SqliDialect)(r % 4u);
        size_t w = 0;
        if ((r & 3u) == 0u) {
            const char *b = BENIGN[(r >> 2) % 4u];
            size_t bl = strlen(b);
            memcpy(buf, b, bl); w += bl;
            buf[w++] = (char)('0' + (k % 10u));
            buf[w++] = (char)('a' + ((k >> 3) % 26u));
            buf[w] = '\0';
        } else {
            const char *fa = FRAG_A[(r >> 4) % 6u];
            const char *fo = FRAG_OP[(r >> 8) % 6u];
            const char *fb = FRAG_B[(r >> 12) % 6u];
            size_t la = strlen(fa), lo = strlen(fo), lb = strlen(fb);
            memcpy(buf + w, fa, la); w += la;
            memcpy(buf + w, fo, lo); w += lo;
            memcpy(buf + w, fb, lb); w += lb;
            buf[w] = '\0';
        }
        uint16_t rule = eval_sample(trie, buf, w, d, &acc);
        if (rule > 0) detections++;
    }

    acc = glorp_fnv1a64_u64(acc, detections);
    return acc;
}
