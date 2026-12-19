import "./abort";
import { RegexParser } from "./ast";
import { RegexProgram } from "./compiler";
import { PikeVM } from "./pikevm";

const PAT_BUF: usize = memory.data(256);
const HAY_BUF: usize = memory.data(16384);

const parser = new RegexParser();
const program = new RegexProgram();
const vm = new PikeVM();

function writeAscii(dst: usize, s: string): i32 {
  const n = s.length;
  for (let i = 0; i < n; i++) {
    store<u8>(dst + <usize>i, <u8>s.charCodeAt(i));
  }
  return n;
}

function appendAscii(dst: usize, off: i32, s: string): i32 {
  const n = s.length;
  for (let i = 0; i < n; i++) {
    store<u8>(dst + <usize>(off + i), <u8>s.charCodeAt(i));
  }
  return off + n;
}

function buildLogCorpus(): i32 {
  let off: i32 = 0;
  for (let i = 0; i < 48; i++) {
    const line = (i & 1) == 0
      ? "2026-12-18T09:14:22Z [INFO] GET /api/v2/orders/98412 status=200 src=10.42.7.19:51822 trace=ab12cd34 user=alice@example.org latency_ms=14.5\n"
      : "2026-12-18T09:14:23Z [WARN] POST /api/v2/checkout/44109 status=503 src=192.168.12.44:443 trace=ef56ab78 user=bob-ops@prod.internal latency_ms=812.0 aaaaaaaaaaab\n";
    off = appendAscii(HAY_BUF, off, line);
  }
  return off;
}

export function benchmark(): u64 {
  const hayLen = buildLogCorpus();
  vm.resetGen();
  vm.stepsExecuted = 0;

  let h: u64 = 0x5245475850494b45; // "REGXPIKE"
  const patterns: StaticArray<string> = [
    "([0-9]{4}-[0-9]{2}-[0-9]{2})T([0-9]{2}:[0-9]{2}:[0-9]{2})Z",
    "status=([245][0-9]{2}) src=([0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+):([0-9]+)",
    "\\[(INFO|WARN|ERROR)\\] (GET|POST|PUT) (/api/v[0-9]+/[a-z]+/[0-9]+)",
    "user=([a-z0-9_-]+@[a-z0-9.-]+\\.[a-z]{2,8})",
    "trace=([0-9a-f]{8})",
    "latency_ms=([0-9]+\\.[0-9]+)",
    "(?:a+)+b",
    "GET /api/v2/orders/([0-9]+?) status",
    "^2026-12-18T([0-9:]+)Z",
    "src=192\\.168\\.([0-9]+)\\.([0-9]+):([0-9]{1,5})"
  ];

  for (let p = 0; p < patterns.length; p++) {
    const patLen = writeAscii(PAT_BUF, patterns[p]);
    parser.reset(PAT_BUF, patLen);
    const root = parser.parse();
    program.compile(root, parser.captureCount);

    h = (h ^ <u64>parser.nodeCount ^ (<u64>program.instCount << 12) ^ (<u64>program.prefixLen << 24)) * 1099511628211;
    h = vm.searchAll(program, HAY_BUF, hayLen, h);
  }

  h = (h ^ <u64>vm.stepsExecuted) * 1099511628211;
  return h;
}
