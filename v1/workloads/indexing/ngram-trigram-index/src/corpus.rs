pub fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

pub fn build_corpus(num_docs: usize) -> Vec<String> {
    const PREFIXES: &[&str] = &[
        "srv-auth", "api-gateway", "idx-shard", "kv-storage",
        "wasm-runtime", "cache-proxy", "tx-manager", "query-planner",
    ];
    const VERBS: &[&str] = &[
        "dispatched", "compacted", "indexed", "verified",
        "serialized", "rebalanced", "validated", "checkpointed",
    ];
    const OBJECTS: &[&str] = &[
        "trigram_bitmap", "posting_segment", "btree_leaf", "bloom_filter",
        "snapshot_manifest", "roaring_chunk", "wal_frame", "regex_automaton",
    ];
    const STATUSES: &[&str] = &[
        "status=200", "status=201", "status=404", "status=503",
        "mode=strict", "mode=fast", "tier=v1", "tier=v2",
    ];

    let mut rng = 0x5452494752414D31u64;
    let mut docs = Vec::with_capacity(num_docs);

    for d in 0..num_docs {
        let p = PREFIXES[(splitmix64(&mut rng) as usize) % PREFIXES.len()];
        let v = VERBS[(splitmix64(&mut rng) as usize) % VERBS.len()];
        let o = OBJECTS[(splitmix64(&mut rng) as usize) % OBJECTS.len()];
        let s1 = STATUSES[(splitmix64(&mut rng) as usize) % STATUSES.len()];
        let s2 = STATUSES[(splitmix64(&mut rng) as usize) % STATUSES.len()];
        let latency = 10 + (splitmix64(&mut rng) % 990);
        let shard = d % 16;

        let extra = match d % 11 {
            0 => " alert=timeout_retry",
            1 => " codec=golomb_rice",
            2 => " engine=wand_pruner",
            3 => " hash=xxhash64_seed",
            _ => "",
        };

        docs.push(format!(
            "[doc:{d:04}] host={p}-{shard:02} op={v} target={o} {s1} {s2} lat={latency}ms{extra}"
        ));
    }

    docs
}
