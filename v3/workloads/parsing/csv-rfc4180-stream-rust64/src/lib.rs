#![no_std]

mod corpus;

use core::panic::PanicInfo;
use csv_core::{ReadFieldResult, ReadRecordResult, Reader, ReaderBuilder, Terminator};
use xxhash_rust::xxh3::xxh3_64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[derive(Copy, Clone, Default)]
struct FieldSpan {
    row: u16,
    col: u16,
    start: u32,
    len: u16,
}

const MAX_SPANS: usize = 512;
const MAX_OUT_BYTES: usize = 8192;

struct StreamDigest {
    hash: u64,
    records: u32,
    fields: u32,
    embedded_newlines: u32,
}

/// Stream `input` through `csv_core::Reader` using fixed `in_chunk` and `out_chunk`
/// buffer sizes, collecting unescaped fields and verifying row-offset spans.
fn parse_streaming_chunks(
    input: &[u8],
    in_chunk: usize,
    out_chunk: usize,
    delimiter: u8,
) -> Option<StreamDigest> {
    let mut rdr: Reader = ReaderBuilder::new()
        .delimiter(delimiter)
        .terminator(Terminator::CRLF)
        .quote(b'"')
        .double_quote(true)
        .build();

    let mut out_buf = [0u8; 64];
    let out_cap = out_chunk.min(out_buf.len()).max(1);
    let mut field_accum = [0u8; 256];
    let mut field_len = 0usize;

    let mut hash = 14695981039346656037u64;
    let mut records = 0u32;
    let mut fields = 0u32;
    let mut embedded_newlines = 0u32;
    let mut pos = 0usize;

    loop {
        let end = (pos + in_chunk).min(input.len());
        let chunk = &input[pos..end];
        let mut cpos = 0usize;

        loop {
            let slice = &chunk[cpos..];
            if slice.is_empty() && end < input.len() {
                break;
            }
            let (res, nread, nwrite) = rdr.read_field(slice, &mut out_buf[..out_cap]);
            cpos += nread;

            if nwrite > 0 {
                if field_len + nwrite > field_accum.len() {
                    return None;
                }
                field_accum[field_len..field_len + nwrite].copy_from_slice(&out_buf[..nwrite]);
                for &b in &out_buf[..nwrite] {
                    if b == b'\n' {
                        embedded_newlines += 1;
                    }
                }
                field_len += nwrite;
            }

            match res {
                ReadFieldResult::InputEmpty => {
                    break;
                }
                ReadFieldResult::OutputFull => {
                    continue;
                }
                ReadFieldResult::Field { record_end } => {
                    fields += 1;
                    let fh = xxh3_64(&field_accum[..field_len]);
                    hash ^= fh ^ ((fields as u64) << 32) ^ (field_len as u64);
                    hash = hash.wrapping_mul(1099511628211);
                    field_len = 0;
                    if record_end {
                        records += 1;
                        hash ^= (records as u64).wrapping_mul(0x9e37_79b9_7f4a_7c15);
                    }
                }
                ReadFieldResult::End => {
                    return Some(StreamDigest {
                        hash,
                        records,
                        fields,
                        embedded_newlines,
                    });
                }
            }
        }

        pos = end;
        if chunk.is_empty() && pos >= input.len() {
            // Final EOF drive already handled above unless InputEmpty was returned on last non-empty slice
            continue;
        }
    }
}

