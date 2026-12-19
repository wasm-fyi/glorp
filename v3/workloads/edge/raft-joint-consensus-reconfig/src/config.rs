use serde::{Deserialize, Serialize};
use smallvec::SmallVec;

/// Ongaro's two-phase Joint-Consensus Configuration (C_old -> C_old,new -> C_new)
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Configuration {
    pub voters_old: Vec<u8>,
    pub voters_new: Vec<u8>,
    pub learners: Vec<u8>,
}

impl Configuration {
    pub fn simple(voters: &[u8]) -> Self {
        let mut v = voters.to_vec();
        v.sort_unstable();
        v.dedup();
        Self {
            voters_old: v,
            voters_new: Vec::new(),
            learners: Vec::new(),
        }
    }

    pub fn is_joint(&self) -> bool {
        !self.voters_new.is_empty()
    }

    pub fn is_voter(&self, id: u8) -> bool {
        self.voters_old.contains(&id) || self.voters_new.contains(&id)
    }

    pub fn all_members(&self) -> SmallVec<[u8; 8]> {
        let mut out: SmallVec<[u8; 8]> = SmallVec::new();
        for &v in &self.voters_old {
            if !out.contains(&v) {
                out.push(v);
            }
        }
        for &v in &self.voters_new {
            if !out.contains(&v) {
                out.push(v);
            }
        }
        for &l in &self.learners {
            if !out.contains(&l) {
                out.push(l);
            }
        }
        out.sort_unstable();
        out
    }

    /// Strict majority check: requires majority in C_old AND (if joint) majority in C_new!
    pub fn has_quorum(&self, vote_mask: u16) -> bool {
        let old_ok = Self::majority_in(&self.voters_old, vote_mask);
        if !old_ok {
            return false;
        }
        if self.is_joint() {
            Self::majority_in(&self.voters_new, vote_mask)
        } else {
            true
        }
    }

    fn majority_in(voters: &[u8], mask: u16) -> bool {
        if voters.is_empty() {
            return false;
        }
        let mut count = 0usize;
        for &id in voters {
            if (mask & (1u16 << id)) != 0 {
                count += 1;
            }
        }
        count * 2 > voters.len()
    }

    /// Compute highest log index replicated on a quorum (min of C_old & C_new quorums in joint state!)
    pub fn joint_commit_index(&self, match_idx: &[u64; 8]) -> u64 {
        let q_old = Self::quorum_index_in(&self.voters_old, match_idx);
        if self.is_joint() {
            let q_new = Self::quorum_index_in(&self.voters_new, match_idx);
            q_old.min(q_new)
        } else {
            q_old
        }
    }

    fn quorum_index_in(voters: &[u8], match_idx: &[u64; 8]) -> u64 {
        if voters.is_empty() {
            return 0;
        }
        let mut vals: SmallVec<[u64; 8]> = SmallVec::new();
        for &id in voters {
            vals.push(match_idx[id as usize]);
        }
        // Sort descending; index (len / 2) is the exact strict majority watermark
        vals.sort_unstable_by(|a, b| b.cmp(a));
        vals[vals.len() / 2]
    }

    pub fn begin_joint(&self, new_voters: &[u8]) -> Option<Self> {
        if self.is_joint() {
            return None; // Reject overlapping reconfiguration while already in C_old,new
        }
        let mut nv = new_voters.to_vec();
        nv.sort_unstable();
        nv.dedup();
        if nv.is_empty() {
            return None;
        }
        Some(Self {
            voters_old: self.voters_old.clone(),
            voters_new: nv,
            learners: self.learners.clone(),
        })
    }

    pub fn finalize_joint(&self) -> Option<Self> {
        if !self.is_joint() {
            return None;
        }
        Some(Self {
            voters_old: self.voters_new.clone(),
            voters_new: Vec::new(),
            learners: self.learners.clone(),
        })
    }
}
