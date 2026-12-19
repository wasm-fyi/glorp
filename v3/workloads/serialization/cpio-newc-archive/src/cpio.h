#ifndef CPIO_H
#define CPIO_H

#include <stdint.h>
#include <stddef.h>

#define CPIO_MAGIC_NEWC "070701"
#define CPIO_MAGIC_CRC  "070702"
#define CPIO_TRAILER    "TRAILER!!!"
#define CPIO_HDR_SIZE   110u

#define CPIO_S_IFREG  0100000u
#define CPIO_S_IFDIR  0040000u
#define CPIO_S_IFLNK  0120000u
#define CPIO_S_IFCHR  0020000u

typedef struct {
    uint32_t ino;
    uint32_t mode;
    uint32_t uid;
    uint32_t gid;
    uint32_t nlink;
    uint32_t mtime;
    uint32_t filesize;
    uint32_t devmajor;
    uint32_t devminor;
    uint32_t rdevmajor;
    uint32_t rdevminor;
    const char *name;
    const uint8_t *data;
} CpioEntry;

typedef enum {
    CPIO_OK = 0,
    CPIO_ERR_TRUNCATED = -1,
    CPIO_ERR_BAD_MAGIC = -2,
    CPIO_ERR_BAD_HEX = -3,
    CPIO_ERR_BAD_PADDING = -4,
    CPIO_ERR_NO_TRAILER = -5,
    CPIO_ERR_BAD_CRC = -6,
    CPIO_ERR_OVERFLOW = -7
} CpioStatus;

/* Multi-memory VFS functions implemented in src/cpio_multimem.wat */
void cpio_mm_reset(void);
int32_t cpio_mm_inode_count(void);
int32_t cpio_mm_push_entry(
    uint32_t ino, uint32_t mode, uint32_t nlink, uint32_t mtime,
    uint32_t filesize, uint32_t devmaj, uint32_t devmin,
    uint32_t rdevmaj, uint32_t rdevmin, uint32_t check,
    const char *name_ptr, uint32_t name_len, const uint8_t *data_ptr);
int32_t cpio_mm_get_field(int32_t idx, int32_t field_off);
uint64_t cpio_mm_digest_vfs(void);

size_t cpio_pack_archive(
    const CpioEntry *entries, size_t count, int use_crc,
    uint8_t *out_buf, size_t out_cap);

CpioStatus cpio_extract_archive(
    const uint8_t *buf, size_t len, int expect_crc, int *out_entries);

#endif /* CPIO_H */
