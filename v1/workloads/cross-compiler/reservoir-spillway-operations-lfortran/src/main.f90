program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow.

  integer function benchmark() result(result_value)
    integer :: pool(0:47)
    integer :: previous_release(0:47)
    integer :: capacity(0:47)
    integer :: irrigation_shortfall(0:47)
    integer :: digest, basin, station, day, upstream, storm_cycle, energy, overflow, inflow, demand, stored, reserve, target, release, ramp, remaining, spill, supply, allocation
    digest = 17
    basin = 0
    do while (basin < 24)
      station = 0
      do while (station < 48)
        capacity(station) = (11000 + mod(((station * 1717) + (basin * 1277)), 27001))
        pool(station) = ((capacity(station) * 2) / 3)
        previous_release(station) = 0
        irrigation_shortfall(station) = 0
        station = (station + 1)
      end do
      day = 0
      do while (day < 365)
        upstream = 0
        storm_cycle = mod((((day * 13) + (day / 17)) + (basin * 31)), 97)
        energy = 0
        overflow = 0
        station = 0
        do while (station < 48)
          inflow = mod((((day * 151) + (station * 83)) + (basin * 47)), 989)
          if ((storm_cycle > 78) .and. (mod(((station * 19) + (day * 7)), 39) < 23)) then
            inflow = ((inflow + 1017) + (storm_cycle * 43))
          end if
          demand = (850 + mod((((station * 59) + (basin * 173)) + (day * 23)), 2400))
          stored = ((pool(station) + upstream) + inflow)
          reserve = (capacity(station) / 7)
          target = (((stored - reserve) / 6) + (mod(station, 11) * 73))
          release = target
          ramp = (230 + mod(((station * 17) + (basin * 7)), 200))
          if (release > (previous_release(station) + ramp)) then
            release = (previous_release(station) + ramp)
          end if
          if (release < (previous_release(station) - ramp)) then
            release = (previous_release(station) - ramp)
          end if
          if (release < 0) then
            release = 0
          end if
          if (release > stored) then
            release = stored
          end if
          if (release > 3460) then
            release = 3460
          end if
          remaining = (stored - release)
          spill = 0
          if (remaining > capacity(station)) then
            spill = (remaining - capacity(station))
            remaining = capacity(station)
          end if
          supply = (release + spill)
          if (supply < demand) then
            irrigation_shortfall(station) = ((irrigation_shortfall(station) + demand) - supply)
          end if
          allocation = demand
          if (allocation > (supply / 3)) then
            allocation = (supply / 3)
          end if
          upstream = (supply - allocation)
          energy = (energy + (release * (12 + (remaining / 1024))))
          overflow = (overflow + spill)
          pool(station) = remaining
          previous_release(station) = release
          station = (station + 1)
        end do
        digest = mix(digest, energy)
        digest = mix(digest, overflow)
        day = (day + 1)
      end do
      station = 0
      do while (station < 48)
        digest = mix(digest, pool(station))
        digest = mix(digest, irrigation_shortfall(station))
        station = (station + 1)
      end do
      basin = (basin + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
