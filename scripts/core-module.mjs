// Inspect the sections needed by the corpus tools without re-encoding code or data.
export function readUnsigned(bytes, offset) {
  let value = 0n;
  let shift = 0n;
  while (offset < bytes.length && shift < 70n) {
    const byte = bytes[offset++];
    value |= BigInt(byte & 127) << shift;
    if (byte < 128) return { value, next: offset };
    shift += 7n;
  }
  throw new Error('Invalid unsigned LEB128');
}

function unsigned(value) {
  const bytes = [];
  do {
    bytes.push((value & 127) | (value >= 128 ? 128 : 0));
    value >>>= 7;
  } while (value);
  return Buffer.from(bytes);
}

export function coreSections(bytes) {
  if (!bytes.subarray(0, 8).equals(Buffer.from([0, 97, 115, 109, 1, 0, 0, 0]))) {
    throw new Error('Expected a core Wasm module');
  }
  const sections = [];
  for (let offset = 8; offset < bytes.length;) {
    const start = offset;
    const id = bytes[offset++];
    const { value, next } = readUnsigned(bytes, offset);
    offset = next + Number(value);
    if (offset > bytes.length) throw new Error('Truncated Wasm section');
    sections.push({ id, data: bytes.subarray(next, offset), start, end: offset });
  }
  return sections;
}

function vector(section, read) {
  if (!section) return [];
  const { data } = section;
  const count = readUnsigned(data, 0);
  let offset = count.next;
  return Array.from({ length: Number(count.value) }, () => {
    const { value, next } = read(data, offset);
    offset = next;
    return value;
  });
}

export function functionBodySizes(sections) {
  return vector(sections.find(s => s.id === 10), (data, offset) => {
    const size = readUnsigned(data, offset);
    return { value: Number(size.value), next: size.next + Number(size.value) };
  });
}

export function linearMemories(sections) {
  return vector(sections.find(s => s.id === 5), (data, offset) => {
    const flags = readUnsigned(data, offset);
    const min = readUnsigned(data, flags.next);
    const max = flags.value & 1n ? readUnsigned(data, min.next) : null;
    if (flags.value & ~7n) throw new Error('Unsupported Wasm memory flags');
    return {
      value: { min: min.value, max: max?.value, shared: Boolean(flags.value & 2n),
        address: flags.value & 4n ? 'i64' : 'i32' },
      next: max?.next ?? min.next,
    };
  });
}

export function hasImports(sections) {
  const imports = sections.find(s => s.id === 2);
  return imports && readUnsigned(imports.data, 0).value !== 0n;
}

// Wasmtime's linker treats _start as a WASI command and can instantiate it on
// every call. Rename reserved entry points in the temporary oracle target so
// both engines use the same core instance and only run the binary start section.
export function oracleTarget(bytes, sections, memories, exportName) {
  const exports = sections.find(s => s.id === 7);
  if (!exports) throw new Error('Expected a module with a benchmark export');
  const { start, end } = exports;
  const entries = vector(exports, (data, offset) => {
    const length = readUnsigned(data, offset);
    const nameEnd = length.next + Number(length.value);
    const indexEnd = readUnsigned(data, nameEnd + 1).next;
    return {
      value: {
        name: data.toString('utf8', length.next, nameEnd),
        descriptor: data.subarray(nameEnd, indexEnd),
      },
      next: indexEnd,
    };
  });
  const names = new Set(entries.map(e => e.name));
  const reserved = entries.filter(e => e.name === '_start' || e.name === '_initialize');
  if (!memories.length && !reserved.length) return { bytes, memories, exportName };

  function unique(candidate) {
    while (names.has(candidate)) candidate += '_';
    names.add(candidate);
    return candidate;
  }
  for (const entry of reserved) {
    const original = entry.name;
    entry.name = unique(`__glorp_core${original}`);
    if (exportName === original) exportName = entry.name;
  }
  const probes = memories.map((memory, i) => {
    const name = unique(`__glorp_probe_memory_${i}`);
    entries.push({ name, descriptor: Buffer.concat([Buffer.from([2]), unsigned(i)]) });
    return { ...memory, name };
  });
  const payload = Buffer.concat([unsigned(entries.length), ...entries.map(({ name, descriptor }) => {
    const encoded = Buffer.from(name);
    return Buffer.concat([unsigned(encoded.length), encoded, descriptor]);
  })]);
  return {
    bytes: Buffer.concat([bytes.subarray(0, start), Buffer.from([7]), unsigned(payload.length), payload, bytes.subarray(end)]),
    memories: probes,
    exportName,
  };
}
