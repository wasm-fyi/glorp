#include "ast.hpp"
#include "lexer.hpp"
#include "pratt_parser.hpp"
#include <stdint.h>
#include <string.h>

extern "C" {
#include "glorp_shim.h"
#include "xxhash.h"
}

using namespace py312;

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static const char *const kPythonModules[] = {
    // Module 0: PEP 701 nested f-strings + Pratt exprs + INDENT/DEDENT
    "class MetricFormatter:\n"
    "    def __init__(self, precision: int = 3) -> None:\n"
    "        self.precision = precision\n"
    "        self.tags = {\"env\": \"prod\", \"tier\": \"edge\"}\n"
    "\n"
    "    def render(self, rows: list, limit: int = 10) -> str:\n"
    "        total = (\n"
    "            sum([r * 1.5 for r in rows if r > 0])\n"
    "            + (0x100 if limit >= 10 else 0b1010)\n"
    "        )\n"
    "        summary = f\"rows={len(rows)} \" f\"val={total:.{self.precision}f}\"\n"
    "        nested = f\"outer: {f'inner: {self.tags[\"env\"]} / {total=}'}\"\n"
    "        if total > 100.0:\n"
    "            if (v := total // 2) > 60:\n"
    "                return f\"{summary} | {nested} | hi={v!r}\"\n"
    "            else:\n"
    "                return f\"{summary} | mid\"\n"
    "        return nested\n",

    // Module 1: match/case + async def + multiline parens + bitwise/power precedence
    "async def dispatch_event(event: dict, scale: float) -> int:\n"
    "    mask = (1 << 8) | (0x0f ^ 0x05) & 0xff\n"
    "    score = 2 ** 3 ** 2 - scale * 1.25\n"
    "    match event[\"kind\"]:\n"
    "        case \"http\" if scale > 0.5:\n"
    "            status = event[\"code\"]\n"
    "            for retry in [1, 2, 4]:\n"
    "                if retry == 2:\n"
    "                    score += status // retry\n"
    "            return score\n"
    "        case \"grpc\":\n"
    "            fn = lambda a, b: (a + b) if a > b else b - a\n"
    "            return fn(mask, 42)\n"
    "        case _:\n"
    "            return -1\n",

    // Module 2: deeply nested indentation & multi-line backslash/triple-quoted f-string
    "def compute_pipeline(items, bias=0.25):\n"
    "    acc = 0\n"
    "    for idx in [0, 1, 2, 3, 4]:\n"
    "        if idx % 2 == 0:\n"
    "            while acc < 50:\n"
    "                acc += idx + 7\n"
    "                if acc > 30:\n"
    "                    break\n"
    "        else:\n"
    "            msg = f\"\"\"step={idx}\n"
    "            detail={f\"acc={acc + bias:.2f}\"}\"\"\"\n"
    "            acc += len(msg)\n"
    "    return acc\n",
};

static void hash_ast(XXH64_state_t *st, const AstNode *n) {
    if (!n) {
        uint8_t zero = 0xff;
        XXH64_update(st, &zero, 1);
        return;
    }
    uint8_t nk = static_cast<uint8_t>(n->kind);
    uint16_t op = static_cast<uint16_t>(n->op);
    XXH64_update(st, &nk, 1);
    XXH64_update(st, &op, sizeof(op));
    if (n->text.len > 0 && n->text.ptr) {
        XXH64_update(st, n->text.ptr, n->text.len);
    }
    if (n->kind == NodeKind::NUMBER_EXPR) {
        // Use saturating float-to-int conversion (wasm2 nontrapping-fptoint)
        int64_t q = __builtin_wasm_trunc_saturate_s_i64_f64(n->num_val * 1000.0);
        XXH64_update(st, &q, sizeof(q));
    }
    XXH64_update(st, &n->item_count, sizeof(n->item_count));
    hash_ast(st, n->left);
    hash_ast(st, n->right);
    hash_ast(st, n->extra);
    for (uint32_t i = 0; i < n->item_count && n->items != nullptr; ++i) {
        hash_ast(st, n->items[i]);
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    Token *tok_buf = static_cast<Token *>(glorp_malloc(sizeof(Token) * Lexer::MAX_TOKENS));
    XXH64_state_t st;
    XXH64_reset(&st, 0x5059333132504550ULL);

    const uint32_t nmods = static_cast<uint32_t>(sizeof(kPythonModules) / sizeof(kPythonModules[0]));

    for (uint32_t round = 0; round < 16; ++round) {
        AstArena arena;
        for (uint32_t m = 0; m < nmods; ++m) {
            const char *src = kPythonModules[m];
            uint32_t slen = static_cast<uint32_t>(strlen(src));
            Lexer lex;
            lex.tokenize(src, slen, tok_buf);

            XXH64_update(&st, &lex.tok_count, sizeof(lex.tok_count));
            XXH64_update(&st, &lex.indent_errors, sizeof(lex.indent_errors));
            for (uint32_t ti = 0; ti < lex.tok_count; ++ti) {
                uint16_t tk = static_cast<uint16_t>(tok_buf[ti].kind);
                XXH64_update(&st, &tk, sizeof(tk));
                XXH64_update(&st, &tok_buf[ti].col, sizeof(tok_buf[ti].col));
            }

            PrattParser parser(tok_buf, lex.tok_count, &arena);
            AstNode *mod = parser.parse_module();
            hash_ast(&st, mod);
            uint32_t nc = parser.node_count();
            uint32_t ec = parser.error_count();
            XXH64_update(&st, &nc, sizeof(nc));
            XXH64_update(&st, &ec, sizeof(ec));
        }
    }

    return XXH64_digest(&st);
}
