use alloc::collections::BTreeMap;
use alloc::string::String;
use alloc::vec;
use alloc::vec::Vec;
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub struct EntityUid {
    pub ty: String,
    pub id: String,
}

impl EntityUid {
    pub fn new(ty: &str, id: &str) -> Self {
        Self {
            ty: String::from(ty),
            id: String::from(id),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum AttrValue {
    Bool(bool),
    Long(i64),
    Str(String),
    Entity(EntityUid),
    Set(Vec<AttrValue>),
    IpAddr(u32),
    IpCidr { network: u32, mask: u32 },
}

pub fn parse_ipv4(s: &str) -> Option<u32> {
    let mut parts = s.split('.');
    let a: u32 = parts.next()?.parse().ok()?;
    let b: u32 = parts.next()?.parse().ok()?;
    let c: u32 = parts.next()?.parse().ok()?;
    let d: u32 = parts.next()?.parse().ok()?;
    if parts.next().is_some() || a > 255 || b > 255 || c > 255 || d > 255 {
        return None;
    }
    Some((a << 24) | (b << 16) | (c << 8) | d)
}

pub fn cidr(ip_str: &str, prefix: u8) -> AttrValue {
    let ip = parse_ipv4(ip_str).unwrap_or(0);
    let mask = if prefix == 0 {
        0u32
    } else if prefix >= 32 {
        0xFFFF_FFFFu32
    } else {
        !((1u32 << (32 - prefix)) - 1)
    };
    AttrValue::IpCidr {
        network: ip & mask,
        mask,
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct EntityRecord {
    pub uid: EntityUid,
    pub attrs: BTreeMap<String, AttrValue>,
    pub parents: Vec<EntityUid>,
}

pub struct EntityStore {
    pub records: Vec<EntityRecord>,
    index_by_uid: BTreeMap<EntityUid, usize>,
    // Transitive ancestor closure per entity index (including self)
    ancestors: Vec<Vec<usize>>,
}

impl EntityStore {
    pub fn build(records: Vec<EntityRecord>) -> Result<Self, &'static str> {
        let n = records.len();
        let mut index_by_uid = BTreeMap::new();
        for (i, r) in records.iter().enumerate() {
            if index_by_uid.insert(r.uid.clone(), i).is_some() {
                return Err("duplicate entity UID");
            }
        }

        // Convert parent UIDs to indices
        let mut adj: Vec<Vec<usize>> = vec![Vec::new(); n];
        for (i, r) in records.iter().enumerate() {
            for p in &r.parents {
                if let Some(&pi) = index_by_uid.get(p) {
                    adj[i].push(pi);
                }
            }
        }

        // Cycle check via 3-color DFS (0=unvisited, 1=visiting, 2=done)
        let mut state = vec![0u8; n];
        for start in 0..n {
            if state[start] != 0 {
                continue;
            }
            let mut stack: Vec<(usize, usize)> = vec![(start, 0)];
            state[start] = 1;
            while let Some((u, edge_idx)) = stack.pop() {
                if edge_idx < adj[u].len() {
                    let v = adj[u][edge_idx];
                    stack.push((u, edge_idx + 1));
                    if state[v] == 1 {
                        return Err("cycle in entity parent DAG");
                    } else if state[v] == 0 {
                        state[v] = 1;
                        stack.push((v, 0));
                    }
                } else {
                    state[u] = 2;
                }
            }
        }

        // Precompute sorted transitive ancestor indices (reflexive)
        let mut ancestors = vec![Vec::new(); n];
        for i in 0..n {
            let mut seen = vec![false; n];
            let mut queue = vec![i];
            seen[i] = true;
            let mut head = 0;
            while head < queue.len() {
                let u = queue[head];
                head += 1;
                for &p in &adj[u] {
                    if !seen[p] {
                        seen[p] = true;
                        queue.push(p);
                    }
                }
            }
            queue.sort_unstable();
            ancestors[i] = queue;
        }

        Ok(Self {
            records,
            index_by_uid,
            ancestors,
        })
    }

    pub fn lookup(&self, uid: &EntityUid) -> Option<usize> {
        self.index_by_uid.get(uid).copied()
    }

    pub fn get_attr(&self, uid: &EntityUid, attr: &str) -> Option<&AttrValue> {
        let idx = self.lookup(uid)?;
        self.records[idx].attrs.get(attr)
    }

    /// Reflexive-transitive `child in ancestor` check over the entity parent DAG.
    pub fn is_in(&self, child: &EntityUid, ancestor: &EntityUid) -> bool {
        if child == ancestor {
            return true;
        }
        let Some(ci) = self.lookup(child) else {
            return false;
        };
        let Some(ai) = self.lookup(ancestor) else {
            return false;
        };
        self.ancestors[ci].binary_search(&ai).is_ok()
    }
}
