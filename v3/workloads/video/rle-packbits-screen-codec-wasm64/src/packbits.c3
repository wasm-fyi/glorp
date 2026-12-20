module packbits;

// PackBits RLE encoder (Apple TN1023 / TIFF Compression=32773).
// Returns compressed byte count, or 0 on overflow.
fn uint encode_packbits(char* src, uint src_len, char* dst, uint dst_cap) {
    uint i = 0;
    uint o = 0;

    while (i < src_len) {
        // Check for a replicate run starting at i
        uint run = 1;
        while (i + run < src_len && run < 128 && src[i + run] == src[i]) {
            run++;
        }

        if (run >= 3) {
            if (o + 2 > dst_cap) return 0;
            dst[o++] = (char)(257 - run); // -((int)run - 1) mod 256
            dst[o++] = src[i];
            i += run;
            continue;
        }

        // Collect a literal run until we hit a replicate run of >= 3 bytes
        uint lit_start = i;
        uint lit_len = 0;
        while (i < src_len && lit_len < 128) {
            if (i + 2 < src_len && src[i] == src[i + 1] && src[i] == src[i + 2]) {
                break;
            }
            i++;
            lit_len++;
        }

        if (o + 1 + lit_len > dst_cap) return 0;
        dst[o++] = (char)(lit_len - 1);
        for (uint k = 0; k < lit_len; k++) {
            dst[o++] = src[lit_start + k];
        }
    }

    return o;
}

// PackBits RLE decoder.
// Returns decompressed byte count, or 0 on malformed/overflow stream.
fn uint decode_packbits(char* src, uint src_len, char* dst, uint dst_cap) {
    uint i = 0;
    uint o = 0;

    while (i < src_len) {
        uint ctrl = (uint)(char)src[i++];
        if (ctrl <= 127) {
            uint count = ctrl + 1;
            if (i + count > src_len || o + count > dst_cap) return 0;
            for (uint k = 0; k < count; k++) {
                dst[o++] = src[i++];
            }
        } else if (ctrl >= 129) {
            uint count = 257 - ctrl;
            if (i >= src_len || o + count > dst_cap) return 0;
            char val = src[i++];
            for (uint k = 0; k < count; k++) {
                dst[o++] = val;
            }
        }
        // ctrl == 128 is PackBits no-op
    }

    return o;
}
