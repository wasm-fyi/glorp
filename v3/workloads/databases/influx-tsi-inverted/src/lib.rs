pub mod series_file;
pub mod index_file;
pub mod query_eval;

use crate::index_file::TsiPartition;
use crate::query_eval::{eval_predicate, relaxed_simd_score_matches, TagPred};
use crate::series_file::SeriesFile;

#[inline]
fn fnv_u64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut sfile = SeriesFile::new();
    let mut part = TsiPartition::new();

    let measurements = ["cpu", "mem", "disk", "net", "http_req"];
    let regions = ["us-east", "us-west", "eu-central"];
    let azs = ["az1", "az2", "az3"];
    let envs = ["prod", "staging", "dev", "canary"];
    let services = [
        "auth", "ingest", "query", "compactor", "gateway", "billing", "cache", "search",
    ];
    let hosts: Vec<String> = (0..180).map(|i| format!("host-{i:04}")).collect();
    let racks: Vec<String> = (0..24).map(|i| format!("rack-{i:02}")).collect();

    // 1. Ingest 16,000 time-series across measurements and flush into L0/L1 segments
    let mut rng = 0x2026_1218_DEAD_BEEFu64;
    for i in 0..16000usize {
        rng = rng.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        let meas = measurements[i % measurements.len()];
        let reg = regions[((rng >> 8) as usize) % regions.len()];
        let az = azs[((rng >> 16) as usize) % azs.len()];
        let env = envs[((rng >> 24) as usize) % envs.len()];
        let svc = services[((rng >> 32) as usize) % services.len()];
        let host = &hosts[(i * 7 + ((rng >> 40) as usize & 31)) % hosts.len()];
        let rack = &racks[((rng >> 48) as usize) % racks.len()];

        let tags = [
            ("region", reg),
            ("az", az),
            ("env", env),
            ("service", svc),
            ("host", host.as_str()),
            ("rack", rack.as_str()),
        ];
        let (sid, is_new) = sfile.create_or_get_series(meas, &tags, (i / 1000) as i32);
        if is_new {
            part.add_series(meas, &tags, sid);
        }
        if i % 3500 == 3499 {
            part.flush_log_to_level();
        }
    }

    // 2. Delete ~1,800 decommissioned series (tombstone bitmap + memory64 series file flag)
    let total_sids = sfile.next_id;
    for sid in (1..total_sids).step_by(9) {
        sfile.delete_series(sid);
    }

    // 3. Ingest 2,400 new ephemeral series into active LogFile (uncompacted)
    for i in 0..2400usize {
        let meas = measurements[i % 3];
        let host = &hosts[i % 40];
        let tags = [
            ("region", regions[i % 2]),
            ("az", azs[i % 3]),
            ("env", "prod"),
            ("service", services[(i * 3) % services.len()]),
            ("host", host.as_str()),
            ("rack", racks[i % 8].as_str()),
        ];
        let (sid, is_new) = sfile.create_or_get_series(meas, &tags, 99);
        if is_new {
            part.add_series(meas, &tags, sid);
        }
    }

    // 4. Evaluate 24 multi-tag inverted index queries across active LogFile + L0/L1 segments
    let mut acc = sfile.live_mem64_digest();
    for q in 0..24usize {
        let meas = measurements[q % measurements.len()];
        let reg = regions[q % regions.len()];
        let svc_a = services[q % services.len()];
        let svc_b = services[(q + 3) % services.len()];
        let pfx = if q % 2 == 0 { "host-00" } else { "host-01" };

        let svc_list = [svc_a, svc_b];
        let pred = TagPred::And(vec![
            TagPred::Eq("region", reg),
            TagPred::In("service", &svc_list),
            TagPred::Or(vec![
                TagPred::Eq("env", "prod"),
                TagPred::Eq("env", "canary"),
            ]),
            TagPred::Not(Box::new(TagPred::Eq("az", "az3"))),
            TagPred::Prefix("host", pfx),
        ]);

        let matched = eval_predicate(&part, &sfile, meas, &pred);
        let qsig = relaxed_simd_score_matches(&sfile, &matched);
        acc = fnv_u64(acc, qsig);
        acc = fnv_u64(acc, matched.len());
    }

    acc = fnv_u64(acc, sfile.tombstones.len());
    acc = fnv_u64(acc, part.levels.len() as u64);
    acc = fnv_u64(acc, sfile.next_id as u64);
    acc
}
