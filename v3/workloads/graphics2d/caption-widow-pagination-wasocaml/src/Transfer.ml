exception StopLoop
exception NextIteration

let v_page_lines = Array.make 256 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_chapter = ref (0) in
    while (!v_chapter < 47) do
      (try
        let v_page = ref (0) in
        let v_occupied = ref (0) in
        let v_max_lines = ref ((29 + (!v_chapter mod 12))) in
        (begin
          let v_paragraph = ref (0) in
          while (!v_paragraph < 150) do
            (try
              let v_lines = ref ((2 + ((((!v_paragraph * 17) + ((!v_paragraph / 7) * 29)) + (!v_chapter * 17)) mod 52))) in
              (begin
                while (!v_lines > 0) do
                  (try
                    let v_left = ref ((!v_max_lines - !v_occupied)) in
                    (if (!v_left < 2) then begin
                      v_page_lines.(!v_page) <- !v_occupied;
                      v_page := (!v_page + 1);
                      v_occupied := 0;
                      raise NextIteration;
                      ()
                    end else begin
                      ()
                    end);
                    (if (!v_lines <= !v_left) then begin
                      v_occupied := (!v_occupied + !v_lines);
                      v_lines := 0;
                      ()
                    end else begin
                      let v_take = ref ((if ((!v_lines - !v_left) = 1) then (!v_left - 1) else !v_left)) in
                      (if (!v_take >= 2) then begin
                        v_occupied := (!v_occupied + !v_take);
                        v_lines := (!v_lines - !v_take);
                        ()
                      end else begin
                        ()
                      end);
                      v_page_lines.(!v_page) <- !v_occupied;
                      v_page := (!v_page + 1);
                      v_occupied := 0;
                      ()
                    end);
                    ()
                   with NextIteration -> ());
                  ()
                done
              end);
              (if ((!v_occupied > 0) && (!v_occupied < !v_max_lines)) then begin
                v_occupied := (!v_occupied + 1);
                ()
              end else begin
                ()
              end);
              ()
             with NextIteration -> ());
            v_paragraph := (!v_paragraph + 1);
            ();
            ()
          done
        end);
        v_page_lines.(!v_page) <- !v_occupied;
        (begin
          let v_index = ref (0) in
          while (!v_index < (!v_page + 1)) do
            v_digest := ((((!v_digest * 31) + (13 * v_page_lines.(!v_index))) + !v_index) mod 16777213);
            ();
            v_index := (!v_index + 1);
            ();
            ()
          done
        end);
        ()
       with NextIteration -> ());
      v_chapter := (!v_chapter + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
