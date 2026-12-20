exception StopLoop
exception NextIteration

let v_accepted = Array.make 64 0
let v_waits = Array.make 64 0
let v_active_staff = Array.make 64 0

let rec p_mix argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((!v_digest * 31) + !v_value) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  let v_cycle = ref (0) in
  (begin
    while (!v_cycle < 33) do
      let v_depot = ref (0) in
      (begin
        while (!v_depot < 64) do
          v_accepted.(!v_depot) <- 0;
          v_waits.(!v_depot) <- 0;
          v_active_staff.(!v_depot) <- 0;
          v_depot := (!v_depot + 1);
          ();
          ()
        done
      end);
      let v_minute = ref (0) in
      (begin
        while (!v_minute < 360) do
          v_depot := 0;
          (begin
            while (!v_depot < 64) do
              let v_inbound = ref (((((31 * !v_depot) + (29 * !v_minute)) + ((!v_minute / 17) * !v_cycle)) mod 91)) in
              let v_waiting = ref ((v_waits.(!v_depot) + !v_inbound)) in
              (if ((!v_waiting > 81) && (v_active_staff.(!v_depot) < 6)) then begin
                v_active_staff.(!v_depot) <- (v_active_staff.(!v_depot) + 1);
                ()
              end else begin
                (if ((!v_waiting < 29) && (v_active_staff.(!v_depot) > 0)) then begin
                  v_active_staff.(!v_depot) <- (v_active_staff.(!v_depot) - 1);
                  ()
                end else begin
                  ()
                end);
                ()
              end);
              let v_shipped = ref (((14 + (v_active_staff.(!v_depot) * 6)) + (!v_depot mod 11))) in
              (if (!v_shipped > !v_waiting) then begin
                v_shipped := !v_waiting;
                ()
              end else begin
                ()
              end);
              v_waits.(!v_depot) <- (!v_waiting - !v_shipped);
              (if (v_waits.(!v_depot) > 137) then begin
                v_waits.(!v_depot) <- 137;
                ()
              end else begin
                ()
              end);
              v_accepted.(!v_depot) <- (v_accepted.(!v_depot) + !v_shipped);
              v_depot := (!v_depot + 1);
              ();
              ()
            done
          end);
          v_minute := (!v_minute + 1);
          ();
          ()
        done
      end);
      v_depot := 0;
      (begin
        while (!v_depot < 64) do
          v_digest := (p_mix (!v_digest) (((v_accepted.(!v_depot) + (91 * v_waits.(!v_depot))) + v_active_staff.(!v_depot))));
          v_depot := (!v_depot + 1);
          ();
          ()
        done
      end);
      v_cycle := (!v_cycle + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
