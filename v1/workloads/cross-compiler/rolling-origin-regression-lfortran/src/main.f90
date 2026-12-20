program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Fits rolling fixed-point sensor calibration lines, predicting each incoming sample before updating the window.

  integer function benchmark() result(result_value)
    integer :: past_input(0:88)
    integer :: past_output(0:88)
    integer :: digest, channel, n, slot, sx, sy, sxx, sxy, t, input_value, response, variance, covariance, slope, center, origin, forecast, deviation, old_x, old_y
    digest = 17
    channel = 0
    do while (channel < 32)
      n = 0
      slot = 0
      sx = 0
      sy = 0
      sxx = 0
      sxy = 0
      t = 0
      do while (t < 8192)
        input_value = mod((((t * 37) + (channel * 13)) + ((t / 41) * 17)), 128)
        response = ((160 + (input_value * (4 + mod(((t / 641) + channel), 5)))) + mod(((t * 113) + (channel * 31)), 61))
        if (n > 4) then
          variance = ((n * sxx) - (sx * sx))
          covariance = ((n * sxy) - (sx * sy))
          slope = 0
          if (variance > 0) then
            slope = ((4 * covariance) / variance)
          end if
          center = (sy / n)
          origin = (sx / n)
          forecast = (center + ((slope * (input_value - origin)) / 4))
          deviation = (response - forecast)
          if (deviation < 0) then
            deviation = (0 - deviation)
          end if
          digest = mix(digest, (((deviation * 31) + (4 * forecast)) + 8192))
        end if
        if (n == 89) then
          old_x = past_input(slot)
          old_y = past_output(slot)
          sx = (sx - old_x)
          sy = (sy - old_y)
          sxx = (sxx - (old_x * old_x))
          sxy = (sxy - (old_x * old_y))
        else
          n = (n + 1)
        end if
        past_input(slot) = input_value
        past_output(slot) = response
        sx = (sx + input_value)
        sy = (sy + response)
        sxx = (sxx + (input_value * input_value))
        sxy = (sxy + (input_value * response))
        slot = mod((slot + 1), 89)
        t = (t + 1)
      end do
      channel = (channel + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
