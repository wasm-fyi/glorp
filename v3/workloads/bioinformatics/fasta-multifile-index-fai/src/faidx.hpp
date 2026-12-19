#pragma once
#include <stdint.h>
#include <stddef.h>

extern "C" {
int64_t fai_slice_guarded(
    int32_t found,
    int32_t start,
    int32_t end,
    int32_t len,
    int32_t line_blen,
    int32_t line_len,
    int32_t data_off);
}

struct FaiEntry {
    char name[32];
    uint64_t name_hash;
    int32_t file_id;
    int32_t length;
    int32_t offset;
    int32_t line_blen;
    int32_t line_len;
    bool occupied;
};

struct FastaFileBuf {
    const char *data;
    int32_t size;
};

class MultiFastaIndex {
public:
    static constexpr int HASH_CAP = 64; // power of 2 for 18+ contigs

    void reset();
    bool index_fasta(int32_t file_id, const char *buf, int32_t len, int32_t &bad_lines);
    const FaiEntry *lookup(const char *name) const;
    int32_t extract_slice(
        const FastaFileBuf *files,
        const char *contig_name,
        int32_t start,
        int32_t end,
        bool rev_comp,
        char *out_buf,
        int32_t out_cap,
        int64_t &guard_status) const;

    int32_t contig_count() const { return count_; }
    const FaiEntry &entry_at(int32_t idx) const { return entries_[idx]; }

private:
    FaiEntry table_[HASH_CAP];
    FaiEntry entries_[HASH_CAP];
    int32_t count_ = 0;

    bool insert_entry(const FaiEntry &e);
};

int32_t generate_fasta_corpus(FastaFileBuf *files, char *backing, int32_t backing_cap);
