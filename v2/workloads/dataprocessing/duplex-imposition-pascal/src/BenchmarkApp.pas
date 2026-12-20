library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_sides: array[0..175] of LongInt;

function v_sheet_page(v_index: LongInt; v_pages: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_sheet_page(v_index: LongInt; v_pages: LongInt): LongInt;
var
  generated_0: LongInt;
begin
  if (v_index < v_pages) then begin
    generated_0 := (v_index + 1);
  end else begin
    generated_0 := 0;
  end;
  Exit(generated_0);
end;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_order: LongInt;
  v_page_count: LongInt;
  v_written: LongInt;
  v_start: LongInt;
  v_left: LongInt;
  generated_0: LongInt;
  v_max_signature: LongInt;
  generated_1: LongInt;
  v_pages: LongInt;
  v_padded: LongInt;
  v_sheet: LongInt;
  v_lo: LongInt;
  v_hi: LongInt;
  v_a: LongInt;
  v_b: LongInt;
  v_c: LongInt;
  v_d: LongInt;
  generated_2: LongInt;
  generated_3: LongInt;
  generated_4: LongInt;
  generated_5: LongInt;
  generated_6: LongInt;
  generated_7: LongInt;
  v_side: LongInt;
begin
  FillChar(v_sides, SizeOf(v_sides), 0);
  v_digest := 17;
  for v_order := 0 to (131 - 1) do begin
    v_page_count := (5 + (((v_order * 47) + ((v_order div 7) * 31)) mod 158));
    v_written := 0;
    v_start := 0;
    while (v_start < v_page_count) do begin
      v_left := (v_page_count - v_start);
      if ((v_order mod 5) < 2) then begin
        generated_0 := 24;
      end else begin
        generated_0 := 32;
      end;
      v_max_signature := generated_0;
      if (v_left < v_max_signature) then begin
        generated_1 := v_left;
      end else begin
        generated_1 := v_max_signature;
      end;
      v_pages := generated_1;
      v_padded := (((v_pages + 3) div 4) * 4);
      for v_sheet := 0 to ((v_padded div 4) - 1) do begin
        v_lo := (v_sheet * 2);
        v_hi := ((v_padded - 1) - v_lo);
        v_a := v_sheet_page(v_hi, v_pages);
        v_b := v_sheet_page(v_lo, v_pages);
        v_c := v_sheet_page((v_lo + 1), v_pages);
        v_d := v_sheet_page((v_hi - 1), v_pages);
        if (v_a = 0) then begin
          generated_2 := 0;
        end else begin
          generated_2 := (v_a + v_start);
        end;
        v_sides[v_written] := generated_2;
        if (v_b = 0) then begin
          generated_3 := 0;
        end else begin
          generated_3 := (v_b + v_start);
        end;
        v_sides[(v_written + 1)] := generated_3;
        if ((v_order mod 3) = 1) then begin
          if (v_d = 0) then begin
            generated_4 := 0;
          end else begin
            generated_4 := (v_d + v_start);
          end;
          v_sides[(v_written + 2)] := generated_4;
          if (v_c = 0) then begin
            generated_5 := 0;
          end else begin
            generated_5 := (v_c + v_start);
          end;
          v_sides[(v_written + 3)] := generated_5;
        end else begin
          if (v_c = 0) then begin
            generated_6 := 0;
          end else begin
            generated_6 := (v_c + v_start);
          end;
          v_sides[(v_written + 2)] := generated_6;
          if (v_d = 0) then begin
            generated_7 := 0;
          end else begin
            generated_7 := (v_d + v_start);
          end;
          v_sides[(v_written + 3)] := generated_7;
        end;
        v_written := (v_written + 4);
      end;
      v_start := (v_start + v_pages);
    end;
    for v_side := 0 to (v_written - 1) do begin
      v_digest := ((((v_digest * 31) + (v_sides[v_side] * 5)) + (v_side mod 4)) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
