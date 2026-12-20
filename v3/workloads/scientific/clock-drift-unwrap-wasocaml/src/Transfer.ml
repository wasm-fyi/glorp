exception StopLoop
exception NextIteration

let v_phase = Array.make 9 0
let v_times = Array.make 9 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_node = ref (0) in
    while (!v_node < 9) do
      v_phase.(!v_node) <- (4030 + (4 * !v_node));
      v_times.(!v_node) <- 0;
      ();
      v_node := (!v_node + 1);
      ();
      ()
    done
  end);
  (begin
    let v_epoch = ref (1) in
    while (!v_epoch < 733) do
      (try
        let v_elapsed = ref ((!v_epoch * 83)) in
        (begin
          let v_node = ref (0) in
          while (!v_node < 9) do
            (try
              (if ((((!v_epoch * 7) + (!v_node * 3)) mod 29) < 4) then begin
                raise NextIteration;
                ()
              end else begin
                ()
              end);
              let v_offset = ref (((4030 + (!v_node * 4)) + ((!v_elapsed * (997 + (2 * !v_node))) / 1000))) in
              let v_jitter = ref (((((!v_epoch * 13) + (!v_node * 7)) mod 9) - 4)) in
              let v_reported = ref (((!v_offset + !v_jitter) mod 4096)) in
              let v_last = ref (v_phase.(!v_node)) in
              let v_expected_ticks = ref ((!v_elapsed - v_times.(!v_node))) in
              let v_prediction = ref ((!v_last + !v_expected_ticks)) in
              let v_delta = ref (((((!v_reported - (!v_prediction mod 4096)) + 6144) mod 4096) - 2048)) in
              let v_current = ref ((!v_prediction + !v_delta)) in
              v_phase.(!v_node) <- !v_current;
              v_times.(!v_node) <- !v_elapsed;
              let v_signal = ref (((((!v_current - !v_last) * 17) + (37 * !v_delta)) + 911)) in
              v_digest := ((((!v_digest * 31) + !v_signal) + !v_node) mod 16777213);
              ()
             with NextIteration -> ());
            v_node := (!v_node + 1);
            ();
            ()
          done
        end);
        ()
       with NextIteration -> ());
      v_epoch := (!v_epoch + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
