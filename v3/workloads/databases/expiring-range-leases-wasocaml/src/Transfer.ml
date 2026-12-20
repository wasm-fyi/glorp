exception StopLoop
exception NextIteration

let v_lockedBy = Array.make 576 0
let v_start = Array.make 2401 0
let v_length = Array.make 2401 0
let v_inactiveAt = Array.make 2401 0
let v_timer = Array.make 2496 0
let v_timerNext = Array.make 2401 0
let v_timerLease = Array.make 2401 0

let rec p_revoke argument_lease =
  let v_lease = ref argument_lease in
  (begin
    let v_i = ref (0) in
    while (!v_i < v_length.(!v_lease)) do
      v_lockedBy.((v_start.(!v_lease) + !v_i)) <- 0;
      ();
      v_i := (!v_i + 1);
      ();
      ()
    done
  end);
  v_inactiveAt.(!v_lease) <- 0;
  ()

and p_schedule argument_event argument_owner argument_end =
  let v_event = ref argument_event in
  let v_owner = ref argument_owner in
  let v_end = ref argument_end in
  v_timerNext.(!v_event) <- v_timer.(!v_end);
  v_timerLease.(!v_event) <- !v_owner;
  v_timer.(!v_end) <- !v_event;
  v_inactiveAt.(!v_owner) <- !v_end;
  ()

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_trace = ref (0) in
    while (!v_trace < 31) do
      (begin
        let v_position = ref (0) in
        while (!v_position < 576) do
          v_lockedBy.(!v_position) <- 0;
          ();
          v_position := (!v_position + 1);
          ();
          ()
        done
      end);
      (begin
        let v_event = ref (0) in
        while (!v_event < 2496) do
          v_timer.(!v_event) <- 0;
          ();
          v_event := (!v_event + 1);
          ();
          ()
        done
      end);
      (begin
        let v_request = ref (0) in
        while (!v_request < 2401) do
          v_inactiveAt.(!v_request) <- 0;
          ();
          v_request := (!v_request + 1);
          ();
          ()
        done
      end);
      (begin
        let v_tick = ref (1) in
        while (!v_tick <= 2400) do
          let v_event = ref (v_timer.(!v_tick)) in
          (begin
            while (!v_event <> 0) do
              let v_token = ref (v_timerLease.(!v_event)) in
              (if (v_inactiveAt.(!v_token) = !v_tick) then begin
                ignore (p_revoke (!v_token));
                v_digest := ((((31 * !v_digest) + (3 * !v_token)) + 19) mod 16777213);
                ()
              end else begin
                ()
              end);
              v_event := v_timerNext.(!v_event);
              ();
              ()
            done
          end);
          let v_action = ref (((((!v_tick * 61) + (!v_trace * 17)) + (!v_tick / 19)) mod 13)) in
          let v_previous = ref (((!v_tick - 1) - (((!v_tick * 13) + (!v_trace * 59)) mod 37))) in
          (if (!v_action < 2) then begin
            (if ((!v_previous > 0) && (v_inactiveAt.(!v_previous) > !v_tick)) then begin
              ignore (p_revoke (!v_previous));
              v_digest := ((((31 * !v_digest) + (7 * !v_previous)) + 37) mod 16777213);
              ()
            end else begin
              v_digest := (((31 * !v_digest) + 17) mod 16777213);
              ()
            end);
            ()
          end else begin
            (if (!v_action < 4) then begin
              (if ((!v_previous > 0) && (v_inactiveAt.(!v_previous) > !v_tick)) then begin
                let v_ttl = ref ((3 + (((!v_tick * 17) + (!v_trace * 31)) mod 49))) in
                let v_expires = ref ((v_inactiveAt.(!v_previous) + 1)) in
                (if ((!v_tick + !v_ttl) > !v_expires) then begin
                  v_expires := (!v_tick + !v_ttl);
                  ()
                end else begin
                  ()
                end);
                ignore (p_schedule (!v_tick) (!v_previous) (!v_expires));
                v_digest := ((((31 * !v_digest) + (5 * !v_previous)) + !v_expires) mod 16777213);
                ()
              end else begin
                v_digest := (((31 * !v_digest) + 23) mod 16777213);
                ()
              end);
              ()
            end else begin
              let v_width = ref ((1 + (((!v_tick * 19) + (!v_trace * 3)) mod 23))) in
              let v_offset = ref (((((!v_tick * 37) + (!v_trace * 11)) + ((!v_tick / 71) * 17)) mod (576 - !v_width))) in
              let v_conflict = ref (0) in
              (begin
                let v_i = ref (0) in
                while (!v_i < !v_width) do
                  (if (v_lockedBy.((!v_offset + !v_i)) <> 0) then begin
                    v_conflict := (!v_conflict + 1);
                    ()
                  end else begin
                    ()
                  end);
                  ();
                  v_i := (!v_i + 1);
                  ();
                  ()
                done
              end);
              (if (!v_conflict = 0) then begin
                v_start.(!v_tick) <- !v_offset;
                v_length.(!v_tick) <- !v_width;
                let v_ttl = ref ((5 + (((!v_tick * 31) + (!v_trace * 13)) mod 41))) in
                ignore (p_schedule (!v_tick) (!v_tick) ((!v_tick + !v_ttl)));
                (begin
                  let v_i = ref (0) in
                  while (!v_i < !v_width) do
                    v_lockedBy.((!v_offset + !v_i)) <- !v_tick;
                    ();
                    v_i := (!v_i + 1);
                    ();
                    ()
                  done
                end);
                v_digest := (((((31 * !v_digest) + (11 * !v_width)) + !v_offset) + !v_ttl) mod 16777213);
                ()
              end else begin
                v_digest := ((((31 * !v_digest) + (13 * !v_conflict)) + !v_offset) mod 16777213);
                ()
              end);
              ()
            end);
            ()
          end);
          ();
          v_tick := (!v_tick + 1);
          ();
          ()
        done
      end);
      (begin
        let v_pos = ref (0) in
        while (!v_pos < 576) do
          v_digest := ((((31 * !v_digest) + v_lockedBy.(!v_pos)) + !v_pos) mod 16777213);
          ();
          v_pos := (!v_pos + 1);
          ();
          ()
        done
      end);
      ();
      v_trace := (!v_trace + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
