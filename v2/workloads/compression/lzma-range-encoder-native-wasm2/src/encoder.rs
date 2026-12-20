use crate::matchfinder::{HashChainMatchFinder, Match, MAX_MATCH_CANDIDATES, NICE_LEN};
use crate::models::LzmaModels;
use crate::range::{get_bit_price0, get_bit_price1, RangeEncoder};
use crate::state::{LzmaProps, State, DICT_SIZE, MATCH_MAX_LEN, MATCH_MIN_LEN};

#[derive(Clone, Copy)]
enum Decision {
    Literal,
    ShortRep,
    LongRep { idx: usize, len: usize },
    NormalMatch { len: usize, dist: u32 },
}

#[inline]
fn write_le32(out: &mut [u8], pos: usize, v: u32) {
    out[pos] = (v & 0xFF) as u8;
    out[pos + 1] = ((v >> 8) & 0xFF) as u8;
    out[pos + 2] = ((v >> 16) & 0xFF) as u8;
    out[pos + 3] = ((v >> 24) & 0xFF) as u8;
}

#[inline]
fn write_le64(out: &mut [u8], pos: usize, v: u64) {
    write_le32(out, pos, v as u32);
    write_le32(out, pos + 4, (v >> 32) as u32);
}

#[inline]
fn measure_match(input: &[u8], pos: usize, dist: u32, max_len: usize) -> usize {
    let offset = (dist as usize) + 1;
    if offset > pos {
        return 0;
    }
    let src = pos - offset;
    let mut l = 0usize;
    while l < max_len && input[src + l] == input[pos + l] {
        l += 1;
    }
    l
}

fn price_rep_prefix(models: &LzmaModels, state: usize, rep_idx: usize) -> u32 {
    if rep_idx == 0 {
        get_bit_price0(models.is_rep_g0[state])
    } else {
        let p = get_bit_price1(models.is_rep_g0[state]);
        if rep_idx == 1 {
            p + get_bit_price0(models.is_rep_g1[state])
        } else {
            let p2 = p + get_bit_price1(models.is_rep_g1[state]);
            if rep_idx == 2 {
                p2 + get_bit_price0(models.is_rep_g2[state])
            } else {
                p2 + get_bit_price1(models.is_rep_g2[state])
            }
        }
    }
}

