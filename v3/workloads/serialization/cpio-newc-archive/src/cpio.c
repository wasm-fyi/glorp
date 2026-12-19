#include "cpio.h"
#include <string.h>

static void fmt_hex8(uint8_t *dst, uint32_t val) {
    static const char HEX[] = "0123456789ABCDEF";
    for (int i = 7; i >= 0; i--) {
        dst[i] = (uint8_t)HEX[val & 0xFu];
        val >>= 4;
    }
}

static int parse_hex8(const uint8_t *src, uint32_t *out) {
    uint32_t v = 0;
    for (int i = 0; i < 8; i++) {
        uint8_t c = src[i];
        uint32_t d;
        if (c >= '0' && c <= '9') d = (uint32_t)(c - '0');
        else if (c >= 'A' && c <= 'F') d = (uint32_t)(c - 'A' + 10);
        else if (c >= 'a' && c <= 'f') d = (uint32_t)(c - 'a' + 10);
        else return -1;
        v = (v << 4) | d;
    }
    *out = v;
    return 0;
}

/* SVR4 070702 byte-sum checksum (32-bit unsigned sum of payload bytes) */
static uint32_t svr4_sum32(const uint8_t *data, size_t len) {
    uint32_t s = 0;
    for (size_t i = 0; i < len; i++) {
        s += (uint32_t)data[i];
    }
    return s;
}

static size_t align4(size_t n) {
    return (n + 3u) & ~((size_t)3u);
}

static size_t write_one_entry(
    const CpioEntry *e, int use_crc, uint8_t *out_buf, size_t pos, size_t out_cap)
{
    size_t namesize = strlen(e->name) + 1u;
    size_t hdr_name_aligned = align4(CPIO_HDR_SIZE + namesize);
    size_t data_aligned = align4(e->filesize);
    if (pos + hdr_name_aligned + data_aligned > out_cap) {
        return 0;
    }

    uint8_t *h = out_buf + pos;
    memcpy(h, use_crc ? CPIO_MAGIC_CRC : CPIO_MAGIC_NEWC, 6);
    fmt_hex8(h + 6,  e->ino);
    fmt_hex8(h + 14, e->mode);
    fmt_hex8(h + 22, e->uid);
    fmt_hex8(h + 30, e->gid);
    fmt_hex8(h + 38, e->nlink);
    fmt_hex8(h + 46, e->mtime);
    fmt_hex8(h + 54, e->filesize);
    fmt_hex8(h + 62, e->devmajor);
    fmt_hex8(h + 70, e->devminor);
    fmt_hex8(h + 78, e->rdevmajor);
    fmt_hex8(h + 86, e->rdevminor);
    fmt_hex8(h + 94, (uint32_t)namesize);
    uint32_t chk = (use_crc && e->filesize > 0 && e->data)
                       ? svr4_sum32(e->data, e->filesize)
                       : 0u;
    fmt_hex8(h + 102, chk);

    memcpy(out_buf + pos + CPIO_HDR_SIZE, e->name, namesize);
    for (size_t i = CPIO_HDR_SIZE + namesize; i < hdr_name_aligned; i++) {
        out_buf[pos + i] = 0;
    }

    if (e->filesize > 0 && e->data) {
        memcpy(out_buf + pos + hdr_name_aligned, e->data, e->filesize);
    }
    for (size_t i = e->filesize; i < data_aligned; i++) {
        out_buf[pos + hdr_name_aligned + i] = 0;
    }
    return pos + hdr_name_aligned + data_aligned;
}

static size_t pack_step_tail(
    const CpioEntry *entries, size_t idx, size_t count, int use_crc,
    uint8_t *out_buf, size_t pos, size_t out_cap)
{
    if (idx >= count) {
        CpioEntry trailer;
        memset(&trailer, 0, sizeof(trailer));
        trailer.nlink = 1u;
        trailer.name = CPIO_TRAILER;
        size_t end_pos = write_one_entry(&trailer, use_crc, out_buf, pos, out_cap);
        if (end_pos == 0) return 0;
        /* Pad archive tail to 512-byte cpio block boundary */
        size_t blk_end = (end_pos + 511u) & ~((size_t)511u);
        if (blk_end > out_cap) return end_pos;
        memset(out_buf + end_pos, 0, blk_end - end_pos);
        return blk_end;
    }
    size_t next_pos = write_one_entry(&entries[idx], use_crc, out_buf, pos, out_cap);
    if (next_pos == 0) return 0;
    __attribute__((musttail))
    return pack_step_tail(entries, idx + 1u, count, use_crc, out_buf, next_pos, out_cap);
}

