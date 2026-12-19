#include "cpio.h"
#include "glorp_shim.h"
#include "zlib.h"
#include <stdint.h>
#include <string.h>

static voidpf z_alloc_shim(voidpf opaque, uInt items, uInt size) {
    (void)opaque;
    return glorp_calloc((size_t)items, (size_t)size);
}

static void z_free_shim(voidpf opaque, voidpf address) {
    (void)opaque;
    glorp_free(address);
}

static int z_compress_buf(uint8_t *dst, size_t *dst_len, const uint8_t *src, size_t src_len, int level) {
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    strm.zalloc = z_alloc_shim;
    strm.zfree = z_free_shim;
    if (deflateInit(&strm, level) != Z_OK) return -1;
    strm.next_in = (Bytef *)(uintptr_t)src;
    strm.avail_in = (uInt)src_len;
    strm.next_out = (Bytef *)dst;
    strm.avail_out = (uInt)*dst_len;
    int rc = deflate(&strm, Z_FINISH);
    *dst_len = (size_t)strm.total_out;
    deflateEnd(&strm);
    return (rc == Z_STREAM_END) ? 0 : -1;
}

static int z_uncompress_buf(uint8_t *dst, size_t *dst_len, const uint8_t *src, size_t src_len) {
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    strm.zalloc = z_alloc_shim;
    strm.zfree = z_free_shim;
    if (inflateInit(&strm) != Z_OK) return -1;
    strm.next_in = (Bytef *)(uintptr_t)src;
    strm.avail_in = (uInt)src_len;
    strm.next_out = (Bytef *)dst;
    strm.avail_out = (uInt)*dst_len;
    int rc = inflate(&strm, Z_FINISH);
    *dst_len = (size_t)strm.total_out;
    inflateEnd(&strm);
    return (rc == Z_STREAM_END) ? 0 : -1;
}

