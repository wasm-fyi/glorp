#include "picohttpparser.h"
#include "glorp_shim.h"
#include <stdio.h>
#include <string.h>

enum {
    Traces = 16,
    RequestsPerTrace = 8192,
    StreamCapacity = 1048576,
    CacheSlots = 2048,
    MaxHeaders = 12,
    Depots = 32,
    IngressChunk = 149
};

static char transcript[StreamCapacity];
static char ingress[IngressChunk * 3];
static int resident_key[CacheSlots];
static int resident_age[CacheSlots];
static int hits[Depots];
static int origins[Depots];
static int payload_estimate[Depots];

static size_t make_trace(int trace) {
    size_t size = 0;
    for (int sequence = 0; sequence < RequestsPerTrace; sequence++) {
        int depot = (sequence / 73 + trace * 13 + sequence * 19) % Depots;
        int object = (sequence * 37 + sequence / 11 * 101 + trace * 23) % 457;
        if (sequence % 9 < 4) object = (sequence / 9 + depot * 17) % 43;
        const char *method = sequence % 11 == 0 ? "HEAD" : "GET";
        const char *encoding = (sequence * 13 + trace * 17) % 5 < 3 ? "br" : "identity";
        int count = snprintf(transcript + size, sizeof(transcript) - size,
            "%s /catalog/%d/%d HTTP/1.1\r\nHost: catalog.local\r\n"
            "Accept-Encoding: %s\r\nContent-Length: 0\r\n\r\n",
            method, depot, object, encoding);
        if (count <= 0 || (size_t)count >= sizeof(transcript) - size) __builtin_trap();
        size += (size_t)count;
    }
    return size;
}

static int number(const char **cursor, const char *end) {
    int result = 0;
    const char *start = *cursor;
    while (*cursor < end && **cursor >= '0' && **cursor <= '9') {
        result = 10 * result + (**cursor - '0');
        (*cursor)++;
        if (result > 1000) __builtin_trap();
    }
    if (*cursor == start) __builtin_trap();
    return result;
}

static void route(const char *method, size_t method_size, const char *path, size_t path_size,
                  const struct phr_header *headers, size_t header_count, int sequence) {
    static const char prefix[] = "/catalog/";
    if (path_size <= sizeof(prefix) || memcmp(path, prefix, sizeof(prefix) - 1) != 0) __builtin_trap();
    const char *end = path + path_size;
    const char *cursor = path + sizeof(prefix) - 1;
    int depot = number(&cursor, end);
    if (cursor == end || *cursor++ != '/' || depot >= Depots) __builtin_trap();
    int object = number(&cursor, end);
    if (cursor != end) __builtin_trap();
    int compressed = 0;
    static const char accept[] = "Accept-Encoding";
    for (size_t i = 0; i < header_count; i++) {
        if (headers[i].name_len == sizeof(accept) - 1 &&
            memcmp(headers[i].name, accept, sizeof(accept) - 1) == 0) {
            compressed = headers[i].value_len == 2 && memcmp(headers[i].value, "br", 2) == 0;
        }
    }
    int head = method_size == 4 && memcmp(method, "HEAD", 4) == 0;
    if (!head && (method_size != 3 || memcmp(method, "GET", 3) != 0)) __builtin_trap();
    int key = 1 + 4 * (depot * 457 + object) + 2 * head + compressed;
    int slot = (key * 131 + key / 7) % CacheSlots;
    if (resident_key[slot] == key && sequence - resident_age[slot] <= 191) {
        hits[depot]++;
    } else {
        origins[depot]++;
        int estimate = 831 + ((object * 163 + depot * 293) % 44201);
        if (!head) payload_estimate[depot] += compressed ? (estimate * 3 / 5) : estimate;
        resident_key[slot] = key;
    }
    resident_age[slot] = sequence;
}

static int fold(int digest, int value) {
    return (31 * digest + value) % 16777213;
}

int benchmark(void) {
    int digest = 17;
    for (int trace = 0; trace < Traces; trace++) {
        __builtin_memset(resident_key, 0, sizeof(resident_key));
        __builtin_memset(resident_age, 0, sizeof(resident_age));
        __builtin_memset(hits, 0, sizeof(hits));
        __builtin_memset(origins, 0, sizeof(origins));
        __builtin_memset(payload_estimate, 0, sizeof(payload_estimate));
        size_t length = make_trace(trace);
        size_t next = 0;
        size_t buffered = 0;
        size_t previous = 0;
        int sequence = 0;
        while (next < length) {
            size_t remaining = length - next;
            size_t chunk = 23 + ((next / 7 + trace * 11) % (IngressChunk - 22));
            if (chunk > remaining) chunk = remaining;
            if (buffered + chunk > sizeof(ingress)) __builtin_trap();
            memcpy(ingress + buffered, transcript + next, chunk);
            buffered += chunk;
            next += chunk;
            while (buffered > 0) {
                const char *method, *path;
                size_t method_size, path_size, header_count = MaxHeaders;
                int minor;
                struct phr_header headers[MaxHeaders];
                int parsed = phr_parse_request(ingress, buffered, &method, &method_size, &path,
                                               &path_size, &minor, headers, &header_count, previous);
                if (parsed == -2) {
                    previous = buffered;
                    break;
                }
                if (parsed < 0 || minor != 1) __builtin_trap();
                route(method, method_size, path, path_size, headers, header_count, sequence++);
                buffered -= (size_t)parsed;
                __builtin_memmove(ingress, ingress + parsed, buffered);
                previous = 0;
            }
        }
        if (buffered != 0 || sequence != RequestsPerTrace) __builtin_trap();
        for (int depot = 0; depot < Depots; depot++) {
            digest = fold(digest, hits[depot]);
            digest = fold(digest, origins[depot]);
            digest = fold(digest, payload_estimate[depot]);
        }
    }
    return digest;
}
