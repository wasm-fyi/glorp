import "./abort";
import {
  BATCH_LENS,
  BATCH_OFFSETS,
  BATCH_SIZE,
  IN_WIRE_BUF,
  MAX_PKT_BYTES,
  OUT_QNAME_LENS,
  OUT_STATUS,
  OUT_WIRE_BUF,
  processDohBatch,
} from "./dns_wire";

const LABELS_A = [
  "API", "Gateway-East", "Auth-V2", "CDN-Edge04", "Telemetry-Ingest",
  "Grpc-Mesh", "Resolver-Anycast", "Storage-Shard19",
];
const LABELS_B = [
  "Prod-US-West", "Eu-Central-1", "Ap-Northeast", "Core-Backbone",
  "Service-Discovery", "ZeroTrust-Proxy", "Internal-LB", "K8s-Cluster",
];
const TLDS = ["COM", "NET", "ORG", "IO", "DEV", "CLOUD", "INTERNAL", "ARPA"];
const QTYPES: u16[] = [1, 28, 16, 65, 33, 15, 5, 64];

function writeLabel(dst: usize, s: string): usize {
  const n = s.length;
  store<u8>(dst, <u8>n);
  for (let i = 0; i < n; i++) {
    let ch = <u8>s.charCodeAt(i);
    store<u8>(dst + 1 + <usize>i, ch);
  }
  return <usize>(1 + n);
}

function synthesizeBatch(batchIdx: i32): void {
  for (let idx: i32 = 0; idx < BATCH_SIZE; idx++) {
    const off = idx * MAX_PKT_BYTES;
    const pkt = IN_WIRE_BUF + <usize>off;
    store<i32>(BATCH_OFFSETS + (<usize>idx << 2), off);

    const seed = <u32>(batchIdx * 131 + idx * 17 + 7);
    // 12-byte DNS Header: non-zero Query ID, RD=1 (0x0100), QDCOUNT=1, ARCOUNT=1
    const qid = <u16>((seed * 2654435761) >>> 16);
    store<u8>(pkt + 0, <u8>(qid >> 8));
    store<u8>(pkt + 1, <u8>(qid & 0xFF));
    store<u8>(pkt + 2, 0x01); // RD
    store<u8>(pkt + 3, 0x20); // AD
    store<u8>(pkt + 4, 0x00);
    store<u8>(pkt + 5, 0x01); // QDCOUNT = 1
    store<u8>(pkt + 6, 0x00);
    store<u8>(pkt + 7, 0x00);
    store<u8>(pkt + 8, 0x00);
    store<u8>(pkt + 9, 0x00);
    store<u8>(pkt + 10, 0x00);
    store<u8>(pkt + 11, 0x01); // ARCOUNT = 1 (EDNS0)

    let pos: usize = 12;
    const la = LABELS_A[(seed + 0) & 7];
    const lb = LABELS_B[(seed >> 3) & 7];
    const tld = TLDS[(seed >> 6) & 7];

    // Write host index prefix label e.g. "Host-0042"
    store<u8>(pkt + pos, 9);
    store<u8>(pkt + pos + 1, 0x48); // 'H'
    store<u8>(pkt + pos + 2, 0x6F); // 'o'
    store<u8>(pkt + pos + 3, 0x53); // 'S'
    store<u8>(pkt + pos + 4, 0x54); // 'T'
    store<u8>(pkt + pos + 5, 0x2D); // '-'
    store<u8>(pkt + pos + 6, <u8>(0x30 + ((idx / 10) % 10)));
    store<u8>(pkt + pos + 7, <u8>(0x30 + (idx % 10)));
    store<u8>(pkt + pos + 8, <u8>(0x41 + ((batchIdx + idx) % 26)));
    store<u8>(pkt + pos + 9, <u8>(0x5A - (batchIdx % 26)));
    pos += 10;

    pos += writeLabel(pkt + pos, la);
    pos += writeLabel(pkt + pos, lb);
    pos += writeLabel(pkt + pos, tld);
    store<u8>(pkt + pos, 0); // root label
    pos++;

    // Inject occasional malformed compression loop on idx == 63 of odd batches
    if ((batchIdx & 1) == 1 && idx == 63) {
      store<u8>(pkt + 12, 0xC0);
      store<u8>(pkt + 13, 12); // self-pointer loop!
    }

    // QTYPE & QCLASS (IN = 1)
    const qt = QTYPES[(seed >> 2) & 7];
    store<u8>(pkt + pos + 0, <u8>(qt >> 8));
    store<u8>(pkt + pos + 1, <u8>(qt & 0xFF));
    store<u8>(pkt + pos + 2, 0x00);
    store<u8>(pkt + pos + 3, 0x01);
    pos += 4;

    // EDNS0 OPT RR (Type 41, UDP 1232, DO=1, ECS/Padding option 4 bytes)
    store<u8>(pkt + pos + 0, 0x00); // root
    store<u8>(pkt + pos + 1, 0x00);
    store<u8>(pkt + pos + 2, 41);   // OPT
    store<u8>(pkt + pos + 3, 0x04);
    store<u8>(pkt + pos + 4, 0xD0); // 1232 bytes
    store<u8>(pkt + pos + 5, 0x00);
    store<u8>(pkt + pos + 6, 0x00);
    store<u8>(pkt + pos + 7, 0x80); // DO bit
    store<u8>(pkt + pos + 8, 0x00);
    store<u8>(pkt + pos + 9, 0x00);
    store<u8>(pkt + pos + 10, 0x04); // RDLEN = 4
    store<u8>(pkt + pos + 11, 0x00);
    store<u8>(pkt + pos + 12, 12);   // Padding option
    store<u8>(pkt + pos + 13, 0x00);
    store<u8>(pkt + pos + 14, 0x00);
    pos += 15;

    store<i32>(BATCH_LENS + (<usize>idx << 2), <i32>pos);
  }
}

export function benchmark(): u64 {
  let acc: u64 = 14695981039346656037;

  for (let b: i32 = 0; b < 16; b++) {
    synthesizeBatch(b);
    const bh = processDohBatch(BATCH_SIZE);
    acc = (acc ^ bh) * 1099511628211;

    // Verify zero uppercase ASCII bytes remain in normalized QNAMEs
    for (let idx: i32 = 0; idx < BATCH_SIZE; idx++) {
      const st = load<i32>(OUT_STATUS + (<usize>idx << 2));
      if (st == 0) {
        const off = load<i32>(BATCH_OFFSETS + (<usize>idx << 2));
        const qlen = load<i32>(OUT_QNAME_LENS + (<usize>idx << 2));
        const qptr = OUT_WIRE_BUF + <usize>off + 12;
        for (let k: i32 = 0; k < qlen; k++) {
          const ch = load<u8>(qptr + <usize>k);
          if (ch >= 0x41 && ch <= 0x5A) {
            return 0xDEAD0001;
          }
        }
      }
    }
  }

  return acc;
}
