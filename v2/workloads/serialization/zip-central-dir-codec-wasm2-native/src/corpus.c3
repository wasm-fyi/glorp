module corpus;
import zip_types;

const usz DATA_POOL_CAP = 65536;
char[DATA_POOL_CAP] g_data_pool;

fn usz cstr_copy(char* dst, char* src, usz max_len) {
    usz i = 0;
    while (src[i] != 0 && i < max_len) {
        dst[i] = src[i];
        i++;
    }
    return i;
}

fn usz build_corpus_entries(ZipEntryInput* out_entries, usz seed, bool force_zip64) {
    usz pool_off = 0;
    usz n = 0;

    // 1. Directory entry (0 bytes, STORE, Unix dir attr 0040755)
    {
        ZipEntryInput* e = &out_entries[n++];
        e.name_len = (ushort)cstr_copy(&e.name[0], "pkg/manifest/", zip_types::MAX_NAME_LEN);
        e.comment_len = 0;
        e.data = &g_data_pool[pool_off];
        e.data_len = 0;
        e.mtime_unix = 1766000000 + (uint)seed;
        e.external_attr = 0x41ED0010;
        e.method_pref = zip_types::METHOD_STORE;
        e.use_data_desc = false;
        e.force_zip64 = false;
    }

    // 2. Repetitive JSON configuration (DEFLATE, Data Descriptor, file comment)
    {
        ZipEntryInput* e = &out_entries[n++];
        e.name_len = (ushort)cstr_copy(&e.name[0], "pkg/manifest/routes.json", zip_types::MAX_NAME_LEN);
        e.comment_len = (ushort)cstr_copy(&e.comment[0], "routing table v3", zip_types::MAX_COMMENT);
        char* p = &g_data_pool[pool_off];
        usz len = 0;
        for (usz r = 0; r < 64; r++) {
            len += cstr_copy(p + len, "{\"service\":\"edge\",\"weight\":100,\"tls\":true},", DATA_POOL_CAP - pool_off - len);
        }
        p[len++] = (char)('0' + (seed % 10));
        pool_off += len;
        e.data = p;
        e.data_len = (ulong)len;
        e.mtime_unix = 1766001000 + (uint)seed * 7;
        e.external_attr = 0x81A40000;
        e.method_pref = zip_types::METHOD_DEFLATE;
        e.use_data_desc = true;
        e.force_zip64 = force_zip64;
    }

    // 3. Synthetic source log file (AUTO method, Data Descriptor)
    {
        ZipEntryInput* e = &out_entries[n++];
        e.name_len = (ushort)cstr_copy(&e.name[0], "pkg/logs/build-trace.txt", zip_types::MAX_NAME_LEN);
        e.comment_len = (ushort)cstr_copy(&e.comment[0], "trace log", zip_types::MAX_COMMENT);
        char* p = &g_data_pool[pool_off];
        usz len = 2048;
        for (usz i = 0; i < len; i++) {
            p[i] = (char)('a' + ((i / 16 + i + seed) % 26));
        }
        pool_off += len;
        e.data = p;
        e.data_len = (ulong)len;
        e.mtime_unix = 1766002000 + (uint)seed * 13;
        e.external_attr = 0x81A40000;
        e.method_pref = 0xFFFF;
        e.use_data_desc = true;
        e.force_zip64 = force_zip64;
    }

    // 4. High-entropy binary blob (STORE wins or explicit STORE, ZIP64 extra if requested)
    {
        ZipEntryInput* e = &out_entries[n++];
        e.name_len = (ushort)cstr_copy(&e.name[0], "pkg/blobs/weights.bin", zip_types::MAX_NAME_LEN);
        e.comment_len = 0;
        char* p = &g_data_pool[pool_off];
        usz len = 1024;
        uint rng = 0x12345678u ^ (uint)seed * 0x9e3779b9u;
        for (usz i = 0; i < len; i++) {
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;
            p[i] = (char)(rng & 0xff);
        }
        pool_off += len;
        e.data = p;
        e.data_len = (ulong)len;
        e.mtime_unix = 1766003000 + (uint)seed;
        e.external_attr = 0x81800000;
        e.method_pref = 0xFFFF; // AUTO picks STORE since incompressible!
        e.use_data_desc = false;
        e.force_zip64 = force_zip64;
    }

    // 5..12. Multiple structured CSV/telemetry chunks
    for (usz k = 0; k < 8; k++) {
        ZipEntryInput* e = &out_entries[n++];
        e.name_len = (ushort)cstr_copy(&e.name[0], "pkg/shards/shard-0.csv", zip_types::MAX_NAME_LEN);
        e.name[17] = (char)('0' + k);
        e.comment_len = (ushort)cstr_copy(&e.comment[0], "shard payload", zip_types::MAX_COMMENT);
        char* p = &g_data_pool[pool_off];
        usz len = 1536;
        for (usz i = 0; i < len; i++) {
            p[i] = (char)('0' + ((i + k * 5 + seed) % 10));
            if ((i & 31) == 31) p[i] = '\n';
        }
        pool_off += len;
        e.data = p;
        e.data_len = (ulong)len;
        e.mtime_unix = 1766004000 + (uint)(k * 60 + seed);
        e.external_attr = 0x81A40000;
        e.method_pref = (k & 1) == 0 ? zip_types::METHOD_DEFLATE : zip_types::METHOD_STORE;
        e.use_data_desc = (k & 2) != 0;
        e.force_zip64 = force_zip64 && (k == 0);
    }

    return n;
}
