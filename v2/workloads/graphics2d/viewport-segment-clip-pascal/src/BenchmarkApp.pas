library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_endpoints: array[0..1919] of LongInt;

function v_clip(v_x0: LongInt; v_y0: LongInt; v_x1: LongInt; v_y1: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_clip(v_x0: LongInt; v_y0: LongInt; v_x1: LongInt; v_y1: LongInt): LongInt;
var
  v_dx: LongInt;
  v_dy: LongInt;
  v_lower_n: LongInt;
  v_lower_d: LongInt;
  v_upper_n: LongInt;
  v_upper_d: LongInt;
  v_edge: LongInt;
  v_direction: LongInt;
  v_capacity: LongInt;
  v_divisor: LongInt;
  v_numerator: LongInt;
  v_ax: LongInt;
  v_ay: LongInt;
  v_bx: LongInt;
  v_by: LongInt;
begin
  v_dx := (v_x1 - v_x0);
  v_dy := (v_y1 - v_y0);
  v_lower_n := 0;
  v_lower_d := 1;
  v_upper_n := 1;
  v_upper_d := 1;
  for v_edge := 0 to (4 - 1) do begin
    v_direction := 0;
    v_capacity := 0;
    if (v_edge = 0) then begin
      v_direction := (-v_dx);
      v_capacity := v_x0;
    end else begin
      if (v_edge = 1) then begin
        v_direction := v_dx;
        v_capacity := (191 - v_x0);
      end else begin
        if (v_edge = 2) then begin
          v_direction := (-v_dy);
          v_capacity := v_y0;
        end else begin
          v_direction := v_dy;
          v_capacity := (127 - v_y0);
        end;
      end;
    end;
    if (v_direction = 0) then begin
      if (v_capacity < 0) then begin
        Exit(0);
      end;
      Continue;
    end;
    if (v_direction < 0) then begin
      v_divisor := (-v_direction);
      v_numerator := (-v_capacity);
      if ((v_numerator * v_lower_d) > (v_lower_n * v_divisor)) then begin
        v_lower_n := v_numerator;
        v_lower_d := v_divisor;
      end;
    end else begin
      if ((v_capacity * v_upper_d) < (v_upper_n * v_direction)) then begin
        v_upper_n := v_capacity;
        v_upper_d := v_direction;
      end;
    end;
  end;
  if ((v_lower_n * v_upper_d) > (v_upper_n * v_lower_d)) then begin
    Exit(0);
  end;
  v_ax := (((v_x0 * v_lower_d) + (v_dx * v_lower_n)) div v_lower_d);
  v_ay := (((v_y0 * v_lower_d) + (v_dy * v_lower_n)) div v_lower_d);
  v_bx := (((v_x0 * v_upper_d) + (v_dx * v_upper_n)) div v_upper_d);
  v_by := (((v_y0 * v_upper_d) + (v_dy * v_upper_n)) div v_upper_d);
  Exit(((((1 + (13 * v_ax)) + (17 * v_ay)) + (23 * v_bx)) + (31 * v_by)));
end;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_view: LongInt;
  v_line: LongInt;
  v_offset: LongInt;
  v_measured: LongInt;
begin
  FillChar(v_endpoints, SizeOf(v_endpoints), 0);
  v_digest := 17;
  for v_view := 0 to (63 - 1) do begin
    for v_line := 0 to ((1920 div 4) - 1) do begin
      v_offset := (v_line * 4);
      v_endpoints[v_offset] := (((((v_line * 61) + (v_view * 17)) + ((v_line div 37) * 11)) mod 339) - 76);
      v_endpoints[(v_offset + 1)] := ((((v_line * 19) + (v_view * 31)) mod 281) - 70);
      v_endpoints[(v_offset + 2)] := (((((v_line * 23) + (v_view * 47)) + ((v_line div 17) * 3)) mod 340) - 75);
      v_endpoints[(v_offset + 3)] := ((((v_line * 53) + (v_view * 11)) mod 278) - 67);
    end;
    for v_line := 0 to ((1920 div 4) - 1) do begin
      v_offset := (v_line * 4);
      v_measured := v_clip(v_endpoints[v_offset], v_endpoints[(v_offset + 1)], v_endpoints[(v_offset + 2)], v_endpoints[(v_offset + 3)]);
      v_digest := ((((v_digest * 31) + v_measured) + (v_line mod 11)) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
