#include "programs.hpp"

namespace beam {

enum Atoms : int32_t {
    ATOM_OK = 1,
    ATOM_PRIO = 2,
    ATOM_NORMAL = 3,
    ATOM_DONE = 4,
    ATOM_DATA = 5,
    ATOM_BAD = 6,
    ATOM_START = 7
};

uint64_t run_ring_and_selective_receive(BeamVM& vm) {
    vm.reset();

    // Addresses we'll patch
    // Worker loop(NextPid):
    //   receive
    //     {Tag, Seq, Val} ->
    //       NextVal = work(Val, 6),
    //       NextPid ! {Tag, Seq, NextVal},
    //       loop(NextPid)
    //     done ->
    //       NextPid ! done, exit(ok)
    //   end
    const uint32_t fn_work = vm.code_len;
    // work(X0=Val, X1=Count) -> X0
    uint32_t w_loop = vm.code_len;
    uint32_t j_w_done = vm.emit(OP_IS_NE, rx(1), ri(0), {}, 0); // if X1 == 0 jump done
    vm.emit(OP_RETURN);
    uint32_t w_step = vm.code_len;
    vm.patch_imm(j_w_done, static_cast<int32_t>(w_step));
    vm.emit(OP_BIF_MUL, rx(0), ri(3), rx(2));
    vm.emit(OP_BIF_ADD, rx(2), ri(7), rx(2));
    vm.emit(OP_BIF_REM, rx(2), ri(65521), rx(0));
    vm.emit(OP_BIF_SUB, rx(1), ri(1), rx(1));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(w_loop));

    // worker_entry(X0=NextPid)
    const uint32_t fn_worker = vm.code_len;
    vm.emit(OP_ALLOCATE, {}, {}, {}, 2); // Y0 = NextPid, Y1 = Msg
    vm.emit(OP_MOVE, rx(0), ry(0));
    uint32_t wk_rec = vm.code_len;
    uint32_t j_wk_wait = vm.emit(OP_LOOP_REC, {}, {}, {}, 0);
    // Check if msg == done
    uint32_t j_not_done = vm.emit(OP_IS_EQ, rx(0), ra(ATOM_DONE), {}, 0);
    vm.emit(OP_REMOVE_MSG);
    vm.emit(OP_SEND, ry(0), ra(ATOM_DONE));
    vm.emit(OP_MOVE, ra(ATOM_OK), rx(0));
    vm.emit(OP_DEALLOCATE, {}, {}, {}, 2);
    vm.emit(OP_EXIT, {}, {}, {}, ATOM_OK);

