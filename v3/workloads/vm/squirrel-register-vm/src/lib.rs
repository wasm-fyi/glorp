mod bytecode;
mod programs;
mod value;
mod vm;

use bumpalo::Bump;
use programs::build_squirrel_protos;
use vm::SqVm;
use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let arena = Bump::new();
    let protos = build_squirrel_protos();

    // Hash the static bytecode image in a bump-allocated staging buffer
    let total_words: usize = protos.iter().map(|p| p.code.len()).sum();
    let mut buf = Vec::with_capacity(total_words * 4 + 128);
    for p in &protos {
        buf.extend_from_slice(p.name.as_bytes());
        buf.push(p.nparams);
        for &w in &p.code {
            buf.extend_from_slice(&w.to_le_bytes());
        }
    }
    let slice = arena.alloc_slice_copy(&buf);
    let code_hash = xxh3_64(slice);

    let mut vm = SqVm::new(protos);
    let res = vm.run_entry(0);
    let vm_hash = vm.digest_state();

    let mut out = vm_hash ^ code_hash.rotate_left(17);
    if let Some(v) = res.as_int() {
        out ^= (v as u64).wrapping_mul(0x9e37_79b9_7f4a_7c15);
    }
    out
}
