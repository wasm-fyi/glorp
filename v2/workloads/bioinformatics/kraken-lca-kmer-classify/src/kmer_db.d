module kmer_db;

import taxonomy;

nothrow @nogc:

enum int KMER_K = 31;
enum ulong KMER_MASK = (1UL << (KMER_K * 2)) - 1UL;
enum int GENOME_LEN = 240;
enum int MAX_SPECIES_GENOMES = 400;
enum int MAX_RAW_KMERS = 85000;
enum int PREFIX_BITS = 12;
enum int NUM_BUCKETS = 1 << PREFIX_BITS; // 4096

struct KmerEntry {
    ulong kmer;
    uint taxid;
}

struct KmerDatabase {
    ubyte[GENOME_LEN][MAX_SPECIES_GENOMES] genomes;
    int numGenomes;

    KmerEntry[MAX_RAW_KMERS] entries;
    int numEntries;
    int numUnique;
    int[NUM_BUCKETS + 1] bucketOff;
}

pragma(inline, true)
ulong canonicalKmerStep(ref ulong fwd, ref ulong rev, ubyte base) {
    ulong b = cast(ulong)(base & 3);
    fwd = ((fwd << 2) | b) & KMER_MASK;
    rev = (rev >> 2) | ((b ^ 3UL) << ((KMER_K - 1) * 2));
    return (fwd < rev) ? fwd : rev;
}

private void genBlock(ubyte* dst, int len, ulong seed) {
    ulong s = seed;
    for (int i = 0; i < len; i++) {
        s = splitmix64(s);
        dst[i] = cast(ubyte)(s & 3UL);
    }
}

private void mutateBlock(ubyte* dst, int len, int pct, ref ulong rng) {
    for (int i = 0; i < len; i++) {
        if ((splitmix64(rng) % 100UL) < cast(ulong)pct) {
            dst[i] = cast(ubyte)((dst[i] + 1 + (splitmix64(rng) % 3UL)) & 3UL);
        }
    }
}

void buildReferenceGenomes(KmerDatabase* db, const TaxonomyTree* tax, ulong seed) {
    db.numGenomes = tax.numSpecies;
    if (db.numGenomes > MAX_SPECIES_GENOMES) db.numGenomes = MAX_SPECIES_GENOMES;

    // Generate conserved clade blocks keyed by node ID so sibling species/genera share 31-mers
    for (int s = 0; s < db.numGenomes; s++) {
        int spId = tax.speciesIds[s];
        int gnId = tax.parent[spId];
        int fmId = tax.parent[gnId];
        int orId = tax.parent[fmId];
        int clId = tax.parent[orId];

        ubyte* g = &db.genomes[s][0];
        // Region 0..49: Class-level conserved housekeeping sequence (slight drift)
        genBlock(g, 50, 0x1000000000000001UL ^ (cast(ulong)clId * 0x9E3779B97F4A7C15UL));
        ulong rng = seed ^ (cast(ulong)spId * 0x517CC1B727220A95UL);
        mutateBlock(g, 50, 2, rng);

        // Region 50..109: Family-level conserved operon
        genBlock(g + 50, 60, 0x2000000000000002UL ^ (cast(ulong)fmId * 0xBF58476D1CE4E5B9UL));
        mutateBlock(g + 50, 60, 3, rng);

        // Region 110..169: Genus-level shared core
        genBlock(g + 110, 60, 0x3000000000000003UL ^ (cast(ulong)gnId * 0x94D049BB133111EBUL));
        mutateBlock(g + 110, 60, 2, rng);

        // Region 170..239: Species-specific hypervariable locus
        genBlock(g + 170, 70, 0x4000000000000004UL ^ (cast(ulong)spId * 0xD6E8FEB86659FD93UL));
    }
}

