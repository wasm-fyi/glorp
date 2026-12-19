mod rope;

use rope::BPlusRope;
use xxhash_rust::xxh3::xxh3_64_with_seed;

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

#[inline]
fn fnv1a64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

fn build_utf8_document() -> String {
    let patterns = [
        "fn seek_utf8(rope: &BPlusRope, ch: usize) -> usize { // café λ-calc\n",
        "    let mut acc = 0usize; // 索引ノード: 日本語テスト 🦀\n",
        "    if ch > rope.char_len() { return rope.byte_len(); }\n",
        "    // Multi-byte UTF-8: αβγδ • éàüö • 中文字符 • 🚀✨\n",
        "    for idx in 0..16 { acc = acc.wrapping_add(idx * 31); }\n",
        "    rope.char_to_byte(ch) ^ acc\n}\n\n",
    ];
    let mut doc = String::with_capacity(20480);
    for i in 0..320 {
        doc.push_str(patterns[i % patterns.len()]);
    }
    doc
}

#[inline]
fn snap_char_boundary(s: &str, mut byte_idx: usize) -> usize {
    byte_idx = byte_idx.min(s.len());
    while byte_idx > 0 && !s.is_char_boundary(byte_idx) {
        byte_idx -= 1;
    }
    byte_idx
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut ref_doc = build_utf8_document();
    let mut rope = BPlusRope::from_str(&ref_doc);

    let mut rng = 0x517cc1b727220a95u64;
    let mut digest = 14695981039346656037u64;
    let mut scratch = Vec::with_capacity(32768);

    let initial_nodes = match rope.verify_invariants() {
        Ok(n) => n,
        Err(e) => return 0xDEAD0000 | (e as u64),
    };
    digest = fnv1a64(digest, initial_nodes as u64);

    let inserts = [
        "// inserted UTF-8: Δx = α·β + café 🦀\n",
        "let λ_node = BPlusNode::split(中, 文);\n",
        "/* patch */ ",
        "\n\n// --- rope boundary ---\n",
        " -> Option<(usize, usize)>",
    ];

    for step in 0..160u32 {
        let r = splitmix64(&mut rng);
        if (r % 10) < 6 || ref_doc.len() < 512 {
            let raw_pos = (r >> 8) as usize % (ref_doc.len() + 1);
            let pos = snap_char_boundary(&ref_doc, raw_pos);
            let ins = inserts[((r >> 24) as usize) % inserts.len()];
            rope.insert_str(pos, ins);
            ref_doc.insert_str(pos, ins);
        } else {
            let raw_start = (r >> 8) as usize % ref_doc.len();
            let start = snap_char_boundary(&ref_doc, raw_start);
            let span = 1 + ((r >> 20) as usize % 320);
            let end = snap_char_boundary(&ref_doc, (start + span).min(ref_doc.len()));
            if start < end {
                rope.delete_range(start, end);
                ref_doc.drain(start..end);
            }
        }

        if step % 16 == 15 || step == 159 {
            let ncnt = match rope.verify_invariants() {
                Ok(n) => n,
                Err(e) => return 0xDEAD1000 | ((step as u64) << 8) | (e as u64),
            };
            if rope.byte_len() != ref_doc.len() {
                return 0xDEAD2000 | (step as u64);
            }
            let ref_chars = ref_doc.chars().count();
            if rope.char_len() != ref_chars {
                return 0xDEAD3000 | (step as u64);
            }
            let ref_lines = ref_doc.bytes().filter(|&b| b == b'\n').count() + 1;
            if rope.line_count() != ref_lines {
                return 0xDEAD4000 | (step as u64);
            }

            rope.read_byte_slice(0, rope.byte_len(), &mut scratch);
            if scratch.as_slice() != ref_doc.as_bytes() {
                return 0xDEAD5000 | (step as u64);
            }
            digest = fnv1a64(digest, xxh3_64_with_seed(&scratch, step as u64));
            digest = fnv1a64(digest, ncnt as u64);

            // Verify byte <-> char <-> line/col seek queries
            for _ in 0..8 {
                let c_idx = (splitmix64(&mut rng) as usize) % (ref_chars + 1);
                let b_idx = rope.char_to_byte(c_idx);
                let back_c = rope.byte_to_char(b_idx);
                if back_c != c_idx {
                    return 0xDEAD6000 | (step as u64);
                }
                let (ln, ccol) = rope.byte_to_line_char_col(b_idx);
                let ln_start_b = rope.line_to_byte(ln);
                let ln_start_c = rope.byte_to_char(ln_start_b);
                if ln_start_c + ccol != c_idx {
                    return 0xDEAD7000 | (step as u64);
                }
                digest = fnv1a64(digest, ((ln as u64) << 32) | (ccol as u64));
            }
        }
    }

    // Exercise range slicing across multi-leaf boundaries
    for k in 0..16usize {
        let len = rope.byte_len();
        if len < 64 {
            break;
        }
        let s = snap_char_boundary(&ref_doc, (k * 791) % (len - 64));
        let e = snap_char_boundary(&ref_doc, (s + 300).min(len));
        rope.read_byte_slice(s, e, &mut scratch);
        if scratch.as_slice() != &ref_doc.as_bytes()[s..e] {
            return 0xDEAD8000 | (k as u64);
        }
        digest = fnv1a64(digest, xxh3_64_with_seed(&scratch, 0x999 + k as u64));
    }

    digest
}
