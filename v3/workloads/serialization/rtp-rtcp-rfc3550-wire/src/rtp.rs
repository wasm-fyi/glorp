use byteorder::{BigEndian, ReadBytesExt, WriteBytesExt};
use smallvec::SmallVec;
use std::io::Cursor;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RtpExtension {
    pub profile: u16,
    pub words: SmallVec<[u32; 8]>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RtpPacket {
    pub version: u8,
    pub padding_len: u8,
    pub marker: bool,
    pub payload_type: u8,
    pub sequence_number: u16,
    pub timestamp: u32,
    pub ssrc: u32,
    pub csrc: SmallVec<[u32; 15]>,
    pub extension: Option<RtpExtension>,
    pub payload: Vec<u8>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RtpError {
    TruncatedHeader,
    UnsupportedVersion(u8),
    TruncatedCsrc,
    TruncatedExtension,
    InvalidPadding,
}

impl RtpPacket {
    pub fn encode(&self, out: &mut Vec<u8>) {
        let cc = self.csrc.len().min(15) as u8;
        let has_pad = self.padding_len > 0;
        let has_ext = self.extension.is_some();

        let b0 = ((self.version & 0x03) << 6)
            | ((has_pad as u8) << 5)
            | ((has_ext as u8) << 4)
            | (cc & 0x0f);
        let b1 = ((self.marker as u8) << 7) | (self.payload_type & 0x7f);

        out.push(b0);
        out.push(b1);
        let _ = out.write_u16::<BigEndian>(self.sequence_number);
        let _ = out.write_u32::<BigEndian>(self.timestamp);
        let _ = out.write_u32::<BigEndian>(self.ssrc);

        for &c in self.csrc.iter().take(15) {
            let _ = out.write_u32::<BigEndian>(c);
        }

        if let Some(ext) = &self.extension {
            let _ = out.write_u16::<BigEndian>(ext.profile);
            let _ = out.write_u16::<BigEndian>(ext.words.len() as u16);
            for &w in &ext.words {
                let _ = out.write_u32::<BigEndian>(w);
            }
        }

        out.extend_from_slice(&self.payload);
        if self.padding_len > 0 {
            let pad = self.padding_len as usize;
            for _ in 0..(pad - 1) {
                out.push(0);
            }
            out.push(self.padding_len);
        }
    }

    pub fn decode(buf: &[u8]) -> Result<Self, RtpError> {
        if buf.len() < 12 {
            return Err(RtpError::TruncatedHeader);
        }
        let b0 = buf[0];
        let b1 = buf[1];
        let version = b0 >> 6;
        if version != 2 {
            return Err(RtpError::UnsupportedVersion(version));
        }
        let has_pad = (b0 & 0x20) != 0;
        let has_ext = (b0 & 0x10) != 0;
        let cc = (b0 & 0x0f) as usize;
        let marker = (b1 & 0x80) != 0;
        let payload_type = b1 & 0x7f;

        let mut cur = Cursor::new(&buf[2..12]);
        let sequence_number = cur.read_u16::<BigEndian>().unwrap();
        let timestamp = cur.read_u32::<BigEndian>().unwrap();
        let ssrc = cur.read_u32::<BigEndian>().unwrap();

        let mut offset = 12usize;
        if buf.len() < offset + cc * 4 {
            return Err(RtpError::TruncatedCsrc);
        }
        let mut csrc = SmallVec::new();
        for _ in 0..cc {
            let mut ccur = Cursor::new(&buf[offset..offset + 4]);
            csrc.push(ccur.read_u32::<BigEndian>().unwrap());
            offset += 4;
        }

        let extension = if has_ext {
            if buf.len() < offset + 4 {
                return Err(RtpError::TruncatedExtension);
            }
            let mut ecur = Cursor::new(&buf[offset..offset + 4]);
            let profile = ecur.read_u16::<BigEndian>().unwrap();
            let word_len = ecur.read_u16::<BigEndian>().unwrap() as usize;
            offset += 4;
            if buf.len() < offset + word_len * 4 {
                return Err(RtpError::TruncatedExtension);
            }
            let mut words = SmallVec::new();
            for _ in 0..word_len {
                let mut wcur = Cursor::new(&buf[offset..offset + 4]);
                words.push(wcur.read_u32::<BigEndian>().unwrap());
                offset += 4;
            }
            Some(RtpExtension { profile, words })
        } else {
            None
        };

        let mut end = buf.len();
        let mut padding_len = 0u8;
        if has_pad {
            if end <= offset {
                return Err(RtpError::InvalidPadding);
            }
            let p = buf[end - 1];
            if p == 0 || (p as usize) > (end - offset) {
                return Err(RtpError::InvalidPadding);
            }
            padding_len = p;
            end -= p as usize;
        }

        Ok(RtpPacket {
            version,
            padding_len,
            marker,
            payload_type,
            sequence_number,
            timestamp,
            ssrc,
            csrc,
            extension,
            payload: buf[offset..end].to_vec(),
        })
    }
}

/// RFC 3550 Appendix A.1 + A.3 sequence & jitter receiver state.
#[allow(dead_code)]
#[derive(Clone, Debug)]
pub struct RtpReceiverSource {
    pub ssrc: u32,
    pub max_seq: u16,
    pub cycles: u32,
    pub base_seq: u32,
    pub bad_seq: u32,
    pub probation: u32,
    pub received: u32,
    pub expected_prior: u32,
    pub received_prior: u32,
    pub transit: i64,
    pub jitter_q4: u64,
    pub initialized: bool,
}

impl RtpReceiverSource {
    pub fn new(ssrc: u32, first_seq: u16) -> Self {
        let mut s = Self {
            ssrc,
            max_seq: first_seq,
            cycles: 0,
            base_seq: first_seq as u32,
            bad_seq: 0x10001,
            probation: 0,
            received: 0,
            expected_prior: 0,
            received_prior: 0,
            transit: 0,
            jitter_q4: 0,
            initialized: false,
        };
        s.init_seq(first_seq);
        s
    }

    fn init_seq(&mut self, seq: u16) {
        self.base_seq = seq as u32;
        self.max_seq = seq;
        self.bad_seq = 0x10001;
        self.cycles = 0;
        self.received = 0;
        self.received_prior = 0;
        self.expected_prior = 0;
    }

    /// RFC 3550 A.1 update_seq + A.3 interarrival jitter update.
    pub fn on_packet(&mut self, seq: u16, rtp_ts: u32, arrival_ts: u32) -> bool {
        let udelta = seq.wrapping_sub(self.max_seq);
        const MAX_DROPOUT: u16 = 3000;
        const MAX_MISORDER: u16 = 100;

        if !self.initialized {
            self.init_seq(seq);
            self.initialized = true;
            self.transit = (arrival_ts as i64) - (rtp_ts as i64);
            self.received = 1;
            return true;
        }

        if udelta < MAX_DROPOUT {
            if seq < self.max_seq {
                self.cycles = self.cycles.wrapping_add(1 << 16);
            }
            self.max_seq = seq;
        } else if udelta <= 0u16.wrapping_sub(MAX_MISORDER) {
            if (seq as u32) == self.bad_seq {
                self.init_seq(seq);
            } else {
                self.bad_seq = ((seq as u32) + 1) & 0xffff;
                return false;
            }
        }

        self.received += 1;

        // RFC 3550 A.3: D(i-1, i) = (R_i - S_i) - (R_{i-1} - S_{i-1})
        // J = J + (|D| - J) / 16 (stored in Q4 fixed point: jitter_q4 = 16 * J)
        let transit = (arrival_ts as i64) - (rtp_ts as i64);
        let d = (transit - self.transit).unsigned_abs();
        self.transit = transit;
        self.jitter_q4 = self.jitter_q4 + d - ((self.jitter_q4 + 8) >> 4);
        true
    }

    pub fn extended_max_seq(&self) -> u32 {
        self.cycles | (self.max_seq as u32)
    }

    pub fn jitter(&self) -> u32 {
        (self.jitter_q4 >> 4) as u32
    }

    /// Computes RFC 3550 Section 6.4.1 fraction_lost and cumulative_lost.
    pub fn snapshot_loss(&mut self) -> (u8, i32) {
        let extended_max = self.extended_max_seq();
        let expected = extended_max.wrapping_sub(self.base_seq) + 1;
        let lost = (expected as i64 - self.received as i64).clamp(-0x80_0000, 0x7f_ffff) as i32;

        let expected_interval = expected.saturating_sub(self.expected_prior);
        self.expected_prior = expected;
        let received_interval = self.received.saturating_sub(self.received_prior);
        self.received_prior = self.received;

        let lost_interval = expected_interval as i64 - received_interval as i64;
        let fraction = if expected_interval == 0 || lost_interval <= 0 {
            0u8
        } else {
            (((lost_interval as u64) << 8) / (expected_interval as u64)).min(255) as u8
        };
        (fraction, lost)
    }
}
