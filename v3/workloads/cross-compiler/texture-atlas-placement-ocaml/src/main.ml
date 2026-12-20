(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let columns = Array.make 384 0
let bounds = Array.make 4 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let atlas = ref (0) in
    while (!atlas < 12) do
      let x = ref (0) in
      while (!x < 384) do
        columns.(!x) <- 0;
        x := (!x + 1);
      done;
      let page = ref (0) in
      while (!page < 4) do
        bounds.(!page) <- 0;
        page := (!page + 1);
      done;
      let sprite = ref (0) in
      while (!sprite < 120) do
        let natural_w = ref ((5 + ((((!sprite * 71) + ((!sprite / 9) * 19)) + (!atlas * 31)) mod 29))) in
        let natural_h = ref ((4 + ((((!sprite * 31) + ((!sprite / 11) * 47)) + (!atlas * 17)) mod 31))) in
        let winner_page = ref (4) in
        let winner_x = ref (0) in
        let winner_y = ref (0) in
        let winner_w = ref (0) in
        let winner_h = ref (0) in
        let best = ref (999999) in
        let contact = ref (999999) in
        page := 0;
        while (!page < 4) do
          let rotate = ref (0) in
          while (!rotate < 2) do
            let width = ref (!natural_w) in
            let height = ref (!natural_h) in
            if (!rotate = 1) then begin
              width := !natural_h;
              height := !natural_w;
            end;
            x := 0;
            while ((!x + !width) <= 96) do
              let base = ref (((!page * 96) + !x)) in
              let y = ref (0) in
              let sum = ref (0) in
              let col = ref (0) in
              while (!col < !width) do
                let level = ref (columns.((!base + !col))) in
                if (!level > !y) then begin
                  y := !level;
                end;
                sum := (!sum + !level);
                col := (!col + 1);
              done;
              let top = ref ((!y + !height)) in
              let gap = ref (((!width * !y) - !sum)) in
              if ((!top <= 384) && ((!top < !best) || ((!top = !best) && (!gap < !contact)))) then begin
                best := !top;
                contact := !gap;
                winner_page := !page;
                winner_x := !x;
                winner_y := !y;
                winner_w := !width;
                winner_h := !height;
              end;
              x := (!x + 4);
            done;
            rotate := (!rotate + 1);
          done;
          page := (!page + 1);
        done;
        digest := (mix (!digest) (!winner_page));
        if (!winner_page < 4) then begin
          digest := (mix (!digest) (!winner_x));
          digest := (mix (!digest) (!winner_y));
          digest := (mix (!digest) (((!winner_w * 64) + !winner_h)));
          let col = ref (0) in
          while (!col < !winner_w) do
            columns.((((!winner_page * 96) + !winner_x) + !col)) <- !best;
            col := (!col + 1);
          done;
          if (!best > bounds.(!winner_page)) then begin
            bounds.(!winner_page) <- !best;
          end;
        end;
        sprite := (!sprite + 1);
      done;
      page := 0;
      while (!page < 4) do
        digest := (mix (!digest) (bounds.(!page)));
        page := (!page + 1);
      done;
      atlas := (!atlas + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