    uint32_t wk_tuple = vm.code_len;
    vm.patch_imm(j_not_done, static_cast<int32_t>(wk_tuple));
    uint32_t j_wk_skip1 = vm.emit(OP_TEST_ARITY, rx(0), ri(3), {}, 0);
    vm.emit(OP_REMOVE_MSG);
    vm.emit(OP_MOVE, rx(0), ry(1));
    vm.emit(OP_GET_TUPLE_ELEM, ry(1), ri(2), rx(0)); // Val
    vm.emit(OP_MOVE, ri(6), rx(1));
    vm.emit(OP_CALL, {}, {}, {}, static_cast<int32_t>(fn_work));
    // Build {Tag, Seq, NextVal}
    vm.emit(OP_MOVE, rx(0), rx(3)); // NextVal
    vm.emit(OP_PUT_TUPLE, rx(0), {}, {}, 3);
    vm.emit(OP_GET_TUPLE_ELEM, ry(1), ri(0), rx(1));
    vm.emit(OP_PUT_ELEM, rx(0), ri(0), rx(1));
    vm.emit(OP_GET_TUPLE_ELEM, ry(1), ri(1), rx(1));
    vm.emit(OP_PUT_ELEM, rx(0), ri(1), rx(1));
    vm.emit(OP_PUT_ELEM, rx(0), ri(2), rx(3));
    vm.emit(OP_SEND, ry(0), rx(0));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(wk_rec));

    uint32_t wk_skip = vm.code_len;
    vm.patch_imm(j_wk_skip1, static_cast<int32_t>(wk_skip));
    vm.emit(OP_LOOP_REC_END, {}, {}, {}, static_cast<int32_t>(wk_rec));

    uint32_t wk_wait = vm.code_len;
    vm.patch_imm(j_wk_wait, static_cast<int32_t>(wk_wait));
    vm.emit(OP_WAIT, {}, {}, {}, static_cast<int32_t>(wk_rec));

    // Collector actor (receives all prio first via selective receive, then normal until done)
    // X0 = CoordPid (unused)
    // Y0 = PrioSum, Y1 = NormSum, Y2 = OrderHash, Y3 = PrioCount, Y4 = NormCount
    const uint32_t fn_collector = vm.code_len;
    vm.emit(OP_ALLOCATE, {}, {}, {}, 5);
    vm.emit(OP_MOVE, ri(0), ry(0));
    vm.emit(OP_MOVE, ri(0), ry(1));
    vm.emit(OP_MOVE, ri(17), ry(2));
    vm.emit(OP_MOVE, ri(0), ry(3));
    vm.emit(OP_MOVE, ri(0), ry(4));

    // Phase 1: wait for 'done' sentinel? No, wait until done arrives?
    // Wait: we first wait until `done` is in mailbox (meaning all messages arrived), OR drain prio until done,
    // Actually: workers forward all messages BEFORE forwarding `done`!
    // So if Phase 1 loops matching `{prio, Seq, Val}`, skipping `{normal, _, _}` until `done` is matched?
    // Wait: if `done` arrives while `{normal}` messages are skipped, matching `done` in Phase 1 means ALL `prio` messages before `done` were already consumed!
    uint32_t c1_rec = vm.code_len;
    uint32_t j_c1_wait = vm.emit(OP_LOOP_REC, {}, {}, {}, 0);
    uint32_t j_c1_not_done = vm.emit(OP_IS_EQ, rx(0), ra(ATOM_DONE), {}, 0);
    vm.emit(OP_REMOVE_MSG);
    uint32_t j_c2_entry = vm.emit(OP_JUMP, {}, {}, {}, 0);

    uint32_t c1_chk = vm.code_len;
    vm.patch_imm(j_c1_not_done, static_cast<int32_t>(c1_chk));
    uint32_t j_c1_skip_a = vm.emit(OP_TEST_ARITY, rx(0), ri(3), {}, 0);
    vm.emit(OP_GET_TUPLE_ELEM, rx(0), ri(0), rx(1));
    uint32_t j_c1_skip_t = vm.emit(OP_IS_EQ, rx(1), ra(ATOM_PRIO), {}, 0);
    vm.emit(OP_REMOVE_MSG);
    vm.emit(OP_GET_TUPLE_ELEM, rx(0), ri(2), rx(2));
    vm.emit(OP_BIF_ADD, ry(0), rx(2), rx(3));
    vm.emit(OP_MOVE, rx(3), ry(0));
    vm.emit(OP_BIF_ADD, ry(3), ri(1), rx(3));
    vm.emit(OP_MOVE, rx(3), ry(3));
    vm.emit(OP_BIF_MUL, ry(2), ri(131), rx(3));
    vm.emit(OP_BIF_ADD, rx(3), rx(2), rx(3));
    vm.emit(OP_BIF_REM, rx(3), ri(1000000007), rx(3));
    vm.emit(OP_MOVE, rx(3), ry(2));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(c1_rec));

    uint32_t c1_skip = vm.code_len;
    vm.patch_imm(j_c1_skip_a, static_cast<int32_t>(c1_skip));
    vm.patch_imm(j_c1_skip_t, static_cast<int32_t>(c1_skip));
    vm.emit(OP_LOOP_REC_END, {}, {}, {}, static_cast<int32_t>(c1_rec));

    uint32_t c1_wait = vm.code_len;
    vm.patch_imm(j_c1_wait, static_cast<int32_t>(c1_wait));
    vm.emit(OP_WAIT, {}, {}, {}, static_cast<int32_t>(c1_rec));

    // Phase 2: drain remaining {normal, Seq, Val} messages until mailbox empty!
    uint32_t c2_rec = vm.code_len;
    vm.patch_imm(j_c2_entry, static_cast<int32_t>(c2_rec));
    uint32_t j_c2_empty = vm.emit(OP_LOOP_REC, {}, {}, {}, 0);
    vm.emit(OP_REMOVE_MSG);
    vm.emit(OP_GET_TUPLE_ELEM, rx(0), ri(2), rx(2));
    vm.emit(OP_BIF_ADD, ry(1), rx(2), rx(3));
    vm.emit(OP_MOVE, rx(3), ry(1));
    vm.emit(OP_BIF_ADD, ry(4), ri(1), rx(3));
    vm.emit(OP_MOVE, rx(3), ry(4));
    vm.emit(OP_BIF_MUL, ry(2), ri(131), rx(3));
    vm.emit(OP_BIF_ADD, rx(3), rx(2), rx(3));
    vm.emit(OP_BIF_REM, rx(3), ri(1000000007), rx(3));
    vm.emit(OP_MOVE, rx(3), ry(2));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(c2_rec));

    uint32_t c2_done = vm.code_len;
    vm.patch_imm(j_c2_empty, static_cast<int32_t>(c2_done));
    vm.emit(OP_PUT_TUPLE, rx(0), {}, {}, 5);
    vm.emit(OP_PUT_ELEM, rx(0), ri(0), ry(0));
    vm.emit(OP_PUT_ELEM, rx(0), ri(1), ry(1));
    vm.emit(OP_PUT_ELEM, rx(0), ri(2), ry(2));
    vm.emit(OP_PUT_ELEM, rx(0), ri(3), ry(3));
    vm.emit(OP_PUT_ELEM, rx(0), ri(4), ry(4));
    vm.emit(OP_DEALLOCATE, {}, {}, {}, 5);
    vm.emit(OP_EXIT, {}, {}, {}, ATOM_OK);

    // Spawn Collector (pid 0) and 10 ring workers (pids 1..10) pointing to Collector
    Term no_args[1] = { TERM_NIL };
    uint32_t col_pid = vm.spawn_proc(fn_collector, no_args, 0, nullptr, 512);
    uint32_t next_pid = col_pid;
    uint32_t head_pid = col_pid;
    for (int i = 0; i < 10; ++i) {
        Term wargs[1] = { make_pid(next_pid) };
        head_pid = vm.spawn_proc(fn_worker, wargs, 1, nullptr, 256);
        next_pid = head_pid;
    }

    // Coordinator pushes 30 interleaved normal & prio messages + 'done' into head_pid
    PCB& head = vm.procs[head_pid];
    for (int i = 1; i <= 30; ++i) {
        Term tup = head.heap.alloc_tuple(3);
        head.heap.set_tuple_elem(tup, 0, (i % 3 == 0) ? make_atom(ATOM_PRIO) : make_atom(ATOM_NORMAL));
        head.heap.set_tuple_elem(tup, 1, make_small(i));
        head.heap.set_tuple_elem(tup, 2, make_small(i * 17 + 5));
        head.mailbox[head.mb_len++] = tup;
    }
    head.mailbox[head.mb_len++] = make_atom(ATOM_DONE);

    vm.run(600000ULL);

    // Verify Collector exited with {PrioSum, NormSum, OrderHash, 10, 20}
    const PCB& col = vm.procs[col_pid];
    if (col.status != PROC_EXITED || !col.heap.is_tuple(col.result)) return 0ULL;
    if (small_val(col.heap.tuple_elem(col.result, 3)) != 10) return 0ULL;
    if (small_val(col.heap.tuple_elem(col.result, 4)) != 20) return 0ULL;

    return vm.hash_vm_state(0x123456789ABCDEF0ULL);
}

