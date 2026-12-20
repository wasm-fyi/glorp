library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_local_minute: array[0..418] of LongInt;

function v_utc_offset(v_utc: LongInt; v_spring: LongInt; v_autumn: LongInt): LongInt; forward;
function v_resolve(v_wall: LongInt; v_spring: LongInt; v_autumn: LongInt; v_take_later: Boolean): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_utc_offset(v_utc: LongInt; v_spring: LongInt; v_autumn: LongInt): LongInt;
var
  generated_0: LongInt;
begin
  if ((v_utc >= v_spring) and (v_utc < v_autumn)) then begin
    generated_0 := (-240);
  end else begin
    generated_0 := (-300);
  end;
  Exit(generated_0);
end;

function v_resolve(v_wall: LongInt; v_spring: LongInt; v_autumn: LongInt; v_take_later: Boolean): LongInt;
var
  v_standard: LongInt;
  v_daylight: LongInt;
  v_standard_ok: Boolean;
  v_daylight_ok: Boolean;
begin
  v_standard := (v_wall + 300);
  v_daylight := (v_wall + 240);
  v_standard_ok := ((v_standard + v_utc_offset(v_standard, v_spring, v_autumn)) = v_wall);
  v_daylight_ok := ((v_daylight + v_utc_offset(v_daylight, v_spring, v_autumn)) = v_wall);
  if (v_standard_ok and ((not v_daylight_ok) or v_take_later)) then begin
    Exit(v_standard);
  end;
  if v_daylight_ok then begin
    Exit(v_daylight);
  end;
  Exit((-1));
end;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_airport: LongInt;
  v_spring: LongInt;
  v_autumn: LongInt;
  v_season: LongInt;
  generated_0: LongInt;
  v_transition: LongInt;
  v_slot: LongInt;
  v_delta: LongInt;
  v_row: LongInt;
  v_time: LongInt;
  generated_1: LongInt;
  v_contribution: LongInt;
begin
  FillChar(v_local_minute, SizeOf(v_local_minute), 0);
  v_digest := 17;
  for v_airport := 0 to (31 - 1) do begin
    v_spring := (((65 + (v_airport mod 8)) * 1440) + 420);
    v_autumn := (((302 + (v_airport mod 6)) * 1440) + 360);
    for v_season := 0 to (2 - 1) do begin
      if (v_season = 0) then begin
        generated_0 := (v_spring - 300);
      end else begin
        generated_0 := (v_autumn - 300);
      end;
      v_transition := generated_0;
      for v_slot := 0 to (419 - 1) do begin
        v_delta := (((((v_slot * 119) + ((v_slot div 37) * 31)) + (v_airport * 9)) mod 3201) - 1600);
        v_local_minute[v_slot] := (v_transition + v_delta);
      end;
      for v_row := 0 to (419 - 1) do begin
        v_time := v_resolve(v_local_minute[v_row], v_spring, v_autumn, ((v_row mod 3) = 0));
        if (v_time < 0) then begin
          generated_1 := 19;
        end else begin
          generated_1 := ((v_time mod 1440) + 73);
        end;
        v_contribution := generated_1;
        v_digest := ((((v_digest * 31) + (v_contribution * 3)) + (v_row mod 17)) mod 16777213);
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
