{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Control.Applicative (liftA2)
import Control.Monad (void, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (runExceptT, throwE)
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import Data.IORef
import Data.Word (Word32)

foreign export ccall benchmark :: IO Word32
benchmark :: IO Word32
benchmark = fmap fromIntegral runApplication

runApplication :: IO Int
runApplication = do
  v_summed <- newArray (0, 6304) 0 :: IO (IOUArray Int Int)
  v_squared <- newArray (0, 6304) 0 :: IO (IOUArray Int Int)
  v_sampled <- newArray (0, 6143) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_scan_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_scan_id) (pure (32 :: Int))) $ do
          v_x <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_x) (pure (97 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_x) (pure (0 :: Int)) >>= uncurry (writeArray v_summed)
            liftIO $ liftA2 (,) (readIORef v_x) (pure (0 :: Int)) >>= uncurry (writeArray v_squared)
            liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
            pure ()
          v_y <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_y) (pure (64 :: Int))) $ do
            v_row_sum <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_row_square <- liftIO ((pure (0 :: Int)) >>= newIORef)
            liftIO $ liftA2 (,) (liftA2 (*) (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) (pure (97 :: Int))) (pure (0 :: Int)) >>= uncurry (writeArray v_summed)
            liftIO $ liftA2 (,) (liftA2 (*) (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) (pure (97 :: Int))) (pure (0 :: Int)) >>= uncurry (writeArray v_squared)
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_x
            whileIO (liftA2 (<) (readIORef v_x) (pure (96 :: Int))) $ do
              v_pixel <- liftIO ((liftA2 (+) (pure (126 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (13 :: Int))) (liftA2 (*) (pure (19 :: Int)) (liftA2 quot (readIORef v_y) (pure (11 :: Int))))) (liftA2 (*) (pure (7 :: Int)) (readIORef v_scan_id))) (pure (113 :: Int)))) >>= newIORef)
              ifIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (readIORef v_x) (liftA2 (*) (readIORef v_y) (pure (7 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_scan_id) (pure (2 :: Int))) (pure (13 :: Int)))) (pure (31 :: Int))) (pure (8 :: Int))) (do
                liftIO $ (liftA2 (+) (liftA2 quot (readIORef v_pixel) (pure (3 :: Int))) (liftA2 rem (liftA2 (*) (readIORef v_x) (readIORef v_y)) (pure (19 :: Int)))) >>= writeIORef v_pixel
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (96 :: Int))) (readIORef v_x)) (readIORef v_pixel) >>= uncurry (writeArray v_sampled)
              liftIO $ (liftA2 (+) (readIORef v_row_sum) (readIORef v_pixel)) >>= writeIORef v_row_sum
              liftIO $ (liftA2 (+) (readIORef v_row_square) (liftA2 (*) (readIORef v_pixel) (readIORef v_pixel))) >>= writeIORef v_row_square
              liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) (pure (97 :: Int))) (readIORef v_x)) (pure (1 :: Int))) (liftA2 (+) (readIORef v_row_sum) (((liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (97 :: Int))) (readIORef v_x)) (pure (1 :: Int))) >>= readArray v_summed))) >>= uncurry (writeArray v_summed)
              liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) (pure (97 :: Int))) (readIORef v_x)) (pure (1 :: Int))) (liftA2 (+) (readIORef v_row_square) (((liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (97 :: Int))) (readIORef v_x)) (pure (1 :: Int))) >>= readArray v_squared))) >>= uncurry (writeArray v_squared)
              liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
              pure ()
            liftIO $ (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) >>= writeIORef v_y
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_y
          whileIO (liftA2 (<) (readIORef v_y) (pure (64 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_x
            v_run <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_x) (pure (96 :: Int))) $ do
              v_left <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_right <- liftIO ((pure (96 :: Int)) >>= newIORef)
              v_top <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_bottom <- liftIO ((pure (64 :: Int)) >>= newIORef)
              ifIO (liftA2 (>=) (readIORef v_x) (pure (5 :: Int))) (do
                liftIO $ (liftA2 (-) (readIORef v_x) (pure (5 :: Int))) >>= writeIORef v_left
                pure ()) (do
                pure ())
              ifIO (liftA2 (<) (readIORef v_x) (pure (90 :: Int))) (do
                liftIO $ (liftA2 (+) (readIORef v_x) (pure (6 :: Int))) >>= writeIORef v_right
                pure ()) (do
                pure ())
              ifIO (liftA2 (>=) (readIORef v_y) (pure (4 :: Int))) (do
                liftIO $ (liftA2 (-) (readIORef v_y) (pure (4 :: Int))) >>= writeIORef v_top
                pure ()) (do
                pure ())
              ifIO (liftA2 (<) (readIORef v_y) (pure (59 :: Int))) (do
                liftIO $ (liftA2 (+) (readIORef v_y) (pure (5 :: Int))) >>= writeIORef v_bottom
                pure ()) (do
                pure ())
              v_area <- liftIO ((liftA2 (*) (liftA2 (-) (readIORef v_right) (readIORef v_left)) (liftA2 (-) (readIORef v_bottom) (readIORef v_top))) >>= newIORef)
              v_ul <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_top) (pure (97 :: Int))) (readIORef v_left)) >>= newIORef)
              v_ur <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_top) (pure (97 :: Int))) (readIORef v_right)) >>= newIORef)
              v_ll <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_bottom) (pure (97 :: Int))) (readIORef v_left)) >>= newIORef)
              v_lr <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_bottom) (pure (97 :: Int))) (readIORef v_right)) >>= newIORef)
              v_local_sum <- liftIO ((liftA2 (-) (liftA2 (-) (liftA2 (+) (((readIORef v_lr) >>= readArray v_summed)) (((readIORef v_ul) >>= readArray v_summed))) (((readIORef v_ur) >>= readArray v_summed))) (((readIORef v_ll) >>= readArray v_summed))) >>= newIORef)
              v_local_square <- liftIO ((liftA2 (-) (liftA2 (-) (liftA2 (+) (((readIORef v_lr) >>= readArray v_squared)) (((readIORef v_ul) >>= readArray v_squared))) (((readIORef v_ur) >>= readArray v_squared))) (((readIORef v_ll) >>= readArray v_squared))) >>= newIORef)
              v_avg <- liftIO ((liftA2 quot (readIORef v_local_sum) (readIORef v_area)) >>= newIORef)
              v_spread <- liftIO ((liftA2 (-) (liftA2 quot (readIORef v_local_square) (readIORef v_area)) (liftA2 (*) (readIORef v_avg) (readIORef v_avg))) >>= newIORef)
              v_cut <- liftIO ((liftA2 (-) (readIORef v_avg) (pure (9 :: Int))) >>= newIORef)
              ifIO (liftA2 (>) (readIORef v_spread) (pure (2600 :: Int))) (do
                liftIO $ (liftA2 (-) (readIORef v_avg) (pure (18 :: Int))) >>= writeIORef v_cut
                pure ()) (do
                pure ())
              ifIO (liftA2 (<) (((liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (96 :: Int))) (readIORef v_x)) >>= readArray v_sampled)) (readIORef v_cut)) (do
                liftIO $ (liftA2 (+) (readIORef v_run) (pure (1 :: Int))) >>= writeIORef v_run
                pure ()) (do
                ifIO (liftA2 (>) (readIORef v_run) (pure (0 :: Int))) (do
                  liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (*) (liftA2 (-) (readIORef v_x) (readIORef v_run)) (pure (128 :: Int))) (readIORef v_run)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
                  liftIO $ (pure (0 :: Int)) >>= writeIORef v_run
                  pure ()) (do
                  pure ())
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
              pure ()
            ifIO (liftA2 (>) (readIORef v_run) (pure (0 :: Int))) (do
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (*) (liftA2 (-) (pure (96 :: Int)) (readIORef v_run)) (pure (128 :: Int))) (readIORef v_run)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              pure ()) (do
              pure ())
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (pure (16384 :: Int)) (readIORef v_y)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) >>= writeIORef v_y
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_scan_id) (pure (1 :: Int))) >>= writeIORef v_scan_id
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