uint64_t run_bitstring_pipeline(BeamVM& vm) {
    vm.reset();

    // Decoder actor: X0 = AggPid
    // Packet format (bit-packed):
    //   ver:3/big, flag:1/big, id:12/big, delta:10/little-signed, pay_bytes:6/big,
    //   payload:(pay_bytes*8)/binary, tag:8/big
    // Valid packets require ver == 5, tag == (id ^ pay_bytes ^ 0xA5) & 0xFF, and 0 trailing bits!
    const uint32_t fn_decoder = vm.code_len;
    vm.emit(OP_ALLOCATE, {}, {}, {}, 8);
    // Y0=AggPid, Y1=MatchCtx, Y2=Id, Y3=Delta, Y4=PayBytes, Y5=SubBin, Y6=RejCount, Y7=Flag
    vm.emit(OP_MOVE, rx(0), ry(0));
    vm.emit(OP_MOVE, ri(0), ry(6));

    uint32_t d_rec = vm.code_len;
    uint32_t j_d_wait = vm.emit(OP_LOOP_REC, {}, {}, {}, 0);
    uint32_t j_d_not_done = vm.emit(OP_IS_EQ, rx(0), ra(ATOM_DONE), {}, 0);
    vm.emit(OP_REMOVE_MSG);
    vm.emit(OP_PUT_TUPLE, rx(0), {}, {}, 2);
    vm.emit(OP_PUT_ELEM, rx(0), ri(0), ra(ATOM_DONE));
    vm.emit(OP_PUT_ELEM, rx(0), ri(1), ry(6));
    vm.emit(OP_SEND, ry(0), rx(0));
    vm.emit(OP_DEALLOCATE, {}, {}, {}, 8);
    vm.emit(OP_EXIT, {}, {}, {}, ATOM_OK);

    uint32_t d_bin = vm.code_len;
    vm.patch_imm(j_d_not_done, static_cast<int32_t>(d_bin));
    vm.emit(OP_REMOVE_MSG);
    uint32_t j_d_fail1 = vm.emit(OP_BS_START_MATCH, rx(0), {}, ry(1), 0);
    uint32_t j_d_fail2 = vm.emit(OP_BS_GET_INT, ry(1), ri(3), rx(1), static_cast<int32_t>((BS_BIG | BS_UNSIGNED) << 24));
    uint32_t j_d_fail3 = vm.emit(OP_IS_EQ, rx(1), ri(5), {}, 0); // ver == 5
    uint32_t j_d_fail4 = vm.emit(OP_BS_GET_INT, ry(1), ri(1), ry(7), static_cast<int32_t>((BS_BIG | BS_UNSIGNED) << 24));
    uint32_t j_d_fail5 = vm.emit(OP_BS_GET_INT, ry(1), ri(12), ry(2), static_cast<int32_t>((BS_BIG | BS_UNSIGNED) << 24));
    uint32_t j_d_fail6 = vm.emit(OP_BS_GET_INT, ry(1), ri(10), ry(3), static_cast<int32_t>((BS_LITTLE | BS_SIGNED) << 24));
    uint32_t j_d_fail7 = vm.emit(OP_BS_GET_INT, ry(1), ri(6), ry(4), static_cast<int32_t>((BS_BIG | BS_UNSIGNED) << 24));
    vm.emit(OP_BIF_MUL, ry(4), ri(8), rx(2));
    uint32_t j_d_fail8 = vm.emit(OP_BS_GET_BIN, ry(1), rx(2), ry(5), 0);
    uint32_t j_d_fail9 = vm.emit(OP_BS_GET_INT, ry(1), ri(8), rx(3), static_cast<int32_t>((BS_BIG | BS_UNSIGNED) << 24));
    uint32_t j_d_fail10 = vm.emit(OP_BS_TEST_TAIL, ry(1), ri(0), {}, 0);
    // Verify tag == (id ^ pay_bytes ^ 0xA5) & 0xFF
    vm.emit(OP_BIF_BXOR, ry(2), ry(4), rx(4));
    vm.emit(OP_BIF_BXOR, rx(4), ri(0xA5), rx(4));
    vm.emit(OP_BIF_BAND, rx(4), ri(0xFF), rx(4));
    uint32_t j_d_fail11 = vm.emit(OP_IS_EQ, rx(3), rx(4), {}, 0);

    // Send {data, Id, Delta, Flag, SubBin} to Aggregator
    vm.emit(OP_PUT_TUPLE, rx(0), {}, {}, 5);
    vm.emit(OP_PUT_ELEM, rx(0), ri(0), ra(ATOM_DATA));
    vm.emit(OP_PUT_ELEM, rx(0), ri(1), ry(2));
    vm.emit(OP_PUT_ELEM, rx(0), ri(2), ry(3));
    vm.emit(OP_PUT_ELEM, rx(0), ri(3), ry(7));
    vm.emit(OP_PUT_ELEM, rx(0), ri(4), ry(5));
    vm.emit(OP_SEND, ry(0), rx(0));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(d_rec));

    uint32_t d_fail = vm.code_len;
    uint32_t fail_insns[] = {
        j_d_fail1, j_d_fail2, j_d_fail3, j_d_fail4, j_d_fail5,
        j_d_fail6, j_d_fail7, j_d_fail8, j_d_fail9, j_d_fail10, j_d_fail11
    };
    for (uint32_t idx : fail_insns) {
        if (vm.code[idx].op == OP_BS_GET_INT) {
            vm.patch_imm(idx, vm.code[idx].imm | static_cast<int32_t>(d_fail));
        } else {
            vm.patch_imm(idx, static_cast<int32_t>(d_fail));
        }
    }
    vm.emit(OP_BIF_ADD, ry(6), ri(1), rx(1));
    vm.emit(OP_MOVE, rx(1), ry(6));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(d_rec));

    uint32_t d_wait = vm.code_len;
    vm.patch_imm(j_d_wait, static_cast<int32_t>(d_wait));
    vm.emit(OP_WAIT, {}, {}, {}, static_cast<int32_t>(d_rec));

    // Aggregator actor: accumulates accepted count, delta sum, payload byte sum via subbin match
    const uint32_t fn_agg = vm.code_len;
    vm.emit(OP_ALLOCATE, {}, {}, {}, 6);
    // Y0=AccCount, Y1=DeltaSum, Y2=PayloadSum, Y3=MatchCtx, Y4=RemBytes, Y5=RejCount
    vm.emit(OP_MOVE, ri(0), ry(0));
    vm.emit(OP_MOVE, ri(0), ry(1));
    vm.emit(OP_MOVE, ri(0), ry(2));
    vm.emit(OP_MOVE, ri(0), ry(5));

    uint32_t a_rec = vm.code_len;
    uint32_t j_a_wait = vm.emit(OP_LOOP_REC, {}, {}, {}, 0);
    vm.emit(OP_REMOVE_MSG);
    vm.emit(OP_GET_TUPLE_ELEM, rx(0), ri(0), rx(1));
    uint32_t j_a_not_done = vm.emit(OP_IS_EQ, rx(1), ra(ATOM_DONE), {}, 0);
    vm.emit(OP_GET_TUPLE_ELEM, rx(0), ri(1), ry(5));
    vm.emit(OP_PUT_TUPLE, rx(0), {}, {}, 4);
    vm.emit(OP_PUT_ELEM, rx(0), ri(0), ry(0));
    vm.emit(OP_PUT_ELEM, rx(0), ri(1), ry(1));
    vm.emit(OP_PUT_ELEM, rx(0), ri(2), ry(2));
    vm.emit(OP_PUT_ELEM, rx(0), ri(3), ry(5));
    vm.emit(OP_DEALLOCATE, {}, {}, {}, 6);
    vm.emit(OP_EXIT, {}, {}, {}, ATOM_OK);

    uint32_t a_data = vm.code_len;
    vm.patch_imm(j_a_not_done, static_cast<int32_t>(a_data));
    vm.emit(OP_BIF_ADD, ry(0), ri(1), rx(1));
    vm.emit(OP_MOVE, rx(1), ry(0));
    vm.emit(OP_GET_TUPLE_ELEM, rx(0), ri(2), rx(2));
    vm.emit(OP_BIF_ADD, ry(1), rx(2), rx(2));
    vm.emit(OP_MOVE, rx(2), ry(1));
    vm.emit(OP_GET_TUPLE_ELEM, rx(0), ri(4), rx(3));
    uint32_t j_a_skip = vm.emit(OP_BS_START_MATCH, rx(3), {}, ry(3), 0);

    uint32_t a_byte_loop = vm.code_len;
    uint32_t j_a_bytes_done = vm.emit(OP_BS_GET_INT, ry(3), ri(8), rx(4), static_cast<int32_t>((BS_BIG | BS_UNSIGNED) << 24));
    vm.emit(OP_BIF_ADD, ry(2), rx(4), rx(4));
    vm.emit(OP_MOVE, rx(4), ry(2));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(a_byte_loop));

    uint32_t a_bd = vm.code_len;
    vm.patch_imm(j_a_skip, static_cast<int32_t>(a_bd));
    vm.patch_imm(j_a_bytes_done, vm.code[j_a_bytes_done].imm | static_cast<int32_t>(a_bd));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(a_rec));

    uint32_t a_wait = vm.code_len;
    vm.patch_imm(j_a_wait, static_cast<int32_t>(a_wait));
    vm.emit(OP_WAIT, {}, {}, {}, static_cast<int32_t>(a_rec));

    // Encoder actor: X0 = DecPid. Builds 24 bitstring packets (20 valid, 4 intentionally invalid)
    const uint32_t fn_enc = vm.code_len;
    vm.emit(OP_ALLOCATE, {}, {}, {}, 5);
    // Y0=DecPid, Y1=Idx, Y2=PayBytes, Y3=Bin, Y4=Tag
    vm.emit(OP_MOVE, rx(0), ry(0));
    vm.emit(OP_MOVE, ri(0), ry(1));

    uint32_t e_loop = vm.code_len;
    uint32_t j_e_done = vm.emit(OP_IS_LT, ry(1), ri(24), {}, 0);
    // pay_bytes = (Idx % 5) + 2 (so 2..6 bytes)
    vm.emit(OP_BIF_REM, ry(1), ri(5), rx(1));
    vm.emit(OP_BIF_ADD, rx(1), ri(2), ry(2));
    // total bits = 32 + pay_bytes*8 + 8 = 40 + pay_bytes*8 (+3 trailing bits if Idx==21!)
    vm.emit(OP_BIF_MUL, ry(2), ri(8), rx(1));
    vm.emit(OP_BIF_ADD, rx(1), ri(40), rx(1));
    uint32_t j_no_trail = vm.emit(OP_IS_EQ, ry(1), ri(21), {}, 0);
    vm.emit(OP_BIF_ADD, rx(1), ri(3), rx(1)); // trailing bits for packet 21
    uint32_t e_alloc = vm.code_len;
    vm.patch_imm(j_no_trail, static_cast<int32_t>(e_alloc));
    vm.emit(OP_BS_INIT_BITS, rx(1), {}, ry(3));

    // ver = 5 (except packet 5 uses ver = 4 -> rejected)
    vm.emit(OP_MOVE, ri(5), rx(2));
    uint32_t j_ok_ver = vm.emit(OP_IS_EQ, ry(1), ri(5), {}, 0);
    vm.emit(OP_MOVE, ri(4), rx(2));
    uint32_t e_put_ver = vm.code_len;
    vm.patch_imm(j_ok_ver, static_cast<int32_t>(e_put_ver));
    vm.emit(OP_BS_PUT_INT, ri(0), ri(3), rx(2), BS_BIG | BS_UNSIGNED);
    vm.emit(OP_BIF_BAND, ry(1), ri(1), rx(2));
    vm.emit(OP_BS_PUT_INT, ri(3), ri(1), rx(2), BS_BIG | BS_UNSIGNED);
    // id = 100 + Idx
    vm.emit(OP_BIF_ADD, ry(1), ri(100), rx(2));
    vm.emit(OP_BS_PUT_INT, ri(4), ri(12), rx(2), BS_BIG | BS_UNSIGNED);
    // delta = (Idx * 37 - 300) signed 10-bit little-endian!
    vm.emit(OP_BIF_MUL, ry(1), ri(37), rx(3));
    vm.emit(OP_BIF_SUB, rx(3), ri(300), rx(3));
    vm.emit(OP_BS_PUT_INT, ri(16), ri(10), rx(3), BS_LITTLE | BS_SIGNED);
    vm.emit(OP_BS_PUT_INT, ri(26), ri(6), ry(2), BS_BIG | BS_UNSIGNED);

    // Fill pay_bytes payload bytes at bit offset 32 + k*8
    vm.emit(OP_MOVE, ri(0), rx(4)); // k = 0
    uint32_t e_pay_loop = vm.code_len;
    uint32_t j_e_pay_done = vm.emit(OP_IS_LT, rx(4), ry(2), {}, 0);
    vm.emit(OP_BIF_MUL, rx(4), ri(8), rx(5));
    vm.emit(OP_BIF_ADD, rx(5), ri(32), rx(5)); // bit_pos
    vm.emit(OP_BIF_ADD, ry(1), rx(4), rx(6));
    vm.emit(OP_BIF_MUL, rx(6), ri(19), rx(6));
    vm.emit(OP_BIF_ADD, rx(6), ri(11), rx(6));
    vm.emit(OP_BIF_BAND, rx(6), ri(0xFF), rx(6));
    vm.emit(OP_BS_PUT_INT, rx(5), ri(8), rx(6), BS_BIG | BS_UNSIGNED);
    vm.emit(OP_BIF_ADD, rx(4), ri(1), rx(4));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(e_pay_loop));

    uint32_t e_tag = vm.code_len;
    vm.patch_imm(j_e_pay_done, static_cast<int32_t>(e_tag));
    // tag = ((100 + Idx) ^ pay_bytes ^ 0xA5) & 0xFF (corrupt on Idx == 11 and Idx == 17)
    vm.emit(OP_BIF_ADD, ry(1), ri(100), rx(2));
    vm.emit(OP_BIF_BXOR, rx(2), ry(2), rx(2));
    vm.emit(OP_BIF_BXOR, rx(2), ri(0xA5), rx(2));
    vm.emit(OP_BIF_BAND, rx(2), ri(0xFF), rx(2));
    uint32_t j_tag_ok1 = vm.emit(OP_IS_EQ, ry(1), ri(11), {}, 0);
    vm.emit(OP_BIF_BXOR, rx(2), ri(1), rx(2));
    uint32_t e_tag_c1 = vm.code_len;
    vm.patch_imm(j_tag_ok1, static_cast<int32_t>(e_tag_c1));
    uint32_t j_tag_ok2 = vm.emit(OP_IS_EQ, ry(1), ri(17), {}, 0);
    vm.emit(OP_BIF_BXOR, rx(2), ri(2), rx(2));
    uint32_t e_tag_put = vm.code_len;
    vm.patch_imm(j_tag_ok2, static_cast<int32_t>(e_tag_put));
    vm.emit(OP_BIF_MUL, ry(2), ri(8), rx(5));
    vm.emit(OP_BIF_ADD, rx(5), ri(32), rx(5));
    vm.emit(OP_BS_PUT_INT, rx(5), ri(8), rx(2), BS_BIG | BS_UNSIGNED);

    vm.emit(OP_SEND, ry(0), ry(3));
    vm.emit(OP_BIF_ADD, ry(1), ri(1), rx(1));
    vm.emit(OP_MOVE, rx(1), ry(1));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(e_loop));

    uint32_t e_done = vm.code_len;
    vm.patch_imm(j_e_done, static_cast<int32_t>(e_done));
    vm.emit(OP_SEND, ry(0), ra(ATOM_DONE));
    vm.emit(OP_DEALLOCATE, {}, {}, {}, 5);
    vm.emit(OP_EXIT, {}, {}, {}, ATOM_OK);

    uint32_t agg_pid = vm.spawn_proc(fn_agg, nullptr, 0, nullptr, 512);
    Term dec_args[1] = { make_pid(agg_pid) };
    uint32_t dec_pid = vm.spawn_proc(fn_decoder, dec_args, 1, nullptr, 512);
    Term enc_args[1] = { make_pid(dec_pid) };
    vm.spawn_proc(fn_enc, enc_args, 1, nullptr, 512);

    vm.run(600000ULL);

    const PCB& agg = vm.procs[agg_pid];
    if (agg.status != PROC_EXITED || !agg.heap.is_tuple(agg.result)) return 0ULL;
    // 24 total packets, 4 invalid (5, 11, 17, 21) -> 20 accepted, 4 rejected
    if (small_val(agg.heap.tuple_elem(agg.result, 0)) != 20) return 0ULL;
    if (small_val(agg.heap.tuple_elem(agg.result, 3)) != 4) return 0ULL;

    return vm.hash_vm_state(0x9E3779B97F4A7C15ULL);
}

