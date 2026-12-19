module noc_types;

@nogc nothrow:

enum uint MESH_W = 8;
enum uint MESH_H = 8;
enum uint NUM_ROUTERS = MESH_W * MESH_H;
enum uint NUM_PORTS = 5;
enum uint NUM_VCS = 4;
enum uint VC_DEPTH = 8;

enum ubyte PORT_N = 0;
enum ubyte PORT_E = 1;
enum ubyte PORT_S = 2;
enum ubyte PORT_W = 3;
enum ubyte PORT_LOCAL = 4;

enum ubyte FLIT_NONE = 0;
enum ubyte FLIT_HEAD = 1;
enum ubyte FLIT_BODY = 2;
enum ubyte FLIT_TAIL = 3;
enum ubyte FLIT_HEAD_TAIL = 4;

enum ubyte VC_IDLE = 0;
enum ubyte VC_ROUTING = 1;
enum ubyte VC_WAIT_VC = 2;
enum ubyte VC_ACTIVE = 3;

enum ubyte OVC_FREE = 0;
enum ubyte OVC_ALLOC = 1;

enum ubyte PAT_UNIFORM = 0;
enum ubyte PAT_TRANSPOSE = 1;
enum ubyte PAT_BIT_COMPLEMENT = 2;
enum ubyte PAT_TORNADO = 3;
enum ubyte PAT_HOTSPOT = 4;

struct Flit {
    ulong payload;
    uint pkt_id;
    uint inject_cycle;
    ushort hop_count;
    ubyte src_id;
    ubyte dst_id;
    ubyte vc;
    ubyte flit_type;
    ubyte pkt_class;
    ubyte flit_idx;
}

extern(C) {
    void glorp_heap_reset();
    ulong XXH64(const(void)* input, size_t length, ulong seed);
}

pragma(inline, true)
ulong splitmix64(ref ulong state) {
    ulong z = (state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

pragma(inline, true)
ubyte oppositePort(ubyte port) {
    switch (port) {
        case PORT_N: return PORT_S;
        case PORT_S: return PORT_N;
        case PORT_E: return PORT_W;
        case PORT_W: return PORT_E;
        default: return PORT_LOCAL;
    }
}

pragma(inline, true)
bool neighborOf(uint r, ubyte port, out uint nbr) {
    uint x = r & 7;
    uint y = r >> 3;
    switch (port) {
        case PORT_N:
            if (y == 0) { nbr = 0; return false; }
            nbr = ((y - 1) << 3) | x;
            return true;
        case PORT_S:
            if (y + 1 >= MESH_H) { nbr = 0; return false; }
            nbr = ((y + 1) << 3) | x;
            return true;
        case PORT_W:
            if (x == 0) { nbr = 0; return false; }
            nbr = (y << 3) | (x - 1);
            return true;
        case PORT_E:
            if (x + 1 >= MESH_W) { nbr = 0; return false; }
            nbr = (y << 3) | (x + 1);
            return true;
        default:
            nbr = r;
            return false;
    }
}
