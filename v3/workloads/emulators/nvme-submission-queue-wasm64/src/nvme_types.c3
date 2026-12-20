module nvme_types;

const uint QUEUE_DEPTH = 64;
const uint MAX_IO_QUEUES = 4;
const uint PAGE_SIZE = 4096;
const uint NUM_HOST_PAGES = 256; // 1 MB host DMA page pool
const uint HOST_MEM_BYTES = NUM_HOST_PAGES * PAGE_SIZE;
const uint LBA_SIZE = 512;
const uint NUM_LBAS = 512; // 256 KB NVMe namespace
const uint NS_BYTES = NUM_LBAS * LBA_SIZE;

// Admin Opcodes
const char ADM_CREATE_IO_SQ = 0x01;
const char ADM_CREATE_IO_CQ = 0x05;
const char ADM_IDENTIFY = 0x06;
const char ADM_SET_FEATURES = 0x09;

// NVM I/O Opcodes
const char NVM_FLUSH = 0x00;
const char NVM_WRITE = 0x01;
const char NVM_READ = 0x02;
const char NVM_COMPARE = 0x05;
const char NVM_WRITE_ZEROES = 0x08;
const char NVM_DATASET_MGMT = 0x09;

// PSDT (PRP or SGL for Data Transfer, bits [15:14] of cdw0)
const uint PSDT_PRP = 0;
const uint PSDT_SGL_SINGLE = 1;

// SGL Descriptor Types (bits [7:4] of type_sub)
const char SGL_DATA_BLOCK = 0x00;
const char SGL_SEGMENT = 0x02;
const char SGL_LAST_SEGMENT = 0x03;

// NVMe Status Codes
const ushort SC_SUCCESS = 0x0000;
const ushort SC_INVALID_OPCODE = 0x0001;
const ushort SC_INVALID_FIELD = 0x0002;
const ushort SC_COMPARE_FAILURE = 0x0085; // Media/Data error: Compare Failure
const ushort SC_LBA_OUT_OF_RANGE = 0x0080;

struct Sqe {
    uint cdw0; // [7:0]=opc, [9:8]=fuse, [15:14]=psdt, [31:16]=cid
    uint nsid;
    uint cdw2;
    uint cdw3;
    ulong mptr;
    ulong prp1;
    ulong prp2;
    uint cdw10;
    uint cdw11;
    uint cdw12;
    uint cdw13;
    uint cdw14;
    uint cdw15;
}

struct Cqe {
    uint dw0;
    uint rsvd;
    ushort sq_head;
    ushort sq_id;
    ushort cid;
    ushort status_phase; // bit 0 = Phase Tag (P), bits [15:1] = Status Field
}

struct SglDesc {
    ulong addr;
    uint length;
    char[3] rsvd;
    char type_sub; // [7:4] = type, [3:0] = subtype
}

struct SqRing {
    ushort sqid;
    ushort cqid;
    ushort tail;
    ushort head;
    bool active;
    Sqe[QUEUE_DEPTH] entries;
}

struct CqRing {
    ushort cqid;
    ushort tail;
    ushort head;
    bool phase;
    bool active;
    ushort msix_vec;
    uint pending_irqs;
    Cqe[QUEUE_DEPTH] entries;
}

struct PhysMem {
    char[HOST_MEM_BYTES] data;
}

fn uint make_cdw0(char opc, uint psdt, ushort cid) @inline {
    return (uint)opc | ((psdt & 3) << 14) | ((uint)cid << 16);
}

fn char sqe_opcode(Sqe* s) @inline {
    return (char)(s.cdw0 & 0xFF);
}

fn uint sqe_psdt(Sqe* s) @inline {
    return (s.cdw0 >> 14) & 3;
}

fn ushort sqe_cid(Sqe* s) @inline {
    return (ushort)(s.cdw0 >> 16);
}
