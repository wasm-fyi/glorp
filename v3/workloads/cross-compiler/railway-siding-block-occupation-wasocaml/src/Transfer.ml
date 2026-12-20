exception StopLoop
exception NextIteration

let v_occupied_until = Array.make 64 0
let v_train_runs = Array.make 96 0
let v_reservation = Array.make 96 0

let rec p_mix argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((!v_digest * 31) + !v_value) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  let v_dispatch = ref (0) in
  (begin
    while (!v_dispatch < 48) do
      let v_block_id = ref (0) in
      (begin
        while (!v_block_id < 64) do
          v_occupied_until.(!v_block_id) <- 0;
          v_block_id := (!v_block_id + 1);
          ();
          ()
        done
      end);
      let v_train = ref (0) in
      (begin
        while (!v_train < 96) do
          v_train_runs.(!v_train) <- (((!v_train * 19) + (!v_dispatch * 7)) mod 37);
          v_reservation.(!v_train) <- (1 + (((!v_train * 29) + (!v_dispatch * 5)) mod 23));
          v_train := (!v_train + 1);
          ();
          ()
        done
      end);
      v_train := 0;
      (begin
        while (!v_train < 96) do
          let v_start = ref ((((!v_train * 23) + (!v_dispatch * 11)) mod 61)) in
          let v_time_slot = ref ((v_train_runs.(!v_train) + (!v_train / 7))) in
          let v_span = ref ((2 + (((!v_train * 13) + !v_dispatch) mod 17))) in
          let v_position = ref (0) in
          (begin
            while (!v_position < !v_span) do
              v_block_id := ((!v_start + (!v_position * (1 + (!v_train mod 4)))) mod 64);
              (if (v_occupied_until.(!v_block_id) > !v_time_slot) then begin
                v_time_slot := v_occupied_until.(!v_block_id);
                ()
              end else begin
                ()
              end);
              v_time_slot := ((!v_time_slot + 1) + (v_reservation.(!v_train) mod 4));
              v_occupied_until.(!v_block_id) <- ((!v_time_slot + 2) + v_reservation.(!v_train));
              v_position := (!v_position + 1);
              ();
              ()
            done
          end);
          v_digest := (p_mix (!v_digest) (!v_time_slot));
          v_train := (!v_train + 1);
          ();
          ()
        done
      end);
      v_block_id := 0;
      (begin
        while (!v_block_id < 64) do
          v_digest := (p_mix (!v_digest) (v_occupied_until.(!v_block_id)));
          v_block_id := (!v_block_id + 1);
          ();
          ()
        done
      end);
      v_dispatch := (!v_dispatch + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
