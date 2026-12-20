module main;

import toml_types;
import toml_emitter;

@nogc nothrow:

extern(C) void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = c;
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

private TomlArena gArena;
private TomlEmitter gEmitter;

private ulong mix64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private ulong hashBytes(ulong h, const(char)* p, int len) {
    for (int i = 0; i < len; i++) {
        h ^= cast(ulong)cast(ubyte)p[i];
        h *= 1099511628211UL;
    }
    return h;
}

private int buildGatewayConfig(TomlArena* a, int seed) {
    int root = a.makeTable();
    a.addField(root, "service", a.makeCStr("edge-gateway"));
    a.addField(root, "version", a.makeCStr("2.4.1"));
    a.addField(root, "worker_threads", a.makeInt(8 + (seed & 3)));
    a.addField(root, "load_shed_ratio", a.makeFloat(0.875 + cast(double)(seed & 7) * 0.015));
    a.addField(root, "strict-mode", a.makeBool((seed & 1) == 0));
    a.addField(root, "deployed_at", a.makeDateTime("2026-12-18T14:30:00Z"));
    a.addField(root, "regex.path", a.makeCStr(`^/api/v[12]/users/[0-9]+\.json$`, true));
    a.addField(root, "motd", a.makeCStr("Welcome to glorp edge\nCheck \"status\" & logs\\trace"));

    // [server.tls]
    int server = a.makeTable();
    a.addField(server, "bind", a.makeCStr("0.0.0.0:8443"));
    a.addField(server, "keepalive_ms", a.makeInt(60000));
    int tls = a.makeTable();
    a.addField(tls, "min_version", a.makeCStr("1.3"));
    a.addField(tls, "cert_path", a.makeCStr(`C:\certs\edge\fullchain.pem`, true));
    int ciphers = a.makeArray();
    a.addItem(ciphers, a.makeCStr("TLS_AES_256_GCM_SHA384"));
    a.addItem(ciphers, a.makeCStr("TLS_CHACHA20_POLY1305_SHA256"));
    a.addField(tls, "ciphers", ciphers);
    a.addField(server, "tls", tls);
    a.addField(root, "server", server);

    // [[upstreams]] with nested [[upstreams.endpoints]]
    int upstreams = a.makeArrayOfTables();
    for (int i = 0; i < 3; i++) {
        int up = a.makeTable();
        a.addField(up, "name", a.makeCStr(i == 0 ? "auth-pool" : (i == 1 ? "catalog-pool" : "billing-pool")));
        a.addField(up, "max_conns", a.makeInt(64 * (i + 1)));
        a.addField(up, "timeout_s", a.makeFloat(1.5 + cast(double)i * 0.75));
        int eps = a.makeArrayOfTables();
        for (int j = 0; j < 2; j++) {
            int ep = a.makeTable();
            a.addField(ep, "host", a.makeCStr(j == 0 ? "10.20.0.11" : "10.20.0.12"));
            a.addField(ep, "port", a.makeInt(9000 + i * 10 + j));
            a.addField(ep, "weight", a.makeInt(100 - j * 25));
            int labels = a.makeInlineTable();
            a.addField(labels, "zone", a.makeCStr(j == 0 ? "us-west-1a" : "us-west-1b"));
            a.addField(labels, "canary", a.makeBool(j == 1 && (seed & 1) != 0));
            a.addField(ep, "meta", labels);
            a.addItem(eps, ep);
        }
        a.addField(up, "endpoints", eps);
        a.addItem(upstreams, up);
    }
    a.addField(root, "upstreams", upstreams);
    return root;
}

private int buildPipelineConfig(TomlArena* a, int seed) {
    int root = a.makeTable();
    a.addField(root, "pipeline-name", a.makeCStr("wasm-nightly-ci"));
    a.addField(root, "concurrency.max", a.makeInt(16));
    a.addField(root, "1234", a.makeBool(true)); // bare-key numeric allowed in TOML v1.0
    a.addField(root, "", a.makeCStr("empty-quoted-key"));

    int env = a.makeTable();
    a.addField(env, "RUSTFLAGS", a.makeCStr("-C target-cpu=mvp"));
    a.addField(env, "CC", a.makeCStr("/opt/homebrew/opt/llvm/bin/clang"));
    a.addField(root, "env", env);

    int jobs = a.makeArrayOfTables();
    for (int i = 0; i < 4; i++) {
        int job = a.makeTable();
        a.addField(job, "id", a.makeInt(100 + i + seed));
        a.addField(job, "tier", a.makeCStr(i < 2 ? "v1" : "v2"));
        a.addField(job, "fail_fast", a.makeBool((i & 1) == 0));
        int cmds = a.makeArray();
        a.addItem(cmds, a.makeCStr("just build"));
        a.addItem(cmds, a.makeCStr("just verify"));
        a.addField(job, "steps", cmds);

        int resources = a.makeTable();
        a.addField(resources, "cpu_cores", a.makeInt(4 + i));
        a.addField(resources, "mem_gb", a.makeFloat(8.0 + cast(double)i * 2.5));
        a.addField(job, "resources", resources);
        a.addItem(jobs, job);
    }
    a.addField(root, "jobs", jobs);
    return root;
}

extern(C) ulong benchmark() {
    ulong h = 14695981039346656037UL;

    for (int round = 0; round < 16; round++) {
        gArena.reset();
        int root1 = buildGatewayConfig(&gArena, round);
        gEmitter.emitDocument(&gArena, root1);
        if (!gEmitter.stats.validStructure) return 0xDEAD0001UL;
        h = hashBytes(h, &gEmitter.outBuf[0], gEmitter.outLen);
        h = mix64(h, cast(ulong)gEmitter.stats.tableHeaders);
        h = mix64(h, cast(ulong)gEmitter.stats.arrayTableHeaders);
        h = mix64(h, cast(ulong)gEmitter.stats.scalarEntries);
        h = mix64(h, cast(ulong)gEmitter.stats.quotedKeys);

        gArena.reset();
        int root2 = buildPipelineConfig(&gArena, round);
        gEmitter.emitDocument(&gArena, root2);
        if (!gEmitter.stats.validStructure) return 0xDEAD0002UL;
        h = hashBytes(h, &gEmitter.outBuf[0], gEmitter.outLen);
        h = mix64(h, cast(ulong)gEmitter.stats.bytesWritten);
        h = mix64(h, cast(ulong)gEmitter.stats.bareKeys);
        h = mix64(h, cast(ulong)gEmitter.stats.inlineTables);
    }

    return h;
}
