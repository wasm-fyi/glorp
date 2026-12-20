exception StopLoop
exception NextIteration

let v_occupancy = Array.make 64 0
let v_base_section = Array.make 64 0
let v_revenue = Array.make 8 0

let rec p_mix argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((!v_digest * 31) + !v_value) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  let v_issue = ref (0) in
  (begin
    while (!v_issue < 71) do
      let v_page = ref (0) in
      (begin
        while (!v_page < 64) do
          v_base_section.(!v_page) <- 0;
          v_occupancy.(!v_page) <- 0;
          v_page := (!v_page + 1);
          ();
          ()
        done
      end);
      let v_service = ref (0) in
      (begin
        while (!v_service < 8) do
          v_revenue.(!v_service) <- 0;
          v_service := (!v_service + 1);
          ();
          ()
        done
      end);
      v_page := 0;
      (begin
        while (!v_page < 64) do
          v_base_section.(!v_page) <- (((3 * !v_page) + (11 * !v_issue)) mod 8);
          v_occupancy.(!v_page) <- (((17 * !v_page) + (13 * !v_issue)) mod 40);
          v_page := (!v_page + 1);
          ();
          ()
        done
      end);
      let v_job = ref (0) in
      (begin
        while (!v_job < 243) do
          let v_section = ref ((((!v_job * 67) + (19 * !v_issue)) mod 8)) in
          let v_needed = ref ((7 + (((!v_job * 29) + (!v_issue * 7)) mod 37))) in
          let v_bid = ref ((47 + (((!v_job * 31) + (!v_issue * 13)) mod 204))) in
          let v_best = ref (64) in
          let v_peak = ref (0) in
          v_page := 0;
          (begin
            while (!v_page < 64) do
              (if (((v_base_section.(!v_page) = !v_section) && ((v_occupancy.(!v_page) + !v_needed) <= 100)) && (v_occupancy.(!v_page) >= !v_peak)) then begin
                v_peak := v_occupancy.(!v_page);
                v_best := !v_page;
                ()
              end else begin
                ()
              end);
              v_page := (!v_page + 1);
              ();
              ()
            done
          end);
          (if (!v_best < 64) then begin
            v_occupancy.(!v_best) <- (v_occupancy.(!v_best) + !v_needed);
            v_revenue.(!v_section) <- (v_revenue.(!v_section) + (!v_needed * !v_bid));
            ()
          end else begin
            v_revenue.(!v_section) <- (v_revenue.(!v_section) + (!v_bid / 3));
            ()
          end);
          v_job := (!v_job + 1);
          ();
          ()
        done
      end);
      v_service := 0;
      (begin
        while (!v_service < 8) do
          v_digest := (p_mix (!v_digest) (v_revenue.(!v_service)));
          v_service := (!v_service + 1);
          ();
          ()
        done
      end);
      v_issue := (!v_issue + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
