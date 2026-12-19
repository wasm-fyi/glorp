use byteorder::{BigEndian, ByteOrder};
use crate::itch::write_ts48;
use crate::order_map::MAX_SYMBOLS;

pub const FEED_BUF_SIZE: usize = 128 * 1024;

pub static TICKERS: [[u8; 8]; MAX_SYMBOLS] = [
    *b"AAPL    ",
    *b"NVDA    ",
    *b"MSFT    ",
    *b"AMZN    ",
    *b"META    ",
    *b"GOOG    ",
    *b"TSLA    ",
    *b"AVGO    ",
    *b"COST    ",
    *b"NFLX    ",
    *b"AMD     ",
    *b"ADBE    ",
    *b"INTC    ",
    *b"QCOM    ",
    *b"CSCO    ",
    *b"PEP     ",
];

#[derive(Copy, Clone)]
struct ActiveOrderGen {
    order_ref: u64,
    locate: u16,
    shares: u32,
    price: u32,
}

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

#[inline]
fn put_bytes8(dst: &mut [u8], src: &[u8; 8]) {
    let mut i = 0;
    while i < 8 {
        dst[i] = src[i];
        i += 1;
    }
}

fn push_framed(buf: &mut [u8], pos: &mut usize, payload_len: usize, f: impl FnOnce(&mut [u8])) -> bool {
    if *pos + 2 + payload_len > buf.len() {
        return false;
    }
    BigEndian::write_u16(&mut buf[*pos..*pos + 2], payload_len as u16);
    f(&mut buf[*pos + 2..*pos + 2 + payload_len]);
    *pos += 2 + payload_len;
    true
}

