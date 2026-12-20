#include "toml_v1.hpp"
#include "glorp_shim.h"
#include "toml.h"
#include <math.h>
#include <string.h>

static bool verify_strict_v1_rejections(tomlv1::TomlDoc *doc) {
    const char *invalid_docs[] = {
        // 1. Key redefinition
        "a = 1\na = 2\n",
        // 2. Dotted key redefinition vs table header
        "a.b = 1\n[a]\nc = 2\n",
        // 3. Explicit table reopened
        "[a.b]\nx = 1\n[a.b]\ny = 2\n",
        // 4. Inline table immutability violation
        "t = { a = 1 }\nt.b = 2\n",
        "t = { a = 1 }\n[t.sub]\nx = 2\n",
        // 5. Trailing comma in inline table (invalid in TOML v1.0)
        "t = { a = 1, }\n",
        // 6. Array of tables vs table conflict
        "[[items]]\na = 1\n[items]\nb = 2\n",
        // 7. Leading zero in decimal integer
        "n = 0123\n",
        // 8. Surrogate unicode escape
        "s = \"\\uD800\"\n",
        // 9. Invalid RFC 3339 calendar date (Feb 29 on non-leap year)
        "d = 2025-02-29\n",
    };

    for (const char *bad : invalid_docs) {
        if (tomlv1::parse_toml_v1(bad, strlen(bad), doc)) {
            return false;
        }
    }
    return true;
}

static const char *kCargoToml = R"TOML(
# Representative TOML v1.0 configuration corpus
title = "TOML v1.0 Test Suite"
enabled = true
ports = [ 8000, 8001, 8002, ]
hex_mask = 0xdead_beef
oct_mode = 0o755
bin_flags = 0b1101_0110
ratio = 3.141_592e+0

created = 1979-05-27T07:32:00Z
updated = 2026-12-18 15:19:00.250-08:00
birth = 1995-04-12
alarm = 07:30:00.500

banner = """
Hello \
   TOML \u03B1\u03B2!"""

regex_raw = '''
\d+\s+"quoted"''keep'''

"quoted.key".'lit.key'.sub = 42
inline_pt = { x = 10, y = -20, meta = { tag = "origin" } }

[owner]
name = "Ada Lovelace"
dob = 1815-12-10T00:00:00Z

[database.primary]
host = "10.0.0.1"
port = 5432
tls = true

# Super-table defined after sub-table is valid in TOML v1.0
[database]
pool_max = 64

[[products]]
name = "Hammer"
sku = 738594937

[[products]]
name = "Nail"
sku = 284758393
color = "gray"
)TOML";

