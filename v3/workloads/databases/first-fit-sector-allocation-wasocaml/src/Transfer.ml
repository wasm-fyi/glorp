exception StopLoop
exception NextIteration

let v_occupied = Array.make 640 0
let v_origins = Array.make 71 0
let v_lengths = Array.make 71 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_volume = ref (0) in
    try
      while (!v_volume < 31) do
        (try
          (begin
            let v_i = ref (0) in
            while (!v_i < 640) do
              v_occupied.(!v_i) <- 0;
              ();
              v_i := (!v_i + 1);
              ();
              ()
            done
          end);
          (begin
            let v_handle = ref (0) in
            while (!v_handle < 71) do
              v_lengths.(!v_handle) <- 0;
              ();
              v_handle := (!v_handle + 1);
              ();
              ()
            done
          end);
          (begin
            let v_event = ref (0) in
            try
              while (!v_event < 1196) do
                (try
                  let v_handle = ref (((((!v_event * 19) + ((!v_event / 71) * 17)) + (!v_volume * 11)) mod 71)) in
                  (begin
                    let v_sector = ref (v_origins.(!v_handle)) in
                    while (!v_sector < (v_origins.(!v_handle) + v_lengths.(!v_handle))) do
                      v_occupied.(!v_sector) <- 0;
                      ();
                      v_sector := (!v_sector + 1);
                      ();
                      ()
                    done
                  end);
                  v_lengths.(!v_handle) <- 0;
                  (if (((!v_event + (!v_volume * 7)) mod 11) < 3) then begin
                    v_digest := ((((!v_digest * 31) + !v_handle) + 1) mod 16777213);
                    raise NextIteration;
                    ()
                  end else begin
                    ()
                  end);
                  let v_span = ref ((2 + ((((!v_event * 31) + (!v_volume * 19)) + ((!v_event / 59) * 7)) mod 33))) in
                  let v_free = ref (0) in
                  let v_start = ref ((~-(1))) in
                  (begin
                    let v_sector = ref (0) in
                    try
                      while (!v_sector < 640) do
                        (if (v_occupied.(!v_sector) = 0) then begin
                          v_free := (!v_free + 1);
                          (if (!v_free = !v_span) then begin
                            v_start := ((!v_sector - !v_span) + 1);
                            raise StopLoop;
                            ()
                          end else begin
                            ()
                          end);
                          ()
                        end else begin
                          v_free := 0;
                          ()
                        end);
                        ();
                        v_sector := (!v_sector + 1);
                        ();
                        ()
                      done
                    with StopLoop -> ()
                  end);
                  (if (!v_start >= 0) then begin
                    v_origins.(!v_handle) <- !v_start;
                    v_lengths.(!v_handle) <- !v_span;
                    (begin
                      let v_sector = ref (!v_start) in
                      while (!v_sector < (!v_start + !v_span)) do
                        v_occupied.(!v_sector) <- 1;
                        ();
                        v_sector := (!v_sector + 1);
                        ();
                        ()
                      done
                    end);
                    ()
                  end else begin
                    ()
                  end);
                  v_digest := (((((!v_digest * 31) + (7 * (!v_start + 1))) + (13 * !v_span)) + !v_handle) mod 16777213);
                  ()
                 with NextIteration -> ());
                v_event := (!v_event + 1);
                ();
                ()
              done
            with StopLoop -> ()
          end);
          ()
         with NextIteration -> ());
        v_volume := (!v_volume + 1);
        ();
        ()
      done
    with StopLoop -> ()
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
