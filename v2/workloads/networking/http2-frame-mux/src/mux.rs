use crate::frame::{
    decode_frame, encode_ping, encode_settings_frame, encode_window_update, DecodedFrame,
    ErrorCode, SettingPair, DEFAULT_INITIAL_WINDOW, DEFAULT_MAX_FRAME_SIZE, H2_PREFACE,
    MAX_ALLOWED_FRAME_SIZE,
};
use crate::hpack::{HeaderField, HpackDecoder};
use crate::stream::{StreamLifecycle, StreamState};
use bytes::BytesMut;
use core::hash::{BuildHasherDefault, Hasher};
use smallvec::SmallVec;
use std::collections::HashMap;
use xxhash_rust::xxh3::xxh3_64;

#[derive(Default)]
pub struct StreamIdHasher(u64);

impl Hasher for StreamIdHasher {
    #[inline]
    fn finish(&self) -> u64 {
        self.0
    }
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        self.0 = xxh3_64(bytes);
    }
    #[inline]
    fn write_u32(&mut self, i: u32) {
        self.0 = (i as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15);
    }
}

#[derive(Clone, Copy, Debug)]
pub struct ConnectionSettings {
    pub header_table_size: u32,
    pub enable_push: bool,
    pub max_concurrent_streams: u32,
    pub initial_window_size: i32,
    pub max_frame_size: u32,
    pub max_header_list_size: u32,
}

impl Default for ConnectionSettings {
    fn default() -> Self {
        Self {
            header_table_size: 4096,
            enable_push: true,
            max_concurrent_streams: 128,
            initial_window_size: DEFAULT_INITIAL_WINDOW,
            max_frame_size: DEFAULT_MAX_FRAME_SIZE,
            max_header_list_size: 65536,
        }
    }
}

pub struct Http2Mux {
    pub settings: ConnectionSettings,
    pub conn_recv_window: i32,
    pub conn_send_window: i32,
    pub last_client_stream_id: u32,
    pub active_streams: u32,
    pub continuation_stream: Option<u32>,
    pub pending_header_block: Vec<u8>,
    pub pending_end_stream: bool,
    pub goaway_last_stream: Option<u32>,
    pub streams: HashMap<u32, StreamState, BuildHasherDefault<StreamIdHasher>>,
    pub hpack: HpackDecoder,
    pub outbound: BytesMut,
    pub stats_frames_ok: u64,
    pub stats_frames_err: u64,
    pub stats_digest: u64,
}

impl Http2Mux {
    pub fn new() -> Self {
        let settings = ConnectionSettings::default();
        Self {
            settings,
            conn_recv_window: DEFAULT_INITIAL_WINDOW,
            conn_send_window: DEFAULT_INITIAL_WINDOW,
            last_client_stream_id: 0,
            active_streams: 0,
            continuation_stream: None,
            pending_header_block: Vec::with_capacity(512),
            pending_end_stream: false,
            goaway_last_stream: None,
            streams: HashMap::with_capacity_and_hasher(64, BuildHasherDefault::default()),
            hpack: HpackDecoder::new(settings.header_table_size as usize),
            outbound: BytesMut::with_capacity(1024),
            stats_frames_ok: 0,
            stats_frames_err: 0,
            stats_digest: 0xCBF2_9CE4_8422_2325,
        }
    }

