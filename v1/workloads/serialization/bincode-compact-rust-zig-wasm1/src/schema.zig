pub const Severity = enum(u32) {
    trace = 0,
    info = 1,
    warn = 2,
    critical = 3,
};

pub const Vec3Pod = extern struct {
    x: f32,
    y: f32,
    z: f32,
};

pub const TelemetrySamplePod = extern struct {
    timestamp_ns: u64,
    sensor_id: u32,
    flags: u32,
    readings: [4]f32,
};

pub const NodeConfig = struct {
    node_id: u64,
    name: []const u8,
    active: bool,
    position: Vec3Pod,
    parent_id: ?u64,
};

pub const SpawnPayload = struct {
    entity_id: u32,
    archetype: []const u8,
    transform: Vec3Pod,
};

pub const DeltaBatchPayload = struct {
    seq_start: u64,
    deltas: []const i32,
};

pub const DiagnosticPayload = struct {
    severity: Severity,
    message: []const u8,
    error_code: i32,
};

pub const FrameEvent = union(enum(u32)) {
    spawn: SpawnPayload,
    delta_batch: DeltaBatchPayload,
    diagnostic: DiagnosticPayload,
};

pub const FrameEnvelope = struct {
    magic: u32,
    sequence: u64,
    region: []const u8,
    config: NodeConfig,
    samples: []const TelemetrySamplePod,
    events: []const FrameEvent,
    raw_blob: []const u8,
};
