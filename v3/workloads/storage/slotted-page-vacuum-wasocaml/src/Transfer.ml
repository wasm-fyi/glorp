exception StopLoop
exception NextIteration

let v_page = Array.make 8192 0
let v_offset = Array.make 143 0
let v_length = Array.make 143 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_transaction = ref (0) in
    while (!v_transaction < 107) do
      (try
        let v_cursor = ref (0) in
        (begin
          let v_slot = ref (0) in
          while (!v_slot < 143) do
            let v_bytes = ref ((8 + ((((37 * !v_slot) + (13 * !v_transaction)) + (!v_slot / 11)) mod 47))) in
            v_offset.(!v_slot) <- !v_cursor;
            v_length.(!v_slot) <- !v_bytes;
            (begin
              let v_i = ref (0) in
              while (!v_i < !v_bytes) do
                v_page.(!v_cursor) <- (((((17 * !v_slot) + (29 * !v_i)) + (59 * !v_transaction)) + (!v_i * !v_slot)) mod 251);
                v_cursor := (!v_cursor + 1);
                ();
                v_i := (!v_i + 1);
                ();
                ()
              done
            end);
            ();
            v_slot := (!v_slot + 1);
            ();
            ()
          done
        end);
        (begin
          let v_slot = ref (0) in
          while (!v_slot < 143) do
            (if (((((!v_slot * 37) + (!v_transaction * 11)) + (!v_slot / 7)) mod 59) < 17) then begin
              v_length.(!v_slot) <- 0;
              ()
            end else begin
              ()
            end);
            ();
            v_slot := (!v_slot + 1);
            ();
            ()
          done
        end);
        let v_next = ref (0) in
        (begin
          let v_slot = ref (0) in
          while (!v_slot < 143) do
            (try
              let v_bytes = ref (v_length.(!v_slot)) in
              (if (!v_bytes = 0) then begin
                raise NextIteration;
                ()
              end else begin
                ()
              end);
              let v_from = ref (v_offset.(!v_slot)) in
              (begin
                let v_i = ref (0) in
                while (!v_i < !v_bytes) do
                  v_page.((!v_next + !v_i)) <- v_page.((!v_from + !v_i));
                  ();
                  v_i := (!v_i + 1);
                  ();
                  ()
                done
              end);
              v_offset.(!v_slot) <- !v_next;
              v_next := (!v_next + !v_bytes);
              ()
             with NextIteration -> ());
            v_slot := (!v_slot + 1);
            ();
            ()
          done
        end);
        (begin
          let v_slot = ref (0) in
          while (!v_slot < 143) do
            (if (v_length.(!v_slot) > 0) then begin
              v_digest := (((((31 * !v_digest) + !v_slot) + (11 * v_offset.(!v_slot))) + v_length.(!v_slot)) mod 16777213);
              ()
            end else begin
              ()
            end);
            ();
            v_slot := (!v_slot + 1);
            ();
            ()
          done
        end);
        (begin
          let v_i = ref (0) in
          while (!v_i < !v_next) do
            v_digest := ((((31 * !v_digest) + v_page.(!v_i)) + (!v_i mod 97)) mod 16777213);
            ();
            v_i := (!v_i + 1);
            ();
            ()
          done
        end);
        ()
       with NextIteration -> ());
      v_transaction := (!v_transaction + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
