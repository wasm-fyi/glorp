#include "picohttpparser.h"
#include <stddef.h>
#include <stdint.h>
#include <string.h>

int parse_ingress(const char *bytes, size_t length, size_t previous, int32_t *fields) {
    const char *method;
    const char *target;
    size_t method_size;
    size_t target_size;
    size_t count = 12;
    int minor;
    struct phr_header headers[12];
    int consumed = phr_parse_request(bytes, length, &method, &method_size, &target,
                                     &target_size, &minor, headers, &count, previous);
    if (consumed <= 0) return consumed;
    if (minor != 1 || target_size > INT32_MAX) return -1;
    int head = method_size == 4 && memcmp(method, "HEAD", 4) == 0;
    if (!head && (method_size != 3 || memcmp(method, "GET", 3))) return -1;
    int compressed = 0;
    for (size_t i = 0; i < count; ++i) {
        if (headers[i].name_len == 15 && memcmp(headers[i].name, "Accept-Encoding", 15) == 0) {
            compressed = headers[i].value_len == 2 && memcmp(headers[i].value, "br", 2) == 0;
        }
    }
    fields[0] = (int32_t)(target - bytes);
    fields[1] = (int32_t)target_size;
    fields[2] = head;
    fields[3] = compressed;
    return consumed;
}

void ingress_copy(void *out, const void *input, size_t length) {
    __builtin_memcpy(out, input, length);
}

void ingress_discard(void *input, size_t consumed, size_t remaining) {
    unsigned char *bytes = (unsigned char *)input;
    __builtin_memmove(bytes, bytes + consumed, remaining);
}

void clear_rollup(void *buffer, size_t length) {
    __builtin_memset(buffer, 0, length);
}
