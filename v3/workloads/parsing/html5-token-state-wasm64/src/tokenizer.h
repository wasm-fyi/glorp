#ifndef HTML5_TOKENIZER_H
#define HTML5_TOKENIZER_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include "entities.h"

/* Full WHATWG HTML5 §13.2.5 Tokenizer 80-state enum */
typedef enum {
    ST_DATA = 0,
    ST_RCDATA,
    ST_RAWTEXT,
    ST_SCRIPT_DATA,
    ST_PLAINTEXT,
    ST_TAG_OPEN,
    ST_END_TAG_OPEN,
    ST_TAG_NAME,
    ST_RCDATA_LESS_THAN,
    ST_RCDATA_END_TAG_OPEN,
    ST_RCDATA_END_TAG_NAME,
    ST_RAWTEXT_LESS_THAN,
    ST_RAWTEXT_END_TAG_OPEN,
    ST_RAWTEXT_END_TAG_NAME,
    ST_SCRIPT_DATA_LESS_THAN,
    ST_SCRIPT_DATA_END_TAG_OPEN,
    ST_SCRIPT_DATA_END_TAG_NAME,
    ST_SCRIPT_DATA_ESCAPE_START,
    ST_SCRIPT_DATA_ESCAPE_START_DASH,
    ST_SCRIPT_DATA_ESCAPED,
    ST_SCRIPT_DATA_ESCAPED_DASH,
    ST_SCRIPT_DATA_ESCAPED_DASH_DASH,
    ST_SCRIPT_DATA_ESCAPED_LESS_THAN,
    ST_SCRIPT_DATA_ESCAPED_END_TAG_OPEN,
    ST_SCRIPT_DATA_ESCAPED_END_TAG_NAME,
    ST_SCRIPT_DATA_DOUBLE_ESCAPE_START,
    ST_SCRIPT_DATA_DOUBLE_ESCAPED,
    ST_SCRIPT_DATA_DOUBLE_ESCAPED_DASH,
    ST_SCRIPT_DATA_DOUBLE_ESCAPED_DASH_DASH,
    ST_SCRIPT_DATA_DOUBLE_ESCAPED_LESS_THAN,
    ST_SCRIPT_DATA_DOUBLE_ESCAPE_END,
    ST_BEFORE_ATTRIBUTE_NAME,
    ST_ATTRIBUTE_NAME,
    ST_AFTER_ATTRIBUTE_NAME,
    ST_BEFORE_ATTRIBUTE_VALUE,
    ST_ATTRIBUTE_VALUE_DOUBLE_QUOTED,
    ST_ATTRIBUTE_VALUE_SINGLE_QUOTED,
    ST_ATTRIBUTE_VALUE_UNQUOTED,
    ST_AFTER_ATTRIBUTE_VALUE_QUOTED,
    ST_SELF_CLOSING_START_TAG,
    ST_BOGUS_COMMENT,
    ST_MARKUP_DECLARATION_OPEN,
    ST_COMMENT_START,
    ST_COMMENT_START_DASH,
    ST_COMMENT,
    ST_COMMENT_LESS_THAN,
    ST_COMMENT_LESS_THAN_BANG,
    ST_COMMENT_LESS_THAN_BANG_DASH,
    ST_COMMENT_LESS_THAN_BANG_DASH_DASH,
    ST_COMMENT_END_DASH,
    ST_COMMENT_END,
    ST_COMMENT_END_BANG,
    ST_DOCTYPE,
    ST_BEFORE_DOCTYPE_NAME,
    ST_DOCTYPE_NAME,
    ST_AFTER_DOCTYPE_NAME,
    ST_AFTER_DOCTYPE_PUBLIC_KEYWORD,
    ST_BEFORE_DOCTYPE_PUBLIC_ID,
    ST_DOCTYPE_PUBLIC_ID_DOUBLE_QUOTED,
    ST_DOCTYPE_PUBLIC_ID_SINGLE_QUOTED,
    ST_AFTER_DOCTYPE_PUBLIC_ID,
    ST_BETWEEN_DOCTYPE_PUBLIC_AND_SYSTEM_IDS,
    ST_AFTER_DOCTYPE_SYSTEM_KEYWORD,
    ST_BEFORE_DOCTYPE_SYSTEM_ID,
    ST_DOCTYPE_SYSTEM_ID_DOUBLE_QUOTED,
    ST_DOCTYPE_SYSTEM_ID_SINGLE_QUOTED,
    ST_AFTER_DOCTYPE_SYSTEM_ID,
    ST_BOGUS_DOCTYPE,
    ST_CDATA_SECTION,
    ST_CDATA_SECTION_BRACKET,
    ST_CDATA_SECTION_END,
    ST_CHARACTER_REFERENCE,
    ST_NAMED_CHARACTER_REFERENCE,
    ST_AMBIGUOUS_AMPERSAND,
    ST_NUMERIC_CHARACTER_REFERENCE,
    ST_HEX_CHARACTER_REFERENCE_START,
    ST_DEC_CHARACTER_REFERENCE_START,
    ST_HEX_CHARACTER_REFERENCE,
    ST_DEC_CHARACTER_REFERENCE,
    ST_NUMERIC_CHARACTER_REFERENCE_END
} Html5State;

typedef enum {
    TOK_DOCTYPE = 1,
    TOK_START_TAG = 2,
    TOK_END_TAG = 3,
    TOK_COMMENT = 4,
    TOK_CHARACTER = 5,
    TOK_EOF = 6
} Html5TokenKind;

typedef struct {
    uint32_t name_off;
    uint32_t name_len;
    uint32_t val_off;
    uint32_t val_len;
    bool duplicate;
} Html5Attr;

typedef struct {
    Html5TokenKind kind;
    uint32_t data_off;
    uint32_t data_len;
    uint32_t pub_off;
    uint32_t pub_len;
    uint32_t sys_off;
    uint32_t sys_len;
    uint32_t attr_start;
    uint16_t attr_count;
    bool self_closing;
    bool force_quirks;
} Html5Token;

typedef struct {
    char *data;
    size_t len;
    size_t cap;
} StrBuf;

typedef struct {
    const EntityTrie *entities;
    Html5State state;
    Html5State return_state;

    StrBuf text_arena;      /* stores emitted strings (tag names, attrs, comments, chars) */
    StrBuf temp_buf;        /* temporary buffer per WHATWG spec */
    StrBuf last_start_tag;  /* appropriate end tag name */

    Html5Token *tokens;
    size_t token_count;
    size_t token_cap;

    Html5Attr *attrs;
    size_t attr_count;
    size_t attr_cap;

    Html5Token cur_tok;
    bool has_cur_tok;
    Html5Attr cur_attr;
    bool has_cur_attr;

    uint32_t charref_code;
    uint32_t parse_errors;
    uint32_t state_transitions;
} Html5Tokenizer;

void html5_tokenizer_init(Html5Tokenizer *tok, const EntityTrie *entities);
void html5_tokenizer_tokenize(Html5Tokenizer *tok, const char *input, size_t len);
uint64_t html5_tokenizer_checksum(const Html5Tokenizer *tok, uint64_t seed);

#endif
