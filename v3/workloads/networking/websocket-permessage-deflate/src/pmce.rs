use miniz_oxide::deflate::core::{create_comp_flags_from_zip_params, CompressorOxide};
use miniz_oxide::deflate::stream::deflate;
use miniz_oxide::inflate::stream::{inflate, FullReset, InflateState, ResetPolicy};
use miniz_oxide::{DataFormat, MZFlush, MZStatus};

const PMCE_TAIL: [u8; 4] = [0x00, 0x00, 0xFF, 0xFF];

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum ContextMode {
    Takeover,
    NoTakeover,
}

/// RFC 7692 permessage-deflate codec preserving a persistent 32KB LZ77 sliding
/// window across messages in `Takeover` mode, or resetting per message in `NoTakeover`.
pub struct PmceCodec {
    mode: ContextMode,
    comp: CompressorOxide,
    decomp: InflateState,
    pub total_in_bytes: u64,
    pub total_wire_bytes: u64,
    pub messages_compressed: u32,
    pub messages_decompressed: u32,
}

impl PmceCodec {
    pub fn new(mode: ContextMode) -> Self {
        let flags = create_comp_flags_from_zip_params(6, -15, 0);
        Self {
            mode,
            comp: CompressorOxide::new(flags),
            decomp: InflateState::new(DataFormat::Raw),
            total_in_bytes: 0,
            total_wire_bytes: 0,
            messages_compressed: 0,
            messages_decompressed: 0,
        }
    }

    /// Compress an entire WebSocket message payload using DEFLATE sync flush
    /// and strip the trailing `0x00 0x00 0xff 0xff` marker per RFC 7692 §7.2.1.
    pub fn compress_message(&mut self, plain: &[u8]) -> Vec<u8> {
        if self.mode == ContextMode::NoTakeover {
            self.comp.reset();
        }
        let mut out = vec![0u8; plain.len() + 64];
        let mut written = 0usize;
        let mut consumed = 0usize;

        loop {
            if written == out.len() {
                out.resize(out.len() * 2, 0);
            }
            let res = deflate(
                &mut self.comp,
                &plain[consumed..],
                &mut out[written..],
                MZFlush::Sync,
            );
            consumed += res.bytes_consumed;
            written += res.bytes_written;
            match res.status {
                Ok(MZStatus::Ok) | Ok(MZStatus::StreamEnd) => {
                    if consumed == plain.len() && written >= 4 && out[written - 4..written] == PMCE_TAIL {
                        break;
                    }
                    if consumed == plain.len() && res.bytes_written == 0 {
                        break;
                    }
                }
                Ok(MZStatus::NeedDict) => break,
                Err(_) => break,
            }
        }

        out.truncate(written);
        // Strip mandatory RFC 7692 sync-flush tail [00, 00, FF, FF]
        if out.len() >= 4 && out[out.len() - 4..] == PMCE_TAIL {
            out.truncate(out.len() - 4);
        }

        self.total_in_bytes += plain.len() as u64;
        self.total_wire_bytes += out.len() as u64;
        self.messages_compressed += 1;
        out
    }

    /// Append RFC 7692 `0x00 0x00 0xff 0xff` and inflate using the persistent 32KB dictionary.
    pub fn decompress_message(&mut self, compressed: &[u8]) -> Result<Vec<u8>, u32> {
        if self.mode == ContextMode::NoTakeover {
            FullReset(DataFormat::Raw).reset(&mut self.decomp);
        }
        let mut wire = Vec::with_capacity(compressed.len() + 4);
        wire.extend_from_slice(compressed);
        wire.extend_from_slice(&PMCE_TAIL);

        let mut out = Vec::with_capacity(compressed.len().max(64) * 3);
        let mut chunk = [0u8; 2048];
        let mut consumed = 0usize;

        while consumed < wire.len() {
            let res = inflate(&mut self.decomp, &wire[consumed..], &mut chunk, MZFlush::Sync);
            consumed += res.bytes_consumed;
            out.extend_from_slice(&chunk[..res.bytes_written]);
            match res.status {
                Ok(MZStatus::Ok) => {
                    if res.bytes_consumed == 0 && res.bytes_written == 0 {
                        break;
                    }
                }
                Ok(MZStatus::StreamEnd) => break,
                Ok(MZStatus::NeedDict) | Err(_) => return Err(1),
            }
        }

        // Drain any remaining buffered dictionary output
        loop {
            let res = inflate(&mut self.decomp, &[], &mut chunk, MZFlush::Sync);
            if res.bytes_written == 0 {
                break;
            }
            out.extend_from_slice(&chunk[..res.bytes_written]);
        }

        self.messages_decompressed += 1;
        Ok(out)
    }
}
