#ifndef INI_CODEC_H
#define INI_CODEC_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

typedef struct IniEntry {
    char *key;
    char *value;
    char *comment;      /* optional comment block preceding this entry */
    char *inline_cmt;   /* optional inline comment after value */
    uint32_t order_idx;
} IniEntry;

typedef struct IniSection {
    char *name;         /* empty string "" for pre-section global keys */
    char *comment;      /* optional comment preceding [section] */
    IniEntry *entries;
    size_t entry_count;
    size_t entry_cap;
    uint32_t order_idx;
} IniSection;

typedef struct IniDoc {
    IniSection *sections;
    size_t section_count;
    size_t section_cap;
} IniDoc;

typedef struct IniEmitOpts {
    bool systemd_style;   /* Key=Value vs Key = Value */
    bool sort_sections;   /* Keep global "" first, sort named sections alphabetically */
    bool sort_keys;       /* Sort keys stably within each section */
    bool wrap_multiline;  /* Emit backslash-escaped line continuations for long/multiline values */
    size_t wrap_col;
} IniEmitOpts;

void ini_doc_init(IniDoc *doc);
bool ini_parse(IniDoc *doc, const char *input, size_t len);
bool ini_set(IniDoc *doc, const char *section, const char *key, const char *value,
             const char *comment, const char *inline_cmt);
bool ini_serialize(const IniDoc *doc, const IniEmitOpts *opts, char *out, size_t cap, size_t *out_len);
bool ini_docs_equal(const IniDoc *a, const IniDoc *b);
uint64_t ini_hash_doc(uint64_t h, const IniDoc *doc);

#endif
