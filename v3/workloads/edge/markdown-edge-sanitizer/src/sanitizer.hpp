#ifndef SANITIZER_HPP
#define SANITIZER_HPP

#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"

extern "C" {
#include "md4c.h"
int32_t md_guard_nesting(int32_t depth, int32_t max_depth);
int32_t md_guard_url_scheme(int32_t scheme_code);
int32_t md_guard_raw_html(int32_t tag_risk_code);
uint64_t md_tail_walk_hash(const uint32_t *nodes, int32_t idx, int32_t count, uint64_t acc);
}

enum class NodeKind : uint16_t {
    Doc = 0,
    Heading,
    Paragraph,
    BlockQuote,
    Ul,
    Ol,
    Li,
    CodeBlock,
    Table,
    Thead,
    Tbody,
    Tr,
    Th,
    Td,
    Hr,
    Em,
    Strong,
    Del,
    CodeSpan,
    Link,
    Img,
    Text,
    Br,
    SoftBr,
    Entity,
    DroppedUnsafe,
};

struct AstNode {
    NodeKind kind;
    uint16_t flags;     // heading level, align, task_checked, tight, is_img, etc.
    uint32_t extra;     // ol start, etc.
    uint32_t text_off;
    uint32_t text_len;
    uint32_t attr_off;  // href/src/lang offset in string arena
    uint32_t attr_len;
    uint32_t title_off;
    uint32_t title_len;
    int32_t first_child;
    int32_t last_child;
    int32_t next_sibling;
};

struct StrBuf {
    char *data;
    uint32_t len;
    uint32_t cap;

    void init(uint32_t initial_cap);
    void append(const char *s, uint32_t n);
    void append_cstr(const char *s);
    void append_char(char c);
    uint32_t intern(const char *s, uint32_t n);
};

struct SanitizeStats {
    uint32_t docs_parsed;
    uint32_t blocks_built;
    uint32_t spans_built;
    uint32_t unsafe_urls_blocked;
    uint32_t unsafe_html_stripped;
    uint32_t nesting_caps_triggered;
    uint32_t tables_rendered;
    uint32_t code_blocks_rendered;
    uint32_t links_rendered;
    uint32_t images_rendered;
};

struct AstDoc {
    AstNode *nodes;
    int32_t node_count;
    int32_t node_cap;
    int32_t stack[64];
    int32_t stack_top;
    int32_t max_depth;
    bool depth_capped;
    StrBuf arena;
    SanitizeStats *stats;

    void init(SanitizeStats *st, int32_t max_nesting);
    int32_t alloc_node(NodeKind k);
    void push_container(int32_t idx);
    void pop_container();
};

bool parse_markdown_to_ast(const char *md, size_t len, AstDoc &doc, int32_t max_depth);
void render_sanitized_html(const AstDoc &doc, StrBuf &out, SanitizeStats &stats);
uint64_t hash_ast_summary(const AstDoc &doc);

struct CorpusDoc {
    const char *name;
    const char *markdown;
    uint32_t len;
};

uint32_t get_corpus_docs(const CorpusDoc **out_docs);

#endif
