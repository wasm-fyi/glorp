#ifndef URL_HOST_H
#define URL_HOST_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

typedef enum {
    HOST_NONE = 0,
    HOST_DOMAIN = 1,
    HOST_IPV4 = 2,
    HOST_IPV6 = 3,
    HOST_OPAQUE = 4,
    HOST_EMPTY = 5
} UrlHostType;

typedef struct {
    UrlHostType type;
    uint32_t ipv4;
    uint16_t ipv6[8];
    char text[256];
    uint16_t text_len;
} UrlHost;

bool url_parse_host(const char *input, size_t len, bool is_opaque, UrlHost *out);
size_t url_serialize_host(const UrlHost *host, char *out, size_t cap);

#endif