    pub fn process_session(&mut self, mut wire: &[u8]) -> Result<(), ErrorCode> {
        if wire.len() < H2_PREFACE.len() || &wire[..H2_PREFACE.len()] != H2_PREFACE {
            return Err(ErrorCode::ProtocolError);
        }
        wire = &wire[H2_PREFACE.len()..];

        // Queue server initial SETTINGS frame
        encode_settings_frame(
            &mut self.outbound,
            false,
            &[
                SettingPair { id: 3, value: 128 },
                SettingPair { id: 4, value: 65535 },
                SettingPair { id: 5, value: 16384 },
            ],
        );

        while !wire.is_empty() {
            match decode_frame(&mut wire, self.settings.max_frame_size) {
                Ok(frame) => {
                    if let Err(err) = self.dispatch_frame(frame) {
                        self.stats_frames_err += 1;
                        self.stats_digest = self.stats_digest.wrapping_mul(1099511628211) ^ (err as u64);
                        if matches!(
                            err,
                            ErrorCode::ProtocolError | ErrorCode::FlowControlError | ErrorCode::CompressionError
                        ) {
                            return Err(err);
                        }
                    } else {
                        self.stats_frames_ok += 1;
                    }
                }
                Err(err) => {
                    self.stats_frames_err += 1;
                    return Err(err);
                }
            }
        }
        Ok(())
    }

    fn dispatch_frame(&mut self, frame: DecodedFrame<'_>) -> Result<(), ErrorCode> {
        // RFC 9113 Section 4.3: while assembling a header block, only CONTINUATION on same stream is allowed.
        if let Some(expected_sid) = self.continuation_stream {
            match frame {
                DecodedFrame::Continuation {
                    stream_id,
                    end_headers,
                    header_block,
                } if stream_id == expected_sid => {
                    self.pending_header_block.extend_from_slice(header_block);
                    if end_headers {
                        self.continuation_stream = None;
                        let block = core::mem::take(&mut self.pending_header_block);
                        let es = self.pending_end_stream;
                        self.finish_header_block(stream_id, es, &block)?;
                    }
                    return Ok(());
                }
                _ => return Err(ErrorCode::ProtocolError),
            }
        }

        match frame {
            DecodedFrame::Settings { ack, raw_pairs } => {
                if !ack {
                    self.apply_settings(raw_pairs)?;
                    encode_settings_frame(&mut self.outbound, true, &[]);
                }
            }
            DecodedFrame::Headers {
                stream_id,
                end_stream,
                end_headers,
                priority,
                header_block,
            } => {
                if stream_id % 2 == 0 {
                    return Err(ErrorCode::ProtocolError);
                }
                let st = self.get_or_open_stream(stream_id)?;
                if let Some((_excl, dep, weight)) = priority {
                    st.priority_dep = dep;
                    st.priority_weight = weight;
                }
                if end_headers {
                    self.finish_header_block(stream_id, end_stream, header_block)?;
                } else {
                    self.continuation_stream = Some(stream_id);
                    self.pending_end_stream = end_stream;
                    self.pending_header_block.clear();
                    self.pending_header_block.extend_from_slice(header_block);
                }
            }
            DecodedFrame::Data {
                stream_id,
                end_stream,
                padded_len,
                payload,
            } => {
                let flow_bytes = (payload.len() + if padded_len > 0 { 1 + padded_len as usize } else { 0 }) as i32;
                if flow_bytes > self.conn_recv_window {
                    return Err(ErrorCode::FlowControlError);
                }
                self.conn_recv_window -= flow_bytes;
                if self.conn_recv_window < 32_768 {
                    let inc = (DEFAULT_INITIAL_WINDOW - self.conn_recv_window) as u32;
                    self.conn_recv_window += inc as i32;
                    encode_window_update(&mut self.outbound, 0, inc);
                }

                let payload_hash = xxh3_64(payload);
                let mut need_stream_wu = 0u32;
                let mut closed_now = false;
                {
                    let st = self.streams.get_mut(&stream_id).ok_or(ErrorCode::StreamClosed)?;
                    if !matches!(st.lifecycle, StreamLifecycle::Open | StreamLifecycle::HalfClosedLocal) {
                        return Err(ErrorCode::StreamClosed);
                    }
                    if flow_bytes > st.recv_window {
                        return Err(ErrorCode::FlowControlError);
                    }
                    st.recv_window -= flow_bytes;
                    if !end_stream && st.recv_window < (self.settings.initial_window_size / 2) {
                        let inc = (self.settings.initial_window_size - st.recv_window) as u32;
                        st.recv_window += inc as i32;
                        need_stream_wu = inc;
                    }
                    st.bytes_received += payload.len() as u64;
                    st.data_frames += 1;
                    st.payload_digest ^= payload_hash.rotate_left(st.data_frames & 63);
                    if end_stream {
                        st.lifecycle = match st.lifecycle {
                            StreamLifecycle::Open => StreamLifecycle::HalfClosedRemote,
                            StreamLifecycle::HalfClosedLocal => {
                                closed_now = true;
                                StreamLifecycle::Closed
                            }
                            other => other,
                        };
                    }
                }
                if need_stream_wu > 0 {
                    encode_window_update(&mut self.outbound, stream_id, need_stream_wu);
                }
                if closed_now {
                    self.active_streams = self.active_streams.saturating_sub(1);
                }
                self.stats_digest ^= payload_hash;
            }
            DecodedFrame::Priority {
                stream_id,
                exclusive: _,
                dependency,
                weight,
            } => {
                if let Some(st) = self.streams.get_mut(&stream_id) {
                    st.priority_dep = dependency;
                    st.priority_weight = weight;
                }
            }
            DecodedFrame::RstStream {
                stream_id,
                error_code,
            } => {
                if let Some(st) = self.streams.get_mut(&stream_id) {
                    if st.is_active() {
                        self.active_streams = self.active_streams.saturating_sub(1);
                    }
                    st.lifecycle = StreamLifecycle::Closed;
                    st.rst_error = Some(error_code);
                }
                self.stats_digest ^= (stream_id as u64) << 32 | (error_code as u64);
            }
            DecodedFrame::Ping { ack, opaque } => {
                if !ack {
                    encode_ping(&mut self.outbound, true, opaque);
                }
                self.stats_digest ^= u64::from_be_bytes(opaque);
            }
            DecodedFrame::WindowUpdate {
                stream_id,
                increment,
            } => {
                if stream_id == 0 {
                    self.conn_send_window = self
                        .conn_send_window
                        .checked_add(increment as i32)
                        .ok_or(ErrorCode::FlowControlError)?;
                } else if let Some(st) = self.streams.get_mut(&stream_id) {
                    st.send_window = st
                        .send_window
                        .checked_add(increment as i32)
                        .ok_or(ErrorCode::FlowControlError)?;
                }
            }
            DecodedFrame::GoAway {
                last_stream_id,
                error_code,
                debug_data,
            } => {
                self.goaway_last_stream = Some(last_stream_id);
                self.stats_digest ^= xxh3_64(debug_data) ^ (error_code as u64);
            }
            DecodedFrame::Continuation { .. } => return Err(ErrorCode::ProtocolError),
            DecodedFrame::Unknown {
                stream_id,
                raw_type,
                payload,
            } => {
                self.stats_digest ^=
                    xxh3_64(payload) ^ ((stream_id as u64) << 8) ^ (raw_type as u64);
            }
        }
        Ok(())
    }

