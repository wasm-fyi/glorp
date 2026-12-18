mod corpus;
mod trigram;

use regex_lite::Regex;
use trigram::{QueryPlan, TrigramIndex};

#[inline]
fn fnv1a_u64(mut h: u64, v: u64) -> u64 {
    for b in 0..8 {
        h = (h ^ ((v >> (b * 8)) & 0xff)) * 1099511628211;
    }
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let docs = corpus::build_corpus(512);
    let index = TrigramIndex::build(docs);

    let mut h = 14695981039346656037u64;
    h = fnv1a_u64(h, index.map.len() as u64);

    // Substring queries verified against brute-force str::contains
    let substr_queries = [
        "trigram_bitmap",
        "roaring_chunk",
        "status=503",
        "alert=timeout_retry",
        "codec=golomb_rice",
        "engine=wand_pruner",
        "api-gateway-04",
        "nonexistent_trigram_zzz",
    ];

    let mut total_cand = 0usize;
    for q in substr_queries {
        let cand = index.prefilter_literal(q);
        total_cand += cand.len() as usize;

        let mut exact_hits = Vec::new();
        for doc_id in cand.iter() {
            if index.docs[doc_id as usize].contains(q) {
                exact_hits.push(doc_id);
            }
        }

        // Cross-check zero false negatives against full scan
        let mut ref_hits = Vec::new();
        for (doc_id, text) in index.docs.iter().enumerate() {
            if text.contains(q) {
                ref_hits.push(doc_id as u32);
            }
        }
        if exact_hits != ref_hits {
            return 0;
        }

        h = fnv1a_u64(h, cand.len());
        h = fnv1a_u64(h, exact_hits.len() as u64);
        for d in exact_hits {
            h = fnv1a_u64(h, d as u64);
        }
    }

    // Regex queries prefiltered via trigram Boolean plans, verified with regex-lite
    let regex_specs: [(&str, QueryPlan<'_>); 4] = [
        (
            r"(srv-auth|api-gateway)-\d{2} op=indexed",
            QueryPlan::And(vec![
                QueryPlan::Or(vec![
                    QueryPlan::Literal("srv-auth"),
                    QueryPlan::Literal("api-gateway"),
                ]),
                QueryPlan::Literal("op=indexed"),
            ]),
        ),
        (
            r"target=(trigram_bitmap|roaring_chunk).*status=503",
            QueryPlan::And(vec![
                QueryPlan::Or(vec![
                    QueryPlan::Literal("trigram_bitmap"),
                    QueryPlan::Literal("roaring_chunk"),
                ]),
                QueryPlan::Literal("status=503"),
            ]),
        ),
        (
            r"lat=\d{3}ms alert=timeout_retry",
            QueryPlan::Literal("alert=timeout_retry"),
        ),
        (
            r"host=wasm-runtime-\d{2}.*mode=strict",
            QueryPlan::And(vec![
                QueryPlan::Literal("host=wasm-runtime-"),
                QueryPlan::Literal("mode=strict"),
            ]),
        ),
    ];

    for (pattern, plan) in &regex_specs {
        let re = match Regex::new(pattern) {
            Ok(r) => r,
            Err(_) => return 0,
        };
        let cand = index.eval_plan(plan);
        total_cand += cand.len() as usize;

        let mut matched = Vec::new();
        for doc_id in cand.iter() {
            if re.is_match(&index.docs[doc_id as usize]) {
                matched.push(doc_id);
            }
        }

        let mut ref_matched = Vec::new();
        for (doc_id, text) in index.docs.iter().enumerate() {
            if re.is_match(text) {
                ref_matched.push(doc_id as u32);
            }
        }
        if matched != ref_matched {
            return 0;
        }

        h = fnv1a_u64(h, cand.len());
        h = fnv1a_u64(h, matched.len() as u64);
        for d in matched {
            h = fnv1a_u64(h, d as u64);
        }
    }

    // Confirm trigram prefiltering skipped most of the corpus
    if total_cand >= 512 * 12 / 4 {
        return 0;
    }
    h = fnv1a_u64(h, total_cand as u64);
    h
}
