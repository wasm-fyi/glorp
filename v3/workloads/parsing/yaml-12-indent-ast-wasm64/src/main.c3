module main;

import types;
import lexer;
import parser;
import corpus;

types::YamlStream g_stream;

fn int map_get(types::YamlStream* ys, int map_id, char* key, uint key_len) {
    if (map_id < 0 || ys.nodes[map_id].kind != YAML_MAP) return -1;
    int c = ys.nodes[map_id].first_child;
    while (c >= 0) {
        if (types::strref_eq_lit(ys, ys.nodes[c].key, key, key_len)) return c;
        c = ys.nodes[c].next_sibling;
    }
    return -1;
}

fn int seq_get(types::YamlStream* ys, int seq_id, uint idx) {
    if (seq_id < 0 || ys.nodes[seq_id].kind != YAML_SEQ) return -1;
    int c = ys.nodes[seq_id].first_child;
    uint i = 0;
    while (c >= 0) {
        if (i == idx) return c;
        i++;
        c = ys.nodes[c].next_sibling;
    }
    return -1;
}

fn ulong verify_kat() {
    // 1. CI Workflow: flow seq, folded scalar `>-`, literal scalar `|`, nested compact map in seq
    if (!parser::parse_yaml_stream(&g_stream, corpus::YAML_CI_WORKFLOW.ptr, corpus::YAML_CI_WORKFLOW.len)) {
        return 0xDEAD0001;
    }
    if (g_stream.num_docs != 1 || g_stream.literal_count != 1 || g_stream.folded_count != 1) {
        return 0xDEAD0002;
    }
    int root0 = g_stream.doc_roots[0];
    int jobs = map_get(&g_stream, root0, "jobs", 4);
    int verify = map_get(&g_stream, jobs, "verify", 6);
    int desc = map_get(&g_stream, verify, "description", 11);
    if (desc < 0 || g_stream.nodes[desc].kind != YAML_STR) return 0xDEAD0003;
    // `>-` strips trailing newline and folds internal newlines to spaces
    if (!types::strref_eq_lit(&g_stream, g_stream.nodes[desc].text,
        "Builds all v2 workloads across multiple compiler toolchains and verifies dual-oracle parity.", 92)) {
        return 0xDEAD0004;
    }
    int steps = map_get(&g_stream, verify, "steps", 5);
    int step1 = seq_get(&g_stream, steps, 1);
    int run_cmd = map_get(&g_stream, step1, "run", 3);
    if (run_cmd < 0 || g_stream.nodes[run_cmd].style != STYLE_LITERAL) return 0xDEAD0005;

    // 2. K8s anchors & `<<:` merge keys & explicit tags `!!str`, `!!float`
    if (!parser::parse_yaml_stream(&g_stream, corpus::YAML_K8S_ANCHORS.ptr, corpus::YAML_K8S_ANCHORS.len)) {
        return 0xDEAD0010;
    }
    if (g_stream.merge_count < 4 || g_stream.alias_count < 2) return 0xDEAD0011;
    int root1 = g_stream.doc_roots[0];
    int services = map_get(&g_stream, root1, "services", 8);
    int api = map_get(&g_stream, services, "api", 3);
    int worker = map_get(&g_stream, services, "worker", 6);
    // `api` inherited `replicas: 3` from `*base_spec`
    int api_rep = map_get(&g_stream, api, "replicas", 8);
    if (api_rep < 0 || g_stream.nodes[api_rep].kind != YAML_INT || g_stream.nodes[api_rep].int_val != 3) {
        return 0xDEAD0012;
    }
    // `worker` overrode `replicas: 6` (override must win over merge!)
    int wrk_rep = map_get(&g_stream, worker, "replicas", 8);
    if (wrk_rep < 0 || g_stream.nodes[wrk_rep].int_val != 6) return 0xDEAD0013;
    // `!!str 8080` must stay YAML_STR
    int api_port = map_get(&g_stream, api, "port", 4);
    if (api_port < 0 || g_stream.nodes[api_port].kind != YAML_STR) return 0xDEAD0014;
    // `!!float 42` must become YAML_FLOAT
    int api_wt = map_get(&g_stream, api, "weight", 6);
    if (api_wt < 0 || g_stream.nodes[api_wt].kind != YAML_FLOAT) return 0xDEAD0015;

    // 3. Multi-document stream (3 docs), Core Schema hex/oct/null, single/double escapes, chomping
    if (!parser::parse_yaml_stream(&g_stream, corpus::YAML_MULTI_DOC.ptr, corpus::YAML_MULTI_DOC.len)) {
        return 0xDEAD0020;
    }
    if (g_stream.num_docs != 3) return 0xDEAD0021;
    int d0 = g_stream.doc_roots[0];
    int hv = map_get(&g_stream, d0, "hex_val", 7);
    int ov = map_get(&g_stream, d0, "oct_val", 7);
    int nv = map_get(&g_stream, d0, "nothing", 7);
    if (hv < 0 || g_stream.nodes[hv].int_val != 255) return 0xDEAD0022;
    if (ov < 0 || g_stream.nodes[ov].int_val != 493) return 0xDEAD0023;
    if (nv < 0 || g_stream.nodes[nv].kind != YAML_NULL) return 0xDEAD0024;

    int d2 = g_stream.doc_roots[2];
    int sb = map_get(&g_stream, d2, "strip_block", 11);
    if (sb < 0 || !types::strref_eq_lit(&g_stream, g_stream.nodes[sb].text, "alpha\nbeta", 10)) {
        return 0xDEAD0025;
    }

    return 0;
}

fn ulong benchmark() @export("benchmark") {
    ulong err = verify_kat();
    if (err != 0) return err;

    ulong h = 0xcbf29ce484222325;
    for (uint round = 0; round < 6; round++) {
        if (!parser::parse_yaml_stream(&g_stream, corpus::YAML_CI_WORKFLOW.ptr, corpus::YAML_CI_WORKFLOW.len)) {
            return 0xDEAD0100;
        }
        h = parser::hash_yaml_node(&g_stream, g_stream.doc_roots[0], h);

        if (!parser::parse_yaml_stream(&g_stream, corpus::YAML_K8S_ANCHORS.ptr, corpus::YAML_K8S_ANCHORS.len)) {
            return 0xDEAD0101;
        }
        h = parser::hash_yaml_node(&g_stream, g_stream.doc_roots[0], h);

        if (!parser::parse_yaml_stream(&g_stream, corpus::YAML_MULTI_DOC.ptr, corpus::YAML_MULTI_DOC.len)) {
            return 0xDEAD0102;
        }
        for (uint d = 0; d < g_stream.num_docs; d++) {
            h = parser::hash_yaml_node(&g_stream, g_stream.doc_roots[d], h);
        }
        h = parser::fnv1a(h, g_stream.num_nodes);
    }
    return h;
}
