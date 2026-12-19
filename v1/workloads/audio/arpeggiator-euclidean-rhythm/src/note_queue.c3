module note_queue;

const usz MAX_NOTES = 16;

enum ArpMode : char {
    UP,
    DOWN,
    UP_DOWN,
    CONVERGE,
    AS_PLAYED,
}

struct NoteEntry {
    char pitch;
    char velocity;
    uint order;
}

struct NoteQueue {
    NoteEntry[MAX_NOTES] entries;
    uint count;
    uint seq_counter;
    uint cursor;
    int dir;
    char octaves;
    ArpMode mode;
}

fn void queue_init(NoteQueue* q, ArpMode mode, char octaves) {
    q.count = 0;
    q.seq_counter = 0;
    q.cursor = 0;
    q.dir = 1;
    q.octaves = (octaves < 1) ? 1 : (octaves > 4 ? 4 : octaves);
    q.mode = mode;
}

fn void queue_clear(NoteQueue* q) {
    q.count = 0;
    q.cursor = 0;
    q.dir = 1;
}

fn void queue_note_on(NoteQueue* q, char pitch, char velocity) {
    for (uint i = 0; i < q.count; i++) {
        if (q.entries[i].pitch == pitch) {
            q.entries[i].velocity = velocity;
            q.entries[i].order = q.seq_counter++;
            return;
        }
    }
    if (q.count >= MAX_NOTES) {
        // Evict oldest note
        uint oldest = 0;
        for (uint i = 1; i < q.count; i++) {
            if (q.entries[i].order < q.entries[oldest].order) oldest = i;
        }
        q.entries[oldest] = { .pitch = pitch, .velocity = velocity, .order = q.seq_counter++ };
        return;
    }
    q.entries[q.count++] = { .pitch = pitch, .velocity = velocity, .order = q.seq_counter++ };
}

fn void queue_note_off(NoteQueue* q, char pitch) {
    for (uint i = 0; i < q.count; i++) {
        if (q.entries[i].pitch == pitch) {
            for (uint j = i; j + 1 < q.count; j++) {
                q.entries[j] = q.entries[j + 1];
            }
            q.count--;
            if (q.cursor >= q.count && q.count > 0) {
                q.cursor = 0;
            }
            return;
        }
    }
}

fn void sort_by_pitch(NoteEntry* arr, uint n) {
    for (uint i = 1; i < n; i++) {
        NoteEntry key = arr[i];
        uint j = i;
        while (j > 0 && arr[j - 1].pitch > key.pitch) {
            arr[j] = arr[j - 1];
            j--;
        }
        arr[j] = key;
    }
}

fn void sort_by_order(NoteEntry* arr, uint n) {
    for (uint i = 1; i < n; i++) {
        NoteEntry key = arr[i];
        uint j = i;
        while (j > 0 && arr[j - 1].order > key.order) {
            arr[j] = arr[j - 1];
            j--;
        }
        arr[j] = key;
    }
}

fn bool queue_next_note(NoteQueue* q, char* out_pitch, char* out_vel) {
    if (q.count == 0) return false;

    NoteEntry[MAX_NOTES] sorted;
    for (uint i = 0; i < q.count; i++) sorted[i] = q.entries[i];

    if (q.mode == ArpMode.AS_PLAYED) {
        sort_by_order(&sorted[0], q.count);
    } else {
        sort_by_pitch(&sorted[0], q.count);
    }

    uint total = q.count * (uint)q.octaves;
    if (total == 0) return false;

    uint idx = q.cursor % total;
    uint mapped = idx;
    switch (q.mode) {
        case ArpMode.UP:
        case ArpMode.AS_PLAYED:
            mapped = idx;
            q.cursor = (idx + 1) % total;
        case ArpMode.DOWN:
            mapped = total - 1 - idx;
            q.cursor = (idx + 1) % total;
        case ArpMode.UP_DOWN:
            if (total == 1) {
                mapped = 0;
            } else {
                mapped = idx;
                int next = (int)idx + q.dir;
                if (next >= (int)total) {
                    q.dir = -1;
                    next = (int)total - 2;
                } else if (next < 0) {
                    q.dir = 1;
                    next = 1;
                }
                q.cursor = (uint)next;
            }
        case ArpMode.CONVERGE:
            if ((idx & 1) == 0) {
                mapped = idx / 2;
            } else {
                mapped = total - 1 - (idx / 2);
            }
            q.cursor = (idx + 1) % total;
    }

    uint note_i = mapped % q.count;
    uint oct = mapped / q.count;
    uint pitch = (uint)sorted[note_i].pitch + oct * 12;
    if (pitch > 127) pitch = 127;

    *out_pitch = (char)pitch;
    *out_vel = sorted[note_i].velocity;
    return true;
}
