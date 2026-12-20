module types;

const uint MAX_NODES = 1024;
const uint MAX_ANCHORS = 128;
const uint MAX_DOCS = 16;
const uint MAX_INDENT_STACK = 64;
const uint STR_POOL_CAP = 32768;

enum TokenKind : int {
    TOK_EOF,
    TOK_DOC_START,
    TOK_DOC_END,
    TOK_SEQ_DASH,
    TOK_MAP_COLON,
    TOK_KEY_QMARK,
    TOK_FLOW_LBRACK,
    TOK_FLOW_RBRACK,
    TOK_FLOW_LBRACE,
    TOK_FLOW_RBRACE,
    TOK_FLOW_COMMA,
    TOK_ANCHOR,
    TOK_ALIAS,
    TOK_TAG,
    TOK_SCALAR_PLAIN,
    TOK_SCALAR_SINGLE,
    TOK_SCALAR_DOUBLE,
    TOK_SCALAR_LITERAL,
    TOK_SCALAR_FOLDED,
    TOK_ERROR,
}

enum FlowMode : int {
    FLOW_NONE,
    FLOW_SEQ,
    FLOW_MAP,
}

struct LexState {
    uint pos;
    uint line;
    uint indent;
    bool at_line_start;
    int flow_depth;
}

struct Token {
    TokenKind kind;
    uint start;
    uint len;
    uint indent;
    uint line;
    uint pool_off;
    uint pool_len;
    bool has_pool;
}

// Multi-value return tuple from lexer
struct TokenState {
    Token tok;
    LexState state;
}

enum NodeKind : int {
    YAML_NULL,
    YAML_BOOL,
    YAML_INT,
    YAML_FLOAT,
    YAML_STR,
    YAML_SEQ,
    YAML_MAP,
}

enum ScalarStyle : int {
    STYLE_NONE,
    STYLE_PLAIN,
    STYLE_SINGLE,
    STYLE_DOUBLE,
    STYLE_LITERAL,
    STYLE_FOLDED,
}

struct StrRef {
    uint off;
    uint len;
}

struct YamlNode {
    NodeKind kind;
    ScalarStyle style;
    StrRef text;
    StrRef key;       // non-empty when entry is a map key-value pair child
    StrRef tag;
    StrRef anchor;
    bool bool_val;
    long int_val;
    double float_val;
    int parent;
    int first_child;
    int last_child;
    int next_sibling;
    uint child_count;
}

struct AnchorEntry {
    StrRef name;
    int node_id;
}

struct IndentFrame {
    NodeKind kind;
    uint indent;
    int container_id;
}

struct YamlStream {
    YamlNode[MAX_NODES] nodes;
    uint num_nodes;

    int[MAX_DOCS] doc_roots;
    uint num_docs;

    AnchorEntry[MAX_ANCHORS] anchors;
    uint num_anchors;

    char[STR_POOL_CAP] pool;
    uint pool_len;

    uint literal_count;
    uint folded_count;
    uint alias_count;
    uint merge_count;
    uint flow_count;
}

// Multi-value return tuple from parser routines
struct ParseOutcome {
    int node_id;
    LexState state;
}

fn void stream_reset(YamlStream* ys) {
    ys.num_nodes = 0;
    ys.num_docs = 0;
    ys.num_anchors = 0;
    ys.pool_len = 0;
    ys.literal_count = 0;
    ys.folded_count = 0;
    ys.alias_count = 0;
    ys.merge_count = 0;
    ys.flow_count = 0;
}

fn StrRef pool_push_bytes(YamlStream* ys, char* src, uint len) {
    if (len == 0) return { 0, 0 };
    if (ys.pool_len + len > STR_POOL_CAP) return { 0, 0 };
    uint off = ys.pool_len;
    for (uint i = 0; i < len; i++) {
        ys.pool[off + i] = src[i];
    }
    ys.pool_len += len;
    return { off, len };
}

fn bool strref_eq(YamlStream* ys, StrRef a, StrRef b) {
    if (a.len != b.len) return false;
    for (uint i = 0; i < a.len; i++) {
        if (ys.pool[a.off + i] != ys.pool[b.off + i]) return false;
    }
    return true;
}

fn bool strref_eq_lit(YamlStream* ys, StrRef a, char* lit, uint lit_len) {
    if (a.len != lit_len) return false;
    for (uint i = 0; i < lit_len; i++) {
        if (ys.pool[a.off + i] != lit[i]) return false;
    }
    return true;
}

fn int alloc_yaml_node(YamlStream* ys, NodeKind kind) {
    if (ys.num_nodes >= MAX_NODES) return -1;
    int id = (int)ys.num_nodes++;
    ys.nodes[id] = {
        .kind = kind,
        .style = STYLE_NONE,
        .text = { 0, 0 },
        .key = { 0, 0 },
        .tag = { 0, 0 },
        .anchor = { 0, 0 },
        .bool_val = false,
        .int_val = 0,
        .float_val = 0.0,
        .parent = -1,
        .first_child = -1,
        .last_child = -1,
        .next_sibling = -1,
        .child_count = 0,
    };
    return id;
}

fn void append_child(YamlStream* ys, int parent, int child) {
    if (parent < 0 || child < 0) return;
    ys.nodes[child].parent = parent;
    ys.nodes[child].next_sibling = -1;
    if (ys.nodes[parent].first_child < 0) {
        ys.nodes[parent].first_child = child;
    } else {
        int last = ys.nodes[parent].last_child;
        ys.nodes[last].next_sibling = child;
    }
    ys.nodes[parent].last_child = child;
    ys.nodes[parent].child_count++;
}
