module dma_prp;

import nvme_types;

alias Vec4u = uint[<4>];

fn void mem_zero(char* dst, uint len) {
    uint i = 0;
    Vec4u z = { 0, 0, 0, 0 };
    while (i + 16 <= len) {
        Vec4u* p = (Vec4u*)(dst + i);
        *p = z;
        i += 16;
    }
    while (i < len) {
        dst[i] = 0;
        i++;
    }
}

fn void simd_copy(char* dst, char* src, uint len) {
    uint i = 0;
    while (i + 16 <= len) {
        Vec4u* d = (Vec4u*)(dst + i);
        Vec4u* s = (Vec4u*)(src + i);
        *d = *s;
        i += 16;
    }
    while (i < len) {
        dst[i] = src[i];
        i++;
    }
}

fn bool simd_compare(char* a, char* b, uint len) {
    uint i = 0;
    while (i + 16 <= len) {
        Vec4u va = *(Vec4u*)(a + i);
        Vec4u vb = *(Vec4u*)(b + i);
        Vec4u diff = va ^ vb;
        if (diff[0] != 0 || diff[1] != 0 || diff[2] != 0 || diff[3] != 0) {
            return false;
        }
        i += 16;
    }
    while (i < len) {
        if (a[i] != b[i]) return false;
        i++;
    }
    return true;
}

fn uint read_u32(PhysMem* mem, ulong addr) @inline {
    if (addr + 4 > nvme_types::HOST_MEM_BYTES) return 0;
    uint a = (uint)addr;
    return (uint)mem.data[a] |
           ((uint)mem.data[a + 1] << 8) |
           ((uint)mem.data[a + 2] << 16) |
           ((uint)mem.data[a + 3] << 24);
}

fn ulong read_u64(PhysMem* mem, ulong addr) @inline {
    ulong lo = (ulong)read_u32(mem, addr);
    ulong hi = (ulong)read_u32(mem, addr + 4);
    return lo | (hi << 32);
}

fn void write_u64(PhysMem* mem, ulong addr, ulong val) {
    if (addr + 8 > nvme_types::HOST_MEM_BYTES) return;
    uint a = (uint)addr;
    for (uint i = 0; i < 8; i++) {
        mem.data[a + i] = (char)((val >> (i * 8)) & 0xFF);
    }
}

enum DmaMode : char {
    HOST_TO_DEV, // Write
    DEV_TO_HOST, // Read
    COMPARE,
}

fn bool transfer_chunk(PhysMem* mem, ulong host_addr, char* dev_buf, uint len, DmaMode mode) {
    if (host_addr + len > nvme_types::HOST_MEM_BYTES) return false;
    char* hp = &mem.data[(uint)host_addr];
    switch (mode) {
        case DmaMode.HOST_TO_DEV:
            simd_copy(dev_buf, hp, len);
            return true;
        case DmaMode.DEV_TO_HOST:
            simd_copy(hp, dev_buf, len);
            return true;
        case DmaMode.COMPARE:
            return simd_compare(hp, dev_buf, len);
    }
}

// Walks NVMe PRP1 / PRP2 / chained PRP Lists for arbitrary scattered 4KB transfers.
fn bool walk_prp_dma(
    PhysMem* mem,
    ulong prp1,
    ulong prp2,
    char* dev_buf,
    uint total_bytes,
    DmaMode mode,
    ulong* out_pages_walked,
    bool* out_cmp_mismatch
) {
    *out_cmp_mismatch = false;
    if (total_bytes == 0) return true;
    if (prp1 >= nvme_types::HOST_MEM_BYTES) return false;

    uint rem = total_bytes;
    uint dev_off = 0;

    // First page may have an unaligned offset [0..4095]
    uint page_off = (uint)(prp1 & (nvme_types::PAGE_SIZE - 1));
    uint first_len = nvme_types::PAGE_SIZE - page_off;
    if (first_len > rem) first_len = rem;

    (*out_pages_walked)++;
    if (!transfer_chunk(mem, prp1, dev_buf + dev_off, first_len, mode)) {
        if (mode == DmaMode.COMPARE) *out_cmp_mismatch = true;
        return false;
    }
    rem -= first_len;
    dev_off += first_len;
    if (rem == 0) return true;

    // If remaining fits in a single page, PRP2 is a direct page pointer!
    if (rem <= nvme_types::PAGE_SIZE) {
        (*out_pages_walked)++;
        if (!transfer_chunk(mem, prp2, dev_buf + dev_off, rem, mode)) {
            if (mode == DmaMode.COMPARE) *out_cmp_mismatch = true;
            return false;
        }
        return true;
    }

    // Otherwise PRP2 points to a PRP List (aligned or offset within a 4KB page)
    ulong list_addr = prp2;
    while (rem > 0) {
        if (list_addr + 8 > nvme_types::HOST_MEM_BYTES) return false;
        uint slot_in_page = (uint)((list_addr & (nvme_types::PAGE_SIZE - 1)) >> 3);
        // Last slot (511) when more than 1 page remains chains to next PRP List!
        if (slot_in_page == 511 && rem > nvme_types::PAGE_SIZE) {
            list_addr = read_u64(mem, list_addr);
            continue;
        }
        ulong page_ptr = read_u64(mem, list_addr);
        uint chunk = rem > nvme_types::PAGE_SIZE ? nvme_types::PAGE_SIZE : rem;
        (*out_pages_walked)++;
        if (!transfer_chunk(mem, page_ptr, dev_buf + dev_off, chunk, mode)) {
            if (mode == DmaMode.COMPARE) *out_cmp_mismatch = true;
            return false;
        }
        rem -= chunk;
        dev_off += chunk;
        list_addr += 8;
    }
    return true;
}

// Walks NVMe Scatter-Gather List (SGL) Data Block / Segment / Last Segment descriptors.
fn bool walk_sgl_dma(
    PhysMem* mem,
    ulong sgl_addr,
    char* dev_buf,
    uint total_bytes,
    DmaMode mode,
    ulong* out_segs_walked,
    bool* out_cmp_mismatch
) {
    *out_cmp_mismatch = false;
    uint rem = total_bytes;
    uint dev_off = 0;

    // Initial descriptor at sgl_addr (16 bytes)
    ulong desc_addr = sgl_addr;
    uint seg_end = 0; // when inside a segment list, byte limit of current segment
    bool in_segment = false;

    for (uint guard = 0; guard < 128 && rem > 0; guard++) {
        if (desc_addr + 16 > nvme_types::HOST_MEM_BYTES) return false;
        ulong d_addr = read_u64(mem, desc_addr);
        uint d_len = read_u32(mem, desc_addr + 8);
        char type_sub = mem.data[(uint)desc_addr + 15];
        char dtype = (char)((type_sub >> 4) & 0x0F);

        (*out_segs_walked)++;

        if (dtype == nvme_types::SGL_DATA_BLOCK) {
            uint chunk = d_len > rem ? rem : d_len;
            if (!transfer_chunk(mem, d_addr, dev_buf + dev_off, chunk, mode)) {
                if (mode == DmaMode.COMPARE) *out_cmp_mismatch = true;
                return false;
            }
            rem -= chunk;
            dev_off += chunk;
            if (!in_segment) break;
            desc_addr += 16;
            if ((uint)desc_addr >= seg_end) break;
        } else if (dtype == nvme_types::SGL_SEGMENT || dtype == nvme_types::SGL_LAST_SEGMENT) {
            desc_addr = d_addr;
            seg_end = (uint)d_addr + d_len;
            in_segment = true;
        } else {
            return false;
        }
    }
    return rem == 0;
}
