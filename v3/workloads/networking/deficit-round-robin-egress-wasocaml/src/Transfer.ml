exception StopLoop
exception NextIteration

let v_ringLength = Array.make 1536 0
let v_ringArrival = Array.make 1536 0
let v_head = Array.make 24 0
let v_size = Array.make 24 0
let v_deficit = Array.make 24 0
let v_dropped = Array.make 24 0
let v_transmitted = Array.make 24 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_link = ref (0) in
    while (!v_link < 27) do
      (begin
        let v_queue = ref (0) in
        while (!v_queue < 24) do
          v_head.(!v_queue) <- 0;
          v_size.(!v_queue) <- 0;
          v_deficit.(!v_queue) <- 0;
          v_dropped.(!v_queue) <- 0;
          v_transmitted.(!v_queue) <- 0;
          ();
          v_queue := (!v_queue + 1);
          ();
          ()
        done
      end);
      let v_cursor = ref (0) in
      (begin
        let v_tick = ref (0) in
        while (!v_tick < 553) do
          (begin
            let v_queue = ref (0) in
            while (!v_queue < 24) do
              let v_arrivalCount = ref ((((((!v_queue * 17) + (!v_tick * 19)) + ((!v_tick / 7) * 43)) + (!v_link * 23)) mod 5)) in
              (begin
                let v_arrival = ref (0) in
                while (!v_arrival < !v_arrivalCount) do
                  let v_packet = ref ((53 + (((((!v_tick * 37) + (113 * !v_queue)) + (!v_arrival * 89)) + (!v_link * 61)) mod 1217))) in
                  (if (v_size.(!v_queue) = 64) then begin
                    v_dropped.(!v_queue) <- (v_dropped.(!v_queue) + 1);
                    ()
                  end else begin
                    let v_slot = ref (((64 * !v_queue) + ((v_head.(!v_queue) + v_size.(!v_queue)) mod 64))) in
                    v_ringLength.(!v_slot) <- !v_packet;
                    v_ringArrival.(!v_slot) <- !v_tick;
                    v_size.(!v_queue) <- (v_size.(!v_queue) + 1);
                    ()
                  end);
                  ();
                  v_arrival := (!v_arrival + 1);
                  ();
                  ()
                done
              end);
              ();
              v_queue := (!v_queue + 1);
              ();
              ()
            done
          end);
          let v_capacity = ref ((6589 + (((!v_tick * 137) + (!v_link * 317)) mod 5231))) in
          (begin
            let v_visited = ref (0) in
            while (!v_visited < 24) do
              let v_queue = ref (((!v_cursor + !v_visited) mod 24)) in
              let v_quantum = ref (((170 + (59 * (!v_queue mod 7))) + (!v_link mod 17))) in
              let v_limit = ref ((17 + (!v_queue mod 13))) in
              (if (v_size.(!v_queue) > 0) then begin
                v_deficit.(!v_queue) <- (v_deficit.(!v_queue) + !v_quantum);
                ()
              end else begin
                ()
              end);
              let v_sending = ref (1) in
              (begin
                while ((v_size.(!v_queue) > 0) && (!v_sending = 1)) do
                  let v_slot = ref (((64 * !v_queue) + v_head.(!v_queue))) in
                  let v_age = ref ((!v_tick - v_ringArrival.(!v_slot))) in
                  let v_length = ref (v_ringLength.(!v_slot)) in
                  (if (!v_age > !v_limit) then begin
                    v_dropped.(!v_queue) <- (v_dropped.(!v_queue) + 1);
                    v_head.(!v_queue) <- ((v_head.(!v_queue) + 1) mod 64);
                    v_size.(!v_queue) <- (v_size.(!v_queue) - 1);
                    ()
                  end else begin
                    (if ((!v_length > v_deficit.(!v_queue)) || (!v_length > !v_capacity)) then begin
                      v_sending := 0;
                      ()
                    end else begin
                      v_deficit.(!v_queue) <- (v_deficit.(!v_queue) - !v_length);
                      v_capacity := (!v_capacity - !v_length);
                      v_transmitted.(!v_queue) <- (v_transmitted.(!v_queue) + !v_length);
                      v_digest := (((((31 * !v_digest) + !v_length) + (13 * !v_queue)) + (7 * !v_age)) mod 16777213);
                      v_head.(!v_queue) <- ((v_head.(!v_queue) + 1) mod 64);
                      v_size.(!v_queue) <- (v_size.(!v_queue) - 1);
                      ()
                    end);
                    ()
                  end);
                  ();
                  ()
                done
              end);
              (if (v_size.(!v_queue) = 0) then begin
                v_deficit.(!v_queue) <- 0;
                ()
              end else begin
                ()
              end);
              ();
              v_visited := (!v_visited + 1);
              ();
              ()
            done
          end);
          v_cursor := ((!v_cursor + 1) mod 24);
          ();
          v_tick := (!v_tick + 1);
          ();
          ()
        done
      end);
      (begin
        let v_queue = ref (0) in
        while (!v_queue < 24) do
          v_digest := (((((31 * !v_digest) + v_transmitted.(!v_queue)) + (11 * v_dropped.(!v_queue))) + (7 * v_size.(!v_queue))) mod 16777213);
          ();
          v_queue := (!v_queue + 1);
          ();
          ()
        done
      end);
      ();
      v_link := (!v_link + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
