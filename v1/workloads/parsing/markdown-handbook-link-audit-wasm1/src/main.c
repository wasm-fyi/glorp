#include "cmark.h"
#include "glorp_shim.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __wasm_simd128__
#include <wasm_simd128.h>
#endif

enum { Books = 18, Sections = 96, TextCapacity = 65536 };
static char manuscript[TextCapacity];

static size_t compose_book(int handbook) {
    size_t offset = 0;
    for (int section = 0; section < Sections; section++) {
        const int code = 1000 + (handbook * 151 + section * 53) % 7000;
        const int minutes = 5 + (code * 61 + section * 31) % 660;
        const int length = snprintf(manuscript + offset, sizeof(manuscript) - offset,
            "## Procedure %d\n\n"
            "See [the runbook][ref%d] for the %d minute service window.\n\n"
            "> Record the first observation.\n"
            ">\n"
            "> 1. Review the baseline.\n"
            "> 2. Log the result.\n\n"
            "- Check the queue.\n"
            "- Confirm the handoff.\n\n"
            "```text\nwindow=%d\ncase=%d\n```\n\n"
            "[ref%d]: https://example.org/runbooks/%d\n\n",
            code, section, minutes, minutes, code, section, code);
        if (length <= 0 || (size_t)length >= sizeof(manuscript) - offset) __builtin_trap();
        offset += (size_t)length;
    }
    return offset;
}

// Count markup start delimiters after rendering the parse tree.
static int markup_delimiters(const char *html, size_t length) {
    size_t byte = 0;
    int result = 0;
#ifdef __wasm_simd128__
    const v128_t tag = wasm_i8x16_splat('<');
    for (; byte + 16 <= length; byte += 16) {
        const v128_t block = wasm_v128_load(html + byte);
        unsigned matches = (unsigned)wasm_i8x16_bitmask(wasm_i8x16_eq(block, tag));
        result += __builtin_popcount(matches);
    }
#endif
    for (; byte < length; byte++) result += html[byte] == '<';
    return result;
}

static int fold(int digest, int value) {
    return (31 * digest + value) % 16777213;
}

int benchmark(void) {
    int digest = 17;
    for (int book = 0; book < Books; book++) {
        glorp_heap_reset();
        const size_t length = compose_book(book);
        cmark_node *tree = cmark_parse_document(manuscript, length, CMARK_OPT_DEFAULT);
        if (!tree) __builtin_trap();
        cmark_iter *iter = cmark_iter_new(tree);
        int headings = 0;
        int links = 0;
        int destinations = 0;
        int items = 0;
        int quotes = 0;
        int fences = 0;
        for (cmark_event_type type = cmark_iter_next(iter); type != CMARK_EVENT_DONE; type = cmark_iter_next(iter)) {
            if (type != CMARK_EVENT_ENTER) continue;
            cmark_node *node = cmark_iter_get_node(iter);
            switch (cmark_node_get_type(node)) {
                case CMARK_NODE_HEADING: headings++; break;
                case CMARK_NODE_ITEM: items++; break;
                case CMARK_NODE_BLOCK_QUOTE: quotes++; break;
                case CMARK_NODE_CODE_BLOCK: fences++; break;
                case CMARK_NODE_LINK: {
                    const char *url = cmark_node_get_url(node);
                    const size_t len = strlen(url);
                    if (len == 0) __builtin_trap();
                    links++;
                    for (size_t j = 0; j < len; j++) destinations += (unsigned char)url[j];
                    break;
                }
                default: break;
            }
        }
        char *html = cmark_render_html(tree, CMARK_OPT_DEFAULT);
        if (!html) __builtin_trap();
        digest = fold(digest, headings);
        digest = fold(digest, links);
        digest = fold(digest, destinations);
        digest = fold(digest, items);
        digest = fold(digest, quotes);
        digest = fold(digest, fences);
        digest = fold(digest, markup_delimiters(html, strlen(html)));
        free(html);
        cmark_iter_free(iter);
        cmark_node_free(tree);
    }
    return digest;
}