static bool cross_check_tomlc99(tomlv1::TomlDoc *doc, uint64_t *checksum) {
    // Parse with our TOML v1.0 parser
    if (!tomlv1::parse_toml_v1(kCargoToml, strlen(kCargoToml), doc)) return false;

    // Parse a copy with vendor/tomlc99
    size_t len = strlen(kCargoToml);
    char *copy = static_cast<char *>(glorp_malloc(len + 1));
    if (!copy) return false;
    memcpy(copy, kCargoToml, len + 1);

    char errbuf[200];
    toml_table_t *ctab = toml_parse(copy, errbuf, sizeof(errbuf));
    if (!ctab) {
        glorp_free(copy);
        return false;
    }

    // Cross-verify top-level fields & nested tables between tomlv1 and tomlc99
    toml_datum_t c_title = toml_string_in(ctab, "title");
    const tomlv1::ValueNode *v_title = tomlv1::table_lookup(doc, doc->root_idx, "title");
    if (!c_title.ok || !v_title) return false;
    uint32_t vlen = 0;
    const char *vptr = tomlv1::get_str(doc, v_title, &vlen);
    if (!vptr || strlen(c_title.u.s) != vlen || memcmp(c_title.u.s, vptr, vlen) != 0) return false;
    glorp_free(c_title.u.s);

    toml_datum_t c_hex = toml_int_in(ctab, "hex_mask");
    const tomlv1::ValueNode *v_hex = tomlv1::table_lookup(doc, doc->root_idx, "hex_mask");
    if (!c_hex.ok || !v_hex || v_hex->kind != tomlv1::ValueKind::V_INT || c_hex.u.i != v_hex->u.i64) return false;

    toml_datum_t c_en = toml_bool_in(ctab, "enabled");
    const tomlv1::ValueNode *v_en = tomlv1::table_lookup(doc, doc->root_idx, "enabled");
    if (!c_en.ok || !v_en || v_en->kind != tomlv1::ValueKind::V_BOOL || (c_en.u.b != 0) != v_en->u.b) return false;

    toml_datum_t c_ban = toml_string_in(ctab, "banner");
    const tomlv1::ValueNode *v_ban = tomlv1::table_lookup(doc, doc->root_idx, "banner");
    if (!c_ban.ok || !v_ban) return false;
    vptr = tomlv1::get_str(doc, v_ban, &vlen);
    if (!vptr || strlen(c_ban.u.s) != vlen || memcmp(c_ban.u.s, vptr, vlen) != 0) return false;
    glorp_free(c_ban.u.s);

    toml_table_t *c_owner = toml_table_in(ctab, "owner");
    const tomlv1::ValueNode *v_owner = tomlv1::table_lookup(doc, doc->root_idx, "owner");
    if (!c_owner || !v_owner || v_owner->kind != tomlv1::ValueKind::V_TABLE) return false;
    toml_datum_t c_oname = toml_string_in(c_owner, "name");
    int32_t owner_idx = static_cast<int32_t>(v_owner - doc->values);
    const tomlv1::ValueNode *v_oname = tomlv1::table_lookup(doc, owner_idx, "name");
    if (!c_oname.ok || !v_oname) return false;
    vptr = tomlv1::get_str(doc, v_oname, &vlen);
    if (!vptr || strlen(c_oname.u.s) != vlen || memcmp(c_oname.u.s, vptr, vlen) != 0) return false;
    glorp_free(c_oname.u.s);

    toml_array_t *c_prods = toml_array_in(ctab, "products");
    const tomlv1::ValueNode *v_prods = tomlv1::table_lookup(doc, doc->root_idx, "products");
    if (!c_prods || !v_prods || v_prods->kind != tomlv1::ValueKind::V_ARRAY) return false;
    if (toml_array_nelem(c_prods) != static_cast<int>(v_prods->u.arr.len)) return false;

    *checksum = glorp_fnv1a64_u64(*checksum, tomlv1::hash_toml_doc(doc));
    toml_free(ctab);
    glorp_free(copy);
    return true;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    toml_set_memutil(glorp_malloc, glorp_free);

    tomlv1::TomlDoc *doc = tomlv1::doc_create();
    if (!doc) return 0xDEAD0001ULL;

    uint64_t checksum = glorp_fnv1a64_init();

    if (!verify_strict_v1_rejections(doc)) return 0xDEAD0002ULL;
    if (!cross_check_tomlc99(doc, &checksum)) return 0xDEAD0003ULL;

    // Synthesize 24 complex TOML v1.0 manifests and parse them
    char *buf = static_cast<char *>(glorp_malloc(8192));
    if (!buf) return 0xDEAD0004ULL;

    uint64_t rng = 0xabcdef0123456789ULL;
    for (int round = 0; round < 24; round++) {
        uint64_t r = glorp_splitmix64(&rng);
        size_t pos = 0;
        auto push_str = [&](const char *s) {
            size_t l = strlen(s);
            if (pos + l < 8190) {
                memcpy(buf + pos, s, l);
                pos += l;
            }
        };
        auto push_int = [&](int64_t v) {
            char tmp[24];
            int n = 0;
            if (v < 0) { tmp[n++] = '-'; v = -v; }
            if (v == 0) { tmp[n++] = '0'; }
            else {
                char rev[24];
                int rn = 0;
                while (v > 0) { rev[rn++] = static_cast<char>('0' + (v % 10)); v /= 10; }
                while (rn > 0) tmp[n++] = rev[--rn];
            }
            tmp[n] = '\0';
            push_str(tmp);
        };

        push_str("# Generated TOML v1.0 manifest\n");
        push_str("version = 1\n");
        push_str("seed = "); push_int(static_cast<int64_t>(r & 0x7fffffff)); push_str("\n");
        push_str("service.host = \"node-"); push_int(round); push_str("\"\n");
        push_str("service.port = "); push_int(8000 + (static_cast<int64_t>(r % 1000))); push_str("\n");
        push_str("service.active = "); push_str((r & 1) ? "true\n" : "false\n");
        push_str("service.tags = [ \"prod\", \"wasm\", 'v1', { zone = \"us-west\" } ]\n");
        push_str("ts = 2026-12-18T10:20:30+00:00\n");
        push_str("notes = \"\"\"\nline1 \\\n   line2\n\"\"\"\n");
        for (int k = 0; k < 5; k++) {
            push_str("\n[[workers]]\nid = "); push_int(k); push_str("\n");
            push_str("threads = "); push_int(1 + ((static_cast<int64_t>(r >> (k * 4))) & 15)); push_str("\n");
            push_str("cfg = { nice = "); push_int((k * 3) - 5); push_str(", pin = true }\n");
        }
        buf[pos] = '\0';

        if (!tomlv1::parse_toml_v1(buf, pos, doc)) return 0xDEAD0005ULL;
        checksum = glorp_fnv1a64_u64(checksum, tomlv1::hash_toml_doc(doc));

        // Also parse via tomlc99 on non-heterogeneous copy? Note tomlc99 supports inline tables in arrays too!
        char errbuf[128];
        toml_table_t *ct = toml_parse(buf, errbuf, sizeof(errbuf));
        if (ct) {
            toml_datum_t cv = toml_int_in(ct, "seed");
            if (cv.ok) checksum = glorp_fnv1a64_u64(checksum, static_cast<uint64_t>(cv.u.i));
            toml_free(ct);
        }
    }

    return checksum;
}
