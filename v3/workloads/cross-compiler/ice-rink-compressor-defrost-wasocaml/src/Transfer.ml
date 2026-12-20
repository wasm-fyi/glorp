exception StopLoop
exception NextIteration

let v_cooling = Array.make 32 0
let v_evaporator = Array.make 32 0
let v_defrost = Array.make 32 0

let rec p_mix argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((!v_digest * 31) + !v_value) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  let v_week = ref (0) in
  (begin
    while (!v_week < 46) do
      let v_circuit = ref (0) in
      (begin
        while (!v_circuit < 32) do
          v_cooling.(!v_circuit) <- 0;
          v_defrost.(!v_circuit) <- 0;
          v_circuit := (!v_circuit + 1);
          ();
          ()
        done
      end);
      v_circuit := 0;
      (begin
        while (!v_circuit < 32) do
          v_evaporator.(!v_circuit) <- (190 + (((17 * !v_circuit) + (!v_week * 11)) mod 79));
          v_circuit := (!v_circuit + 1);
          ();
          ()
        done
      end);
      let v_clock = ref (0) in
      (begin
        while (!v_clock < 1320) do
          let v_draw = ref (0) in
          v_circuit := 0;
          (begin
            while (!v_circuit < 32) do
              let v_ambient = ref ((1 + ((((9 * (!v_clock / 11)) + (!v_week * 7)) + !v_circuit) mod 7))) in
              (if (((!v_clock + (23 * !v_circuit)) mod 137) = 0) then begin
                v_defrost.(!v_circuit) <- (4 + (!v_circuit mod 7));
                ()
              end else begin
                ()
              end);
              (if (v_defrost.(!v_circuit) > 0) then begin
                v_cooling.(!v_circuit) <- 0;
                v_defrost.(!v_circuit) <- (v_defrost.(!v_circuit) - 1);
                ()
              end else begin
                (if (v_evaporator.(!v_circuit) > (211 + (!v_circuit mod 11))) then begin
                  v_cooling.(!v_circuit) <- 1;
                  ()
                end else begin
                  (if (v_evaporator.(!v_circuit) < (174 + (!v_circuit mod 7))) then begin
                    v_cooling.(!v_circuit) <- 0;
                    ()
                  end else begin
                    ()
                  end);
                  ()
                end);
                ()
              end);
              v_evaporator.(!v_circuit) <- ((v_evaporator.(!v_circuit) + !v_ambient) - (v_cooling.(!v_circuit) * (5 + (!v_circuit mod 6))));
              v_draw := ((!v_draw + (v_cooling.(!v_circuit) * (83 + !v_circuit))) + (v_defrost.(!v_circuit) * 9));
              v_circuit := (!v_circuit + 1);
              ();
              ()
            done
          end);
          (if ((!v_clock mod 13) = 12) then begin
            v_digest := (p_mix (!v_digest) (!v_draw));
            ()
          end else begin
            ()
          end);
          v_clock := (!v_clock + 1);
          ();
          ()
        done
      end);
      v_week := (!v_week + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
