module huffman;

// RFC 7541 Appendix B Canonical Huffman Codec
// Includes 256-node root 8-bit fast LUT + canonical bit-length prefix decoder.

const int HUFF_SYMS = 257; // 0..255 + 256 (EOS)
const int MAX_BITS = 30;

const char[HUFF_SYMS] HUFF_LENS = {
    13,23,28,28,28,28,28,28,28,24,30,28,28,30,28,28,
    28,28,28,28,28,28,30,28,28,28,28,28,28,28,28,28,
     6,10,10,12,13, 6, 8,11,10,10, 8,11, 8, 6, 6, 6,
     5, 5, 5, 6, 6, 6, 6, 6, 6, 6, 7, 8,15, 6,12,10,
    13, 6, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7,
     7, 7, 7, 7, 7, 7, 7, 7, 8, 7, 8,13,19,13,14, 6,
    15, 5, 6, 5, 6, 5, 6, 6, 6, 5, 7, 7, 6, 6, 6, 5,
     6, 7, 6, 5, 5, 6, 7, 7, 7, 7, 7,15,11,14,13,28,
    20,22,20,20,22,22,22,23,22,23,23,23,23,23,24,23,
    24,24,22,23,24,23,23,23,23,21,22,23,22,23,23,24,
    22,21,20,22,22,23,23,21,23,22,22,24,21,22,23,23,
    21,21,22,21,23,22,23,23,20,22,22,22,23,22,22,23,
    26,26,20,19,22,23,22,25,26,26,26,27,27,26,24,25,
    19,21,26,27,27,26,27,24,21,21,26,26,28,27,27,27,
    20,24,20,21,22,21,21,23,22,22,25,25,24,24,26,23,
    26,27,26,26,27,27,27,27,27,28,27,27,27,27,27,26,
    30
};

struct HuffLutNode
{
    short sym;   // >= 0 if decoded within <= 8 bits, -1 if > 8 bits
    char  bits;  // bit length consumed (1..8)
}

struct HuffTables
{
    uint[HUFF_SYMS] codes;
    HuffLutNode[256] lut8;      // 256-node 8-bit fast prefix lookup table
    uint[MAX_BITS + 1] first_code;
    ushort[MAX_BITS + 1] first_sym;
    ushort[MAX_BITS + 1] count_len;
    ushort[HUFF_SYMS] sorted_syms;
    bool initialized;
}

HuffTables g_huff;

fn void huffman_init()
{
    if (g_huff.initialized) return;

    for (int l = 0; l <= MAX_BITS; l++)
    {
        g_huff.count_len[l] = 0;
        g_huff.first_code[l] = 0;
        g_huff.first_sym[l] = 0;
    }

    uint code = 0;
    int prev_len = 0;
    int sorted_pos = 0;

    for (int length = 1; length <= MAX_BITS; length++)
    {
        code <<= (length - prev_len);
        prev_len = length;
        g_huff.first_code[length] = code;
        g_huff.first_sym[length] = (ushort)sorted_pos;

        for (int sym = 0; sym < HUFF_SYMS; sym++)
        {
            if ((int)HUFF_LENS[sym] == length)
            {
                g_huff.codes[sym] = code;
                g_huff.sorted_syms[sorted_pos] = (ushort)sym;
                sorted_pos += 1;
                g_huff.count_len[length] += 1;
                code += 1;
            }
        }
    }

    // Build 256-node root LUT for all codes with bit-length <= 8
    for (int p = 0; p < 256; p++)
    {
        g_huff.lut8[p] = { -1, 0 };
    }

    for (int sym = 0; sym < 256; sym++)
    {
        int bl = (int)HUFF_LENS[sym];
        if (bl <= 8)
        {
            uint shift = (uint)(8 - bl);
            uint base = g_huff.codes[sym] << shift;
            uint span = 1u << shift;
            for (uint k = 0; k < span; k++)
            {
                g_huff.lut8[base + k] = {
                    (short)sym,
                    (char)bl,
                };
            }
        }
    }

    g_huff.initialized = true;
}

fn int huffman_encoded_len(char* src, int len)
{
    huffman_init();
    int total_bits = 0;
    for (int i = 0; i < len; i++)
    {
        total_bits += (int)HUFF_LENS[(char)src[i]];
    }
    return (total_bits + 7) >> 3;
}

