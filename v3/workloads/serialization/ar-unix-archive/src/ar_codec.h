#ifndef AR_CODEC_H
#define AR_CODEC_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define AR_MAGIC "!<arch>\n"
#define AR_MAGIC_LEN 8u
#define AR_HDR_LEN 60u

typedef enum {
    AR_FMT_GNU = 0,
    AR_FMT_BSD = 1
} ar_format_t;

typedef struct {
    const char *name;
    size_t name_len;
    uint32_t mtime;
    uint32_t uid;
    uint32_t gid;
    uint32_t mode;
    const uint8_t *data;
    size_t size;
    const char *sym_name; /* optional primary symbol for / index */
} ar_member_input_t;

typedef struct {
    char *name;
    size_t name_len;
    uint32_t mtime;
    uint32_t uid;
    uint32_t gid;
    uint32_t mode;
    const uint8_t *data;
    size_t size;
    size_t hdr_offset;
} ar_member_view_t;

typedef struct {
    ar_member_view_t *members;
    size_t member_count;
    const char *sym_names;
    uint32_t *sym_offsets;
    size_t sym_count;
} ar_archive_view_t;

int ar_encode_archive(
    ar_format_t fmt,
    const ar_member_input_t *inputs,
    size_t count,
    bool emit_symtab,
    uint8_t **out_buf,
    size_t *out_len
);

int ar_decode_archive(
    const uint8_t *buf,
    size_t len,
    ar_archive_view_t *out_view
);

extern int32_t ar_header_stride(void);
extern int32_t ar_magic_seed(void);

#endif /* AR_CODEC_H */
