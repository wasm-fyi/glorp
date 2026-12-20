module orc_chunk;

import orc_types;

/// Official Apache ORC compression block codec (3-byte LE chunk header + vendored LZ4)
/// Header: bit 0 = isOriginal (1=raw, 0=LZ4 compressed), bits 1..23 = compressed/raw chunk length.
enum size_t ORC_CHUNK_SIZE = 16384;

@nogc nothrow {
    void orcCompressStreamLZ4(const(ubyte)* src, size_t srcLen, ref ByteBuf dst) {
        if (srcLen == 0) return;
        size_t maxComp = ORC_CHUNK_SIZE + (ORC_CHUNK_SIZE / 255) + 64;
        ubyte* scratch = cast(ubyte*) glorp_malloc(maxComp);

        size_t pos = 0;
        while (pos < srcLen) {
            size_t chunkLen = srcLen - pos;
            if (chunkLen > ORC_CHUNK_SIZE) chunkLen = ORC_CHUNK_SIZE;

            int csz = LZ4_compress_default(
                cast(const(char)*)(src + pos),
                cast(char*) scratch,
                cast(int) chunkLen,
                cast(int) maxComp
            );

            if (csz > 0 && cast(size_t) csz < chunkLen) {
                // Compressed chunk: isOriginal = 0
                uint hdr = (cast(uint) csz) << 1;
                dst.putByte(cast(ubyte)(hdr & 0xFF));
                dst.putByte(cast(ubyte)((hdr >> 8) & 0xFF));
                dst.putByte(cast(ubyte)((hdr >> 16) & 0xFF));
                dst.putBytes(scratch, cast(size_t) csz);
            } else {
                // Stored chunk: isOriginal = 1
                uint hdr = ((cast(uint) chunkLen) << 1) | 1u;
                dst.putByte(cast(ubyte)(hdr & 0xFF));
                dst.putByte(cast(ubyte)((hdr >> 8) & 0xFF));
                dst.putByte(cast(ubyte)((hdr >> 16) & 0xFF));
                dst.putBytes(src + pos, chunkLen);
            }
            pos += chunkLen;
        }

        glorp_free(scratch);
    }

    bool orcDecompressStreamLZ4(const(ubyte)* src, size_t srcLen, ref ByteBuf dst) {
        dst.reset();
        ubyte* scratch = cast(ubyte*) glorp_malloc(ORC_CHUNK_SIZE + 64);

        size_t pos = 0;
        while (pos < srcLen) {
            if (pos + 3 > srcLen) {
                glorp_free(scratch);
                return false;
            }
            uint hdr = cast(uint) src[pos]
                | (cast(uint) src[pos + 1] << 8)
                | (cast(uint) src[pos + 2] << 16);
            pos += 3;

            bool isOrig = (hdr & 1u) != 0;
            uint clen = hdr >> 1;
            if (pos + clen > srcLen) {
                glorp_free(scratch);
                return false;
            }

            if (isOrig) {
                dst.putBytes(src + pos, clen);
            } else {
                int dec = LZ4_decompress_safe(
                    cast(const(char)*)(src + pos),
                    cast(char*) scratch,
                    cast(int) clen,
                    cast(int) ORC_CHUNK_SIZE
                );
                if (dec < 0) {
                    glorp_free(scratch);
                    return false;
                }
                dst.putBytes(scratch, cast(size_t) dec);
            }
            pos += clen;
        }

        glorp_free(scratch);
        return true;
    }
}
