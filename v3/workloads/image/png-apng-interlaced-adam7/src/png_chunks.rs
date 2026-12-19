use crc32fast::Hasher;

pub const PNG_SIG: [u8; 8] = [137, 80, 78, 71, 13, 10, 26, 10];

pub fn write_chunk(out: &mut Vec<u8>, tag: &[u8; 4], data: &[u8]) {
    out.extend_from_slice(&(data.len() as u32).to_be_bytes());
    out.extend_from_slice(tag);
    out.extend_from_slice(data);

    let mut h = Hasher::new();
    h.update(tag);
    h.update(data);
    let crc = h.finalize();
    out.extend_from_slice(&crc.to_be_bytes());
}

pub struct ParsedChunk<'a> {
    pub tag: [u8; 4],
    pub data: &'a [u8],
}

pub fn parse_chunks(png_bytes: &[u8]) -> Result<Vec<ParsedChunk<'_>>, &'static str> {
    if png_bytes.len() < 8 || png_bytes[0..8] != PNG_SIG {
        return Err("bad PNG signature");
    }
    let mut chunks = Vec::new();
    let mut pos = 8usize;

    while pos + 12 <= png_bytes.len() {
        let len = u32::from_be_bytes(png_bytes[pos..pos + 4].try_into().unwrap()) as usize;
        let tag: [u8; 4] = png_bytes[pos + 4..pos + 8].try_into().unwrap();
        let data_start = pos + 8;
        let data_end = data_start + len;
        if data_end + 4 > png_bytes.len() {
            return Err("truncated PNG chunk");
        }
        let data = &png_bytes[data_start..data_end];
        let expected_crc = u32::from_be_bytes(png_bytes[data_end..data_end + 4].try_into().unwrap());

        let mut h = Hasher::new();
        h.update(&tag);
        h.update(data);
        if h.finalize() != expected_crc {
            return Err("PNG CRC32 mismatch");
        }

        chunks.push(ParsedChunk { tag, data });
        pos = data_end + 4;
        if &tag == b"IEND" {
            break;
        }
    }

    Ok(chunks)
}
