#ifndef URL_PARSER_H
#define URL_PARSER_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include "url_host.h"

#define URL_MAX_SEGMENTS 32
#define URL_BUF_CAP      2048

typedef struct {
    char     scheme[32];
    uint16_t scheme_len;
    char     username[128];
    uint16_t username_len;
    char     password[128];
    uint16_t password_len;
    UrlHost  host;
    int32_t  port; /* -1 = none */
    bool     has_opaque_path;
    char     opaque_path[512];
    uint16_t opaque_path_len;
    uint16_t seg_off[URL_MAX_SEGMENTS];
    uint16_t seg_len[URL_MAX_SEGMENTS];
    uint16_t seg_count;
    char     path_pool[1024];
    uint16_t path_pool_len;
    bool     has_query;
    char     query[512];
    uint16_t query_len;
    bool     has_fragment;
    char     fragment[256];
    uint16_t fragment_len;
    bool     valid;
} UrlRecord;

/* Component offset summary for structured hashing */
typedef struct {
    uint16_t scheme_off, scheme_len;
    uint16_t auth_off, auth_len;
    uint16_t host_off, host_len;
    int32_t  port;
    uint16_t path_off, path_len;
    uint16_t query_off, query_len;
    uint16_t frag_off, frag_len;
    uint8_t  host_type;
    uint8_t  seg_count;
    uint8_t  valid;
    uint8_t  reserved;
} UrlOffsets;

bool url_parse(const char *input, size_t len, const UrlRecord *base, UrlRecord *out);
size_t url_serialize(const UrlRecord *u, char *out, size_t cap, UrlOffsets *offsets);

#endif
