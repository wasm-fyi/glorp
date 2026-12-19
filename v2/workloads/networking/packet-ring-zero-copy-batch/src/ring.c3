module ring;

const uint RING_SIZE = 256;
const uint RING_MASK = RING_SIZE - 1;
const uint BATCH_SIZE = 64;
const uint UMEM_FRAMES = 512;
const uint FRAME_SIZE = 2048;

struct XdpDesc
{
    ulong addr;
    uint len;
    uint options;
}

struct XdpRing
{
    uint producer;
    uint consumer;
    uint cached_prod;
    uint cached_cons;
    XdpDesc[RING_SIZE] descs;
}

struct AddrRing
{
    uint producer;
    uint consumer;
    ulong[RING_SIZE] addrs;
}

fn void xdp_ring_init(XdpRing* r)
{
    r.producer = 0;
    r.consumer = 0;
    r.cached_prod = 0;
    r.cached_cons = 0;
}

fn void addr_ring_init(AddrRing* r)
{
    r.producer = 0;
    r.consumer = 0;
}

fn uint xdp_ring_free(XdpRing* r) @inline
{
    return RING_SIZE - (r.producer - r.consumer);
}

fn uint xdp_ring_avail(XdpRing* r) @inline
{
    return r.producer - r.consumer;
}

fn uint addr_ring_free(AddrRing* r) @inline
{
    return RING_SIZE - (r.producer - r.consumer);
}

fn uint addr_ring_avail(AddrRing* r) @inline
{
    return r.producer - r.consumer;
}

fn void bulk_copy_u64(ulong* dst, ulong* src, uint count) @noinline
{
    // Byte-level copy lowers to wasm bulk-memory `memory.copy` under -mbulk-memory
    char* d = (char*)dst;
    char* s = (char*)src;
    usz bytes = (usz)count * 8;
    for (usz i = 0; i < bytes; i++)
    {
        d[i] = s[i];
    }
}

fn void bulk_copy_desc(XdpDesc* dst, XdpDesc* src, uint count) @noinline
{
    char* d = (char*)dst;
    char* s = (char*)src;
    usz bytes = (usz)count * XdpDesc::size;
    for (usz i = 0; i < bytes; i++)
    {
        d[i] = s[i];
    }
}

fn uint addr_ring_push_batch(AddrRing* r, ulong* src, uint n)
{
    uint free_slots = addr_ring_free(r);
    uint count = n < free_slots ? n : free_slots;
    if (count == 0) return 0;

    uint idx = r.producer & RING_MASK;
    uint first = RING_SIZE - idx;
    if (first >= count)
    {
        bulk_copy_u64(&r.addrs[idx], src, count);
    }
    else
    {
        bulk_copy_u64(&r.addrs[idx], src, first);
        bulk_copy_u64(&r.addrs[0], src + first, count - first);
    }
    r.producer += count;
    return count;
}

fn uint addr_ring_pop_batch(AddrRing* r, ulong* dst, uint n)
{
    uint avail = addr_ring_avail(r);
    uint count = n < avail ? n : avail;
    if (count == 0) return 0;

    uint idx = r.consumer & RING_MASK;
    uint first = RING_SIZE - idx;
    if (first >= count)
    {
        bulk_copy_u64(dst, &r.addrs[idx], count);
    }
    else
    {
        bulk_copy_u64(dst, &r.addrs[idx], first);
        bulk_copy_u64(dst + first, &r.addrs[0], count - first);
    }
    r.consumer += count;
    return count;
}

fn uint xdp_ring_push_batch(XdpRing* r, XdpDesc* src, uint n)
{
    uint free_slots = xdp_ring_free(r);
    uint count = n < free_slots ? n : free_slots;
    if (count == 0) return 0;

    uint idx = r.producer & RING_MASK;
    uint first = RING_SIZE - idx;
    if (first >= count)
    {
        bulk_copy_desc(&r.descs[idx], src, count);
    }
    else
    {
        bulk_copy_desc(&r.descs[idx], src, first);
        bulk_copy_desc(&r.descs[0], src + first, count - first);
    }
    r.producer += count;
    return count;
}

fn uint xdp_ring_pop_batch(XdpRing* r, XdpDesc* dst, uint n)
{
    uint avail = xdp_ring_avail(r);
    uint count = n < avail ? n : avail;
    if (count == 0) return 0;

    uint idx = r.consumer & RING_MASK;
    uint first = RING_SIZE - idx;
    if (first >= count)
    {
        bulk_copy_desc(dst, &r.descs[idx], count);
    }
    else
    {
        bulk_copy_desc(dst, &r.descs[idx], first);
        bulk_copy_desc(dst + first, &r.descs[0], count - first);
    }
    r.consumer += count;
    return count;
}
