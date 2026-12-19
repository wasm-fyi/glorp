module karlin;

import types;

@nogc nothrow:

/// Pure IEEE-754 natural logarithm for x > 0 (zero host imports).
double lnPure(double x) {
    if (x <= 0.0) return -1e9;
    int exp2 = 0;
    while (x >= 2.0) {
        x *= 0.5;
        exp2++;
    }
    while (x < 1.0) {
        x *= 2.0;
        exp2--;
    }
    double y = (x - 1.0) / (x + 1.0);
    double y2 = y * y;
    double lnx = 2.0 * y * (1.0 + y2 * (1.0 / 3.0 + y2 * (1.0 / 5.0 + y2 * (1.0 / 7.0 + y2 * (1.0 / 9.0 + y2 / 11.0)))));
    return lnx + cast(double) exp2 * LN2;
}

/// Pure IEEE-754 exp(x) via range reduction by ln(2) (zero host imports).
double expPure(double x) {
    if (x < -700.0) return 0.0;
    if (x > 700.0) return 1e300;
    enum double INV_LN2 = 1.44269504088896340736;
    int k = cast(int)(x * INV_LN2);
    if (x < 0.0) k--;
    double r = x - cast(double) k * LN2;
    double er = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 + r * (1.0 / 120.0 + r / 720.0)))));
    double scale = 1.0;
    while (k > 0) { scale *= 2.0; k--; }
    while (k < 0) { scale *= 0.5; k++; }
    return er * scale;
}

/// Computes Karlin-Altschul bitscore S' = (lambda * S - ln(K)) / ln(2).
double computeBitscore(int rawScore) {
    double lnK = lnPure(KA_K);
    return (KA_LAMBDA * cast(double) rawScore - lnK) / LN2;
}

/// Computes Karlin-Altschul E-value E = m * n * K * exp(-lambda * S).
double computeEvalue(int rawScore, int queryLen, int dbLen) {
    return cast(double) queryLen * cast(double) dbLen * KA_K * expPure(-KA_LAMBDA * cast(double) rawScore);
}

/// Deduplicates overlapping gapped HSPs on the same contig and sorts descending by bitscore.
int deduplicateAndRankHSPs(GappedHSP* hsps, int count, int queryLen, int dbLen) {
    for (int i = 0; i < count; ++i) {
        hsps[i].bitscore = computeBitscore(hsps[i].rawScore);
    }

    // Insertion sort descending by rawScore
    for (int i = 1; i < count; ++i) {
        GappedHSP key = hsps[i];
        int j = i - 1;
        while (j >= 0 && hsps[j].rawScore < key.rawScore) {
            hsps[j + 1] = hsps[j];
            j--;
        }
        hsps[j + 1] = key;
    }

    // Greedy interval suppression of redundant HSPs overlapping >50% on both query & subject
    int kept = 0;
    for (int i = 0; i < count; ++i) {
        bool shadowed = false;
        for (int k = 0; k < kept; ++k) {
            if (hsps[i].contigId != hsps[k].contigId) continue;
            int qOvStart = (hsps[i].qStart > hsps[k].qStart) ? hsps[i].qStart : hsps[k].qStart;
            int qOvEnd = (hsps[i].qEnd < hsps[k].qEnd) ? hsps[i].qEnd : hsps[k].qEnd;
            int sOvStart = (hsps[i].sStart > hsps[k].sStart) ? hsps[i].sStart : hsps[k].sStart;
            int sOvEnd = (hsps[i].sEnd < hsps[k].sEnd) ? hsps[i].sEnd : hsps[k].sEnd;
            int qLenI = hsps[i].qEnd - hsps[i].qStart;
            int sLenI = hsps[i].sEnd - hsps[i].sStart;
            if (qOvEnd > qOvStart && sOvEnd > sOvStart && qLenI > 0 && sLenI > 0) {
                if ((qOvEnd - qOvStart) * 2 >= qLenI && (sOvEnd - sOvStart) * 2 >= sLenI) {
                    shadowed = true;
                    break;
                }
            }
        }
        if (!shadowed) {
            double ev = computeEvalue(hsps[i].rawScore, queryLen, dbLen);
            if (ev <= 10.0) {
                hsps[kept++] = hsps[i];
            }
        }
    }
    return kept;
}
