(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let head_at = Array.make 256 0
let next_box = Array.make 1025 0
let right_edge = Array.make 1025 0
let top_edge = Array.make 1025 0
let bottom_edge = Array.make 1025 0
let active_box = Array.make 1025 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let floor_id = ref (0) in
    while (!floor_id < 24) do
      let x = ref (0) in
      while (!x < 256) do
        head_at.(!x) <- 0;
        x := (!x + 1);
      done;
      let box = ref (1) in
      while (!box <= 1024) do
        x := ((((!box * 37) + (!floor_id * 43)) + ((!box / 13) * 17)) mod 256);
        let y = ref (((((!box * 79) + (!floor_id * 11)) + ((!box mod 17) * 7)) mod 512)) in
        right_edge.(!box) <- ((!x + 2) + (((!box * 13) + !floor_id) mod 35));
        bottom_edge.(!box) <- !y;
        top_edge.(!box) <- ((!y + 2) + (((!box * 11) + (!floor_id * 17)) mod 50));
        next_box.(!box) <- head_at.(!x);
        head_at.(!x) <- !box;
        box := (!box + 1);
      done;
      let active_count = ref (0) in
      x := 0;
      while (!x < 256) do
        let old = ref (0) in
        let kept = ref (0) in
        while (!old < !active_count) do
          box := active_box.(!old);
          if (right_edge.(!box) > !x) then begin
            active_box.(!kept) <- !box;
            kept := (!kept + 1);
          end;
          old := (!old + 1);
        done;
        active_count := !kept;
        box := head_at.(!x);
        while (!box > 0) do
          let overlaps = ref (0) in
          let covered = ref (0) in
          let i = ref (0) in
          while (!i < !active_count) do
            let other = ref (active_box.(!i)) in
            let y_lo = ref (bottom_edge.(!box)) in
            let y_hi = ref (top_edge.(!box)) in
            if (bottom_edge.(!other) > !y_lo) then begin
              y_lo := bottom_edge.(!other);
            end;
            if (top_edge.(!other) < !y_hi) then begin
              y_hi := top_edge.(!other);
            end;
            if (!y_lo < !y_hi) then begin
              overlaps := (!overlaps + 1);
              let right = ref (right_edge.(!box)) in
              if (right_edge.(!other) < !right) then begin
                right := right_edge.(!other);
              end;
              covered := (!covered + ((!right - !x) * (!y_hi - !y_lo)));
            end;
            i := (!i + 1);
          done;
          digest := (mix (!digest) (!overlaps));
          digest := (mix (!digest) (!covered));
          active_box.(!active_count) <- !box;
          active_count := (!active_count + 1);
          box := next_box.(!box);
        done;
        x := (!x + 1);
      done;
      floor_id := (!floor_id + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
