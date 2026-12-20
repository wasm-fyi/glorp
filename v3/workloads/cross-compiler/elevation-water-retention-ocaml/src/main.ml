(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let heights = Array.make 1792 0
let levels = Array.make 1792 0
let heap_cell = Array.make 1792 0
let heap_level = Array.make 1792 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let storm = ref (0) in
    while (!storm < 16) do
      let used = ref (0) in
      let cell = ref (0) in
      while (!cell < 1792) do
        let x = ref ((!cell mod 56)) in
        let y = ref ((!cell / 56)) in
        let height = ref ((30 + ((((!x * 37) + (!y * 19)) + (!storm * 31)) mod 35))) in
        height := (!height + (((((!x / 7) * (!y / 5)) * 19) + (!storm * 13)) mod 107));
        heights.(!cell) <- !height;
        levels.(!cell) <- 0;
        if ((!x = 0) || (!x = 55) || (!y = 0) || (!y = 31)) then begin
          levels.(!cell) <- !height;
          let slot = ref (!used) in
          let sorting = ref (1) in
          while ((!slot > 0) && (!sorting > 0)) do
            let parent = ref (((!slot - 1) / 2)) in
            if (heap_level.(!parent) > !height) then begin
              heap_level.(!slot) <- heap_level.(!parent);
              heap_cell.(!slot) <- heap_cell.(!parent);
              slot := !parent;
            end else begin
              sorting := 0;
            end;
          done;
          heap_level.(!slot) <- !height;
          heap_cell.(!slot) <- !cell;
          used := (!used + 1);
        end;
        cell := (!cell + 1);
      done;
      while (!used > 0) do
        cell := heap_cell.(0);
        let height = ref (heap_level.(0)) in
        used := (!used - 1);
        let replacement = ref (heap_cell.(!used)) in
        let priority = ref (heap_level.(!used)) in
        let slot = ref (0) in
        let sorting = ref (1) in
        while (!sorting > 0) do
          let child = ref (((!slot * 2) + 1)) in
          if (!child >= !used) then begin
            sorting := 0;
          end else begin
            if ((!child + 1) < !used) then begin
              if (heap_level.((!child + 1)) < heap_level.(!child)) then begin
                child := (!child + 1);
              end;
            end;
            if (heap_level.(!child) < !priority) then begin
              heap_level.(!slot) <- heap_level.(!child);
              heap_cell.(!slot) <- heap_cell.(!child);
              slot := !child;
            end else begin
              sorting := 0;
            end;
          end;
        done;
        heap_level.(!slot) <- !priority;
        heap_cell.(!slot) <- !replacement;
        let direction = ref (0) in
        while (!direction < 4) do
          let neighbor = ref (!cell) in
          if ((!direction = 0) && ((!cell mod 56) > 0)) then begin
            neighbor := (!cell - 1);
          end else if ((!direction = 1) && ((!cell mod 56) < 55)) then begin
            neighbor := (!cell + 1);
          end else if ((!direction = 2) && (!cell >= 56)) then begin
            neighbor := (!cell - 56);
          end else if ((!direction = 3) && (!cell < 1736)) then begin
            neighbor := (!cell + 56);
          end;
          if (levels.(!neighbor) = 0) then begin
            let cap = ref (heights.(!neighbor)) in
            if (!cap < !height) then begin
              cap := !height;
            end;
            levels.(!neighbor) <- !cap;
            slot := !used;
            sorting := 1;
            while ((!slot > 0) && (!sorting > 0)) do
              let parent = ref (((!slot - 1) / 2)) in
              if (heap_level.(!parent) > !cap) then begin
                heap_level.(!slot) <- heap_level.(!parent);
                heap_cell.(!slot) <- heap_cell.(!parent);
                slot := !parent;
              end else begin
                sorting := 0;
              end;
            done;
            heap_level.(!slot) <- !cap;
            heap_cell.(!slot) <- !neighbor;
            used := (!used + 1);
          end;
          direction := (!direction + 1);
        done;
      done;
      cell := 0;
      while (!cell < 1792) do
        digest := (mix (!digest) ((levels.(!cell) - heights.(!cell))));
        cell := (!cell + 1);
      done;
      storm := (!storm + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
