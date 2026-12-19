#include "faidx.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

void MultiFastaIndex::reset() {
    memset(table_, 0, sizeof(table_));
    memset(entries_, 0, sizeof(entries_));
    count_ = 0;
}

bool MultiFastaIndex::insert_entry(const FaiEntry &e) {
    uint32_t mask = HASH_CAP - 1;
    uint32_t idx = static_cast<uint32_t>(e.name_hash) & mask;
    for (int probe = 0; probe < HASH_CAP; ++probe) {
        FaiEntry &slot = table_[(idx + probe) & mask];
        if (!slot.occupied) {
            slot = e;
            slot.occupied = true;
            if (count_ < HASH_CAP) {
                entries_[count_++] = slot;
            }
            return true;
        }
        if (slot.name_hash == e.name_hash && strcmp(slot.name, e.name) == 0) {
            return false; // duplicate contig
        }
    }
    return false;
}

const FaiEntry *MultiFastaIndex::lookup(const char *name) const {
    size_t nlen = strlen(name);
    uint64_t h = XXH64(name, nlen, 0xFA1D7A57ULL);
    uint32_t mask = HASH_CAP - 1;
    uint32_t idx = static_cast<uint32_t>(h) & mask;
    for (int probe = 0; probe < HASH_CAP; ++probe) {
        const FaiEntry &slot = table_[(idx + probe) & mask];
        if (!slot.occupied) {
            return nullptr;
        }
        if (slot.name_hash == h && strcmp(slot.name, name) == 0) {
            return &slot;
        }
    }
    return nullptr;
}

bool MultiFastaIndex::index_fasta(int32_t file_id, const char *buf, int32_t len, int32_t &bad_lines) {
    int32_t pos = 0;
    bad_lines = 0;

    while (pos < len) {
        // Find '>' header line
        while (pos < len && (buf[pos] == '\n' || buf[pos] == '\r' || buf[pos] == ' ')) {
            ++pos;
        }
        if (pos >= len) break;
        if (buf[pos] != '>') {
            ++bad_lines;
            while (pos < len && buf[pos] != '\n') ++pos;
            continue;
        }
        ++pos; // skip '>'

        FaiEntry entry{};
        entry.file_id = file_id;
        int32_t nidx = 0;
        while (pos < len && buf[pos] != ' ' && buf[pos] != '\t' && buf[pos] != '\r' && buf[pos] != '\n') {
            if (nidx < 30) {
                entry.name[nidx++] = buf[pos];
            }
            ++pos;
        }
        entry.name[nidx] = '\0';
        entry.name_hash = XXH64(entry.name, static_cast<size_t>(nidx), 0xFA1D7A57ULL);

        // Skip description until end of header line
        while (pos < len && buf[pos] != '\n') ++pos;
        if (pos < len && buf[pos] == '\n') ++pos;

        entry.offset = pos;
        int32_t first_blen = -1;
        int32_t first_llen = -1;
        int32_t total_bases = 0;
        bool prev_short_line = false;

        while (pos < len && buf[pos] != '>') {
            int32_t line_start = pos;
            while (pos < len && buf[pos] != '\n') ++pos;
            int32_t line_end = pos;
            if (pos < len && buf[pos] == '\n') ++pos;

            int32_t llen = pos - line_start;
            int32_t blen = line_end - line_start;
            if (blen > 0 && buf[line_end - 1] == '\r') {
                --blen;
            }
            if (blen == 0) continue;

            if (prev_short_line) {
                // Non-final short line violates samtools .fai fixed-stride invariant
                ++bad_lines;
            }
            if (first_blen < 0) {
                first_blen = blen;
                first_llen = llen;
            } else if (blen != first_blen || llen != first_llen) {
                // Allowed only on the very last line of the contig
                prev_short_line = true;
            }
            total_bases += blen;
        }

        entry.length = total_bases;
        entry.line_blen = first_blen > 0 ? first_blen : 0;
        entry.line_len = first_llen > 0 ? first_llen : 0;
        insert_entry(entry);
    }
    return bad_lines == 0;
}

