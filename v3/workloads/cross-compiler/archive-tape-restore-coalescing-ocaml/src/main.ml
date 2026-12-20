(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let bucket_head = Array.make 96 0
let chain_next = Array.make 5120 0
let extent_start = Array.make 5120 0
let extent_blocks = Array.make 5120 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let manifest = ref (0) in
    while (!manifest < 24) do
      let tape = ref (0) in
      while (!tape < 96) do
        bucket_head.(!tape) <- 0;
        tape := (!tape + 1);
      done;
      let request = ref (0) in
      while (!request < 5120) do
        tape := ((((!request * 17) + ((!request / 73) * 29)) + (!manifest * 13)) mod 96);
        extent_start.(!request) <- ((((!request * 31) + ((!request / 5) * 17)) + (!manifest * 47)) mod 8200);
        extent_blocks.(!request) <- (1 + (((!request * 13) + (!manifest * 11)) mod 192));
        chain_next.(!request) <- bucket_head.(!tape);
        bucket_head.(!tape) <- (!request + 1);
        request := (!request + 1);
      done;
      tape := 0;
      while (!tape < 96) do
        let pending = ref (bucket_head.(!tape)) in
        let sorted = ref (0) in
        while (!pending > 0) do
          request := (!pending - 1);
          pending := chain_next.(!request);
          let previous = ref (0) in
          let cursor = ref (!sorted) in
          let insert = ref (1) in
          while ((!cursor > 0) && (!insert > 0)) do
            if (extent_start.((!cursor - 1)) > extent_start.(!request)) then begin
              insert := 0;
            end else begin
              previous := !cursor;
              cursor := chain_next.((!cursor - 1));
            end;
          done;
          chain_next.(!request) <- !cursor;
          if (!previous = 0) then begin
            sorted := (!request + 1);
          end else begin
            chain_next.((!previous - 1)) <- (!request + 1);
          end;
        done;
        let seek = ref (0) in
        let blocks = ref (0) in
        let reads = ref (0) in
        let left = ref (0) in
        let right = ref (0) in
        let cursor = ref (!sorted) in
        while (!cursor > 0) do
          let start = ref (extent_start.((!cursor - 1))) in
          let extent_end = ref ((!start + extent_blocks.((!cursor - 1)))) in
          if ((!reads = 0) || (!start > (!right + 31)) || ((!extent_end - !left) > 528)) then begin
            if (!reads > 0) then begin
              blocks := ((!blocks + !right) - !left);
            end;
            if (!start > !right) then begin
              seek := ((!seek + !start) - !right);
            end;
            left := !start;
            right := !extent_end;
            reads := (!reads + 1);
          end else if (!extent_end > !right) then begin
            right := !extent_end;
          end;
          cursor := chain_next.((!cursor - 1));
        done;
        if (!reads > 0) then begin
          blocks := ((!blocks + !right) - !left);
        end;
        digest := (mix (!digest) (!seek));
        digest := (mix (!digest) (!blocks));
        digest := (mix (!digest) (!reads));
        tape := (!tape + 1);
      done;
      manifest := (!manifest + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