/// Uses `read_record` to materialize an incremental row-offset span table over `input`.
fn parse_record_spans(input: &[u8], spans: &mut [FieldSpan; MAX_SPANS], arena: &mut [u8; MAX_OUT_BYTES]) -> Option<(usize, u32, u64)> {
    let mut rdr = ReaderBuilder::new()
        .terminator(Terminator::CRLF)
        .double_quote(true)
        .build();

    let mut ends = [0usize; 16];
    let mut arena_pos = 0usize;
    let mut span_cnt = 0usize;
    let mut row_idx = 0u16;
    let mut in_pos = 0usize;
    let mut qty_total = 0u64;

    loop {
        let (res, nread, nwrite, nends) = rdr.read_record(
            &input[in_pos..],
            &mut arena[arena_pos..],
            &mut ends,
        );
        in_pos += nread;

        if nends > 0 {
            let mut prev = 0usize;
            for col in 0..nends {
                let end_off = ends[col];
                let flen = end_off - prev;
                if span_cnt >= MAX_SPANS {
                    return None;
                }
                spans[span_cnt] = FieldSpan {
                    row: row_idx,
                    col: col as u16,
                    start: (arena_pos + prev) as u32,
                    len: flen as u16,
                };
                span_cnt += 1;
                prev = end_off;
            }
            // Accumulate qty * price_cents on data rows (row_idx >= 1, 5 cols)
            if row_idx >= 1 && nends == 5 {
                let q = parse_ascii_u64(&arena[arena_pos + ends[2]..arena_pos + ends[3]]);
                let p = parse_ascii_u64(&arena[arena_pos + ends[3]..arena_pos + ends[4]]);
                qty_total = qty_total.wrapping_add(q.wrapping_mul(p));
            }
            row_idx += 1;
        }
        arena_pos += nwrite;

        match res {
            ReadRecordResult::InputEmpty | ReadRecordResult::End => break,
            ReadRecordResult::OutputFull | ReadRecordResult::OutputEndsFull => return None,
            ReadRecordResult::Record => continue,
        }
    }

    Some((span_cnt, row_idx as u32, qty_total))
}

fn parse_ascii_u64(s: &[u8]) -> u64 {
    let mut acc = 0u64;
    for &b in s {
        if b >= b'0' && b <= b'9' {
            acc = acc * 10 + (b - b'0') as u64;
        }
    }
    acc
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut acc = 0xcbf2_9ce4_8422_2325u64;

    // 1. Verify chunk-boundary invariance on INVOICE_CSV across 7 buffer sizes
    let ref_digest = match parse_streaming_chunks(corpus::INVOICE_CSV, corpus::INVOICE_CSV.len(), 64, b',') {
        Some(d) => d,
        None => return 0xDEAD0001,
    };
    // 1 header + 6 rows = 7 records, 42 fields, 8 embedded LFs inside quoted CRLF fields
    if ref_digest.records != 7 || ref_digest.fields != 42 || ref_digest.embedded_newlines != 8 {
        return 0xDEAD0002;
    }

    let chunk_sizes = [(1usize, 1usize), (3, 2), (7, 5), (13, 8), (19, 16), (64, 32)];
    for &(ic, oc) in &chunk_sizes {
        let d = match parse_streaming_chunks(corpus::INVOICE_CSV, ic, oc, b',') {
            Some(d) => d,
            None => return 0xDEAD0003,
        };
        if d.hash != ref_digest.hash
            || d.records != ref_digest.records
            || d.fields != ref_digest.fields
            || d.embedded_newlines != ref_digest.embedded_newlines
        {
            return 0xDEAD0004;
        }
    }
    acc ^= ref_digest.hash;

    // 2. Generate 48-row synthetic RFC 4180 stream & test chunk-boundary invariance + span table
    let mut stream_buf = [0u8; 4096];
    let stream_len = corpus::generate_csv_stream(&mut stream_buf);
    let stream = &stream_buf[..stream_len];

    let s_ref = match parse_streaming_chunks(stream, stream.len(), 64, b',') {
        Some(d) => d,
        None => return 0xDEAD0005,
    };
    if s_ref.records != 49 || s_ref.fields != 49 * 5 || s_ref.embedded_newlines != 16 {
        return 0xDEAD0006;
    }
    for &(ic, oc) in &[(5usize, 3usize), (17, 7), (53, 19)] {
        let d = match parse_streaming_chunks(stream, ic, oc, b',') {
            Some(d) => d,
            None => return 0xDEAD0007,
        };
        if d.hash != s_ref.hash {
            return 0xDEAD0008;
        }
    }

    let mut spans = [FieldSpan::default(); MAX_SPANS];
    let mut arena = [0u8; MAX_OUT_BYTES];
    let (span_cnt, row_cnt, qty_total) = match parse_record_spans(stream, &mut spans, &mut arena) {
        Some(v) => v,
        None => return 0xDEAD0009,
    };
    if span_cnt != 49 * 5 || row_cnt != 49 {
        return 0xDEAD000A;
    }

    acc ^= s_ref.hash ^ qty_total;
    for i in 0..span_cnt {
        let sp = spans[i];
        let slice = &arena[sp.start as usize..sp.start as usize + sp.len as usize];
        acc ^= xxh3_64(slice) ^ ((sp.row as u64) << 16) ^ (sp.col as u64);
        acc = acc.wrapping_mul(1099511628211);
    }

    acc
}