fn int huffman_encode(char* src, int len, char* dst, int cap)
{
    huffman_init();
    ulong acc = 0;
    int nbits = 0;
    int out = 0;

    for (int i = 0; i < len; i++)
    {
        char sym = (char)src[i];
        int bl = (int)HUFF_LENS[sym];
        acc = (acc << bl) | (ulong)g_huff.codes[sym];
        nbits += bl;
        while (nbits >= 8)
        {
            nbits -= 8;
            if (out >= cap) return -1;
            dst[out] = (char)((acc >> nbits) & 0xFF);
            out += 1;
            acc &= ((1uL << nbits) - 1uL);
        }
    }

    if (nbits > 0)
    {
        if (out >= cap) return -1;
        int pad_bits = 8 - nbits;
        ulong padded = (acc << pad_bits) | ((1uL << pad_bits) - 1uL);
        dst[out] = (char)(padded & 0xFF);
        out += 1;
    }
    return out;
}

// Decode RFC 7541 Huffman string using 256-node root LUT + canonical prefix search.
// Strictly rejects non-1 padding, >= 8-bit padding, and explicit EOS symbol (256).
fn int huffman_decode(char* src, int src_len, char* dst, int dst_cap)
{
    huffman_init();
    ulong bitbuf = 0;
    int nbits = 0;
    int in_pos = 0;
    int out_pos = 0;

    while (in_pos < src_len || nbits > 0)
    {
        while (nbits < 30 && in_pos < src_len)
        {
            bitbuf = (bitbuf << 8) | (ulong)((char)src[in_pos]);
            in_pos += 1;
            nbits += 8;
        }

        if (nbits == 0) break;

        // Fast 256-node LUT lookup when >= 8 bits available (or padded on right)
        uint top8;
        if (nbits >= 8)
        {
            top8 = (uint)((bitbuf >> (nbits - 8)) & 0xFF);
            HuffLutNode node = g_huff.lut8[top8];
            if (node.sym >= 0)
            {
                if (out_pos >= dst_cap) return -1;
                dst[out_pos] = (char)node.sym;
                out_pos += 1;
                nbits -= (int)node.bits;
                bitbuf &= (nbits > 0) ? ((1uL << nbits) - 1uL) : 0uL;
                continue;
            }
        }
        else
        {
            // Fewer than 8 bits remain at EOF: check if a <= nbits symbol matches, else verify EOS padding
            top8 = (uint)((bitbuf << (8 - nbits)) & 0xFF);
            HuffLutNode node = g_huff.lut8[top8];
            if (node.sym >= 0 && (int)node.bits <= nbits)
            {
                if (out_pos >= dst_cap) return -1;
                dst[out_pos] = (char)node.sym;
                out_pos += 1;
                nbits -= (int)node.bits;
                bitbuf &= (nbits > 0) ? ((1uL << nbits) - 1uL) : 0uL;
                continue;
            }
            // Remaining bits must be all 1s (prefix of EOS) and < 8 bits
            ulong eos_pad = (1uL << nbits) - 1uL;
            if ((bitbuf & eos_pad) != eos_pad) return -1;
            break;
        }

        // Fallback to canonical prefix decode for symbols of length 10..30 bits
        bool decoded = false;
        for (int bl = 10; bl <= MAX_BITS && bl <= nbits; bl++)
        {
            ushort cnt = g_huff.count_len[bl];
            if (cnt == 0) continue;
            uint cand = (uint)(bitbuf >> (nbits - bl));
            uint fc = g_huff.first_code[bl];
            if (cand >= fc && (cand - fc) < (uint)cnt)
            {
                ushort sym = g_huff.sorted_syms[g_huff.first_sym[bl] + (ushort)(cand - fc)];
                if (sym == 256) return -1; // RFC 7541 Section 5.2: EOS must not appear
                if (out_pos >= dst_cap) return -1;
                dst[out_pos] = (char)sym;
                out_pos += 1;
                nbits -= bl;
                bitbuf &= (nbits > 0) ? ((1uL << nbits) - 1uL) : 0uL;
                decoded = true;
                break;
            }
        }

        if (!decoded)
        {
            // At EOF with trailing EOS padding (<= 7 bits, all 1s)
            if (in_pos >= src_len && nbits < 8)
            {
                ulong eos_pad = (1uL << nbits) - 1uL;
                if ((bitbuf & eos_pad) == eos_pad) break;
            }
            return -1;
        }
    }

    return out_pos;
}
