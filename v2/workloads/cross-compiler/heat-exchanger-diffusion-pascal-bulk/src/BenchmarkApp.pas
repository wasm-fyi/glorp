library BenchmarkApp;

{$mode objfpc}

var
  v_temperatures: array[0..2303] of LongInt;
  v_next_temperature: array[0..2303] of LongInt;
  v_conductivity: array[0..2303] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_experiment, v_cell, v_x, v_y, v_tick, v_here, v_update, v_conduct: LongInt;
begin
  FillChar(v_temperatures, SizeOf(v_temperatures), 0);
  FillChar(v_next_temperature, SizeOf(v_next_temperature), 0);
  FillChar(v_conductivity, SizeOf(v_conductivity), 0);
    v_digest := 17;
    v_experiment := 0;
    while (v_experiment < 18) do begin
      v_cell := 0;
      while (v_cell < 2304) do begin
        v_x := (v_cell mod 48);
        v_y := (v_cell div 48);
        v_temperatures[v_cell] := (1150 + ((((v_x * 19) + (v_y * 31)) + (v_experiment * 37)) mod 630));
        v_conductivity[v_cell] := (1 + ((((v_x div 7) * (v_y div 5)) + v_experiment) mod 4));
        v_cell := (v_cell + 1);
      end;
      v_tick := 0;
      while (v_tick < 32) do begin
        v_cell := 0;
        while (v_cell < 2304) do begin
          v_x := (v_cell mod 48);
          v_y := (v_cell div 48);
          v_here := v_temperatures[v_cell];
          v_update := 0;
          if (v_x > 0) then begin
            v_conduct := (v_conductivity[v_cell] + v_conductivity[(v_cell - 1)]);
            v_update := (v_update + (v_conduct * (v_temperatures[(v_cell - 1)] - v_here)));
          end else begin
            v_update := (v_update + (3 * (500 - v_here)));
          end;
          if (v_x < 47) then begin
            v_conduct := (v_conductivity[v_cell] + v_conductivity[(v_cell + 1)]);
            v_update := (v_update + (v_conduct * (v_temperatures[(v_cell + 1)] - v_here)));
          end else begin
            v_update := (v_update + (3 * (800 - v_here)));
          end;
          if (v_y > 0) then begin
            v_conduct := (v_conductivity[v_cell] + v_conductivity[(v_cell - 48)]);
            v_update := (v_update + (v_conduct * (v_temperatures[(v_cell - 48)] - v_here)));
          end else begin
            v_update := (v_update + (2 * ((3200 + (((v_tick * v_experiment) + (v_x * 31)) mod 440)) - v_here)));
          end;
          if (v_y < 47) then begin
            v_conduct := (v_conductivity[v_cell] + v_conductivity[(v_cell + 48)]);
            v_update := (v_update + (v_conduct * (v_temperatures[(v_cell + 48)] - v_here)));
          end else begin
            v_update := (v_update + (2 * ((2940 + (((v_x * v_experiment) + (v_tick * 17)) mod 390)) - v_here)));
          end;
          v_next_temperature[v_cell] := (v_here + (v_update div 40));
          v_cell := (v_cell + 1);
        end;
        v_cell := 0;
        while (v_cell < 2304) do begin
          v_temperatures[v_cell] := v_next_temperature[v_cell];
          v_cell := (v_cell + 1);
        end;
        v_tick := (v_tick + 1);
      end;
      v_cell := 0;
      while (v_cell < 2304) do begin
        v_digest := v_mix(v_digest, v_temperatures[v_cell]);
        v_cell := (v_cell + 1);
      end;
      v_experiment := (v_experiment + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
