module main;
import mem;
import semver;
import range;

const usz CORPUS_VER_CAP = 256;
SemVer[CORPUS_VER_CAP] g_versions;
SemVer[8] g_chain_parsed;
range::RangeAst g_tmp_range;

fn bool parse_str(String s, SemVer* out) {
    return semver::parse_semver(s.ptr, s.len, out);
}

fn bool parse_rng(String s, range::RangeAst* out) {
    return range::parse_range(s.ptr, s.len, out);
}

fn bool verify_golden_tests(ulong* checksum) {
    // 1. SemVer 2.0.0 section 11 precedence chain
    String[8] chain = {
        "1.0.0-alpha",
        "1.0.0-alpha.1",
        "1.0.0-alpha.beta",
        "1.0.0-beta",
        "1.0.0-beta.2",
        "1.0.0-beta.11",
        "1.0.0-rc.1",
        "1.0.0",
    };
    for (usz i = 0; i < 8; i++) {
        if (!parse_str(chain[i], &g_chain_parsed[i])) return false;
    }
    for (usz i = 0; i < 7; i++) {
        if (semver::compare_semver(&g_chain_parsed[i], &g_chain_parsed[i + 1]) >= 0) return false;
        if (semver::compare_semver(&g_chain_parsed[i + 1], &g_chain_parsed[i]) <= 0) return false;
    }

    // Build metadata must NOT affect precedence
    SemVer b1;
    SemVer b2;
    if (!parse_str("1.0.0-alpha+001", &b1)) return false;
    if (!parse_str("1.0.0-alpha+exp.sha.5114f85", &b2)) return false;
    if (semver::compare_semver(&b1, &b2) != 0) return false;

    // Invalid SemVer rejections (leading zeros, missing patch, empty prerelease)
    String[7] bad = {
        "01.0.0",
        "1.02.0",
        "1.0.03",
        "1.0",
        "1.0.0-01",
        "1.0.0-",
        "1.0.0+bad!",
    };
    SemVer tmp;
    for (usz i = 0; i < 7; i++) {
        if (parse_str(bad[i], &tmp)) return false;
    }

    // 2. npm range satisfaction & prerelease gating
    if (!parse_rng("^1.2.3", &g_tmp_range)) return false;
    SemVer v_ok;
    SemVer v_hi;
    SemVer v_pre_diff;
    SemVer v_pre_same;
    if (!parse_str("1.9.4", &v_ok)) return false;
    if (!parse_str("2.0.0", &v_hi)) return false;
    if (!parse_str("1.3.0-alpha.1", &v_pre_diff)) return false;
    if (!parse_str("1.2.3-beta.2", &v_pre_same)) return false;
    if (!range::range_satisfies(&g_tmp_range, &v_ok)) return false;
    if (range::range_satisfies(&g_tmp_range, &v_hi)) return false;
    if (range::range_satisfies(&g_tmp_range, &v_pre_diff)) return false;

    if (!parse_rng("^1.2.3-beta.1", &g_tmp_range)) return false;
    if (!range::range_satisfies(&g_tmp_range, &v_pre_same)) return false;
    if (range::range_satisfies(&g_tmp_range, &v_pre_diff)) return false;

    if (!parse_rng("^0.0.3", &g_tmp_range)) return false;
    SemVer v003;
    SemVer v004;
    if (!parse_str("0.0.3", &v003) || !parse_str("0.0.4", &v004)) return false;
    if (!range::range_satisfies(&g_tmp_range, &v003) || range::range_satisfies(&g_tmp_range, &v004)) return false;

    if (!parse_rng("~1.2.3 || 2.0.0 - 2.3.x", &g_tmp_range)) return false;
    SemVer v129;
    SemVer v130;
    SemVer v239;
    SemVer v240;
    if (!parse_str("1.2.9", &v129) || !parse_str("1.3.0", &v130) ||
        !parse_str("2.3.99", &v239) || !parse_str("2.4.0", &v240)) return false;
    if (!range::range_satisfies(&g_tmp_range, &v129)) return false;
    if (range::range_satisfies(&g_tmp_range, &v130)) return false;
    if (!range::range_satisfies(&g_tmp_range, &v239)) return false;
    if (range::range_satisfies(&g_tmp_range, &v240)) return false;

    *checksum = mem::fnv1a_u64(*checksum, 0x9182736455667788);
    return true;
}

fn usz append_uint(char* out, uint v) {
    if (v == 0) {
        out[0] = '0';
        return 1;
    }
    char[12] rev;
    usz n = 0;
    while (v > 0) {
        rev[n++] = (char)('0' + (v % 10));
        v /= 10;
    }
    for (usz i = 0; i < n; i++) out[i] = rev[n - 1 - i];
    return n;
}

