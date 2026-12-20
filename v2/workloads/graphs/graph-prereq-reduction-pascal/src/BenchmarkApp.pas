library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_direct: array[0..1023] of LongInt;
  v_closure: array[0..1023] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_plan: LongInt;
  v_source: LongInt;
  v_target: LongInt;
  v_relationship: Boolean;
  generated_0: LongInt;
  v_update: LongInt;
  v_child: LongInt;
  v_descendant: LongInt;
  v_step: LongInt;
  v_dependency: LongInt;
  v_covered: Boolean;
begin
  FillChar(v_direct, SizeOf(v_direct), 0);
  FillChar(v_closure, SizeOf(v_closure), 0);
  v_digest := 17;
  for v_plan := 0 to (371 - 1) do begin
    for v_source := 0 to (32 - 1) do begin
      for v_target := 0 to (32 - 1) do begin
        v_relationship := ((v_target > v_source) and ((((((v_source * 13) + (v_target * 19)) + (v_plan * 41)) + (v_source * v_target)) mod 83) < (8 + (v_plan mod 23))));
        if v_relationship then begin
          generated_0 := 1;
        end else begin
          generated_0 := 0;
        end;
        v_direct[((v_source * 32) + v_target)] := generated_0;
        v_closure[((v_source * 32) + v_target)] := v_direct[((v_source * 32) + v_target)];
      end;
    end;
    for v_update := 30 downto 0 do begin
      for v_child := (v_update + 1) to (32 - 1) do begin
        if (v_direct[((v_update * 32) + v_child)] <> 0) then begin
          for v_descendant := (v_child + 1) to (32 - 1) do begin
            if (v_closure[((v_child * 32) + v_descendant)] <> 0) then begin
              v_closure[((v_update * 32) + v_descendant)] := 1;
            end;
          end;
        end;
      end;
    end;
    for v_step := 0 to (32 - 1) do begin
      for v_dependency := (v_step + 1) to (32 - 1) do begin
        if (v_direct[((v_step * 32) + v_dependency)] = 0) then begin
          Continue;
        end;
        v_covered := false;
        for v_child := (v_step + 1) to (v_dependency - 1) do begin
          if ((v_direct[((v_step * 32) + v_child)] <> 0) and (v_closure[((v_child * 32) + v_dependency)] <> 0)) then begin
            v_covered := true;
            Break;
          end;
        end;
        if (not v_covered) then begin
          v_digest := ((((v_digest * 31) + (11 * v_step)) + (17 * v_dependency)) mod 16777213);
        end;
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
