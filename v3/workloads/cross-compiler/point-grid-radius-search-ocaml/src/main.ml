(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let buckets = Array.make 256 0
let next_point = Array.make 2049 0
let point_x = Array.make 2049 0
let point_y = Array.make 2049 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let survey = ref (0) in
    while (!survey < 28) do
      let slot = ref (0) in
      while (!slot < 256) do
        buckets.(!slot) <- 0;
        slot := (!slot + 1);
      done;
      let entity_id = ref (1) in
      while (!entity_id <= 2048) do
        let x = ref (((((!entity_id * 109) + (((!entity_id / 37) * !survey) * 43)) + (!survey * 71)) mod 1024)) in
        let y = ref (((((!entity_id * 157) + ((!entity_id / 19) * 31)) + (!survey * 37)) mod 1024)) in
        slot := (((!y / 64) * 16) + (!x / 64));
        point_x.(!entity_id) <- !x;
        point_y.(!entity_id) <- !y;
        next_point.(!entity_id) <- buckets.(!slot);
        buckets.(!slot) <- !entity_id;
        entity_id := (!entity_id + 1);
      done;
      let request = ref (0) in
      while (!request < 160) do
        let x = ref (((((!request * 71) + (((!request / 11) * !survey) * 37)) + (!survey * 17)) mod 1024)) in
        let y = ref (((((!request * 193) + ((!request / 17) * 47)) + (!survey * 53)) mod 1024)) in
        let radius = ref ((14 + (((!request * 13) + (!survey * 17)) mod 119))) in
        let cutoff = ref ((!radius * !radius)) in
        let closest = ref ((!cutoff + 1)) in
        let count = ref (0) in
        let low_y = ref (0) in
        let high_y = ref (15) in
        let low_x = ref (0) in
        let high_x = ref (15) in
        if (!x >= !radius) then begin
          low_x := ((!x - !radius) / 64);
        end;
        if (!y >= !radius) then begin
          low_y := ((!y - !radius) / 64);
        end;
        if ((!x + !radius) < 1024) then begin
          high_x := ((!x + !radius) / 64);
        end;
        if ((!y + !radius) < 1024) then begin
          high_y := ((!y + !radius) / 64);
        end;
        let box_y = ref (!low_y) in
        while (!box_y <= !high_y) do
          let box_x = ref (!low_x) in
          while (!box_x <= !high_x) do
            entity_id := buckets.(((16 * !box_y) + !box_x));
            while (!entity_id > 0) do
              let dx = ref ((!x - point_x.(!entity_id))) in
              let dy = ref ((!y - point_y.(!entity_id))) in
              let distance = ref (((!dx * !dx) + (!dy * !dy))) in
              if (!distance <= !cutoff) then begin
                count := (!count + 1);
                if (!distance < !closest) then begin
                  closest := !distance;
                end;
              end;
              entity_id := next_point.(!entity_id);
            done;
            box_x := (!box_x + 1);
          done;
          box_y := (!box_y + 1);
        done;
        digest := (mix (!digest) (!count));
        digest := (mix (!digest) (!closest));
        request := (!request + 1);
      done;
      survey := (!survey + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
