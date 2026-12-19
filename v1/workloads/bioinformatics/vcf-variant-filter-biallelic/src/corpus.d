module corpus;

import vcf_types;

extern(C) @nogc nothrow:

struct VcfWriter {
    ubyte* buf;
    uint pos;
    uint cap;
}

private void w_char(ref VcfWriter w, ubyte c) {
    if (w.pos < w.cap) w.buf[w.pos++] = c;
}

private void w_str(ref VcfWriter w, const(char)* s, uint len) {
    for (uint i = 0; i < len; i++) {
        w_char(w, cast(ubyte)s[i]);
    }
}

private void w_uint(ref VcfWriter w, uint v) {
    ubyte[12] tmp;
    uint n = 0;
    if (v == 0) {
        w_char(w, '0');
        return;
    }
    while (v > 0) {
        tmp[n++] = cast(ubyte)('0' + (v % 10));
        v /= 10;
    }
    while (n > 0) {
        w_char(w, tmp[--n]);
    }
}

private uint lcg_next(ref uint state) {
    state = state * 1664525u + 1013904223u;
    return state;
}

uint generate_vcf_corpus(ubyte* out_buf, uint cap, uint n_variants, uint n_samples) {
    VcfWriter w;
    w.buf = out_buf;
    w.pos = 0;
    w.cap = cap;

    immutable char[] hdr =
        "##fileformat=VCFv4.3\n" ~
        "##FILTER=<ID=LowQual,Description=\"Low site quality\">\n" ~
        "##INFO=<ID=DP,Number=1,Type=Integer,Description=\"Total Depth\">\n" ~
        "##FORMAT=<ID=GT,Number=1,Type=String,Description=\"Genotype\">\n" ~
        "##FORMAT=<ID=DP,Number=1,Type=Integer,Description=\"Read Depth\">\n" ~
        "##FORMAT=<ID=GQ,Number=1,Type=Integer,Description=\"Genotype Quality\">\n" ~
        "##FORMAT=<ID=PL,Number=G,Type=Integer,Description=\"Phred Likelihoods\">\n" ~
        "#CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT";
    w_str(w, hdr.ptr, cast(uint)hdr.length);

    for (uint s = 0; s < n_samples; s++) {
        w_str(w, "\tS", 2);
        w_uint(w, s + 1);
    }
    w_char(w, '\n');

    immutable ubyte[4] bases = ['A', 'C', 'G', 'T'];
    uint rng = 0x9E3779B9u;

    for (uint v = 0; v < n_variants; v++) {
        uint chrom = (v / 20) + 1;
        uint pos = 10000u + v * 173u + (lcg_next(rng) % 79u);
        w_str(w, "chr", 3);
        w_uint(w, chrom);
        w_char(w, '\t');
        w_uint(w, pos);
        w_str(w, "\trs", 3);
        w_uint(w, 100000u + v);
        w_char(w, '\t');

        uint kind = v % 16;
        ubyte ref_b = bases[(v + (lcg_next(rng) >> 24)) & 3];
        ubyte alt_b = bases[(ref_b == 'A' ? 2 : (ref_b == 'G' ? 0 : (ref_b == 'C' ? 3 : 1)))];
        if ((v % 3) == 1) {
            // Transversion
            alt_b = bases[((v + 1) & 3)];
            if (alt_b == ref_b) alt_b = bases[((v + 2) & 3)];
        }

        if (kind == 13) {
            // Multiallelic site
            w_char(w, ref_b);
            w_char(w, '\t');
            w_char(w, alt_b);
            w_char(w, ',');
            w_char(w, bases[(v + 3) & 3] == ref_b ? 'A' : bases[(v + 3) & 3]);
        } else if (kind == 14) {
            // Indel site
            w_char(w, ref_b);
            w_char(w, bases[(v + 1) & 3]);
            w_char(w, '\t');
            w_char(w, ref_b);
        } else {
            w_char(w, ref_b);
            w_char(w, '\t');
            w_char(w, alt_b);
        }

        // QUAL
        uint qual = (kind == 11) ? (12u + (lcg_next(rng) % 15u)) : (45u + (lcg_next(rng) % 350u));
        w_char(w, '\t');
        w_uint(w, qual);
        w_str(w, ".5", 2);

        // FILTER
        if (kind == 12) {
            w_str(w, "\tLowQual", 8);
        } else {
            w_str(w, "\tPASS", 5);
        }

        // INFO
        w_str(w, "\tDP=", 4);
        w_uint(w, 24u * (18u + (v % 22u)));

        // Alternate FORMAT order every 5th variant to exercise dynamic FORMAT index mapping
        bool alt_fmt = (v % 5) == 3;
        if (alt_fmt) {
            w_str(w, "\tGQ:DP:PL:GT", 12);
        } else {
            w_str(w, "\tGT:DP:GQ:PL", 12);
        }

        // Sample genotypes
        // kind == 15 simulates extreme HWE excess heterozygosity (nearly all 0/1)
        uint p_alt_pct = 8u + (v * 7u) % 42u;
        for (uint s = 0; s < n_samples; s++) {
            w_char(w, '\t');
            uint r = lcg_next(rng) % 1000u;

            ubyte gt = GT_HOM_REF;
            if (kind == 15) {
                gt = (s % 10 == 0) ? GT_HOM_REF : GT_HET;
            } else if (r < 20u) {
                gt = GT_MISSING;
            } else {
                uint a1 = (lcg_next(rng) % 100u) < p_alt_pct ? 1 : 0;
                uint a2 = (lcg_next(rng) % 100u) < p_alt_pct ? 1 : 0;
                gt = cast(ubyte)(a1 + a2);
            }

            uint dp = (r >= 20u && r < 55u) ? (4u + (lcg_next(rng) % 5u)) : (14u + (lcg_next(rng) % 45u));
            uint gq = (r >= 20u && r < 75u) ? (10u + (lcg_next(rng) % 9u)) : (28u + (lcg_next(rng) % 71u));

            uint[3] pl;
            if (gt == GT_HOM_REF) {
                pl[0] = 0;
                pl[1] = gq + 12u;
                pl[2] = gq * 4u + 60u;
            } else if (gt == GT_HET) {
                pl[0] = gq + 15u;
                pl[1] = 0;
                pl[2] = gq + 22u;
            } else if (gt == GT_HOM_ALT) {
                pl[0] = gq * 4u + 80u;
                pl[1] = gq + 10u;
                pl[2] = 0;
            } else {
                pl[0] = 0;
                pl[1] = 0;
                pl[2] = 0;
            }

            char sep = ((s + v) & 3) == 0 ? '|' : '/';
            const(char)* gt_str = (gt == GT_HOM_REF) ? (sep == '|' ? "0|0" : "0/0")
                                : (gt == GT_HET)     ? (sep == '|' ? "0|1" : "0/1")
                                : (gt == GT_HOM_ALT) ? (sep == '|' ? "1|1" : "1/1")
                                : "./.";

            if (alt_fmt) {
                w_uint(w, gq);
                w_char(w, ':');
                w_uint(w, dp);
                w_char(w, ':');
                w_uint(w, pl[0]); w_char(w, ','); w_uint(w, pl[1]); w_char(w, ','); w_uint(w, pl[2]);
                w_char(w, ':');
                w_str(w, gt_str, 3);
            } else {
                w_str(w, gt_str, 3);
                w_char(w, ':');
                w_uint(w, dp);
                w_char(w, ':');
                w_uint(w, gq);
                w_char(w, ':');
                w_uint(w, pl[0]); w_char(w, ','); w_uint(w, pl[1]); w_char(w, ','); w_uint(w, pl[2]);
            }
        }
        w_char(w, '\n');
    }

    return w.pos;
}