size_t cpio_pack_archive(
    const CpioEntry *entries, size_t count, int use_crc,
    uint8_t *out_buf, size_t out_cap)
{
    return pack_step_tail(entries, 0u, count, use_crc, out_buf, 0u, out_cap);
}

static CpioStatus extract_step_tail(
    const uint8_t *buf, size_t pos, size_t len, int expect_crc, int count, int *out_entries)
{
    if (pos + CPIO_HDR_SIZE > len) {
        return CPIO_ERR_TRUNCATED;
    }
    const uint8_t *h = buf + pos;
    int is_newc = (memcmp(h, CPIO_MAGIC_NEWC, 6) == 0);
    int is_crc  = (memcmp(h, CPIO_MAGIC_CRC, 6) == 0);
    if ((!expect_crc && !is_newc && !is_crc) || (expect_crc && !is_crc)) {
        return CPIO_ERR_BAD_MAGIC;
    }

    uint32_t ino, mode, uid, gid, nlink, mtime, filesize;
    uint32_t devmaj, devmin, rdevmaj, rdevmin, namesize, check;
    if (parse_hex8(h + 6,  &ino)      != 0 ||
        parse_hex8(h + 14, &mode)     != 0 ||
        parse_hex8(h + 22, &uid)      != 0 ||
        parse_hex8(h + 30, &gid)      != 0 ||
        parse_hex8(h + 38, &nlink)    != 0 ||
        parse_hex8(h + 46, &mtime)    != 0 ||
        parse_hex8(h + 54, &filesize) != 0 ||
        parse_hex8(h + 62, &devmaj)   != 0 ||
        parse_hex8(h + 70, &devmin)   != 0 ||
        parse_hex8(h + 78, &rdevmaj)  != 0 ||
        parse_hex8(h + 86, &rdevmin)  != 0 ||
        parse_hex8(h + 94, &namesize) != 0 ||
        parse_hex8(h + 102, &check)   != 0) {
        return CPIO_ERR_BAD_HEX;
    }
    (void)uid;
    (void)gid;

    if (namesize == 0 || pos + CPIO_HDR_SIZE + namesize > len) {
        return CPIO_ERR_TRUNCATED;
    }
    size_t hdr_name_aligned = align4(CPIO_HDR_SIZE + (size_t)namesize);
    if (pos + hdr_name_aligned > len) {
        return CPIO_ERR_TRUNCATED;
    }
    const char *name = (const char *)(buf + pos + CPIO_HDR_SIZE);
    if (name[namesize - 1u] != '\0') {
        return CPIO_ERR_BAD_PADDING;
    }
    for (size_t i = CPIO_HDR_SIZE + namesize; i < hdr_name_aligned; i++) {
        if (buf[pos + i] != 0) return CPIO_ERR_BAD_PADDING;
    }

    size_t data_aligned = align4((size_t)filesize);
    if (pos + hdr_name_aligned + data_aligned > len) {
        return CPIO_ERR_TRUNCATED;
    }
    const uint8_t *payload = buf + pos + hdr_name_aligned;
    for (size_t i = filesize; i < data_aligned; i++) {
        if (payload[i] != 0) return CPIO_ERR_BAD_PADDING;
    }

    if (namesize == 11u && memcmp(name, CPIO_TRAILER, 11u) == 0) {
        *out_entries = count;
        return CPIO_OK;
    }

    if (is_crc && filesize > 0) {
        if (svr4_sum32(payload, filesize) != check) {
            return CPIO_ERR_BAD_CRC;
        }
    }

    if (cpio_mm_push_entry(
            ino, mode, nlink, mtime, filesize,
            devmaj, devmin, rdevmaj, rdevmin, check,
            name, namesize, payload) < 0) {
        return CPIO_ERR_OVERFLOW;
    }

    size_t next_pos = pos + hdr_name_aligned + data_aligned;
    if (next_pos >= len) {
        return CPIO_ERR_NO_TRAILER;
    }
    __attribute__((musttail))
    return extract_step_tail(buf, next_pos, len, expect_crc, count + 1, out_entries);
}

CpioStatus cpio_extract_archive(
    const uint8_t *buf, size_t len, int expect_crc, int *out_entries)
{
    cpio_mm_reset();
    return extract_step_tail(buf, 0u, len, expect_crc, 0, out_entries);
}
