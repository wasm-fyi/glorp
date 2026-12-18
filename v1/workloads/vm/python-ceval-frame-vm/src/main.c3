module main;
import mem;
import object;
import collections;
import frame;
import ceval;
import programs;

fn ulong benchmark() @export("benchmark") {
    object::runtime_reset();
    ceval::ceval_reset_stats();

    PyObj* globals = collections::py_dict_new(16);
    if (globals == null) return 0xDEAD0001;

    PyObj* mod_code = programs::build_driver_module();
    if (mod_code == null) return 0xDEAD0002;

    PyObj* root_frame = frame::py_frame_new(mod_code, globals, null, null, 0, null);
    if (root_frame == null) return 0xDEAD0003;

    PyObj* res = null;
    uint exc = object::EXC_NONE;
    uint st = ceval::eval_frame(root_frame, &res, &exc);

    if (st != ceval::EVAL_RETURN || res == null || res.ob_type != object::PY_INT) {
        return 0xDEAD0004 | ((ulong)exc << 8) | (ulong)st;
    }

    long final_val = res.int_val;

    // Tear down all root references and clear module globals (breaking module->fn->module cycle)
    object::py_decref(res);
    object::py_decref(root_frame);
    object::py_decref(mod_code);
    frame::py_dict_clear(globals);
    object::py_decref(globals);

    // STRICT REFCOUNT LEAK AUDIT: every single allocated PyObject must be reclaimed!
    if (object::g_live_objs != 0) {
        return 0xDEAD000500000000 | (ulong)(uint)object::g_live_objs;
    }

    // Verify all VM subsystems actively executed
    if (ceval::g_yield_count < 2000) return 0xDEAD0006;
    if (ceval::g_exc_catches < 50) return 0xDEAD0007;
    if (collections::g_dict_resizes < 2) return 0xDEAD0008;

    ulong checksum = 0xcbf29ce484222325;
    checksum = mem::mix64(checksum, (ulong)final_val);
    checksum = mem::mix64(checksum, ceval::g_instr_count);
    checksum = mem::mix64(checksum, ceval::g_yield_count);
    checksum = mem::mix64(checksum, ceval::g_frame_calls);
    checksum = mem::mix64(checksum, ceval::g_exc_catches);
    checksum = mem::mix64(checksum, collections::g_dict_resizes);
    checksum = mem::mix64(checksum, object::g_total_allocs);
    checksum = mem::mix64(checksum, object::g_total_deallocs);
    checksum = mem::mix64(checksum, object::g_total_increfs);
    checksum = mem::mix64(checksum, object::g_total_decrefs);
    return checksum;
}