private void insertionSort(KmerEntry* arr, int lo, int hi) {
    for (int i = lo + 1; i <= hi; i++) {
        KmerEntry key = arr[i];
        int j = i - 1;
        while (j >= lo && (arr[j].kmer > key.kmer || (arr[j].kmer == key.kmer && arr[j].taxid > key.taxid))) {
            arr[j + 1] = arr[j];
            j--;
        }
        arr[j + 1] = key;
    }
}

private void sortEntries(KmerEntry* arr, int n) {
    if (n <= 1) return;
    int[64] stackLo;
    int[64] stackHi;
    int top = 0;
    stackLo[0] = 0;
    stackHi[0] = n - 1;

    while (top >= 0) {
        int lo = stackLo[top];
        int hi = stackHi[top];
        top--;
        if (hi - lo <= 24) {
            insertionSort(arr, lo, hi);
            continue;
        }
        int mid = lo + ((hi - lo) >> 1);
        ulong pivot = arr[mid].kmer;
        int i = lo;
        int j = hi;
        while (i <= j) {
            while (arr[i].kmer < pivot) i++;
            while (arr[j].kmer > pivot) j--;
            if (i <= j) {
                KmerEntry tmp = arr[i];
                arr[i] = arr[j];
                arr[j] = tmp;
                i++;
                j--;
            }
        }
        if (j - lo > hi - i) {
            if (lo < j) { top++; stackLo[top] = lo; stackHi[top] = j; }
            if (i < hi) { top++; stackLo[top] = i; stackHi[top] = hi; }
        } else {
            if (i < hi) { top++; stackLo[top] = i; stackHi[top] = hi; }
            if (lo < j) { top++; stackLo[top] = lo; stackHi[top] = j; }
        }
    }
}

void indexGenomesToDb(KmerDatabase* db, const TaxonomyTree* tax) {
    int count = 0;
    for (int s = 0; s < db.numGenomes; s++) {
        uint spTaxid = cast(uint)tax.speciesIds[s];
        ulong fwd = 0;
        ulong rev = 0;
        for (int i = 0; i < GENOME_LEN; i++) {
            ulong canon = canonicalKmerStep(fwd, rev, db.genomes[s][i]);
            if (i >= KMER_K - 1 && count < MAX_RAW_KMERS) {
                db.entries[count].kmer = canon;
                db.entries[count].taxid = spTaxid;
                count++;
            }
        }
    }
    db.numEntries = count;

    sortEntries(&db.entries[0], count);

    // Deduplicate identical 31-mers by collapsing taxids with O(1) Euler LCA
    int u = 0;
    for (int i = 0; i < count; i++) {
        if (u > 0 && db.entries[u - 1].kmer == db.entries[i].kmer) {
            int merged = lca(tax, cast(int)db.entries[u - 1].taxid, cast(int)db.entries[i].taxid);
            db.entries[u - 1].taxid = cast(uint)merged;
        } else {
            db.entries[u++] = db.entries[i];
        }
    }
    db.numUnique = u;

    // Build 12-bit prefix offset table (bits 61..50 of 62-bit canonical 31-mer)
    for (int b = 0; b <= NUM_BUCKETS; b++) db.bucketOff[b] = 0;
    for (int i = 0; i < u; i++) {
        int b = cast(int)(db.entries[i].kmer >> (KMER_K * 2 - PREFIX_BITS));
        db.bucketOff[b + 1]++;
    }
    for (int b = 1; b <= NUM_BUCKETS; b++) {
        db.bucketOff[b] += db.bucketOff[b - 1];
    }
}

uint lookupKmer(const KmerDatabase* db, ulong canonKmer) {
    int b = cast(int)(canonKmer >> (KMER_K * 2 - PREFIX_BITS));
    int lo = db.bucketOff[b];
    int hi = db.bucketOff[b + 1] - 1;
    while (lo <= hi) {
        int mid = lo + ((hi - lo) >> 1);
        ulong k = db.entries[mid].kmer;
        if (k == canonKmer) return db.entries[mid].taxid;
        if (k < canonKmer) lo = mid + 1;
        else hi = mid - 1;
    }
    return 0;
}
