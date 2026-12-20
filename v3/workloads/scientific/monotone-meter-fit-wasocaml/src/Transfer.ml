exception StopLoop
exception NextIteration

let v_sums = Array.make 40 0
let v_weights = Array.make 40 0
let v_spans = Array.make 40 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_meter = ref (0) in
    try
      while (!v_meter < 57) do
        let v_blocks = ref (0) in
        (begin
          let v_reading = ref (0) in
          try
            while (!v_reading < 40) do
              let v_value = ref ((((70 + (!v_reading * (5 + (!v_meter mod 17)))) + (((!v_reading * 37) + (!v_meter * 13)) mod 47)) - 23)) in
              let v_weight = ref ((1 + (((!v_reading * 13) + (!v_meter * 7)) mod 12))) in
              v_sums.(!v_blocks) <- (!v_value * !v_weight);
              v_weights.(!v_blocks) <- !v_weight;
              v_spans.(!v_blocks) <- 1;
              v_blocks := (!v_blocks + 1);
              (begin
                try
                  while (!v_blocks > 1) do
                    let v_current = ref ((!v_blocks - 1)) in
                    let v_previous = ref ((!v_current - 1)) in
                    (if ((v_sums.(!v_previous) * v_weights.(!v_current)) <= (v_sums.(!v_current) * v_weights.(!v_previous))) then begin
                      raise StopLoop;
                      ()
                    end else begin
                      ()
                    end);
                    v_sums.(!v_previous) <- (v_sums.(!v_previous) + v_sums.(!v_current));
                    v_weights.(!v_previous) <- (v_weights.(!v_previous) + v_weights.(!v_current));
                    v_spans.(!v_previous) <- (v_spans.(!v_previous) + v_spans.(!v_current));
                    v_blocks := (!v_blocks - 1);
                    ();
                    ()
                  done
                with StopLoop -> ()
              end);
              ();
              v_reading := (!v_reading + 1);
              ();
              ()
            done
          with StopLoop -> ()
        end);
        let v_sample = ref (0) in
        (begin
          let v_block = ref (0) in
          while (!v_block < !v_blocks) do
            let v_value = ref (((v_sums.(!v_block) * 128) / v_weights.(!v_block))) in
            (begin
              let v_iteration_0 = ref (0) in
              while (!v_iteration_0 < v_spans.(!v_block)) do
                v_digest := ((((!v_digest * 31) + (7 * !v_value)) + (11 * !v_sample)) mod 16777213);
                v_sample := (!v_sample + 1);
                ();
                v_iteration_0 := (!v_iteration_0 + 1);
                ();
                ()
              done
            end);
            ();
            v_block := (!v_block + 1);
            ();
            ()
          done
        end);
        ();
        v_meter := (!v_meter + 1);
        ();
        ()
      done
    with StopLoop -> ()
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
