module main;
import zip_types;
import zip_codec;
import corpus;

char[zip_types::MAX_ARCHIVE] g_archive_buf;
char[zip_types::MAX_SCRATCH] g_scratch_comp;
char[zip_types::MAX_SCRATCH] g_scratch_decomp;
ZipEntryInput[zip_types::MAX_ENTRIES] g_inputs;
ZipArchiveSummary g_summary;

fn ulong mix64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccd;
    return h ^ (h >> 33);
}

fn ulong hash_bytes(ulong h, char* p, usz len) {
    for (usz i = 0; i < len; i++) {
        h ^= (ulong)(p[i] & 0xff);
        h *= 1099511628211;
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    zip_types::glorp_heap_reset();

    ulong h = 14695981039346656037;
    char[32] arch_comment;
    usz ac_len = corpus::cstr_copy(&arch_comment[0], "glorp-pkzip-archive", 32);

    for (usz round = 0; round < 6; round++) {
        bool use_z64 = (round & 1) == 1;
        usz count = corpus::build_corpus_entries(&g_inputs[0], round, use_z64);

        usz arch_len = zip_codec::build_zip_archive(
            &g_inputs[0],
            count,
            &arch_comment[0],
            (ushort)ac_len,
            use_z64,
            &g_archive_buf[0],
            zip_types::MAX_ARCHIVE,
            &g_scratch_comp[0]
        );
        if (arch_len == 0) return 0xDEAD0001;

        ulong entry_digest = 0;
        if (!zip_codec::parse_and_verify_archive(
                &g_archive_buf[0],
                arch_len,
                &g_summary,
                &g_scratch_decomp[0],
                &entry_digest
            )) {
            return 0xDEAD0002;
        }

        if (g_summary.entry_count != (ulong)count) return 0xDEAD0003;
        if (g_summary.is_zip64 != use_z64) return 0xDEAD0004;

        h = hash_bytes(h, &g_archive_buf[0], arch_len);
        h = mix64(h, entry_digest);
        h = mix64(h, (ulong)arch_len);
        h = mix64(h, g_summary.cd_offset);
        h = mix64(h, g_summary.cd_size);
    }

    return h;
}
