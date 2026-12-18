/// Deterministic RFC 4180 CSV test corpora covering doubled quotes,
/// embedded CRLF/LF newlines, empty trailing fields, and multi-row records.

pub const INVOICE_CSV: &[u8] = b"\
id,customer,address,notes,amount_cents,status\r\n\
1001,\"Acme, Inc.\",\"100 Main St\r\nSuite 400\r\nSan Jose, CA\",\"Priority \"\"Gold\"\" tier\",125050,PAID\r\n\
1002,\"O'Reilly \"\"Media\"\"\",\"42 Elm Rd\r\nApt 2B\",\"\",48900,PENDING\r\n\
1003,Simple Corp,77 Oak Ave,No quotes here,9900,PAID\r\n\
1004,\"Trailing, Comma,\",,,0,VOID\r\n\
1005,\"Multi\r\nLine\r\nCustomer\",\"Box 12\r\n\r\nPO 99\",\"Quote \"\"\"\" double-empty\",310025,PAID\r\n\
1006,\"Ends with quote\"\"\",99 Pine,\"Line1\r\nLine2\",7500,REFUND\r\n";

/// Generate a synthetic RFC 4180 CSV payload into `buf` (up to `buf.len()`),
/// returning the exact number of bytes written.
pub fn generate_csv_stream(buf: &mut [u8]) -> usize {
    let mut pos = 0usize;
    let header = b"seq,region,payload,qty,price_cents\r\n";
    let n = header.len();
    buf[pos..pos + n].copy_from_slice(header);
    pos += n;

    let regions: [&[u8]; 4] = [b"us-west", b"eu-central", b"ap-south", b"sa-east"];
    let mut state: u64 = 0x4180_2026_CAFE_BABEu64;

    for row in 0u32..48 {
        state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        let reg = regions[((state >> 16) as usize) & 3];
        let qty = ((state >> 24) % 97) as u32 + 1;
        let price = ((state >> 32) % 50000) as u32 + 100;

        pos += write_u32(&mut buf[pos..], row + 1);
        buf[pos] = b',';
        pos += 1;
        buf[pos..pos + reg.len()].copy_from_slice(reg);
        pos += reg.len();
        buf[pos] = b',';
        pos += 1;

        // Quoted payload with commas, doubled quotes, and embedded CRLF on every 3rd row
        buf[pos] = b'"';
        pos += 1;
        let tag = b"item-";
        buf[pos..pos + tag.len()].copy_from_slice(tag);
        pos += tag.len();
        pos += write_u32(&mut buf[pos..], row);
        if row % 3 == 0 {
            let extra = b", \"\"quoted\"\"\r\nline2";
            buf[pos..pos + extra.len()].copy_from_slice(extra);
            pos += extra.len();
        } else if row % 2 == 0 {
            let extra = b", plain";
            buf[pos..pos + extra.len()].copy_from_slice(extra);
            pos += extra.len();
        }
        buf[pos] = b'"';
        pos += 1;
        buf[pos] = b',';
        pos += 1;

        pos += write_u32(&mut buf[pos..], qty);
        buf[pos] = b',';
        pos += 1;
        pos += write_u32(&mut buf[pos..], price);
        buf[pos] = b'\r';
        buf[pos + 1] = b'\n';
        pos += 2;
    }
    pos
}

fn write_u32(out: &mut [u8], mut v: u32) -> usize {
    if v == 0 {
        out[0] = b'0';
        return 1;
    }
    let mut tmp = [0u8; 10];
    let mut i = 0usize;
    while v > 0 {
        tmp[i] = b'0' + (v % 10) as u8;
        v /= 10;
        i += 1;
    }
    for k in 0..i {
        out[k] = tmp[i - 1 - k];
    }
    i
}
