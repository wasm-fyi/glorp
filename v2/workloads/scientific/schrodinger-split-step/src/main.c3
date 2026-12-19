module main;

import split_step;

fn ulong benchmark() @export("benchmark") {
    split_step::SimObservables obs;
    return split_step::run_simulation(&obs);
}
