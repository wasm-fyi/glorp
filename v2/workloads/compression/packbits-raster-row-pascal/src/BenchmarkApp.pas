library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_scan: array[0..509] of LongInt;
  v_packed: array[0..1023] of LongInt;

function v_run_at(v_start: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_run_at(v_start: LongInt): LongInt;
var
  v_length: LongInt;
begin
  v_length := 1;
  while (((v_length < 128) and ((v_start + v_length) < 510)) and (v_scan[v_start] = v_scan[(v_start + v_length)])) do begin
    Inc(v_length);
  end;
  Exit(v_length);
end;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_row: LongInt;
  v_pixel: LongInt;
  v_band: LongInt;
  generated_0: LongInt;
  v_source: LongInt;
  v_encoded: LongInt;
  v_repeated: LongInt;
  v_literals: LongInt;
  v_i: LongInt;
  v_consumed: LongInt;
  v_decoded: LongInt;
  v_header: LongInt;
  v_iteration_0: LongInt;
  v_value: LongInt;
  v_iteration_1: LongInt;
begin
  FillChar(v_scan, SizeOf(v_scan), 0);
  FillChar(v_packed, SizeOf(v_packed), 0);
  v_digest := 17;
  for v_row := 0 to (131 - 1) do begin
    for v_pixel := 0 to (510 - 1) do begin
      v_band := (((v_pixel div 37) + (v_row * 3)) mod 7);
      if (v_band < 4) then begin
        generated_0 := (((v_band * 39) + (v_row div 9)) mod 256);
      end else begin
        generated_0 := ((((v_pixel * 13) + (v_row * 29)) + (v_pixel div 3)) mod 256);
      end;
      v_scan[v_pixel] := generated_0;
    end;
    v_source := 0;
    v_encoded := 0;
    while (v_source < 510) do begin
      v_repeated := v_run_at(v_source);
      if (v_repeated >= 3) then begin
        v_packed[v_encoded] := (257 - v_repeated);
        v_packed[(v_encoded + 1)] := v_scan[v_source];
        v_encoded := (v_encoded + 2);
        v_source := (v_source + v_repeated);
      end else begin
        v_literals := 0;
        while (((v_literals < 128) and ((v_source + v_literals) < 510)) and (v_run_at((v_source + v_literals)) < 3)) do begin
          Inc(v_literals);
        end;
        v_packed[v_encoded] := (v_literals - 1);
        Inc(v_encoded);
        for v_i := 0 to (v_literals - 1) do begin
          v_packed[(v_encoded + v_i)] := v_scan[(v_source + v_i)];
        end;
        v_encoded := (v_encoded + v_literals);
        v_source := (v_source + v_literals);
      end;
    end;
    v_consumed := 0;
    v_decoded := 0;
    while (v_consumed < v_encoded) do begin
      v_header := v_packed[v_consumed];
      Inc(v_consumed);
      if (v_header >= 129) then begin
        for v_iteration_0 := 0 to ((257 - v_header) - 1) do begin
          v_value := v_packed[v_consumed];
          if (v_scan[v_decoded] <> v_value) then begin
            Exit((-1));
          end;
          v_digest := ((((v_digest * 31) + v_value) + (v_decoded mod 17)) mod 16777213);
          Inc(v_decoded);
        end;
        Inc(v_consumed);
      end else begin
        for v_iteration_1 := 0 to ((v_header + 1) - 1) do begin
          v_value := v_packed[v_consumed];
          if (v_scan[v_decoded] <> v_value) then begin
            Exit((-1));
          end;
          v_digest := ((((v_digest * 31) + v_value) + (v_decoded mod 17)) mod 16777213);
          Inc(v_consumed);
          Inc(v_decoded);
        end;
      end;
    end;
    v_digest := ((((v_digest * 31) + (v_encoded * 7)) + v_decoded) mod 16777213);
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