static void fill_deterministic(uint8_t *dst, size_t len, uint64_t *rng) {
    for (size_t i = 0; i < len; i++) {
        if ((i & 7u) == 0u) {
            uint64_t v = glorp_splitmix64(rng);
            dst[i] = (uint8_t)(v ^ (v >> 24));
        } else {
            /* Semi-compressible kernel module pattern */
            dst[i] = (uint8_t)((dst[i - 1] * 3u + (uint8_t)i) & 0x7Fu);
        }
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x4350494f30373037ULL;
    uint64_t acc = glorp_fnv1a64_init();

    static const char init_script[] =
        "#!/bin/sh\nmount -t proc proc /proc\nmount -t sysfs sysfs /sys\nexec switch_root /mnt/root /sbin/init\n";
    static const char fstab_txt[] =
        "proc /proc proc defaults 0 0\nsysfs /sys sysfs defaults 0 0\ntmpfs /run tmpfs mode=0755 0 0\n";
    static const char inittab_txt[] =
        "::sysinit:/etc/init.d/rcS\n::respawn:-/bin/sh\n::ctrlaltdel:/sbin/reboot\n";
    static const char symlink_busybox[] = "/bin/busybox";

    uint8_t *busybox_elf = (uint8_t *)glorp_malloc(8192);
    uint8_t *ko_blob     = (uint8_t *)glorp_malloc(6144);
    fill_deterministic(busybox_elf, 8192, &rng);
    fill_deterministic(ko_blob, 6144, &rng);

    /* Realistic Linux initramfs entries with hardlinks, symlinks, chardev, dirs */
    const CpioEntry entries[] = {
        { 100u, CPIO_S_IFDIR | 0755u, 0u, 0u, 4u, 1700000100u, 0u, 0u, 1u, 0u, 0u, ".", NULL },
        { 101u, CPIO_S_IFDIR | 0755u, 0u, 0u, 2u, 1700000101u, 0u, 0u, 1u, 0u, 0u, "bin", NULL },
        { 102u, CPIO_S_IFDIR | 0755u, 0u, 0u, 2u, 1700000102u, 0u, 0u, 1u, 0u, 0u, "etc", NULL },
        { 103u, CPIO_S_IFDIR | 0755u, 0u, 0u, 2u, 1700000103u, 0u, 0u, 1u, 0u, 0u, "dev", NULL },
        { 104u, CPIO_S_IFDIR | 0755u, 0u, 0u, 2u, 1700000104u, 0u, 0u, 1u, 0u, 0u, "sbin", NULL },
        { 105u, CPIO_S_IFDIR | 0755u, 0u, 0u, 2u, 1700000105u, 0u, 0u, 1u, 0u, 0u, "lib", NULL },
        { 106u, CPIO_S_IFCHR | 0600u, 0u, 0u, 1u, 1700000106u, 0u, 0u, 1u, 5u, 1u, "dev/console", NULL },
        { 107u, CPIO_S_IFCHR | 0666u, 0u, 0u, 1u, 1700000107u, 0u, 0u, 1u, 1u, 3u, "dev/null", NULL },
        { 108u, CPIO_S_IFREG | 0755u, 0u, 0u, 1u, 1700000108u, (uint32_t)(sizeof(init_script) - 1u), 0u, 1u, 0u, 0u, "init", (const uint8_t *)init_script },
        { 109u, CPIO_S_IFREG | 0644u, 0u, 0u, 1u, 1700000109u, (uint32_t)(sizeof(fstab_txt) - 1u), 0u, 1u, 0u, 0u, "etc/fstab", (const uint8_t *)fstab_txt },
        { 110u, CPIO_S_IFREG | 0644u, 0u, 0u, 1u, 1700000110u, (uint32_t)(sizeof(inittab_txt) - 1u), 0u, 1u, 0u, 0u, "etc/inittab", (const uint8_t *)inittab_txt },
        /* Hardlinked busybox (first link has filesize 0 per SVR4 convention, final link carries payload) */
        { 111u, CPIO_S_IFREG | 0755u, 0u, 0u, 2u, 1700000111u, 0u, 0u, 1u, 0u, 0u, "bin/sh", NULL },
        { 111u, CPIO_S_IFREG | 0755u, 0u, 0u, 2u, 1700000111u, 8192u, 0u, 1u, 0u, 0u, "bin/busybox", busybox_elf },
        { 112u, CPIO_S_IFLNK | 0777u, 0u, 0u, 1u, 1700000112u, (uint32_t)(sizeof(symlink_busybox) - 1u), 0u, 1u, 0u, 0u, "sbin/modprobe", (const uint8_t *)symlink_busybox },
        { 113u, CPIO_S_IFREG | 0644u, 0u, 0u, 1u, 1700000113u, 6144u, 0u, 1u, 0u, 0u, "lib/initramfs.ko", ko_blob }
    };
    const size_t entry_count = sizeof(entries) / sizeof(entries[0]);

    size_t raw_cap = 32768u;
    uint8_t *raw_newc = (uint8_t *)glorp_malloc(raw_cap);
    size_t raw_len = cpio_pack_archive(entries, entry_count, 0, raw_newc, raw_cap);
    if (raw_len == 0 || (raw_len & 511u) != 0u) {
        return 0xDEAD0001ULL;
    }

    /* Compress initramfs with zlib deflate and decompress with inflate */
    size_t z_cap = raw_len + 512u;
    size_t z_len = z_cap;
    uint8_t *z_buf = (uint8_t *)glorp_malloc(z_cap);
    if (z_compress_buf(z_buf, &z_len, raw_newc, raw_len, 6) != 0) {
        return 0xDEAD0002ULL;
    }

    uint8_t *uncomp = (uint8_t *)glorp_malloc(raw_cap);
    size_t uncomp_len = raw_cap;
    if (z_uncompress_buf(uncomp, &uncomp_len, z_buf, z_len) != 0 ||
        uncomp_len != raw_len) {
        return 0xDEAD0003ULL;
    }

    /* Extract 070701 archive into isolated multi-memory $vfs_mem */
    int extracted = 0;
    if (cpio_extract_archive(uncomp, uncomp_len, 0, &extracted) != CPIO_OK ||
        (size_t)extracted != entry_count ||
        (size_t)cpio_mm_inode_count() != entry_count) {
        return 0xDEAD0004ULL;
    }

    /* Verify inode metadata stored inside $vfs_mem */
    if (cpio_mm_get_field(6, 28) != 5 || cpio_mm_get_field(6, 32) != 1 ||
        cpio_mm_get_field(12, 16) != 8192) {
        return 0xDEAD0005ULL;
    }

    uint64_t vfs_digest1 = cpio_mm_digest_vfs();
    acc = glorp_fnv1a64_bytes(acc, raw_newc, raw_len);
    acc = glorp_fnv1a64_bytes(acc, z_buf, (size_t)z_len);
    acc = glorp_fnv1a64_u64(acc, vfs_digest1);
    acc = glorp_fnv1a64_u64(acc, (uint64_t)crc32(0L, raw_newc, (uInt)raw_len));

    /* Also test SVR4 070702 (CRC mode) pack + extract */
    uint8_t *raw_crc = (uint8_t *)glorp_malloc(raw_cap);
    size_t crc_len = cpio_pack_archive(entries, entry_count, 1, raw_crc, raw_cap);
    if (crc_len == 0) {
        return 0xDEAD0006ULL;
    }
    int extracted_crc = 0;
    if (cpio_extract_archive(raw_crc, crc_len, 1, &extracted_crc) != CPIO_OK ||
        (size_t)extracted_crc != entry_count) {
        return 0xDEAD0007ULL;
    }
    acc = glorp_fnv1a64_bytes(acc, raw_crc, crc_len);
    acc = glorp_fnv1a64_u64(acc, cpio_mm_digest_vfs());

    /* Negative validation checks */
    int neg_hits = 0;
    int dummy = 0;
    /* 1) Corrupt magic */
    raw_newc[2] = '9';
    if (cpio_extract_archive(raw_newc, raw_len, 0, &dummy) == CPIO_ERR_BAD_MAGIC) {
        neg_hits++;
    }
    raw_newc[2] = '0';
    /* 2) Corrupt CRC in 070702 header of "init" (guaranteed valid hex change) */
    for (size_t off = 0; off + 110 < crc_len; off += 4) {
        if (memcmp(raw_crc + off, "070702", 6) == 0 &&
            memcmp(raw_crc + off + 110, "init", 4) == 0) {
            raw_crc[off + 109] = (raw_crc[off + 109] == '0') ? '1' : '0';
            break;
        }
    }
    if (cpio_extract_archive(raw_crc, crc_len, 1, &dummy) == CPIO_ERR_BAD_CRC) {
        neg_hits++;
    }
    /* 3) Truncated archive without TRAILER!!! */
    if (cpio_extract_archive(raw_newc, 256u, 0, &dummy) == CPIO_ERR_TRUNCATED) {
        neg_hits++;
    }
    if (neg_hits != 3) {
        return 0xDEAD0008ULL | (uint64_t)neg_hits;
    }

    return glorp_fnv1a64_u64(acc, (uint64_t)neg_hits);
}