    fn apply_settings(&mut self, mut raw_pairs: &[u8]) -> Result<(), ErrorCode> {
        while raw_pairs.len() >= 6 {
            let id = u16::from_be_bytes([raw_pairs[0], raw_pairs[1]]);
            let val = u32::from_be_bytes([raw_pairs[2], raw_pairs[3], raw_pairs[4], raw_pairs[5]]);
            raw_pairs = &raw_pairs[6..];
            match id {
                1 => {
                    self.settings.header_table_size = val.min(65_536);
                    self.hpack.set_max_table_size(self.settings.header_table_size as usize);
                }
                2 => {
                    if val > 1 {
                        return Err(ErrorCode::ProtocolError);
                    }
                    self.settings.enable_push = val == 1;
                }
                3 => self.settings.max_concurrent_streams = val,
                4 => {
                    if val > 0x7FFF_FFFF {
                        return Err(ErrorCode::FlowControlError);
                    }
                    let new_win = val as i32;
                    let delta = new_win - self.settings.initial_window_size;
                    self.settings.initial_window_size = new_win;
                    for st in self.streams.values_mut() {
                        if st.is_active() {
                            st.send_window = st
                                .send_window
                                .checked_add(delta)
                                .ok_or(ErrorCode::FlowControlError)?;
                        }
                    }
                }
                5 => {
                    if !(DEFAULT_MAX_FRAME_SIZE..=MAX_ALLOWED_FRAME_SIZE).contains(&val) {
                        return Err(ErrorCode::ProtocolError);
                    }
                    self.settings.max_frame_size = val;
                }
                6 => self.settings.max_header_list_size = val,
                _ => {}
            }
        }
        Ok(())
    }