static inline char comp_base(char c) {
    switch (c) {
        case 'A': return 'T';
        case 'C': return 'G';
        case 'G': return 'C';
        case 'T': return 'A';
        case 'a': return 't';
        case 'c': return 'g';
        case 'g': return 'c';
        case 't': return 'a';
        default: return 'N';
    }
}

int32_t MultiFastaIndex::extract_slice(
    const FastaFileBuf *files,
    const char *contig_name,
    int32_t start,
    int32_t end,
    bool rev_comp,
    char *out_buf,
    int32_t out_cap,
    int64_t &guard_status) const {

    const FaiEntry *e = lookup(contig_name);
    if (!e) {
        guard_status = fai_slice_guarded(0, start, end, 0, 0, 0, 0);
        return -1;
    }

    guard_status = fai_slice_guarded(1, start, end, e->length, e->line_blen, e->line_len, e->offset);
    if (guard_status < 0) {
        return -1;
    }

    int32_t slice_len = end - start;
    if (slice_len > out_cap) slice_len = out_cap;
    const char *fdata = files[e->file_id].data;
    int32_t fsize = files[e->file_id].size;

    // O(1) seek using .fai byte-stride, then stream across newlines cleanly
    int32_t fpos = static_cast<int32_t>(guard_status);
    int32_t written = 0;
    while (written < slice_len && fpos < fsize) {
        char ch = fdata[fpos++];
        if (ch == '\r' || ch == '\n') continue;
        out_buf[written++] = ch;
    }

    if (rev_comp && written > 0) {
        for (int32_t i = 0, j = written - 1; i <= j; ++i, --j) {
            char ci = comp_base(out_buf[i]);
            char cj = comp_base(out_buf[j]);
            out_buf[i] = cj;
            out_buf[j] = ci;
        }
    }
    return written;
}

static void append_str(char *dst, int32_t &pos, int32_t cap, const char *s) {
    while (*s && pos < cap) {
        dst[pos++] = *s++;
    }
}

static void append_num(char *dst, int32_t &pos, int32_t cap, int32_t v) {
    char tmp[16];
    int k = 0;
    if (v == 0) tmp[k++] = '0';
    while (v > 0) {
        tmp[k++] = static_cast<char>('0' + (v % 10));
        v /= 10;
    }
    while (k > 0 && pos < cap) {
        dst[pos++] = tmp[--k];
    }
}

int32_t generate_fasta_corpus(FastaFileBuf *files, char *backing, int32_t backing_cap) {
    const char bases[] = "ACGTACGTNacgt";
    uint64_t rng = 0xFA57A12345678ULL;
    int32_t pos = 0;
    const int32_t line_widths[3] = {60, 70, 80};
    const int32_t contigs_per_file = 6;

    for (int f = 0; f < 3; ++f) {
        int32_t fstart = pos;
        int32_t lw = line_widths[f];
        bool crlf = (f == 1);

        for (int c = 0; c < contigs_per_file; ++c) {
            int32_t cid = f * contigs_per_file + c + 1;
            append_str(backing, pos, backing_cap, ">chr");
            append_num(backing, pos, backing_cap, cid);
            append_str(backing, pos, backing_cap, " length=");
            int32_t clen = 420 + (cid * 97) % 520;
            append_num(backing, pos, backing_cap, clen);
            if (crlf && pos < backing_cap) backing[pos++] = '\r';
            if (pos < backing_cap) backing[pos++] = '\n';

            int32_t col = 0;
            for (int b = 0; b < clen && pos < backing_cap; ++b) {
                uint64_t r = glorp_splitmix64(&rng);
                backing[pos++] = bases[(r >> 8) % 12];
                ++col;
                if (col == lw && b + 1 < clen) {
                    if (crlf && pos < backing_cap) backing[pos++] = '\r';
                    if (pos < backing_cap) backing[pos++] = '\n';
                    col = 0;
                }
            }
            if (crlf && pos < backing_cap) backing[pos++] = '\r';
            if (pos < backing_cap) backing[pos++] = '\n';
        }
        files[f].data = backing + fstart;
        files[f].size = pos - fstart;
    }
    return pos;
}