fn usz synthesize_version_str(char* out, ulong seed, usz idx) {
    ulong h = seed ^ (ulong)idx * 0x9e3779b97f4a7c15;
    h ^= h >> 30;
    h *= 0xbf58476d1ce4e5b9;
    h ^= h >> 27;

    uint maj = (uint)(h % 5);
    uint min = (uint)((h >> 4) % 12);
    uint pat = (uint)((h >> 9) % 20);
    usz p = 0;
    p += append_uint(out + p, maj);
    out[p++] = '.';
    p += append_uint(out + p, min);
    out[p++] = '.';
    p += append_uint(out + p, pat);

    uint kind = (uint)((h >> 15) % 8);
    if (kind == 1) {
        String s = "-alpha.1";
        mem::memcpy(out + p, s.ptr, s.len);
        p += s.len;
    } else if (kind == 2) {
        String s = "-beta.";
        mem::memcpy(out + p, s.ptr, s.len);
        p += s.len;
        p += append_uint(out + p, (uint)((h >> 20) % 15));
    } else if (kind == 3) {
        String s = "-rc.1+build.42";
        mem::memcpy(out + p, s.ptr, s.len);
        p += s.len;
    } else if (kind == 4) {
        String s = "+20261218.sha9f";
        mem::memcpy(out + p, s.ptr, s.len);
        p += s.len;
    }
    return p;
}

fn ulong benchmark() @export("benchmark") {
    mem::arena_reset();
    ulong checksum = 14695981039346656037;

    if (!verify_golden_tests(&checksum)) {
        return 0xDEAD0001;
    }

    // Generate 192 SemVer strings in arena and parse them
    const usz NUM_VERS = 192;
    for (usz i = 0; i < NUM_VERS; i++) {
        char* buf = (char*)mem::arena_alloc(48, 1);
        if (buf == null) return 0xDEAD0002;
        usz len = synthesize_version_str(buf, 0x13572468acefdb01, i);
        if (!semver::parse_semver(buf, len, &g_versions[i])) return 0xDEAD0003;
    }

    // Sort parsed versions using SemVer 2.0.0 precedence (insertion sort)
    for (usz i = 1; i < NUM_VERS; i++) {
        SemVer key = g_versions[i];
        usz j = i;
        while (j > 0 && semver::compare_semver(&g_versions[j - 1], &key) > 0) {
            g_versions[j] = g_versions[j - 1];
            j--;
        }
        g_versions[j] = key;
    }

    for (usz i = 0; i < NUM_VERS; i++) {
        checksum = mem::fnv1a_u64(checksum, ((ulong)g_versions[i].major << 32) | ((ulong)g_versions[i].minor << 16) | (ulong)g_versions[i].patch);
        checksum = mem::fnv1a_u64(checksum, (ulong)g_versions[i].pre_len);
    }

    // Evaluate npm range queries against the sorted registry and select highest matching version
    String[24] queries = {
        "^1.2.0",
        "^0.2.3",
        "^0.0.5",
        "~2.4.1",
        "~0.3.0",
        ">=1.0.0 <2.5.0",
        ">=0.1.0 <=1.10.5",
        "1.2.x || ^3.0.0",
        "2.x || >=4.1.0 <4.8.0",
        "1.0.0 - 2.3.4",
        "0.2.0 - 0.9.x",
        "^2.3.0-alpha.0 || >=2.4.0 <3.1.0",
        ">1.5.0 <=2.2.2",
        "=1.2.3 || =2.5.7 || ^4.0.0",
        "~1.0.0 || ~2.1.0 || ~3.2.0",
        "^0.0.1 || ^0.1.0 || ^1.0.0",
        ">=2.0.0-beta.1 <2.0.0 || >=3.1.0",
        "0.x || 1.0.x",
        "*",
        "^4.5.0",
        "~3.0.0",
        ">=0.0.0 <=1.0.0",
        "2.1.x - 2.8.x",
        "^1.0.0-alpha.1 <2.0.0",
    };

    for (usz q = 0; q < 24; q++) {
        if (!parse_rng(queries[q], &g_tmp_range)) return 0xDEAD0004;
        int best_idx = -1;
        uint match_count = 0;
        for (usz i = 0; i < NUM_VERS; i++) {
            if (range::range_satisfies(&g_tmp_range, &g_versions[i])) {
                match_count++;
                best_idx = (int)i;
            }
        }
        checksum = mem::fnv1a_u64(checksum, ((ulong)q << 24) | ((ulong)match_count << 8) | (ulong)(uint)(best_idx + 1));
        if (best_idx >= 0) {
            SemVer* b = &g_versions[(usz)best_idx];
            checksum = mem::fnv1a_u64(checksum, ((ulong)b.major << 32) | ((ulong)b.minor << 16) | (ulong)b.patch);
        }
    }

    return checksum;
}
