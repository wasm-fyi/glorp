#ifndef HTTP_DFA_H
#define HTTP_DFA_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define HTTP_RING_CAP 4096
#define HTTP_MAX_HEADERS 32

typedef struct {
    uint16_t off;
    uint16_t len;
} HttpSlice;

typedef struct {
    HttpSlice name;
    HttpSlice value;
} HttpHeaderSlice;

typedef enum {
    DFA_METHOD = 0,
    DFA_TARGET,
    DFA_VER_H,
    DFA_VER_T1,
    DFA_VER_T2,
    DFA_VER_P,
    DFA_VER_SLASH,
    DFA_VER_MAJ,
    DFA_VER_DOT,
    DFA_VER_MIN,
    DFA_RL_CR,
    DFA_RL_LF,
    DFA_HDR_NAME_OR_END,
    DFA_HDR_NAME,
    DFA_HDR_OWS_PRE,
    DFA_HDR_VAL,
    DFA_HDR_LF,
    DFA_END_LF,
    DFA_BODY_CL,
    DFA_CHUNK_SIZE,
    DFA_CHUNK_EXT,
    DFA_CHUNK_LF,
    DFA_CHUNK_DATA,
    DFA_CHUNK_DATA_CR,
    DFA_CHUNK_DATA_LF,
    DFA_TRAILER_START,
    DFA_TRAILER_LINE,
    DFA_TRAILER_LF,
    DFA_TRAILER_END_LF,
    DFA_DONE,
    DFA_ERROR
} HttpDfaState;

typedef enum {
    HTTP_ERR_NONE = 0,
    HTTP_ERR_INVALID_TOKEN,
    HTTP_ERR_INVALID_TARGET,
    HTTP_ERR_BAD_VERSION,
    HTTP_ERR_BAD_CRLF,
    HTTP_ERR_OBS_FOLD,
    HTTP_ERR_SMUGGLE_CL_TE,
    HTTP_ERR_DUP_CL,
    HTTP_ERR_BAD_CHUNK_HEX,
    HTTP_ERR_TOO_MANY_HEADERS
} HttpErrCode;

typedef struct {
    uint8_t buf[HTTP_RING_CAP];
    size_t head;
    size_t tail;
    size_t count;
} HttpRingBuf;

typedef struct {
    HttpDfaState state;
    HttpErrCode err;
    uint8_t minor_version;
    HttpSlice method;
    HttpSlice target;
    HttpHeaderSlice headers[HTTP_MAX_HEADERS];
    uint16_t num_headers;
    uint16_t cur_name_start;
    uint16_t cur_val_start;
    uint16_t cur_val_end;

    bool has_cl;
    bool has_chunked;
    uint64_t content_length;
    uint64_t body_remaining;
    uint64_t chunk_hex_acc;
    uint8_t chunk_hex_digits;
    uint64_t body_hash;
    uint64_t body_bytes_decoded;

    /* Linearized header + body scratch in ring linear window */
    uint8_t linear[HTTP_RING_CAP];
    size_t lin_len;
    size_t hdr_end_pos;
} HttpParser;

void ring_init(HttpRingBuf *rb);
size_t ring_push(HttpRingBuf *rb, const uint8_t *src, size_t len);
size_t ring_pop(HttpRingBuf *rb, uint8_t *dst, size_t max_len);

void http_parser_init(HttpParser *p);
void http_parser_feed(HttpParser *p, HttpRingBuf *rb);

#endif