    fn get_or_open_stream(&mut self, stream_id: u32) -> Result<&mut StreamState, ErrorCode> {
        if let Some(goaway_id) = self.goaway_last_stream {
            if stream_id > goaway_id {
                return Err(ErrorCode::RefusedStream);
            }
        }
        if !self.streams.contains_key(&stream_id) {
            if stream_id <= self.last_client_stream_id {
                return Err(ErrorCode::ProtocolError);
            }
            if self.active_streams >= self.settings.max_concurrent_streams {
                return Err(ErrorCode::RefusedStream);
            }
            self.last_client_stream_id = stream_id;
            self.active_streams += 1;
            self.streams.insert(
                stream_id,
                StreamState::new(stream_id, self.settings.initial_window_size),
            );
        }
        Ok(self.streams.get_mut(&stream_id).unwrap())
    }

    fn finish_header_block(
        &mut self,
        stream_id: u32,
        end_stream: bool,
        block: &[u8],
    ) -> Result<(), ErrorCode> {
        let mut decoded: SmallVec<[HeaderField; 16]> = SmallVec::new();
        self.hpack.decode_block(block, &mut decoded)?;

        let mut h_digest = 0x9E37_79B9_7F4A_7C15u64;
        for f in &decoded {
            h_digest ^= xxh3_64(&f.name);
            h_digest = h_digest.rotate_left(13) ^ xxh3_64(&f.value);
        }

        let mut closed_now = false;
        if let Some(st) = self.streams.get_mut(&stream_id) {
            st.headers_received += decoded.len() as u32;
            st.payload_digest ^= h_digest;
            if end_stream {
                st.lifecycle = match st.lifecycle {
                    StreamLifecycle::Open => StreamLifecycle::HalfClosedRemote,
                    StreamLifecycle::HalfClosedLocal => {
                        closed_now = true;
                        StreamLifecycle::Closed
                    }
                    other => other,
                };
            }
        }
        if closed_now {
            self.active_streams = self.active_streams.saturating_sub(1);
        }
        self.stats_digest ^= h_digest;
        Ok(())
    }

    pub fn summary_checksum(&self) -> u64 {
        let mut acc = self.stats_digest
            ^ (self.stats_frames_ok.wrapping_mul(0x9E37_79B9_7F4A_7C15))
            ^ (self.stats_frames_err.wrapping_mul(0xBF58_476D_1CE4_E5B9))
            ^ (self.conn_recv_window as u64)
            ^ ((self.conn_send_window as u64) << 17)
            ^ xxh3_64(&self.outbound);

        // Sort stream IDs before folding so HashMap iteration order is never observable.
        let mut ids: Vec<u32> = self.streams.keys().copied().collect();
        ids.sort_unstable();
        for sid in ids {
            let st = &self.streams[&sid];
            acc = acc.wrapping_mul(1099511628211)
                ^ st.payload_digest
                ^ ((st.bytes_received) << 5)
                ^ (st.headers_received as u64)
                ^ ((st.recv_window as u64) << 33);
        }
        acc
    }
}