/// Synthesizes a realistic MoldUDP64 length-framed NASDAQ ITCH 5.0 binary packet stream
/// containing System Events, Stock Directory, Trading Actions, Add/Execute/Cancel/Delete/Replace
/// order lifecycles, Non-Cross Trades, Cross Trades, and NOII messages.
pub fn generate_itch_stream(buf: &mut [u8]) -> usize {
    let mut pos: usize = 0;
    let mut rng: u64 = 0x5050495443483530;
    let mut ts_ns: u64 = 34_200_000_000_000; // 09:30:00.000000000 market open
    let mut next_order_ref: u64 = 100_000_001;
    let mut next_match_num: u64 = 500_000_001;

    let mut live: [ActiveOrderGen; 512] = [const {
        ActiveOrderGen {
            order_ref: 0,
            locate: 0,
            shares: 0,
            price: 0,
        }
    }; 512];
    let mut live_len: usize = 0;

    // 1. System Event: Start of Messages ('O'), Start of System ('S'), Start of Market ('Q')
    let sys_codes = [b'O', b'S', b'Q'];
    let mut si = 0;
    while si < sys_codes.len() {
        let code = sys_codes[si];
        ts_ns += 125_000;
        push_framed(buf, &mut pos, 12, |m| {
            m[0] = b'S';
            BigEndian::write_u16(&mut m[1..3], 0);
            BigEndian::write_u16(&mut m[3..5], 1);
            write_ts48(&mut m[5..11], ts_ns);
            m[11] = code;
        });
        si += 1;
    }

    // 2. Stock Directory ('R') + Trading Action ('H') for all 16 symbols
    let mut sym = 0;
    while sym < MAX_SYMBOLS {
        let ticker = &TICKERS[sym];
        ts_ns += 50_000;
        push_framed(buf, &mut pos, 39, |m| {
            let mut k = 0;
            while k < 39 {
                m[k] = 0;
                k += 1;
            }
            m[0] = b'R';
            BigEndian::write_u16(&mut m[1..3], (sym + 1) as u16);
            BigEndian::write_u16(&mut m[3..5], 1);
            write_ts48(&mut m[5..11], ts_ns);
            put_bytes8(&mut m[11..19], ticker);
            m[19] = b'Q'; // NASDAQ Global Select
            m[20] = b'N';
            BigEndian::write_u32(&mut m[21..25], 100);
        });
        ts_ns += 10_000;
        push_framed(buf, &mut pos, 25, |m| {
            let mut k = 0;
            while k < 25 {
                m[k] = 0;
                k += 1;
            }
            m[0] = b'H';
            BigEndian::write_u16(&mut m[1..3], (sym + 1) as u16);
            BigEndian::write_u16(&mut m[3..5], 2);
            write_ts48(&mut m[5..11], ts_ns);
            put_bytes8(&mut m[11..19], ticker);
            m[19] = b'T';
        });
        sym += 1;
    }

    // 3. 2,500 market-feed events
    let mut ev = 0;
    while ev < 2500 {
        let r = splitmix64(&mut rng);
        ts_ns += 1_500 + (r & 0x3fff);
        let op = (r >> 16) % 100;

        if live_len < 64 || op < 42 {
            // Add Order ('A' or 'F')
            let loc = ((r >> 24) as usize) % MAX_SYMBOLS;
            let locate = (loc + 1) as u16;
            let side = if ((r >> 32) & 1) == 0 { b'B' } else { b'S' };
            let shares = (1 + (((r >> 33) as u32) % 25)) * 100;
            let base_px = 1_200_000u32 + (loc as u32) * 185_000;
            let price = base_px + ((((r >> 40) as u32) % 120) * 100);
            let oref = next_order_ref;
            next_order_ref += 1;
            let with_mpid = ((r >> 48) & 3) == 0;
            let plen = if with_mpid { 40 } else { 36 };
            let ticker = &TICKERS[loc];

            if !push_framed(buf, &mut pos, plen, |m| {
                m[0] = if with_mpid { b'F' } else { b'A' };
                BigEndian::write_u16(&mut m[1..3], locate);
                BigEndian::write_u16(&mut m[3..5], 0);
                write_ts48(&mut m[5..11], ts_ns);
                BigEndian::write_u64(&mut m[11..19], oref);
                m[19] = side;
                BigEndian::write_u32(&mut m[20..24], shares);
                put_bytes8(&mut m[24..32], ticker);
                BigEndian::write_u32(&mut m[32..36], price);
                if with_mpid {
                    m[36] = b'G'; m[37] = b'S'; m[38] = b'C'; m[39] = b'O';
                }
            }) {
                break;
            }

            if live_len < live.len() {
                live[live_len] = ActiveOrderGen {
                    order_ref: oref,
                    locate,
                    shares,
                    price,
                };
                live_len += 1;
            }
        } else if op < 65 && live_len > 0 {
            // Order Executed ('E') or Executed With Price ('C')
            let idx = ((r >> 24) as usize) % live_len;
            let ord = &mut live[idx];
            let exec_qty = if ord.shares > 100 { 100 } else { ord.shares };
            let mnum = next_match_num;
            next_match_num += 1;
            let with_px = ((r >> 32) & 3) == 0;
            let plen = if with_px { 36 } else { 31 };
            let oref = ord.order_ref;
            let loc = ord.locate;
            let px = ord.price + 50;

            if !push_framed(buf, &mut pos, plen, |m| {
                m[0] = if with_px { b'C' } else { b'E' };
                BigEndian::write_u16(&mut m[1..3], loc);
                BigEndian::write_u16(&mut m[3..5], 0);
                write_ts48(&mut m[5..11], ts_ns);
                BigEndian::write_u64(&mut m[11..19], oref);
                BigEndian::write_u32(&mut m[19..23], exec_qty);
                BigEndian::write_u64(&mut m[23..31], mnum);
                if with_px {
                    m[31] = b'Y';
                    BigEndian::write_u32(&mut m[32..36], px);
                }
            }) {
                break;
            }

            ord.shares -= exec_qty;
            if ord.shares == 0 {
                live[idx] = live[live_len - 1];
                live_len -= 1;
            }
        } else if op < 78 && live_len > 0 {
            // Order Replace ('U')
            let idx = ((r >> 24) as usize) % live_len;
            let orig = live[idx];
            let new_ref = next_order_ref;
            next_order_ref += 1;
            let new_shares = orig.shares + 100;
            let new_px = orig.price + 100;

            if !push_framed(buf, &mut pos, 35, |m| {
                m[0] = b'U';
                BigEndian::write_u16(&mut m[1..3], orig.locate);
                BigEndian::write_u16(&mut m[3..5], 0);
                write_ts48(&mut m[5..11], ts_ns);
                BigEndian::write_u64(&mut m[11..19], orig.order_ref);
                BigEndian::write_u64(&mut m[19..27], new_ref);
                BigEndian::write_u32(&mut m[27..31], new_shares);
                BigEndian::write_u32(&mut m[31..35], new_px);
            }) {
                break;
            }

            live[idx].order_ref = new_ref;
            live[idx].shares = new_shares;
            live[idx].price = new_px;
        } else if op < 90 && live_len > 0 {
            // Order Cancel ('X') or Order Delete ('D')
            let idx = ((r >> 24) as usize) % live_len;
            let ord = &mut live[idx];
            let is_del = ord.shares <= 100 || ((r >> 35) & 1) == 0;
            let oref = ord.order_ref;
            let loc = ord.locate;

            if is_del {
                if !push_framed(buf, &mut pos, 19, |m| {
                    m[0] = b'D';
                    BigEndian::write_u16(&mut m[1..3], loc);
                    BigEndian::write_u16(&mut m[3..5], 0);
                    write_ts48(&mut m[5..11], ts_ns);
                    BigEndian::write_u64(&mut m[11..19], oref);
                }) {
                    break;
                }
                live[idx] = live[live_len - 1];
                live_len -= 1;
            } else {
                let cxl = 100u32;
                if !push_framed(buf, &mut pos, 23, |m| {
                    m[0] = b'X';
                    BigEndian::write_u16(&mut m[1..3], loc);
                    BigEndian::write_u16(&mut m[3..5], 0);
                    write_ts48(&mut m[5..11], ts_ns);
                    BigEndian::write_u64(&mut m[11..19], oref);
                    BigEndian::write_u32(&mut m[19..23], cxl);
                }) {
                    break;
                }
                ord.shares -= cxl;
            }
        } else if op < 96 {
            // Non-Cross Trade ('P')
            let loc = ((r >> 24) as usize) % MAX_SYMBOLS;
            let locate = (loc + 1) as u16;
            let ticker = &TICKERS[loc];
            let mnum = next_match_num;
            next_match_num += 1;
            let price = 1_200_000u32 + (loc as u32) * 185_000;
            if !push_framed(buf, &mut pos, 44, |m| {
                m[0] = b'P';
                BigEndian::write_u16(&mut m[1..3], locate);
                BigEndian::write_u16(&mut m[3..5], 0);
                write_ts48(&mut m[5..11], ts_ns);
                BigEndian::write_u64(&mut m[11..19], 0);
                m[19] = b'B';
                BigEndian::write_u32(&mut m[20..24], 200);
                put_bytes8(&mut m[24..32], ticker);
                BigEndian::write_u32(&mut m[32..36], price);
                BigEndian::write_u64(&mut m[36..44], mnum);
            }) {
                break;
            }
        } else if op < 98 {
            // Cross Trade ('Q')
            let loc = ((r >> 24) as usize) % MAX_SYMBOLS;
            let locate = (loc + 1) as u16;
            let ticker = &TICKERS[loc];
            let mnum = next_match_num;
            next_match_num += 1;
            if !push_framed(buf, &mut pos, 40, |m| {
                m[0] = b'Q';
                BigEndian::write_u16(&mut m[1..3], locate);
                BigEndian::write_u16(&mut m[3..5], 0);
                write_ts48(&mut m[5..11], ts_ns);
                BigEndian::write_u64(&mut m[11..19], 15_000);
                put_bytes8(&mut m[19..27], ticker);
                BigEndian::write_u32(&mut m[27..31], 1_500_000);
                BigEndian::write_u64(&mut m[31..39], mnum);
                m[39] = b'O';
            }) {
                break;
            }
        } else {
            // NOII ('I')
            let loc = ((r >> 24) as usize) % MAX_SYMBOLS;
            let locate = (loc + 1) as u16;
            let ticker = &TICKERS[loc];
            if !push_framed(buf, &mut pos, 50, |m| {
                m[0] = b'I';
                BigEndian::write_u16(&mut m[1..3], locate);
                BigEndian::write_u16(&mut m[3..5], 0);
                write_ts48(&mut m[5..11], ts_ns);
                BigEndian::write_u64(&mut m[11..19], 8_500);
                BigEndian::write_u64(&mut m[19..27], 1_200);
                m[27] = b'B';
                put_bytes8(&mut m[28..36], ticker);
                BigEndian::write_u32(&mut m[36..40], 1_500_500);
                BigEndian::write_u32(&mut m[40..44], 1_500_200);
                BigEndian::write_u32(&mut m[44..48], 1_500_000);
                m[48] = b'O';
                m[49] = b' ';
            }) {
                break;
            }
        }

        ev += 1;
    }

    // End of Market Hours ('M'), End of System ('E'), End of Messages ('C')
    let end_codes = [b'M', b'E', b'C'];
    let mut ei = 0;
    while ei < end_codes.len() {
        ts_ns += 100_000;
        push_framed(buf, &mut pos, 12, |m| {
            m[0] = b'S';
            BigEndian::write_u16(&mut m[1..3], 0);
            BigEndian::write_u16(&mut m[3..5], 1);
            write_ts48(&mut m[5..11], ts_ns);
            m[11] = end_codes[ei];
        });
        ei += 1;
    }

    pos
}
