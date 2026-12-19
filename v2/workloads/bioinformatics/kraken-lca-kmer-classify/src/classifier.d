module classifier;

import taxonomy;
import kmer_db;

nothrow @nogc:

enum int MAX_READ_LEN = 160;
enum int NUM_READS = 1200;

struct ReadClassification {
    uint taxid;
    uint rootPathScore;
    uint hitKmers;
    uint totalKmers;
}

struct ClassifierSummary {
    uint[9] rankCounts;         // indexed by Rank 0..8
    uint[MAX_NODES] taxidCounts;
    uint exactSpeciesMatches;
    uint genusOrBetterMatches;
    ulong totalPathScore;
}

private void reverseComplement(const ubyte* src, ubyte* dst, int len) {
    for (int i = 0; i < len; i++) {
        dst[i] = cast(ubyte)(src[len - 1 - i] ^ 3);
    }
}

pragma(inline, false)
ReadClassification classifyRead(
    const KmerDatabase* db,
    const TaxonomyTree* tax,
    const ubyte* readSeq,
    int readLen,
    uint* scratchHitCounts,
    ubyte* scratchSeen
) {
    int[MAX_READ_LEN] activeNodes;
    int numActive = 0;
    uint hitKmers = 0;
    uint totalKmers = 0;

    ulong fwd = 0;
    ulong rev = 0;
    for (int i = 0; i < readLen; i++) {
        ulong canon = canonicalKmerStep(fwd, rev, readSeq[i]);
        if (i >= KMER_K - 1) {
            totalKmers++;
            uint t = lookupKmer(db, canon);
            if (t > 0 && t < cast(uint)tax.numNodes) {
                hitKmers++;
                int cur = cast(int)t;
                scratchHitCounts[cur]++;
                // Mark this node and all its ancestors as active in the read's hit subtree
                while (cur > 0 && !scratchSeen[cur]) {
                    scratchSeen[cur] = 1;
                    if (numActive < MAX_READ_LEN) {
                        activeNodes[numActive++] = cur;
                    }
                    cur = tax.parent[cur];
                }
            }
        }
    }

    if (hitKmers == 0) {
        return ReadClassification(0, 0, 0, totalKmers);
    }

    // Kraken root-to-leaf path scoring over active nodes
    uint bestScore = 0;
    int bestNode = 0;
    for (int idx = 0; idx < numActive; idx++) {
        int u = activeNodes[idx];
        uint pathScore = 0;
        int cur = u;
        while (cur > 0) {
            pathScore += scratchHitCounts[cur];
            cur = tax.parent[cur];
        }
        if (pathScore > bestScore) {
            bestScore = pathScore;
            bestNode = u;
        } else if (pathScore == bestScore && bestNode != 0) {
            bestNode = lca(tax, bestNode, u);
        }
    }

    // Confidence walk-up: require >= 15% of read k-mers in assigned node's subtree
    int finalNode = bestNode;
    while (finalNode > 0) {
        uint subtreeHits = 0;
        for (int idx = 0; idx < numActive; idx++) {
            int u = activeNodes[idx];
            if (scratchHitCounts[u] > 0) {
                if (lca(tax, finalNode, u) == finalNode) {
                    subtreeHits += scratchHitCounts[u];
                }
            }
        }
        if (subtreeHits * 100 >= totalKmers * 15) {
            break;
        }
        finalNode = tax.parent[finalNode];
    }

    // Clean scratch arrays only for touched active nodes
    for (int idx = 0; idx < numActive; idx++) {
        int u = activeNodes[idx];
        scratchHitCounts[u] = 0;
        scratchSeen[u] = 0;
    }

    return ReadClassification(cast(uint)finalNode, bestScore, hitKmers, totalKmers);
}

void runMetagenomicClassification(
    const KmerDatabase* db,
    const TaxonomyTree* tax,
    ulong seed,
    ClassifierSummary* summary
) {
    for (int i = 0; i < 9; i++) summary.rankCounts[i] = 0;
    for (int i = 0; i < MAX_NODES; i++) summary.taxidCounts[i] = 0;
    summary.exactSpeciesMatches = 0;
    summary.genusOrBetterMatches = 0;
    summary.totalPathScore = 0;

    uint[MAX_NODES] scratchHitCounts;
    ubyte[MAX_NODES] scratchSeen;
    for (int i = 0; i < MAX_NODES; i++) {
        scratchHitCounts[i] = 0;
        scratchSeen[i] = 0;
    }

    ubyte[MAX_READ_LEN] readBuf;
    ubyte[MAX_READ_LEN] rcBuf;

    for (int r = 0; r < NUM_READS; r++) {
        ulong mode = splitmix64(seed) % 20UL;
        int readLen = 110 + cast(int)(splitmix64(seed) % 41UL);
        if (readLen > GENOME_LEN) readLen = GENOME_LEN;

        int trueSpeciesTaxid = 0;
        int trueGenusTaxid = 0;

        if (mode == 0) {
            // 5% novel/random reads (should remain unclassified or low-confidence)
            for (int i = 0; i < readLen; i++) {
                readBuf[i] = cast(ubyte)(splitmix64(seed) & 3UL);
            }
        } else {
            int gIdx = cast(int)(splitmix64(seed) % cast(ulong)db.numGenomes);
            trueSpeciesTaxid = tax.speciesIds[gIdx];
            trueGenusTaxid = tax.parent[trueSpeciesTaxid];

            int maxStart = GENOME_LEN - readLen;
            int start = (maxStart > 0) ? cast(int)(splitmix64(seed) % cast(ulong)(maxStart + 1)) : 0;

            for (int i = 0; i < readLen; i++) {
                ubyte b = db.genomes[gIdx][start + i];
                // ~2.5% sequencing error
                if ((splitmix64(seed) % 40UL) == 0UL) {
                    b = cast(ubyte)((b + 1 + (splitmix64(seed) % 3UL)) & 3UL);
                }
                readBuf[i] = b;
            }
            // 50% reverse-complement strand
            if (splitmix64(seed) & 1UL) {
                reverseComplement(&readBuf[0], &rcBuf[0], readLen);
                for (int i = 0; i < readLen; i++) readBuf[i] = rcBuf[i];
            }
        }

        ReadClassification res = classifyRead(
            db, tax, &readBuf[0], readLen, &scratchHitCounts[0], &scratchSeen[0]
        );

        Rank rk = (res.taxid < cast(uint)tax.numNodes) ? tax.rank[res.taxid] : Rank.Unclassified;
        summary.rankCounts[cast(int)rk]++;
        if (res.taxid < cast(uint)MAX_NODES) {
            summary.taxidCounts[res.taxid]++;
        }
        summary.totalPathScore += cast(ulong)res.rootPathScore;

        if (trueSpeciesTaxid > 0 && res.taxid == cast(uint)trueSpeciesTaxid) {
            summary.exactSpeciesMatches++;
            summary.genusOrBetterMatches++;
        } else if (trueGenusTaxid > 0 && res.taxid != 0) {
            if (res.taxid == cast(uint)trueGenusTaxid ||
                lca(tax, trueGenusTaxid, cast(int)res.taxid) == trueGenusTaxid) {
                summary.genusOrBetterMatches++;
            }
        }
    }
}
