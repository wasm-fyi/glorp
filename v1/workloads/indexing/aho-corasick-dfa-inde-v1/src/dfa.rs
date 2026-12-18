use alloc::vec;
use alloc::vec::Vec;
use smallvec::SmallVec;

pub struct AcDfa {
    /// Flat 256-transition table per DFA state.
    pub next: Vec<[u32; 256]>,
    /// Dictionary suffix links pointing to the nearest strict suffix state that has outputs.
    pub dict_link: Vec<u32>,
    /// Pattern IDs terminating directly at each state.
    pub outputs: Vec<SmallVec<[u32; 2]>>,
    /// Length of each registered pattern.
    pub pat_lens: Vec<u32>,
}

pub struct MatchSummary {
    pub match_count: u64,
    pub digest: u64,
    pub num_states: usize,
}

impl AcDfa {
    pub fn build(patterns: &[&[u8]]) -> Self {
        let mut next: Vec<[u32; 256]> = Vec::with_capacity(256);
        let mut outputs: Vec<SmallVec<[u32; 2]>> = Vec::with_capacity(256);
        let mut pat_lens: Vec<u32> = Vec::with_capacity(patterns.len());

        // Root state 0
        next.push([0u32; 256]);
        outputs.push(SmallVec::new());

        for (pat_id, &pat) in patterns.iter().enumerate() {
            pat_lens.push(pat.len() as u32);
            if pat.is_empty() {
                continue;
            }
            let mut state = 0usize;
            for &b in pat {
                let c = b as usize;
                let nxt = next[state][c];
                if nxt == 0 {
                    let new_id = next.len() as u32;
                    next.push([0u32; 256]);
                    outputs.push(SmallVec::new());
                    next[state][c] = new_id;
                    state = new_id as usize;
                } else {
                    state = nxt as usize;
                }
            }
            outputs[state].push(pat_id as u32);
        }

        let num_states = next.len();
        let mut fail = vec![0u32; num_states];
        let mut dict_link = vec![0u32; num_states];
        let mut queue: Vec<u32> = Vec::with_capacity(num_states);

        // Depth-1 initialization
        for c in 0..256usize {
            let child = next[0][c];
            if child != 0 {
                fail[child as usize] = 0;
                queue.push(child);
            }
        }

        // BFS failure-link, dictionary output-link, and flat DFA completion
        let mut head = 0usize;
        while head < queue.len() {
            let u = queue[head] as usize;
            head += 1;
            let f = fail[u] as usize;

            dict_link[u] = if !outputs[f].is_empty() {
                f as u32
            } else {
                dict_link[f]
            };

            for c in 0..256usize {
                let v = next[u][c];
                if v != 0 {
                    let fv = next[f][c];
                    fail[v as usize] = fv;
                    queue.push(v);
                } else {
                    next[u][c] = next[f][c];
                }
            }
        }

        Self {
            next,
            dict_link,
            outputs,
            pat_lens,
        }
    }

    pub fn scan_and_digest(&self, text: &[u8], seed: u64) -> MatchSummary {
        let mut state = 0usize;
        let mut count = 0u64;
        let mut h = seed ^ 0x9e37_79b9_7f4a_7c15u64;

        for (pos, &b) in text.iter().enumerate() {
            state = self.next[state][b as usize] as usize;

            // Emit direct outputs at state, then follow dictionary suffix links
            let mut cur = state;
            while cur != 0 {
                for &pat_id in &self.outputs[cur] {
                    let end_pos = (pos + 1) as u64;
                    let start_pos = end_pos - (self.pat_lens[pat_id as usize] as u64);
                    count += 1;
                    h ^= (start_pos << 24) ^ ((pat_id as u64) << 8) ^ end_pos;
                    h = h.wrapping_mul(1099511628211);
                }
                cur = self.dict_link[cur] as usize;
            }
        }

        MatchSummary {
            match_count: count,
            digest: h,
            num_states: self.next.len(),
        }
    }
}