/// Choose the lowest-cost symbol at `pos` using LZMA 11-bit probability prices.
/// Returns `(decision, score_gain_per_symbol)` where lower `price - len * 512` is better.
fn evaluate_position(
    models: &LzmaModels,
    props: LzmaProps,
    state: State,
    reps: &[u32; 4],
    input: &[u8],
    pos: usize,
    matches: &[Match; MAX_MATCH_CANDIDATES],
    match_count: usize,
) -> (Decision, i32) {
    let pos_state = pos & props.pos_mask();
    let s = state.0;
    let prev_byte = if pos > 0 { input[pos - 1] } else { 0 };
    let cur_byte = input[pos];
    let match_byte = if pos > (reps[0] as usize) {
        input[pos - (reps[0] as usize) - 1]
    } else {
        0
    };

    let rem = input.len() - pos;
    let max_len = if rem < MATCH_MAX_LEN { rem } else { MATCH_MAX_LEN };

    // Baseline cost: 1-byte literal (512 price units = 8 raw bits)
    let lit_price = get_bit_price0(models.is_match[s][pos_state])
        + models.price_literal(props, pos, prev_byte, cur_byte, state.is_char(), match_byte);
    let mut best_dec = Decision::Literal;
    let mut best_score = (lit_price as i32) - 512;

    let match_base = get_bit_price1(models.is_match[s][pos_state]);
    let rep_base = match_base + get_bit_price1(models.is_rep[s]);
    let norm_base = match_base + get_bit_price0(models.is_rep[s]);

    // Check 4-slot repeat distances (short-rep + long-rep)
    let mut r = 0usize;
    while r < 4 {
        let rlen = measure_match(input, pos, reps[r], max_len);
        if r == 0 && rlen >= 1 {
            let short_price = rep_base
                + get_bit_price0(models.is_rep_g0[s])
                + get_bit_price0(models.is_rep0_long[s][pos_state]);
            let score = (short_price as i32) - 512;
            if score < best_score {
                best_score = score;
                best_dec = Decision::ShortRep;
            }
        }
        if rlen >= MATCH_MIN_LEN {
            let prefix = rep_base
                + price_rep_prefix(models, s, r)
                + if r == 0 {
                    get_bit_price1(models.is_rep0_long[s][pos_state])
                } else {
                    0
                };
            let long_price = prefix + models.rep_len.price(rlen, pos_state);
            let score = (long_price as i32) - ((rlen as i32) * 512);
            if score < best_score {
                best_score = score;
                best_dec = Decision::LongRep { idx: r, len: rlen };
            }
        }
        r += 1;
    }

    // Check normal match candidates from HC4 matchfinder
    let mut i = 0usize;
    while i < match_count {
        let m = matches[i];
        if m.len >= MATCH_MIN_LEN {
            // Avoid emitting 2-byte matches at huge distances unless genuinely profitable
            if m.len > 2 || m.dist < 128 {
                let price = norm_base
                    + models.match_len.price(m.len, pos_state)
                    + models.price_distance(m.len, m.dist);
                let score = (price as i32) - ((m.len as i32) * 512);
                if score < best_score {
                    best_score = score;
                    best_dec = Decision::NormalMatch {
                        len: m.len,
                        dist: m.dist,
                    };
                }
            }
        }
        i += 1;
    }

    (best_dec, best_score)
}

