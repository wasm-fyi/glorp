(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let queue_head = Array.make 8 0
let queue_tail = Array.make 8 0
let remaining = Array.make 8193 0
let arrival = Array.make 8193 0
let next_ticket = Array.make 8193 0
let promoted = Array.make 8193 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let desk = ref (0) in
    while (!desk < 34) do
      let queue_id = ref (0) in
      while (!queue_id < 8) do
        queue_head.(!queue_id) <- 0;
        queue_tail.(!queue_id) <- 0;
        queue_id := (!queue_id + 1);
      done;
      let next_id = ref (1) in
      let tick = ref (0) in
      let finished = ref (0) in
      let waiting = ref (0) in
      while (!tick < 4880) do
        if ((((!tick * 19) + (!desk * 17)) mod 13) < 4) then begin
          let ticket = ref (!next_id) in
          next_id := (!next_id + 1);
          queue_id := ((((!ticket * 71) + ((!ticket / 17) * 53)) + (!desk * 31)) mod 8);
          remaining.(!ticket) <- (1 + (((!ticket * 43) + (!desk * 17)) mod 13));
          arrival.(!ticket) <- !tick;
          promoted.(!ticket) <- 0;
          next_ticket.(!ticket) <- 0;
          if (queue_head.(!queue_id) = 0) then begin
            queue_head.(!queue_id) <- !ticket;
          end else begin
            let tail_pos = ref (queue_tail.(!queue_id)) in
            next_ticket.(!tail_pos) <- !ticket;
          end;
          queue_tail.(!queue_id) <- !ticket;
        end;
        queue_id := 7;
        while (!queue_id > 0) do
          let ticket = ref (queue_head.(!queue_id)) in
          if ((!ticket > 0) && ((!tick - arrival.(!ticket)) > (240 - (17 * !queue_id)))) then begin
            queue_head.(!queue_id) <- next_ticket.(!ticket);
            if (queue_head.(!queue_id) = 0) then begin
              queue_tail.(!queue_id) <- 0;
            end;
            next_ticket.(!ticket) <- 0;
            promoted.(!ticket) <- (promoted.(!ticket) + 1);
            let faster = ref ((!queue_id - 1)) in
            if (queue_head.(!faster) = 0) then begin
              queue_head.(!faster) <- !ticket;
            end else begin
              let tail_pos = ref (queue_tail.(!faster)) in
              next_ticket.(!tail_pos) <- !ticket;
            end;
            queue_tail.(!faster) <- !ticket;
          end;
          queue_id := (!queue_id - 1);
        done;
        queue_id := 0;
        let scheduled = ref (0) in
        while ((!queue_id < 8) && (!scheduled = 0)) do
          if (queue_head.(!queue_id) <> 0) then begin
            scheduled := (!queue_id + 1);
          end;
          queue_id := (!queue_id + 1);
        done;
        if (!scheduled > 0) then begin
          queue_id := (!scheduled - 1);
          let ticket = ref (queue_head.(!queue_id)) in
          remaining.(!ticket) <- (remaining.(!ticket) - 1);
          queue_head.(!queue_id) <- next_ticket.(!ticket);
          if (queue_head.(!queue_id) = 0) then begin
            queue_tail.(!queue_id) <- 0;
          end;
          if (remaining.(!ticket) = 0) then begin
            finished := (!finished + 1);
            waiting := ((!waiting + !tick) - arrival.(!ticket));
            digest := (mix (!digest) (!ticket));
            digest := (mix (!digest) (promoted.(!ticket)));
          end else begin
            next_ticket.(!ticket) <- 0;
            if (queue_head.(!queue_id) = 0) then begin
              queue_head.(!queue_id) <- !ticket;
            end else begin
              let tail_pos = ref (queue_tail.(!queue_id)) in
              next_ticket.(!tail_pos) <- !ticket;
            end;
            queue_tail.(!queue_id) <- !ticket;
          end;
        end;
        tick := (!tick + 1);
      done;
      digest := (mix (!digest) (!finished));
      digest := (mix (!digest) (!waiting));
      desk := (!desk + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
