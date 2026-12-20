library BenchmarkApp;

{$mode objfpc}

var
  v_occupancy: array[0..63] of LongInt;
  v_base_section: array[0..63] of LongInt;
  v_revenue: array[0..7] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_issue, v_page, v_service, v_job, v_section, v_needed, v_bid, v_best, v_peak: LongInt;
begin
  FillChar(v_occupancy, SizeOf(v_occupancy), 0);
  FillChar(v_base_section, SizeOf(v_base_section), 0);
  FillChar(v_revenue, SizeOf(v_revenue), 0);
    v_digest := 17;
    v_issue := 0;
    while (v_issue < 71) do begin
      v_page := 0;
      while (v_page < 64) do begin
        v_base_section[v_page] := 0;
        v_occupancy[v_page] := 0;
        v_page := (v_page + 1);
      end;
      v_service := 0;
      while (v_service < 8) do begin
        v_revenue[v_service] := 0;
        v_service := (v_service + 1);
      end;
      v_page := 0;
      while (v_page < 64) do begin
        v_base_section[v_page] := (((3 * v_page) + (11 * v_issue)) mod 8);
        v_occupancy[v_page] := (((17 * v_page) + (13 * v_issue)) mod 40);
        v_page := (v_page + 1);
      end;
      v_job := 0;
      while (v_job < 243) do begin
        v_section := (((v_job * 67) + (19 * v_issue)) mod 8);
        v_needed := (7 + (((v_job * 29) + (v_issue * 7)) mod 37));
        v_bid := (47 + (((v_job * 31) + (v_issue * 13)) mod 204));
        v_best := 64;
        v_peak := 0;
        v_page := 0;
        while (v_page < 64) do begin
          if ((v_base_section[v_page] = v_section) and ((v_occupancy[v_page] + v_needed) <= 100) and (v_occupancy[v_page] >= v_peak)) then begin
            v_peak := v_occupancy[v_page];
            v_best := v_page;
          end;
          v_page := (v_page + 1);
        end;
        if (v_best < 64) then begin
          v_occupancy[v_best] := (v_occupancy[v_best] + v_needed);
          v_revenue[v_section] := (v_revenue[v_section] + (v_needed * v_bid));
        end else begin
          v_revenue[v_section] := (v_revenue[v_section] + (v_bid div 3));
        end;
        v_job := (v_job + 1);
      end;
      v_service := 0;
      while (v_service < 8) do begin
        v_digest := v_mix(v_digest, v_revenue[v_service]);
        v_service := (v_service + 1);
      end;
      v_issue := (v_issue + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
