exception StopLoop
exception NextIteration

let v_begin_at = Array.make 37 0
let v_end_at = Array.make 37 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_request = ref (0) in
    while (!v_request < 551) do
      (try
        let v_size = ref ((1700 + (((!v_request * 31) + ((!v_request / 17) * 41)) mod 9711))) in
        let v_valid = ref (0) in
        (begin
          let v_range_index = ref (0) in
          while (!v_range_index < 37) do
            (try
              let v_span = ref ((17 + (((!v_range_index * 43) + (!v_request * 7)) mod 510))) in
              let v_start = ref ((((!v_range_index * 187) + (!v_request * 301)) mod (!v_size + 870))) in
              let v_finish = ref ((!v_start + !v_span)) in
              (if (((!v_range_index + !v_request) mod 13) = 1) then begin
                v_start := (!v_size - !v_span);
                v_finish := !v_size;
                ()
              end else begin
                (if (((!v_range_index - !v_request) mod 11) = 0) then begin
                  v_finish := !v_size;
                  ()
                end else begin
                  ()
                end);
                ()
              end);
              (if (!v_start >= !v_size) then begin
                raise NextIteration;
                ()
              end else begin
                ()
              end);
              (if (!v_start < 0) then begin
                v_start := 0;
                ()
              end else begin
                ()
              end);
              (if (!v_finish > !v_size) then begin
                v_finish := !v_size;
                ()
              end else begin
                ()
              end);
              let v_slot = ref (!v_valid) in
              (begin
                while ((!v_slot > 0) && (v_begin_at.((!v_slot - 1)) > !v_start)) do
                  v_begin_at.(!v_slot) <- v_begin_at.((!v_slot - 1));
                  v_end_at.(!v_slot) <- v_end_at.((!v_slot - 1));
                  v_slot := (!v_slot - 1);
                  ();
                  ()
                done
              end);
              v_begin_at.(!v_slot) <- !v_start;
              v_end_at.(!v_slot) <- !v_finish;
              v_valid := (!v_valid + 1);
              ()
             with NextIteration -> ());
            v_range_index := (!v_range_index + 1);
            ();
            ()
          done
        end);
        let v_index = ref (0) in
        (begin
          while (!v_index < !v_valid) do
            let v_from = ref (v_begin_at.(!v_index)) in
            let v_to = ref (v_end_at.(!v_index)) in
            v_index := (!v_index + 1);
            (begin
              while ((!v_index < !v_valid) && (v_begin_at.(!v_index) <= !v_to)) do
                (if (v_end_at.(!v_index) > !v_to) then begin
                  v_to := v_end_at.(!v_index);
                  ()
                end else begin
                  ()
                end);
                v_index := (!v_index + 1);
                ();
                ()
              done
            end);
            v_digest := ((((!v_digest * 31) + (3 * !v_from)) + (7 * (!v_to - !v_from))) mod 16777213);
            ();
            ()
          done
        end);
        v_digest := ((((!v_digest * 31) + !v_size) + !v_valid) mod 16777213);
        ()
       with NextIteration -> ());
      v_request := (!v_request + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
