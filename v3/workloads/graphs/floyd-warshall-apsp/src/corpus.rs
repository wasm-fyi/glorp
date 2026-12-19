use petgraph::graph::{DiGraph, NodeIndex};

struct SplitMix64(u64);

impl SplitMix64 {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^ (z >> 31)
    }
}

pub fn build_transit_hub_digraph(n: usize, avg_deg: usize, seed: u64) -> DiGraph<(), i32> {
    let mut g = DiGraph::<(), i32>::with_capacity(n, n * (avg_deg + 1));
    for _ in 0..n {
        g.add_node(());
    }
    let mut rng = SplitMix64(seed);

    // Directed backbone ring + regional bypasses
    for i in 0..n {
        let j = (i + 1) % n;
        let w = 5 + (rng.next() % 40) as i32;
        g.add_edge(NodeIndex::new(i), NodeIndex::new(j), w);
    }

    for u in 0..n {
        for _ in 0..avg_deg {
            let r = rng.next();
            let v = if (r & 7) == 0 {
                (r >> 4) as usize % 12.min(n) // hub concentration
            } else {
                (r >> 8) as usize % n
            };
            if u != v {
                let w = 2 + ((r >> 20) % 250) as i32;
                g.add_edge(NodeIndex::new(u), NodeIndex::new(v), w);
            }
        }
    }
    g
}

pub fn build_clustered_mesh_digraph(clusters: usize, per_cluster: usize, seed: u64) -> DiGraph<(), i32> {
    let n = clusters * per_cluster;
    let mut g = DiGraph::<(), i32>::with_capacity(n, n * 6);
    for _ in 0..n {
        g.add_node(());
    }
    let mut rng = SplitMix64(seed);

    for c in 0..clusters {
        let base = c * per_cluster;
        for i in 0..per_cluster {
            let u = base + i;
            for k in 1..=3 {
                let v = base + ((i + k * 5) % per_cluster);
                if u != v {
                    let w = 1 + (rng.next() % 30) as i32;
                    g.add_edge(NodeIndex::new(u), NodeIndex::new(v), w);
                }
            }
        }
        // Inter-cluster gateways
        let next_base = ((c + 1) % clusters) * per_cluster;
        for gate in 0..4 {
            let u = base + ((gate * 7) % per_cluster);
            let v = next_base + ((gate * 11) % per_cluster);
            let w = 15 + (rng.next() % 80) as i32;
            g.add_edge(NodeIndex::new(u), NodeIndex::new(v), w);
        }
    }
    g
}
