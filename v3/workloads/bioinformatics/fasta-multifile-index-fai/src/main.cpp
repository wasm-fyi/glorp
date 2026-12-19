#include "faidx.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdio.h>
#include <string.h>

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    constexpr int32_t CORPUS_CAP = 32768;
    char *backing = static_cast<char *>(glorp_malloc(CORPUS_CAP));
    char *slice_buf = static_cast<char *>(glorp_malloc(1024));
    FastaFileBuf files[3]{};

    int32_t total_bytes = generate_fasta_corpus(files, backing, CORPUS_CAP);

    MultiFastaIndex *idx = static_cast<MultiFastaIndex *>(glorp_malloc(sizeof(MultiFastaIndex)));
    idx->reset();

    int32_t bad_lines_total = 0;
    for (int32_t f = 0; f < 3; ++f) {
        int32_t bad = 0;
        idx->index_fasta(f, files[f].data, files[f].size, bad);
        bad_lines_total += bad;
    }

    uint64_t digest = glorp_fnv1a64_init();
    digest = glorp_fnv1a64_u64(digest, static_cast<uint64_t>(total_bytes));
    digest = glorp_fnv1a64_u64(digest, static_cast<uint64_t>(idx->contig_count()));
    digest = glorp_fnv1a64_u64(digest, static_cast<uint64_t>(bad_lines_total));

    // Hash generated .fai table metadata
    for (int32_t i = 0; i < idx->contig_count(); ++i) {
        const FaiEntry &e = idx->entry_at(i);
        digest = glorp_fnv1a64_u64(digest, e.name_hash);
        digest = glorp_fnv1a64_u64(digest, static_cast<uint64_t>(e.length));
        digest = glorp_fnv1a64_u64(digest, static_cast<uint64_t>(e.offset));
        digest = glorp_fnv1a64_u64(digest, static_cast<uint64_t>(e.line_blen));
        digest = glorp_fnv1a64_u64(digest, static_cast<uint64_t>(e.line_len));
    }

    // Run 120 random-access slice queries including valid, revcomp, OOB, and missing contigs
    uint64_t qrng = 0x9E3779B97F4A7C15ULL;
    int32_t ok_queries = 0;
    int32_t exn_queries = 0;
    char cname[32];

    for (int32_t q = 0; q < 120; ++q) {
        uint64_t r = glorp_splitmix64(&qrng);
        int32_t cid = static_cast<int32_t>(r % 20) + 1; // chr19, chr20 intentionally missing!
        // Build "chrN"
        cname[0] = 'c'; cname[1] = 'h'; cname[2] = 'r';
        if (cid >= 10) {
            cname[3] = static_cast<char>('0' + cid / 10);
            cname[4] = static_cast<char>('0' + cid % 10);
            cname[5] = '\0';
        } else {
            cname[3] = static_cast<char>('0' + cid);
            cname[4] = '\0';
        }

        const FaiEntry *found = idx->lookup(cname);
        int32_t len_hint = found ? found->length : 500;
        int32_t start = static_cast<int32_t>((r >> 16) % static_cast<uint64_t>(len_hint));
        int32_t span = 35 + static_cast<int32_t>((r >> 28) % 180);
        int32_t end = start + span;
        bool rev = ((r >> 40) & 1ULL) != 0;

        // Every 11th query intentionally triggers OOB or inverted coordinates
        if (q % 11 == 5) {
            end = len_hint + 40;
        } else if (q % 17 == 9) {
            start = -5;
        }

        int64_t guard_status = 0;
        int32_t got = idx->extract_slice(files, cname, start, end, rev, slice_buf, 1024, guard_status);
        if (got >= 0) {
            ++ok_queries;
            uint64_t sh = XXH64(slice_buf, static_cast<size_t>(got), static_cast<uint64_t>(q));
            digest = glorp_fnv1a64_u64(digest, sh);
        } else {
            ++exn_queries;
            digest = glorp_fnv1a64_u64(digest, static_cast<uint64_t>(guard_status));
        }
    }

    // Direct bad-stride exception guard probe
    int64_t bad_stride_status = fai_slice_guarded(1, 0, 10, 100, 60, 58, 0);
    digest = glorp_fnv1a64_u64(digest, static_cast<uint64_t>(bad_stride_status));
    digest = glorp_fnv1a64_u64(digest, (static_cast<uint64_t>(ok_queries) << 32) | static_cast<uint32_t>(exn_queries));
    return digest;
}
