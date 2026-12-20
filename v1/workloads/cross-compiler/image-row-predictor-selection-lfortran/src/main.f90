program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines.

  integer function image_predictor(mode, a, b, c) result(result_value)
    integer :: mode, a, b, c
    integer :: value, guess, da, db, dc
    value = 0
    if (mode == 1) then
      value = a
    else if (mode == 2) then
      value = b
    else if (mode == 3) then
      value = ((a + b) / 2)
    else if (mode == 4) then
      guess = ((a + b) - c)
      da = (guess - a)
      db = (guess - b)
      dc = (guess - c)
      if (da < 0) then
        da = (0 - da)
      end if
      if (db < 0) then
        db = (0 - db)
      end if
      if (dc < 0) then
        dc = (0 - dc)
      end if
      value = c
      if ((da <= db) .and. (da <= dc)) then
        value = a
      else if (db <= dc) then
        value = b
      end if
    end if
    result_value = value
    return
  end function image_predictor

  integer function benchmark() result(result_value)
    integer :: original(0:4095)
    integer :: residuals(0:4095)
    integer :: restored(0:4095)
    integer :: modes(0:63)
    integer :: digest, frame, pixel, x, y, pattern, row, mode, chosen, winning, col, cost, a, b, c, prediction, error_value
    digest = 17
    frame = 0
    do while (frame < 24)
      pixel = 0
      do while (pixel < 4096)
        x = mod(pixel, 64)
        y = (pixel / 64)
        pattern = mod(((((x * 31) + (y * 43)) + (((x / 9) * (y / 7)) * 71)) + (frame * 41)), 256)
        if (mod((((x / 16) + (y / 17)) + frame), 3) == 0) then
          pattern = mod((((x * 13) + (y * 7)) + (frame * 17)), 256)
        end if
        original(pixel) = pattern
        pixel = (pixel + 1)
      end do
      row = 0
      do while (row < 64)
        mode = 0
        chosen = 0
        winning = 100000
        do while (mode < 5)
          col = 0
          cost = 0
          do while (col < 64)
            pixel = ((row * 64) + col)
            a = 0
            b = 0
            c = 0
            if (col > 0) then
              a = original((pixel - 1))
            end if
            if (row > 0) then
              b = original((pixel - 64))
              if (col > 0) then
                c = original((pixel - 65))
              end if
            end if
            prediction = image_predictor(mode, a, b, c)
            error_value = mod(((original(pixel) - prediction) + 256), 256)
            if (error_value > 127) then
              error_value = (256 - error_value)
            end if
            cost = (cost + error_value)
            col = (col + 1)
          end do
          if (cost < winning) then
            winning = cost
            chosen = mode
          end if
          mode = (mode + 1)
        end do
        modes(row) = chosen
        digest = mix(digest, chosen)
        col = 0
        do while (col < 64)
          pixel = ((row * 64) + col)
          a = 0
          b = 0
          c = 0
          if (col > 0) then
            a = original((pixel - 1))
          end if
          if (row > 0) then
            b = original((pixel - 64))
            if (col > 0) then
              c = original((pixel - 65))
            end if
          end if
          prediction = image_predictor(chosen, a, b, c)
          residuals(pixel) = mod(((original(pixel) - prediction) + 256), 256)
          col = (col + 1)
        end do
        row = (row + 1)
      end do
      pixel = 0
      do while (pixel < 4096)
        a = 0
        b = 0
        c = 0
        if (mod(pixel, 64) > 0) then
          a = restored((pixel - 1))
        end if
        if (pixel >= 64) then
          b = restored((pixel - 64))
          if (mod(pixel, 64) > 0) then
            c = restored((pixel - 65))
          end if
        end if
        mode = modes((pixel / 64))
        prediction = image_predictor(mode, a, b, c)
        restored(pixel) = mod((residuals(pixel) + prediction), 256)
        digest = mix(digest, restored(pixel))
        pixel = (pixel + 1)
      end do
      frame = (frame + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