/// Encode `input` into a standard `.lzma` stream inside `out`.
/// Returns `Some(encoded_len)` on success.
pub fn encode_lzma(
    models: &mut LzmaModels,
    mf: &mut HashChainMatchFinder,
    props: LzmaProps,
    input: &[u8],
    out: &mut [u8],
) -> Option<usize> {
    if out.len() < 18 {
        return None;
    }

    // Standard 13-byte .lzma header
    out[0] = props.to_byte();
    write_le32(out, 1, DICT_SIZE as u32);
    write_le64(out, 5, input.len() as u64);

    models.reset(props);
    mf.reset();

    let mut rc = RangeEncoder::new(out, 13);
    let mut state = State::new();
    let mut reps: [u32; 4] = [0, 0, 0, 0];
    let pos_mask = props.pos_mask();

    let mut cur_matches = [Match::empty(); MAX_MATCH_CANDIDATES];
    let mut next_matches = [Match::empty(); MAX_MATCH_CANDIDATES];
    let mut has_cached = false;
    let mut cached_count = 0usize;

    let mut pos = 0usize;
    while pos < input.len() {
        let match_count = if has_cached {
            has_cached = false;
            cur_matches = next_matches;
            cached_count
        } else {
            mf.find_matches(input, pos, &mut cur_matches)
        };

        let (mut decision, cur_score) = evaluate_position(
            models,
            props,
            state,
            &reps,
            input,
            pos,
            &cur_matches,
            match_count,
        );

        // 1-step lazy match lookahead when current match is below NICE_LEN
        let cur_len = match decision {
            Decision::Literal | Decision::ShortRep => 1,
            Decision::LongRep { len, .. } | Decision::NormalMatch { len, .. } => len,
        };

        if cur_len >= 2 && cur_len < NICE_LEN && pos + 1 < input.len() {
            cached_count = mf.find_matches(input, pos + 1, &mut next_matches);
            has_cached = true;

            let mut next_state = state;
            next_state.update_char();
            let (next_dec, next_score) = evaluate_position(
                models,
                props,
                next_state,
                &reps,
                input,
                pos + 1,
                &next_matches,
                cached_count,
            );

            let next_len = match next_dec {
                Decision::Literal | Decision::ShortRep => 1,
                Decision::LongRep { len, .. } | Decision::NormalMatch { len, .. } => len,
            };

            // Emit a literal (or short-rep) now if pos+1 yields a noticeably better match
            if next_len > cur_len && next_score + 160 < cur_score {
                let can_short_rep = pos > (reps[0] as usize)
                    && input[pos] == input[pos - (reps[0] as usize) - 1];
                decision = if can_short_rep {
                    Decision::ShortRep
                } else {
                    Decision::Literal
                };
            }
        }

        let pos_state = pos & pos_mask;
        let s = state.0;

        match decision {
            Decision::Literal => {
                rc.encode_bit(&mut models.is_match[s][pos_state], 0);
                let prev_byte = if pos > 0 { input[pos - 1] } else { 0 };
                let match_byte = if pos > (reps[0] as usize) {
                    input[pos - (reps[0] as usize) - 1]
                } else {
                    0
                };
                models.encode_literal(
                    &mut rc,
                    props,
                    pos,
                    prev_byte,
                    input[pos],
                    state.is_char(),
                    match_byte,
                );
                state.update_char();
                pos += 1;
            }
            Decision::ShortRep => {
                rc.encode_bit(&mut models.is_match[s][pos_state], 1);
                rc.encode_bit(&mut models.is_rep[s], 1);
                rc.encode_bit(&mut models.is_rep_g0[s], 0);
                rc.encode_bit(&mut models.is_rep0_long[s][pos_state], 0);
                state.update_short_rep();
                pos += 1;
            }
            Decision::LongRep { idx, len } => {
                rc.encode_bit(&mut models.is_match[s][pos_state], 1);
                rc.encode_bit(&mut models.is_rep[s], 1);
                if idx == 0 {
                    rc.encode_bit(&mut models.is_rep_g0[s], 0);
                    rc.encode_bit(&mut models.is_rep0_long[s][pos_state], 1);
                } else {
                    rc.encode_bit(&mut models.is_rep_g0[s], 1);
                    if idx == 1 {
                        rc.encode_bit(&mut models.is_rep_g1[s], 0);
                        let d = reps[1];
                        reps[1] = reps[0];
                        reps[0] = d;
                    } else {
                        rc.encode_bit(&mut models.is_rep_g1[s], 1);
                        if idx == 2 {
                            rc.encode_bit(&mut models.is_rep_g2[s], 0);
                            let d = reps[2];
                            reps[2] = reps[1];
                            reps[1] = reps[0];
                            reps[0] = d;
                        } else {
                            rc.encode_bit(&mut models.is_rep_g2[s], 1);
                            let d = reps[3];
                            reps[3] = reps[2];
                            reps[2] = reps[1];
                            reps[1] = reps[0];
                            reps[0] = d;
                        }
                    }
                }
                models.rep_len.encode(&mut rc, len, pos_state);
                state.update_rep();

                let skip_start = if has_cached {
                    has_cached = false;
                    2
                } else {
                    1
                };
                let mut k = skip_start;
                while k < len {
                    mf.skip(input, pos + k);
                    k += 1;
                }
                pos += len;
            }
            Decision::NormalMatch { len, dist } => {
                rc.encode_bit(&mut models.is_match[s][pos_state], 1);
                rc.encode_bit(&mut models.is_rep[s], 0);
                models.match_len.encode(&mut rc, len, pos_state);
                models.encode_distance(&mut rc, len, dist);

                reps[3] = reps[2];
                reps[2] = reps[1];
                reps[1] = reps[0];
                reps[0] = dist;
                state.update_match();

                let skip_start = if has_cached {
                    has_cached = false;
                    2
                } else {
                    1
                };
                let mut k = skip_start;
                while k < len {
                    mf.skip(input, pos + k);
                    k += 1;
                }
                pos += len;
            }
        }
    }

    rc.flush();
    if rc.has_overflow() {
        return None;
    }
    Some(rc.written())
}
