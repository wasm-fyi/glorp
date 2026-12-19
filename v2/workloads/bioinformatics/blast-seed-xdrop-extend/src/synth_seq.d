module synth_seq;

import types;

@nogc nothrow:

pragma(inline, true)
ulong splitMix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

void generateRandomDNA(ubyte* dst, int len, ref ulong rng) {
    for (int i = 0; i < len; ++i) {
        dst[i] = cast(ubyte)(splitMix64(rng) & 3UL);
    }
    // Inject periodic low-complexity AT/poly-A island to exercise DUST masking
    if (len > 120) {
        for (int i = 40; i < 64; ++i) {
            dst[i] = cast(ubyte)(i & 1); // ACACAC...
        }
    }
}

/// Plants mutated homologous cassettes from query into subject contig (SNPs + indels)
/// so two-hit ungapped & gapped X-drop extensions discover realistic alignments.
void plantHomolog(
    const(ubyte)* query, int qStart, int span,
    ubyte* subj, int sStart, int sMaxLen,
    ref ulong rng, int mutationPct, int indelStride
) {
    int qi = qStart;
    int si = sStart;
    int endQ = qStart + span;

    while (qi < endQ && si < sMaxLen) {
        ulong r = splitMix64(rng);
        int pct = cast(int)(r % 100UL);
        if (indelStride > 0 && ((qi - qStart) % indelStride) == (indelStride - 1) && si + 2 < sMaxLen) {
            if ((r & 1UL) == 0UL) {
                // 1-bp insertion in subject
                subj[si++] = cast(ubyte)((r >> 8) & 3UL);
                subj[si++] = query[qi++];
            } else {
                // 1-bp deletion in subject
                qi++;
            }
            continue;
        }
        if (pct < mutationPct) {
            // Transition/transversion SNP
            subj[si++] = cast(ubyte)((query[qi] + 1 + ((r >> 4) & 2UL)) & 3UL);
        } else {
            subj[si++] = query[qi];
        }
        qi++;
    }
}
