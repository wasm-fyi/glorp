library BenchmarkApp;

{$mode objfpc}

var
  v_estimate: array[0..287] of LongInt;
  v_target_signal: array[0..287] of LongInt;
  v_diagonal: array[0..287] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_sweep_group, v_cell, v_pass_id, v_residual, v_coefficient: LongInt;
begin
  FillChar(v_estimate, SizeOf(v_estimate), 0);
  FillChar(v_target_signal, SizeOf(v_target_signal), 0);
  FillChar(v_diagonal, SizeOf(v_diagonal), 0);
    v_digest := 17;
    v_sweep_group := 0;
    while (v_sweep_group < 20) do begin
      v_cell := 0;
      while (v_cell < 288) do begin
        v_target_signal[v_cell] := (900 + ((((v_cell * 193) + ((v_cell div 19) * 37)) + (v_sweep_group * 79)) mod 2800));
        v_diagonal[v_cell] := (15 + (((v_cell * 11) + v_sweep_group) mod 8));
        v_estimate[v_cell] := 0;
        v_cell := (v_cell + 1);
      end;
      v_pass_id := 0;
      while (v_pass_id < 40) do begin
        v_cell := 0;
        while (v_cell < 288) do begin
          v_residual := (32 * v_target_signal[v_cell]);
          if ((v_cell mod 24) > 0) then begin
            v_residual := (v_residual + (2 * v_estimate[(v_cell - 1)]));
          end;
          if ((v_cell mod 24) < 23) then begin
            v_residual := (v_residual + v_estimate[(v_cell + 1)]);
          end;
          if (v_cell >= 24) then begin
            v_residual := (v_residual + (3 * v_estimate[(v_cell - 24)]));
          end;
          if (v_cell < 264) then begin
            v_residual := (v_residual + (2 * v_estimate[(v_cell + 24)]));
          end;
          v_coefficient := v_diagonal[v_cell];
          v_estimate[v_cell] := (v_residual div v_coefficient);
          v_cell := (v_cell + 1);
        end;
        v_pass_id := (v_pass_id + 1);
      end;
      v_cell := 0;
      while (v_cell < 288) do begin
        v_residual := (32 * v_target_signal[v_cell]);
        if ((v_cell mod 24) > 0) then begin
          v_residual := (v_residual + (2 * v_estimate[(v_cell - 1)]));
        end;
        if ((v_cell mod 24) < 23) then begin
          v_residual := (v_residual + v_estimate[(v_cell + 1)]);
        end;
        if (v_cell >= 24) then begin
          v_residual := (v_residual + (3 * v_estimate[(v_cell - 24)]));
        end;
        if (v_cell < 264) then begin
          v_residual := (v_residual + (2 * v_estimate[(v_cell + 24)]));
        end;
        v_digest := v_mix(v_digest, v_estimate[v_cell]);
        v_digest := v_mix(v_digest, ((v_residual - (v_diagonal[v_cell] * v_estimate[v_cell])) + 256));
        v_cell := (v_cell + 1);
      end;
      v_sweep_group := (v_sweep_group + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