uint64_t run_gc_closure_mapreduce(BeamVM& vm) {
    vm.reset();

    // Closure function: fn(X, Free0=Mult, Free1=Add) -> (X * Mult + Add) % 10007
    const uint32_t fn_map_cb = vm.code_len;
    vm.emit(OP_BIF_MUL, rx(0), rx(1), rx(3));
    vm.emit(OP_BIF_ADD, rx(3), rx(2), rx(3));
    vm.emit(OP_BIF_REM, rx(3), ri(10007), rx(0));
    vm.emit(OP_RETURN);

    // Worker(ParentPid, Seed, Count): builds cons list of Count elements,
    // maps closure over list allocating cons cells to force private Cheney GC, sums result, sends to Parent!
    const uint32_t fn_worker = vm.code_len;
    vm.emit(OP_ALLOCATE, {}, {}, {}, 6);
    // Y0=ParentPid, Y1=Count, Y2=List, Y3=Fun, Y4=Sum, Y5=Seed
    vm.emit(OP_MOVE, rx(0), ry(0));
    vm.emit(OP_MOVE, rx(1), ry(5));
    vm.emit(OP_MOVE, rx(2), ry(1));
    vm.emit(OP_MOVE, rnil(), ry(2));

    // Create closure capturing Mult=(Seed+3), Add=(Seed*5+1)
    vm.emit(OP_BIF_ADD, ry(5), ri(3), rx(0));
    vm.emit(OP_BIF_MUL, ry(5), ri(5), rx(1));
    vm.emit(OP_BIF_ADD, rx(1), ri(1), rx(1));
    vm.emit(OP_MAKE_FUN, {}, ri(1), ri(2), static_cast<int32_t>(fn_map_cb));
    vm.emit(OP_MOVE, rx(0), ry(3));

    // Build list [1..Count]
    uint32_t b_loop = vm.code_len;
    uint32_t j_b_done = vm.emit(OP_IS_LT, ri(0), ry(1), {}, 0); // if 0 < Y1 continue else done
    vm.emit(OP_PUT_LIST, ry(1), ry(2), rx(0));
    vm.emit(OP_MOVE, rx(0), ry(2));
    vm.emit(OP_BIF_SUB, ry(1), ri(1), rx(0));
    vm.emit(OP_MOVE, rx(0), ry(1));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(b_loop));

    uint32_t b_map = vm.code_len;
    vm.patch_imm(j_b_done, static_cast<int32_t>(b_map));
    vm.emit(OP_MOVE, ri(0), ry(4)); // Sum = 0

    uint32_t m_loop = vm.code_len;
    uint32_t j_m_done = vm.emit(OP_IS_NONEMPTY_LIST, ry(2), {}, {}, 0);
    vm.emit(OP_GET_LIST, ry(2), rx(0), ry(2));
    vm.emit(OP_MOVE, ry(3), rx(1)); // closure in X[arity=1]
    vm.emit(OP_CALL_FUN, {}, {}, {}, 1);
    // Allocate a garbage tuple on heap to stress Cheney GC!
    vm.emit(OP_PUT_TUPLE, rx(2), {}, {}, 3);
    vm.emit(OP_PUT_ELEM, rx(2), ri(0), rx(0));
    vm.emit(OP_PUT_ELEM, rx(2), ri(1), ry(4));
    vm.emit(OP_BIF_ADD, ry(4), rx(0), rx(3));
    vm.emit(OP_MOVE, rx(3), ry(4));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(m_loop));

    uint32_t m_done = vm.code_len;
    vm.patch_imm(j_m_done, static_cast<int32_t>(m_done));
    vm.emit(OP_PUT_TUPLE, rx(0), {}, {}, 2);
    vm.emit(OP_PUT_ELEM, rx(0), ri(0), ry(5));
    vm.emit(OP_PUT_ELEM, rx(0), ri(1), ry(4));
    vm.emit(OP_SEND, ry(0), rx(0));
    vm.emit(OP_DEALLOCATE, {}, {}, {}, 6);
    vm.emit(OP_EXIT, {}, {}, {}, ATOM_OK);

    // Master actor spawns 6 workers via OP_SPAWN and collects 6 replies!
    const uint32_t fn_master = vm.code_len;
    vm.emit(OP_ALLOCATE, {}, {}, {}, 4);
    // Y0=Idx, Y1=TotalSum, Y2=SelfPid, Y3=RecvRem
    vm.emit(OP_SELF, ry(2));
    vm.emit(OP_MOVE, ri(0), ry(0));
    vm.emit(OP_MOVE, ri(0), ry(1));
    vm.emit(OP_MOVE, ri(6), ry(3));

    uint32_t s_loop = vm.code_len;
    uint32_t j_s_done = vm.emit(OP_IS_LT, ry(0), ri(6), {}, 0);
    vm.emit(OP_MOVE, ry(2), rx(0));
    vm.emit(OP_BIF_ADD, ry(0), ri(1), rx(1));
    vm.emit(OP_MOVE, ri(60), rx(2));
    vm.emit(OP_SPAWN, ri(3), rx(3), {}, static_cast<int32_t>(fn_worker));
    vm.emit(OP_BIF_ADD, ry(0), ri(1), rx(0));
    vm.emit(OP_MOVE, rx(0), ry(0));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(s_loop));

    uint32_t r_rec = vm.code_len;
    vm.patch_imm(j_s_done, static_cast<int32_t>(r_rec));
    uint32_t j_r_exit = vm.emit(OP_IS_LT, ri(0), ry(3), {}, 0);
    vm.emit(OP_MOVE, ry(1), rx(0));
    vm.emit(OP_DEALLOCATE, {}, {}, {}, 4);
    vm.emit(OP_EXIT, {}, {}, {}, ATOM_OK);

    uint32_t r_recv = vm.code_len;
    vm.patch_imm(j_r_exit, static_cast<int32_t>(r_recv));
    uint32_t j_r_wait = vm.emit(OP_LOOP_REC, {}, {}, {}, 0);
    vm.emit(OP_REMOVE_MSG);
    vm.emit(OP_GET_TUPLE_ELEM, rx(0), ri(1), rx(1));
    vm.emit(OP_BIF_ADD, ry(1), rx(1), rx(1));
    vm.emit(OP_MOVE, rx(1), ry(1));
    vm.emit(OP_BIF_SUB, ry(3), ri(1), rx(1));
    vm.emit(OP_MOVE, rx(1), ry(3));
    vm.emit(OP_JUMP, {}, {}, {}, static_cast<int32_t>(r_rec));

    uint32_t r_wait = vm.code_len;
    vm.patch_imm(j_r_wait, static_cast<int32_t>(r_wait));
    vm.emit(OP_WAIT, {}, {}, {}, static_cast<int32_t>(r_rec));

    // Spawn Master with small 64-word heap so workers inherit 64-word heaps & trigger Cheney GC!
    uint32_t master_pid = vm.spawn_proc(fn_master, nullptr, 0, nullptr, 64);
    vm.run(600000ULL);

    const PCB& m = vm.procs[master_pid];
    if (m.status != PROC_EXITED || !is_small(m.result)) return 0ULL;
    // Verify at least some workers actually triggered Cheney GC!
    uint32_t total_gc = 0;
    for (uint32_t i = 0; i < vm.num_procs; ++i) total_gc += vm.procs[i].heap.gc_count;
    if (total_gc < 6u) return 0ULL;

    return vm.hash_vm_state(0x243F6A8885A308D3ULL);
}

} // namespace beam
