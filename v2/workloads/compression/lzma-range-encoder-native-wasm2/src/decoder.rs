use crate::models::LzmaModels;
use crate::range::RangeDecoder;
use crate::state::{LzmaProps, State};

#[inline]
fn read_le32(data: &[u8], pos: usize) -> u32 {
    (data[pos] as u32)
        | ((data[pos + 1] as u32) << 8)
        | ((data[pos + 2] as u32) << 16)
        | ((data[pos + 3] as u32) << 24)
}

#[inline]
fn read_le64(data: &[u8], pos: usize) -> u64 {
    (read_le32(data, pos) as u64) | ((read_le32(data, pos + 4) as u64) << 32)
}

/// Decode a standard `.lzma` stream into `out`.
/// Returns `Some(decoded_len)` if header, distances, range state, and exact length validate.
pub fn decode_lzma(
    models: &mut LzmaModels,
    input: &[u8],
    out: &mut [u8],
) -> Option<usize> {
    if input.len() < 18 {
        return None;
    }

    let props = LzmaProps::from_byte(input[0])?;
    let dict_size = read_le32(input, 1) as usize;
    if dict_size < 4096 {
        return None;
    }
    let uncomp_size_u64 = read_le64(input, 5);
    if uncomp_size_u64 > out.len() as u64 {
        return None;
    }
    let uncomp_size = uncomp_size_u64 as usize;

    models.reset(props);
    let mut rc = RangeDecoder::new(input, 13)?;

    let mut state = State::new();
    let mut reps: [u32; 4] = [0, 0, 0, 0];
    let pos_mask = props.pos_mask();
    let mut pos = 0usize;

    while pos < uncomp_size {
        let pos_state = pos & pos_mask;
        let s = state.0;

        if rc.decode_bit(&mut models.is_match[s][pos_state]) == 0 {
            let prev_byte = if pos > 0 { out[pos - 1] } else { 0 };
            let match_byte = if !state.is_char() {
                let offset = (reps[0] as usize) + 1;
                if offset > pos {
                    return None;
                }
                out[pos - offset]
            } else {
                0
            };
            let b = models.decode_literal(&mut rc, props, pos, prev_byte, state.is_char(), match_byte);
            out[pos] = b;
            pos += 1;
            state.update_char();
        } else {
            let len: usize;
            if rc.decode_bit(&mut models.is_rep[s]) == 1 {
                if rc.decode_bit(&mut models.is_rep_g0[s]) == 0 {
                    if rc.decode_bit(&mut models.is_rep0_long[s][pos_state]) == 0 {
                        // Short rep (1 byte at rep[0])
                        let offset = (reps[0] as usize) + 1;
                        if offset > pos {
                            return None;
                        }
                        out[pos] = out[pos - offset];
                        pos += 1;
                        state.update_short_rep();
                        continue;
                    }
                } else {
                    let dist = if rc.decode_bit(&mut models.is_rep_g1[s]) == 0 {
                        reps[1]
                    } else if rc.decode_bit(&mut models.is_rep_g2[s]) == 0 {
                        let d = reps[2];
                        reps[2] = reps[1];
                        d
                    } else {
                        let d = reps[3];
                        reps[3] = reps[2];
                        reps[2] = reps[1];
                        d
                    };
                    reps[1] = reps[0];
                    reps[0] = dist;
                }
                len = models.rep_len.decode(&mut rc, pos_state);
                state.update_rep();
            } else {
                reps[3] = reps[2];
                reps[2] = reps[1];
                reps[1] = reps[0];
                len = models.match_len.decode(&mut rc, pos_state);
                state.update_match();
                let dist = models.decode_distance(&mut rc, len);
                if dist == u32::MAX {
                    // End-of-stream marker
                    break;
                }
                reps[0] = dist;
            }

            let offset = (reps[0] as usize) + 1;
            if offset > pos || offset > dict_size || pos + len > uncomp_size {
                return None;
            }
            // Byte-by-byte copy handles overlapping matches (offset < len)
            let mut k = 0usize;
            while k < len {
                out[pos + k] = out[pos + k - offset];
                k += 1;
            }
            pos += len;
        }
    }

    if pos != uncomp_size || !rc.is_finished_ok() {
        return None;
    }
    Some(pos)
}
