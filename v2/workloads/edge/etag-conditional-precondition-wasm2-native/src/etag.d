module etag;

nothrow @nogc extern(C):

enum uint MAX_ETAGS = 16;

struct EntityTag {
    const(char)* opaque;
    uint opaqueLen;
    bool weak;
    bool valid;
}

struct ETagList {
    bool isStar;
    bool valid;
    uint count;
    EntityTag[MAX_ETAGS] items;
}

private bool isOws(char c) {
    return c == ' ' || c == '\t';
}

private bool isEtagc(ubyte c) {
    return c == 0x21 || (c >= 0x23 && c <= 0x7E) || c >= 0x80;
}

EntityTag parseSingleETag(const(char)* raw, size_t len) {
    EntityTag tag;
    tag.opaque = null;
    tag.opaqueLen = 0;
    tag.weak = false;
    tag.valid = false;

    if (raw is null || len < 2) return tag;

    size_t s = 0;
    size_t e = len;
    while (s < e && isOws(raw[s])) s++;
    while (e > s && isOws(raw[e - 1])) e--;
    if (e - s < 2) return tag;

    // Case-sensitive W/ prefix per RFC 9110 §8.8.3
    if (raw[s] == 'W' && raw[s + 1] == '/') {
        tag.weak = true;
        s += 2;
    }

    if (e - s < 2 || raw[s] != '"' || raw[e - 1] != '"') {
        return tag;
    }

    size_t innerStart = s + 1;
    size_t innerEnd = e - 1;
    for (size_t i = innerStart; i < innerEnd; i++) {
        if (!isEtagc(cast(ubyte)raw[i])) return tag;
    }

    tag.opaque = raw + innerStart;
    tag.opaqueLen = cast(uint)(innerEnd - innerStart);
    tag.valid = true;
    return tag;
}

ETagList parseETagList(const(char)* raw, size_t len) {
    ETagList list;
    list.isStar = false;
    list.valid = false;
    list.count = 0;

    if (raw is null || len == 0) return list;

    size_t s = 0;
    size_t e = len;
    while (s < e && isOws(raw[s])) s++;
    while (e > s && isOws(raw[e - 1])) e--;
    if (s >= e) return list;

    if (e - s == 1 && raw[s] == '*') {
        list.isStar = true;
        list.valid = true;
        return list;
    }

    size_t pos = s;
    while (pos < e) {
        while (pos < e && (isOws(raw[pos]) || raw[pos] == ',')) pos++;
        if (pos >= e) break;

        // Scan entity-tag respecting quoted commas
        size_t start = pos;
        bool inQuotes = false;
        while (pos < e) {
            char c = raw[pos];
            if (c == '"') {
                inQuotes = !inQuotes;
            } else if (c == ',' && !inQuotes) {
                break;
            }
            pos++;
        }

        EntityTag t = parseSingleETag(raw + start, pos - start);
        if (!t.valid) {
            list.valid = false;
            return list;
        }
        if (list.count < MAX_ETAGS) {
            list.items[list.count++] = t;
        }
    }

    list.valid = list.count > 0;
    return list;
}

bool etagOpaqueEqual(const EntityTag* a, const EntityTag* b) {
    if (!a.valid || !b.valid || a.opaqueLen != b.opaqueLen) return false;
    for (uint i = 0; i < a.opaqueLen; i++) {
        if (a.opaque[i] != b.opaque[i]) return false;
    }
    return true;
}

bool etagStrongCompare(const EntityTag* a, const EntityTag* b) {
    if (!a.valid || !b.valid || a.weak || b.weak) return false;
    return etagOpaqueEqual(a, b);
}

bool etagWeakCompare(const EntityTag* a, const EntityTag* b) {
    return etagOpaqueEqual(a, b);
}

bool etagListMatches(const ETagList* list, const EntityTag* target, bool exists, bool strong) {
    if (!list.valid) return false;
    if (list.isStar) return exists;
    if (!exists || !target.valid) return false;

    for (uint i = 0; i < list.count; i++) {
        if (strong) {
            if (etagStrongCompare(&list.items[i], target)) return true;
        } else {
            if (etagWeakCompare(&list.items[i], target)) return true;
        }
    }
    return false;
}
