use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use xxhash_rust::xxh3::xxh3_64;

use crate::config::Configuration;
use crate::storage_ffi;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum KvCommand {
    Put { key: String, val: String },
    Delete { key: String },
    Cas { key: String, expected: String, new_val: String },
    IncCounter { key: String, delta: i64 },
    SetRouteWeight { route: String, weight: u32 },
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct SnapshotImage {
    pub last_index: u64,
    pub last_term: u64,
    pub config: Configuration,
    pub kv: BTreeMap<String, String>,
    pub counters: BTreeMap<String, i64>,
    pub routes: BTreeMap<String, u32>,
    pub applied_count: u64,
}

#[derive(Clone, Debug)]
pub struct EdgeStateMachine {
    pub kv: BTreeMap<String, String>,
    pub counters: BTreeMap<String, i64>,
    pub routes: BTreeMap<String, u32>,
    pub last_applied: u64,
    pub applied_count: u64,
}

impl EdgeStateMachine {
    pub fn new() -> Self {
        Self {
            kv: BTreeMap::new(),
            counters: BTreeMap::new(),
            routes: BTreeMap::new(),
            last_applied: 0,
            applied_count: 0,
        }
    }

    pub fn apply(&mut self, index: u64, cmd: &KvCommand) {
        if index <= self.last_applied {
            return;
        }
        match cmd {
            KvCommand::Put { key, val } => {
                self.kv.insert(key.clone(), val.clone());
            }
            KvCommand::Delete { key } => {
                self.kv.remove(key);
            }
            KvCommand::Cas { key, expected, new_val } => {
                if self.kv.get(key).map(|s| s.as_str()) == Some(expected.as_str()) {
                    self.kv.insert(key.clone(), new_val.clone());
                }
            }
            KvCommand::IncCounter { key, delta } => {
                let entry = self.counters.entry(key.clone()).or_insert(0);
                *entry += *delta;
            }
            KvCommand::SetRouteWeight { route, weight } => {
                self.routes.insert(route.clone(), *weight);
            }
        }
        self.last_applied = index;
        self.applied_count += 1;
    }

    /// Serialize entire KV state machine with postcard into 256-byte CRC32 chunks inside Memory 2 ($snap_mem)
    pub fn write_snapshot_to_arena(
        &self,
        node: u8,
        last_index: u64,
        last_term: u64,
        config: &Configuration,
    ) -> (u32, u32) {
        let img = SnapshotImage {
            last_index,
            last_term,
            config: config.clone(),
            kv: self.kv.clone(),
            counters: self.counters.clone(),
            routes: self.routes.clone(),
            applied_count: self.applied_count,
        };
        let bytes = postcard::to_allocvec(&img).expect("snapshot serialize");
        let mut chunk_idx: u32 = 0;
        for chunk in bytes.chunks(256) {
            let rc = storage_ffi::snap_write_chunk(node, chunk_idx, chunk);
            assert_eq!(rc, 0);
            chunk_idx += 1;
        }
        storage_ffi::snap_set_meta(node, last_index, last_term, chunk_idx, bytes.len() as u32);
        (chunk_idx, bytes.len() as u32)
    }

    /// Reassemble and deserialize KV state machine from CRC32-verified chunks in Memory 2 ($snap_mem)
    pub fn install_snapshot_from_arena(&mut self, node: u8, chunk_count: u32) -> SnapshotImage {
        let mut raw = Vec::with_capacity((chunk_count as usize) * 256);
        let mut buf = [0u8; 256];
        for ci in 0..chunk_count {
            let (len, _crc) = storage_ffi::snap_read_chunk_verified(node, ci, &mut buf)
                .expect("verified snapshot chunk");
            raw.extend_from_slice(&buf[..len]);
        }
        let img: SnapshotImage = postcard::from_bytes(&raw).expect("snapshot deserialize");
        self.kv = img.kv.clone();
        self.counters = img.counters.clone();
        self.routes = img.routes.clone();
        self.last_applied = img.last_index;
        self.applied_count = img.applied_count;
        img
    }

    /// Deterministic XXH3-64 digest of the entire replicated Edge KV state machine
    pub fn state_digest(&self) -> u64 {
        let mut buf = Vec::with_capacity(1024);
        buf.extend_from_slice(&self.last_applied.to_le_bytes());
        buf.extend_from_slice(&self.applied_count.to_le_bytes());
        for (k, v) in &self.kv {
            buf.extend_from_slice(&(k.len() as u32).to_le_bytes());
            buf.extend_from_slice(k.as_bytes());
            buf.extend_from_slice(&(v.len() as u32).to_le_bytes());
            buf.extend_from_slice(v.as_bytes());
        }
        for (k, v) in &self.counters {
            buf.extend_from_slice(&(k.len() as u32).to_le_bytes());
            buf.extend_from_slice(k.as_bytes());
            buf.extend_from_slice(&v.to_le_bytes());
        }
        for (k, w) in &self.routes {
            buf.extend_from_slice(&(k.len() as u32).to_le_bytes());
            buf.extend_from_slice(k.as_bytes());
            buf.extend_from_slice(&w.to_le_bytes());
        }
        xxh3_64(&buf)
    }
}
