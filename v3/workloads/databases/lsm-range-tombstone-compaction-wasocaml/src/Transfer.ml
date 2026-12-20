exception StopLoop
exception NextIteration

let v_sequence = Array.make 1536 0
let v_payload = Array.make 1536 0
let v_keyDeletion = Array.make 1536 0
let v_rangeStart = Array.make 97 0
let v_rangeEnd = Array.make 97 0
let v_rangeSequence = Array.make 97 0
let v_active = Array.make 97 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_store = ref (0) in
    while (!v_store < 59) do
      (begin
        let v_key = ref (0) in
        while (!v_key < 1536) do
          v_sequence.(!v_key) <- 0;
          v_payload.(!v_key) <- 0;
          v_keyDeletion.(!v_key) <- 0;
          ();
          v_key := (!v_key + 1);
          ();
          ()
        done
      end);
      (begin
        let v_row = ref (0) in
        while (!v_row < 3590) do
          let v_key = ref (((((!v_row * 301) + ((!v_row / 23) * 69)) + (!v_store * 37)) mod 1536)) in
          let v_version = ref (((1 + (!v_row * 3)) + ((!v_row + !v_store) mod 3))) in
          (if (((!v_row + (!v_store * 7)) mod 11) = 0) then begin
            v_keyDeletion.(!v_key) <- !v_version;
            ()
          end else begin
            v_sequence.(!v_key) <- !v_version;
            v_payload.(!v_key) <- ((((!v_row * 97) + (!v_key * 43)) + (!v_store * 71)) mod 65521);
            ()
          end);
          ();
          v_row := (!v_row + 1);
          ();
          ()
        done
      end);
      (begin
        let v_row = ref (0) in
        while (!v_row < 97) do
          let v_first = ref (((((!v_row * 47) + ((!v_row * !v_row) * 19)) + (!v_store * 17)) mod 1536)) in
          let v_end = ref (((!v_first + 1) + (((!v_row * 173) + (!v_store * 13)) mod 87))) in
          let v_version = ref ((1 + (((113 * !v_row) + (791 * !v_store)) mod 10719))) in
          let v_slot = ref (!v_row) in
          (begin
            while ((!v_slot > 0) && (v_rangeStart.((!v_slot - 1)) > !v_first)) do
              v_rangeStart.(!v_slot) <- v_rangeStart.((!v_slot - 1));
              v_rangeEnd.(!v_slot) <- v_rangeEnd.((!v_slot - 1));
              v_rangeSequence.(!v_slot) <- v_rangeSequence.((!v_slot - 1));
              v_slot := (!v_slot - 1);
              ();
              ()
            done
          end);
          v_rangeStart.(!v_slot) <- !v_first;
          v_rangeEnd.(!v_slot) <- !v_end;
          v_rangeSequence.(!v_slot) <- !v_version;
          ();
          v_row := (!v_row + 1);
          ();
          ()
        done
      end);
      let v_cursor = ref (0) in
      let v_outstanding = ref (0) in
      let v_remaining = ref (0) in
      (begin
        let v_key = ref (0) in
        while (!v_key < 1536) do
          (begin
            while ((!v_cursor < 97) && (v_rangeStart.(!v_cursor) <= !v_key)) do
              v_active.(!v_outstanding) <- !v_cursor;
              v_cursor := (!v_cursor + 1);
              v_outstanding := (!v_outstanding + 1);
              ();
              ()
            done
          end);
          let v_threshold = ref (v_keyDeletion.(!v_key)) in
          let v_keeping = ref (0) in
          (begin
            let v_item = ref (0) in
            while (!v_item < !v_outstanding) do
              let v_span = ref (v_active.(!v_item)) in
              (if (!v_key < v_rangeEnd.(!v_span)) then begin
                v_active.(!v_keeping) <- !v_span;
                v_keeping := (!v_keeping + 1);
                (if (v_rangeSequence.(!v_span) > !v_threshold) then begin
                  v_threshold := v_rangeSequence.(!v_span);
                  ()
                end else begin
                  ()
                end);
                ()
              end else begin
                ()
              end);
              ();
              v_item := (!v_item + 1);
              ();
              ()
            done
          end);
          v_outstanding := !v_keeping;
          (if (v_sequence.(!v_key) > !v_threshold) then begin
            v_remaining := (!v_remaining + 1);
            v_digest := (((((!v_digest * 31) + (!v_key * 23)) + v_payload.(!v_key)) + v_sequence.(!v_key)) mod 16777213);
            ()
          end else begin
            ()
          end);
          ();
          v_key := (!v_key + 1);
          ();
          ()
        done
      end);
      v_digest := (((!v_digest * 31) + !v_remaining) mod 16777213);
      ();
      v_store := (!v_store + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
