use crc32fast::Hasher;
use lz4_flex::{compress_prepend_size, decompress_size_prepended};
use smallvec::SmallVec;

#[repr(u8)]
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum WalKind {
    BeginTx = 1,
    UpdatePage = 2,
    FullPageImage = 3,
    Clr = 4,
    CommitTx = 5,
    AbortTx = 6,
    EndTx = 7,
    Checkpoint = 8,
}

impl WalKind {
    pub fn from_u8(v: u8) -> Option<Self> {
        match v {
            1 => Some(Self::BeginTx),
            2 => Some(Self::UpdatePage),
            3 => Some(Self::FullPageImage),
            4 => Some(Self::Clr),
            5 => Some(Self::CommitTx),
            6 => Some(Self::AbortTx),
            7 => Some(Self::EndTx),
            8 => Some(Self::Checkpoint),
            _ => None,
        }
    }
}

#[derive(Clone)]
pub struct WalRecord {
    pub lsn: u64,
    pub prev_lsn: u64,
    pub undo_next_lsn: u64,
    pub tx_id: u32,
    pub kind: WalKind,
    pub page_id: u16,
    pub page_offset: u16,
    pub before_img: SmallVec<[u8; 32]>,
    pub after_img: Vec<u8>, // for UpdatePage/Clr physiological bytes, or LZ4 FPI bytes, or Checkpoint payload
}

pub struct WalStream {
    pub bytes: Vec<u8>,
    pub lsn_offsets: Vec<(u64, usize)>,
    pub next_lsn: u64,
}

impl WalStream {
    pub fn new() -> Self {
        Self {
            bytes: Vec::with_capacity(64 * 1024),
            lsn_offsets: Vec::with_capacity(1024),
            next_lsn: 1,
        }
    }

    pub fn append(&mut self, mut rec: WalRecord) -> u64 {
        let lsn = self.next_lsn;
        self.next_lsn += 1;
        rec.lsn = lsn;

        let start = self.bytes.len();
        self.lsn_offsets.push((lsn, start));

        // Serialize record body into temporary buffer to compute CRC32
        let mut body = Vec::with_capacity(64 + rec.before_img.len() + rec.after_img.len());
        body.extend_from_slice(&rec.lsn.to_le_bytes());
        body.extend_from_slice(&rec.prev_lsn.to_le_bytes());
        body.extend_from_slice(&rec.undo_next_lsn.to_le_bytes());
        body.extend_from_slice(&rec.tx_id.to_le_bytes());
        body.push(rec.kind as u8);
        body.push(0); // reserved
        body.extend_from_slice(&rec.page_id.to_le_bytes());
        body.extend_from_slice(&rec.page_offset.to_le_bytes());
        body.extend_from_slice(&(rec.before_img.len() as u16).to_le_bytes());
        body.extend_from_slice(&(rec.after_img.len() as u32).to_le_bytes());
        body.extend_from_slice(&rec.before_img);
        body.extend_from_slice(&rec.after_img);

        let mut hasher = Hasher::new();
        hasher.update(&body);
        let crc = hasher.finalize();

        let total_len = (body.len() + 4) as u32;
        self.bytes.extend_from_slice(&total_len.to_le_bytes());
        self.bytes.extend_from_slice(&body);
        self.bytes.extend_from_slice(&crc.to_le_bytes());
        lsn
    }

    pub fn append_fpi(&mut self, tx_id: u32, prev_lsn: u64, page_id: u16, raw_page: &[u8]) -> u64 {
        let compressed = compress_prepend_size(raw_page);
        self.append(WalRecord {
            lsn: 0,
            prev_lsn,
            undo_next_lsn: 0,
            tx_id,
            kind: WalKind::FullPageImage,
            page_id,
            page_offset: 0,
            before_img: SmallVec::new(),
            after_img: compressed,
        })
    }

    pub fn decode_at(&self, offset: usize) -> Option<(WalRecord, usize)> {
        if offset + 4 > self.bytes.len() {
            return None;
        }
        let total_len = u32::from_le_bytes([
            self.bytes[offset],
            self.bytes[offset + 1],
            self.bytes[offset + 2],
            self.bytes[offset + 3],
        ]) as usize;
        if total_len < 42 || offset + 4 + total_len > self.bytes.len() {
            return None;
        }
        let rec_slice = &self.bytes[offset + 4..offset + 4 + total_len];
        let body = &rec_slice[..total_len - 4];
        let stored_crc = u32::from_le_bytes([
            rec_slice[total_len - 4],
            rec_slice[total_len - 3],
            rec_slice[total_len - 2],
            rec_slice[total_len - 1],
        ]);
        let mut hasher = Hasher::new();
        hasher.update(body);
        if hasher.finalize() != stored_crc {
            return None;
        }

        let lsn = u64::from_le_bytes(body[0..8].try_into().ok()?);
        let prev_lsn = u64::from_le_bytes(body[8..16].try_into().ok()?);
        let undo_next_lsn = u64::from_le_bytes(body[16..24].try_into().ok()?);
        let tx_id = u32::from_le_bytes(body[24..28].try_into().ok()?);
        let kind = WalKind::from_u8(body[28])?;
        let page_id = u16::from_le_bytes(body[30..32].try_into().ok()?);
        let page_offset = u16::from_le_bytes(body[32..34].try_into().ok()?);
        let before_len = u16::from_le_bytes(body[34..36].try_into().ok()?) as usize;
        let after_len = u32::from_le_bytes(body[36..40].try_into().ok()?) as usize;

        if 40 + before_len + after_len != body.len() {
            return None;
        }
        let mut before_img = SmallVec::new();
        before_img.extend_from_slice(&body[40..40 + before_len]);
        let after_img = body[40 + before_len..].to_vec();

        Some((
            WalRecord {
                lsn,
                prev_lsn,
                undo_next_lsn,
                tx_id,
                kind,
                page_id,
                page_offset,
                before_img,
                after_img,
            },
            offset + 4 + total_len,
        ))
    }

    pub fn lookup_lsn_offset(&self, lsn: u64) -> Option<usize> {
        self.lsn_offsets
            .binary_search_by_key(&lsn, |&(l, _)| l)
            .ok()
            .map(|idx| self.lsn_offsets[idx].1)
    }

    pub fn decompress_fpi(compressed: &[u8]) -> Option<Vec<u8>> {
        decompress_size_prepended(compressed).ok()
    }
}
