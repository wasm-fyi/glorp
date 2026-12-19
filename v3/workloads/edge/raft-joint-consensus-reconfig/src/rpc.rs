use serde::{Deserialize, Serialize};

use crate::config::Configuration;
use crate::state_machine::KvCommand;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum LogPayload {
    Noop,
    Command(KvCommand),
    ConfigJoint(Configuration),
    ConfigFinal(Configuration),
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct LogEntry {
    pub term: u64,
    pub index: u64,
    pub payload: LogPayload,
}

#[derive(Clone, Debug)]
pub enum RpcMessage {
    PreVoteReq {
        from: u8,
        to: u8,
        next_term: u64,
        last_log_index: u64,
        last_log_term: u64,
    },
    PreVoteResp {
        from: u8,
        to: u8,
        term: u64,
        granted: bool,
    },
    RequestVoteReq {
        from: u8,
        to: u8,
        term: u64,
        last_log_index: u64,
        last_log_term: u64,
    },
    RequestVoteResp {
        from: u8,
        to: u8,
        term: u64,
        granted: bool,
    },
    AppendEntriesReq {
        from: u8,
        to: u8,
        term: u64,
        prev_log_index: u64,
        prev_log_term: u64,
        entries: Vec<LogEntry>,
        leader_commit: u64,
    },
    AppendEntriesResp {
        from: u8,
        to: u8,
        term: u64,
        success: bool,
        match_index: u64,
        conflict_index: u64,
    },
    InstallSnapshotReq {
        from: u8,
        to: u8,
        term: u64,
        last_included_index: u64,
        last_included_term: u64,
        chunk_idx: u32,
        total_chunks: u32,
        data: Vec<u8>,
    },
    InstallSnapshotResp {
        from: u8,
        to: u8,
        term: u64,
        chunk_idx: u32,
        done: bool,
        last_included_index: u64,
    },
}

impl RpcMessage {
    pub fn from_node(&self) -> u8 {
        match self {
            Self::PreVoteReq { from, .. }
            | Self::PreVoteResp { from, .. }
            | Self::RequestVoteReq { from, .. }
            | Self::RequestVoteResp { from, .. }
            | Self::AppendEntriesReq { from, .. }
            | Self::AppendEntriesResp { from, .. }
            | Self::InstallSnapshotReq { from, .. }
            | Self::InstallSnapshotResp { from, .. } => *from,
        }
    }

    pub fn to_node(&self) -> u8 {
        match self {
            Self::PreVoteReq { to, .. }
            | Self::PreVoteResp { to, .. }
            | Self::RequestVoteReq { to, .. }
            | Self::RequestVoteResp { to, .. }
            | Self::AppendEntriesReq { to, .. }
            | Self::AppendEntriesResp { to, .. }
            | Self::InstallSnapshotReq { to, .. }
            | Self::InstallSnapshotResp { to, .. } => *to,
        }
    }
}
