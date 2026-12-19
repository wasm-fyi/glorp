use alloc::vec;
use alloc::vec::Vec;

#[derive(Clone, Copy)]
pub struct Edge {
    pub u: u32,
    pub v: u32,
    pub w: f64,
}

pub struct CsrBiGraph {
    pub n: usize,
    pub fwd_row: Vec<usize>,
    pub fwd_col: Vec<u32>,
    pub fwd_val: Vec<f64>,
    pub tr_row: Vec<usize>,
    pub tr_col: Vec<u32>,
    pub tr_val: Vec<f64>,
}

impl CsrBiGraph {
    pub fn from_edges(n: usize, edges: &[Edge]) -> Self {
        let mut sorted = Vec::with_capacity(edges.len());
        for &e in edges {
            if (e.u as usize) < n && (e.v as usize) < n && e.u != e.v && e.w > 0.0 {
                sorted.push(e);
            }
        }
        sorted.sort_unstable_by(|a, b| a.u.cmp(&b.u).then_with(|| a.v.cmp(&b.v)));

        // Deduplicate parallel edges by summing weights
        let mut dedup: Vec<Edge> = Vec::with_capacity(sorted.len());
        for e in sorted {
            if let Some(last) = dedup.last_mut() {
                if last.u == e.u && last.v == e.v {
                    last.w += e.w;
                    continue;
                }
            }
            dedup.push(e);
        }

        let m = dedup.len();
        let mut fwd_row = vec![0usize; n + 1];
        let mut tr_row = vec![0usize; n + 1];

        for e in &dedup {
            fwd_row[e.u as usize + 1] += 1;
            tr_row[e.v as usize + 1] += 1;
        }
        for i in 0..n {
            fwd_row[i + 1] += fwd_row[i];
            tr_row[i + 1] += tr_row[i];
        }

        let mut fwd_col = vec![0u32; m];
        let mut fwd_val = vec![0.0f64; m];
        let mut tr_col = vec![0u32; m];
        let mut tr_val = vec![0.0f64; m];

        let mut fwd_pos = fwd_row[..n].to_vec();
        let mut tr_pos = tr_row[..n].to_vec();

        for e in &dedup {
            let fi = fwd_pos[e.u as usize];
            fwd_col[fi] = e.v;
            fwd_val[fi] = e.w;
            fwd_pos[e.u as usize] = fi + 1;

            let ti = tr_pos[e.v as usize];
            tr_col[ti] = e.u;
            tr_val[ti] = e.w;
            tr_pos[e.v as usize] = ti + 1;
        }

        Self {
            n,
            fwd_row,
            fwd_col,
            fwd_val,
            tr_row,
            tr_col,
            tr_val,
        }
    }
}

#[inline]
pub fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

/// Generates a layered citation network with foundational authorities, survey hubs,
/// and cross-disciplinary citations.
pub fn build_citation_graph(n: usize, seed: u64) -> CsrBiGraph {
    let mut rng = seed;
    let mut edges = Vec::with_capacity(n * 8);

    // Divide nodes into 4 eras; later papers cite earlier seminal papers + surveys
    let seminal_count = n / 8;
    let survey_start = n * 3 / 4;

    for u in 0..n {
        if u < seminal_count {
            // Seminal papers mostly get cited; few outgoing citations among peers
            let deg = 2 + (splitmix64(&mut rng) % 3) as usize;
            for _ in 0..deg {
                let v = (splitmix64(&mut rng) as usize) % seminal_count;
                if v != u {
                    edges.push(Edge { u: u as u32, v: v as u32, w: 1.0 });
                }
            }
            continue;
        }

        let is_survey = u >= survey_start && (u % 3 == 0);
        let out_deg = if is_survey { 14 } else { 5 + (splitmix64(&mut rng) % 4) as usize };

        for k in 0..out_deg {
            let r = splitmix64(&mut rng);
            let target = if k < 3 || (is_survey && k < 10) {
                // Strong bias toward seminal authorities in topic cluster
                let topic = (u % 4) * (seminal_count / 4);
                let span = (seminal_count / 4).max(1);
                topic + ((r as usize) % span)
            } else {
                // Cite earlier papers
                (r as usize) % u
            };
            let weight = if target < seminal_count / 2 { 1.5 } else { 1.0 };
            edges.push(Edge { u: u as u32, v: target as u32, w: weight });
        }
    }

    CsrBiGraph::from_edges(n, &edges)
}

/// Generates a topical web link graph with dense bipartite hub-authority cores
/// across multiple topics plus inter-topic hyperlinks.
pub fn build_topical_web_graph(n: usize, topics: usize, seed: u64) -> CsrBiGraph {
    let mut rng = seed;
    let mut edges = Vec::with_capacity(n * 10);
    let per_topic = n / topics;

    for t in 0..topics {
        let base = t * per_topic;
        let auth_end = base + per_topic / 3;
        let hub_start = base + per_topic / 3;
        let hub_end = base + (2 * per_topic) / 3;
        let end = if t + 1 == topics { n } else { (t + 1) * per_topic };

        // Hubs link heavily to intra-topic authorities (vary topic strength slightly so dominant singular pair is well-separated)
        let topic_scale = 1.0 + (t as f64) * 0.15;
        for u in hub_start..hub_end {
            for v in base..auth_end {
                if (splitmix64(&mut rng) & 3) != 0 {
                    let w = topic_scale * (1.0 + ((splitmix64(&mut rng) & 3) as f64) * 0.25);
                    edges.push(Edge { u: u as u32, v: v as u32, w });
                }
            }
            // Occasional cross-topic link
            let cross = (splitmix64(&mut rng) as usize) % n;
            edges.push(Edge { u: u as u32, v: cross as u32, w: 0.5 });
        }

        // General topic pages link to both hubs and authorities
        for u in hub_end..end {
            let deg = 4 + (splitmix64(&mut rng) % 5) as usize;
            for _ in 0..deg {
                let v = base + ((splitmix64(&mut rng) as usize) % (end - base));
                edges.push(Edge { u: u as u32, v: v as u32, w: 0.75 });
            }
        }
        // Authorities lightly cite each other
        for u in base..auth_end {
            let v = base + ((splitmix64(&mut rng) as usize) % (auth_end - base).max(1));
            if v != u {
                edges.push(Edge { u: u as u32, v: v as u32, w: 0.5 });
            }
        }
    }

    CsrBiGraph::from_edges(n, &edges)
}
