library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_voltage: array[0..155] of LongInt;
  v_next_voltage: array[0..155] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_board: LongInt;
  v_node: LongInt;
  v_tick: LongInt;
  generated_0: LongInt;
  v_supply: LongInt;
  v_row: LongInt;
  v_column: LongInt;
  v_nv: LongInt;
  generated_1: LongInt;
  v_left: LongInt;
  generated_2: LongInt;
  v_right: LongInt;
  generated_3: LongInt;
  v_up: LongInt;
  generated_4: LongInt;
  v_down: LongInt;
  v_lateral: LongInt;
  v_vertical: LongInt;
  v_capacitance: LongInt;
  v_divisor: LongInt;
  v_drop: LongInt;
begin
  FillChar(v_voltage, SizeOf(v_voltage), 0);
  FillChar(v_next_voltage, SizeOf(v_next_voltage), 0);
  v_digest := 17;
  for v_board := 0 to (53 - 1) do begin
    for v_node := 0 to (156 - 1) do begin
      v_voltage[v_node] := 0;
    end;
    for v_tick := 0 to (152 - 1) do begin
      if ((v_tick mod 41) < 26) then begin
        generated_0 := (950 + (v_board * 17));
      end else begin
        generated_0 := (140 + (v_board * 3));
      end;
      v_supply := generated_0;
      for v_node := 0 to (156 - 1) do begin
        v_row := (v_node div 13);
        v_column := (v_node mod 13);
        v_nv := v_voltage[v_node];
        if (v_column = 0) then begin
          generated_1 := v_supply;
        end else begin
          generated_1 := v_voltage[(v_node - 1)];
        end;
        v_left := generated_1;
        if (v_column = 12) then begin
          generated_2 := 0;
        end else begin
          generated_2 := v_voltage[(v_node + 1)];
        end;
        v_right := generated_2;
        if (v_row = 0) then begin
          generated_3 := v_nv;
        end else begin
          generated_3 := v_voltage[(v_node - 13)];
        end;
        v_up := generated_3;
        if (v_row = 11) then begin
          generated_4 := v_nv;
        end else begin
          generated_4 := v_voltage[(v_node + 13)];
        end;
        v_down := generated_4;
        v_lateral := (1 + (((v_node * 7) + v_board) mod 3));
        v_vertical := (1 + (((v_node * 17) + (v_board * 13)) mod 3));
        v_capacitance := (15 + (((v_board * 19) + (v_node * 5)) mod 21));
        v_divisor := ((v_capacitance + (2 * v_lateral)) + (2 * v_vertical));
        v_next_voltage[v_node] := ((((v_capacitance * v_nv) + (v_lateral * (v_left + v_right))) + (v_vertical * (v_up + v_down))) div v_divisor);
      end;
      for v_node := 0 to (156 - 1) do begin
        v_voltage[v_node] := v_next_voltage[v_node];
      end;
      if ((v_tick mod 7) = 0) then begin
        v_drop := (((v_voltage[36] + (v_voltage[75] * 2)) + (v_voltage[91] * 3)) + (v_voltage[142] * 5));
        v_digest := ((((v_digest * 31) + (17 * v_drop)) + v_tick) mod 16777213);
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
