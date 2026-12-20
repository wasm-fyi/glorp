exception StopLoop
exception NextIteration

let v_remaining = Array.make 384 0
let v_due = Array.make 384 0

let rec benchmark () =
  let v_issued = ref (0) in
  let v_completed = ref (0) in
  let v_expired = ref (0) in
  let v_digest = ref (17) in
  (begin
    let v_tick = ref (0) in
    while (!v_tick < 980) do
      (if ((!v_tick < 900) && ((!v_tick mod 7) < 2)) then begin
        let v_bursts = ref ((if ((!v_tick mod 47) < 4) then 2 else 1)) in
        (begin
          let v_lane = ref (0) in
          while (!v_lane < !v_bursts) do
            v_remaining.(!v_issued) <- (1 + (((!v_tick * 13) + (!v_lane * 3)) mod 7));
            v_due.(!v_issued) <- ((!v_tick + 5) + (((!v_tick * 17) + (!v_lane * 11)) mod 46));
            v_issued := (!v_issued + 1);
            ();
            v_lane := (!v_lane + 1);
            ();
            ()
          done
        end);
        ()
      end else begin
        ()
      end);
      let v_job = ref ((~-(1))) in
      (begin
        let v_i = ref (0) in
        while (!v_i < !v_issued) do
          (if (v_remaining.(!v_i) > 0) then begin
            (if (v_due.(!v_i) < !v_tick) then begin
              v_remaining.(!v_i) <- 0;
              v_expired := (!v_expired + 1);
              ()
            end else begin
              (if ((!v_job < 0) || (v_due.(!v_i) < v_due.(!v_job))) then begin
                v_job := !v_i;
                ()
              end else begin
                ()
              end);
              ()
            end);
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
      (if (!v_job >= 0) then begin
        v_remaining.(!v_job) <- (v_remaining.(!v_job) - 1);
        (if (v_remaining.(!v_job) = 0) then begin
          v_completed := (!v_completed + 1);
          v_digest := ((((!v_digest * 31) + (!v_job * 13)) + !v_tick) mod 16777213);
          ()
        end else begin
          ()
        end);
        ()
      end else begin
        ()
      end);
      ();
      v_tick := (!v_tick + 1);
      ();
      ()
    done
  end);
  ((((!v_digest * 31) + (!v_completed * 17)) + (!v_expired * 43)) mod 16777213)

let () = Callback.register "benchmark" benchmark
