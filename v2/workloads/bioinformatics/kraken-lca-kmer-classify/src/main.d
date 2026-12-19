module main;

import taxonomy;
import kmer_db;
import classifier;

nothrow @nogc:

__gshared TaxonomyTree g_tax;
__gshared KmerDatabase g_db;
__gshared ClassifierSummary g_summary;

pragma(inline, true)
private ulong fnv1aU64(ulong h, ulong v) {
    for (int i = 0; i < 8; i++) {
        h ^= (v & 0xFFUL);
        h *= 1099511628211UL;
        v >>= 8;
    }
    return h;
}

extern (C) ulong benchmark() {
    buildTaxonomy(&g_tax, 0x4B52414B454E3201UL);
    buildReferenceGenomes(&g_db, &g_tax, 0x8877665544332211UL);
    indexGenomesToDb(&g_db, &g_tax);
    runMetagenomicClassification(&g_db, &g_tax, 0xDEADBEEF12349876UL, &g_summary);

    ulong h = 14695981039346656037UL;
    h = fnv1aU64(h, cast(ulong)g_tax.numNodes);
    h = fnv1aU64(h, cast(ulong)g_tax.numSpecies);
    h = fnv1aU64(h, cast(ulong)g_db.numEntries);
    h = fnv1aU64(h, cast(ulong)g_db.numUnique);
    h = fnv1aU64(h, cast(ulong)g_summary.exactSpeciesMatches);
    h = fnv1aU64(h, cast(ulong)g_summary.genusOrBetterMatches);
    h = fnv1aU64(h, g_summary.totalPathScore);

    for (int r = 0; r < 9; r++) {
        h = fnv1aU64(h, cast(ulong)g_summary.rankCounts[r]);
    }
    for (int i = 0; i < g_tax.numNodes; i++) {
        if (g_summary.taxidCounts[i] > 0) {
            h = fnv1aU64(h, (cast(ulong)i << 32) | cast(ulong)g_summary.taxidCounts[i]);
        }
    }
    // Also spot-check a slice of unique DB k-mers & LCA invariants
    int step = (g_db.numUnique > 128) ? (g_db.numUnique / 128) : 1;
    for (int i = 0; i < g_db.numUnique; i += step) {
        h = fnv1aU64(h, g_db.entries[i].kmer ^ (cast(ulong)g_db.entries[i].taxid << 17));
    }
    return h;
}
