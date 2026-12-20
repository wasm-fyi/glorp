program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers.

  integer function benchmark() result(result_value)
    integer :: calibration(0:63)
    integer :: filtered(0:63)
    integer :: state_at(0:63)
    integer :: persistence(0:63)
    integer :: faults(0:63)
    integer :: digest, installation, station, t, phase, signal, smoothed, state, goal_state, center, timer
    digest = 17
    installation = 0
    do while (installation < 28)
      station = 0
      do while (station < 64)
        calibration(station) = (100 + mod(((station * 97) + (installation * 71)), 281))
        filtered(station) = calibration(station)
        state_at(station) = 0
        persistence(station) = 0
        faults(station) = 0
        station = (station + 1)
      end do
      t = 0
      do while (t < 768)
        station = 0
        do while (station < 64)
          phase = mod((((t * 17) + (station * 31)) + (installation * 71)), 157)
          signal = ((calibration(station) + mod((((t * 71) + ((t / 27) * 19)) + (station * 31)), 67)) - 31)
          if (phase > 91) then
            signal = ((signal + 81) + mod(((phase * 13) + (station * 17)), 61))
          end if
          if (mod((((station * 47) + (installation * 37)) + (t * 31)), 87) < 3) then
            faults(station) = (faults(station) + 1)
          else
            smoothed = (((filtered(station) * 3) + signal) / 4)
            filtered(station) = smoothed
            state = state_at(station)
            goal_state = state
            center = calibration(station)
            if ((state == 0) .and. (smoothed >= (center + 62))) then
              goal_state = 1
            else if ((state == 1) .and. (smoothed >= (center + 94))) then
              goal_state = 2
            else if ((state == 2) .and. (smoothed < (center + 75))) then
              goal_state = 1
            else if ((state == 1) .and. (smoothed < (center + 45))) then
              goal_state = 0
            end if
            if (state /= goal_state) then
              timer = (persistence(station) + 1)
              persistence(station) = timer
              if (timer >= (2 + mod(station, 5))) then
                state_at(station) = goal_state
                persistence(station) = 0
                digest = mix(digest, (((192 * t) + (3 * station)) + goal_state))
              end if
            else
              persistence(station) = 0
            end if
          end if
          station = (station + 1)
        end do
        t = (t + 1)
      end do
      station = 0
      do while (station < 64)
        digest = mix(digest, faults(station))
        digest = mix(digest, filtered(station))
        station = (station + 1)
      end do
      installation = (installation + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
