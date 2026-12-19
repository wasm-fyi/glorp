#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StreamLifecycle {
    Open,
    HalfClosedRemote,
    HalfClosedLocal,
    Closed,
}

#[derive(Clone, Debug)]
pub struct StreamState {
    pub id: u32,
    pub lifecycle: StreamLifecycle,
    pub send_window: i32,
    pub recv_window: i32,
    pub priority_dep: u32,
    pub priority_weight: u8,
    pub bytes_received: u64,
    pub headers_received: u32,
    pub data_frames: u32,
    pub rst_error: Option<u32>,
    pub payload_digest: u64,
}

impl StreamState {
    pub fn new(id: u32, initial_window: i32) -> Self {
        Self {
            id,
            lifecycle: StreamLifecycle::Open,
            send_window: initial_window,
            recv_window: initial_window,
            priority_dep: 0,
            priority_weight: 16,
            bytes_received: 0,
            headers_received: 0,
            data_frames: 0,
            rst_error: None,
            payload_digest: 14695981039346656037u64 ^ (id as u64),
        }
    }

    pub fn is_active(&self) -> bool {
        !matches!(self.lifecycle, StreamLifecycle::Closed)
    }
}
