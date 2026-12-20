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
  v_original <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_residuals <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_restored <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_modes <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_image_predictor p_mode p_a p_b p_c = fmap (either id id) . runExceptT $ do
        v_mode <- liftIO (newIORef p_mode)
        v_a <- liftIO (newIORef p_a)
        v_b <- liftIO (newIORef p_b)
        v_c <- liftIO (newIORef p_c)
        v_value <- liftIO ((pure (0 :: Int)) >>= newIORef)
        ifIO (liftA2 (==) (readIORef v_mode) (pure (1 :: Int))) (do
          liftIO $ (readIORef v_a) >>= writeIORef v_value
          pure ()) (do
          ifIO (liftA2 (==) (readIORef v_mode) (pure (2 :: Int))) (do
            liftIO $ (readIORef v_b) >>= writeIORef v_value
            pure ()) (do
            ifIO (liftA2 (==) (readIORef v_mode) (pure (3 :: Int))) (do
              liftIO $ (liftA2 quot (liftA2 (+) (readIORef v_a) (readIORef v_b)) (pure (2 :: Int))) >>= writeIORef v_value
              pure ()) (do
              ifIO (liftA2 (==) (readIORef v_mode) (pure (4 :: Int))) (do
                v_guess <- liftIO ((liftA2 (-) (liftA2 (+) (readIORef v_a) (readIORef v_b)) (readIORef v_c)) >>= newIORef)
                v_da <- liftIO ((liftA2 (-) (readIORef v_guess) (readIORef v_a)) >>= newIORef)
                v_db <- liftIO ((liftA2 (-) (readIORef v_guess) (readIORef v_b)) >>= newIORef)
                v_dc <- liftIO ((liftA2 (-) (readIORef v_guess) (readIORef v_c)) >>= newIORef)
                ifIO (liftA2 (<) (readIORef v_da) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 (-) (pure (0 :: Int)) (readIORef v_da)) >>= writeIORef v_da
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (<) (readIORef v_db) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 (-) (pure (0 :: Int)) (readIORef v_db)) >>= writeIORef v_db
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (<) (readIORef v_dc) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 (-) (pure (0 :: Int)) (readIORef v_dc)) >>= writeIORef v_dc
                  pure ()) (do
                  pure ())
                liftIO $ (readIORef v_c) >>= writeIORef v_value
                ifIO (((liftA2 (<=) (readIORef v_da) (readIORef v_db)) >>= \pass -> if pass then (liftA2 (<=) (readIORef v_da) (readIORef v_dc)) else pure False)) (do
                  liftIO $ (readIORef v_a) >>= writeIORef v_value
                  pure ()) (do
                  ifIO (liftA2 (<=) (readIORef v_db) (readIORef v_dc)) (do
                    liftIO $ (readIORef v_b) >>= writeIORef v_value
                    pure ()) (do
                    pure ())
                  pure ())
                pure ()) (do
                pure ())
              pure ())
            pure ())
          pure ())
        liftIO (readIORef v_value) >>= throwE
        pure ()
        pure (0 :: Int)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_frame <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_frame) (pure (24 :: Int))) $ do
          v_pixel <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pixel) (pure (4096 :: Int))) $ do
            v_x <- liftIO ((liftA2 rem (readIORef v_pixel) (pure (64 :: Int))) >>= newIORef)
            v_y <- liftIO ((liftA2 quot (readIORef v_pixel) (pure (64 :: Int))) >>= newIORef)
            v_pattern <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (31 :: Int))) (liftA2 (*) (readIORef v_y) (pure (43 :: Int)))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_x) (pure (9 :: Int))) (liftA2 quot (readIORef v_y) (pure (7 :: Int)))) (pure (71 :: Int)))) (liftA2 (*) (readIORef v_frame) (pure (41 :: Int)))) (pure (256 :: Int))) >>= newIORef)
            ifIO (liftA2 (==) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 quot (readIORef v_x) (pure (16 :: Int))) (liftA2 quot (readIORef v_y) (pure (17 :: Int)))) (readIORef v_frame)) (pure (3 :: Int))) (pure (0 :: Int))) (do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (13 :: Int))) (liftA2 (*) (readIORef v_y) (pure (7 :: Int)))) (liftA2 (*) (readIORef v_frame) (pure (17 :: Int)))) (pure (256 :: Int))) >>= writeIORef v_pattern
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readIORef v_pixel) (readIORef v_pattern) >>= uncurry (writeArray v_original)
            liftIO $ (liftA2 (+) (readIORef v_pixel) (pure (1 :: Int))) >>= writeIORef v_pixel
            pure ()
          v_row <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_row) (pure (64 :: Int))) $ do
            v_mode <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_chosen <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_winning <- liftIO ((pure (100000 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_mode) (pure (5 :: Int))) $ do
              v_col <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_cost <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_col) (pure (64 :: Int))) $ do
                liftIO $ (liftA2 (+) (liftA2 (*) (readIORef v_row) (pure (64 :: Int))) (readIORef v_col)) >>= writeIORef v_pixel
                v_a <- liftIO ((pure (0 :: Int)) >>= newIORef)
                v_b <- liftIO ((pure (0 :: Int)) >>= newIORef)
                v_c <- liftIO ((pure (0 :: Int)) >>= newIORef)
                ifIO (liftA2 (>) (readIORef v_col) (pure (0 :: Int))) (do
                  liftIO $ (((liftA2 (-) (readIORef v_pixel) (pure (1 :: Int))) >>= readArray v_original)) >>= writeIORef v_a
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (>) (readIORef v_row) (pure (0 :: Int))) (do
                  liftIO $ (((liftA2 (-) (readIORef v_pixel) (pure (64 :: Int))) >>= readArray v_original)) >>= writeIORef v_b
                  ifIO (liftA2 (>) (readIORef v_col) (pure (0 :: Int))) (do
                    liftIO $ (((liftA2 (-) (readIORef v_pixel) (pure (65 :: Int))) >>= readArray v_original)) >>= writeIORef v_c
                    pure ()) (do
                    pure ())
                  pure ()) (do
                  pure ())
                v_prediction <- liftIO ((((readIORef v_mode) >>= \arg_0 -> (readIORef v_a) >>= \arg_1 -> (readIORef v_b) >>= \arg_2 -> (readIORef v_c) >>= \arg_3 -> fn_image_predictor arg_0 arg_1 arg_2 arg_3)) >>= newIORef)
                v_error_value <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (-) (((readIORef v_pixel) >>= readArray v_original)) (readIORef v_prediction)) (pure (256 :: Int))) (pure (256 :: Int))) >>= newIORef)
                ifIO (liftA2 (>) (readIORef v_error_value) (pure (127 :: Int))) (do
                  liftIO $ (liftA2 (-) (pure (256 :: Int)) (readIORef v_error_value)) >>= writeIORef v_error_value
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (readIORef v_cost) (readIORef v_error_value)) >>= writeIORef v_cost
                liftIO $ (liftA2 (+) (readIORef v_col) (pure (1 :: Int))) >>= writeIORef v_col
                pure ()
              ifIO (liftA2 (<) (readIORef v_cost) (readIORef v_winning)) (do
                liftIO $ (readIORef v_cost) >>= writeIORef v_winning
                liftIO $ (readIORef v_mode) >>= writeIORef v_chosen
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_mode) (pure (1 :: Int))) >>= writeIORef v_mode
              pure ()
            liftIO $ liftA2 (,) (readIORef v_row) (readIORef v_chosen) >>= uncurry (writeArray v_modes)
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_chosen) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            v_col <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_col) (pure (64 :: Int))) $ do
              liftIO $ (liftA2 (+) (liftA2 (*) (readIORef v_row) (pure (64 :: Int))) (readIORef v_col)) >>= writeIORef v_pixel
              v_a <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_b <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_c <- liftIO ((pure (0 :: Int)) >>= newIORef)
              ifIO (liftA2 (>) (readIORef v_col) (pure (0 :: Int))) (do
                liftIO $ (((liftA2 (-) (readIORef v_pixel) (pure (1 :: Int))) >>= readArray v_original)) >>= writeIORef v_a
                pure ()) (do
                pure ())
              ifIO (liftA2 (>) (readIORef v_row) (pure (0 :: Int))) (do
                liftIO $ (((liftA2 (-) (readIORef v_pixel) (pure (64 :: Int))) >>= readArray v_original)) >>= writeIORef v_b
                ifIO (liftA2 (>) (readIORef v_col) (pure (0 :: Int))) (do
                  liftIO $ (((liftA2 (-) (readIORef v_pixel) (pure (65 :: Int))) >>= readArray v_original)) >>= writeIORef v_c
                  pure ()) (do
                  pure ())
                pure ()) (do
                pure ())
              v_prediction <- liftIO ((((readIORef v_chosen) >>= \arg_0 -> (readIORef v_a) >>= \arg_1 -> (readIORef v_b) >>= \arg_2 -> (readIORef v_c) >>= \arg_3 -> fn_image_predictor arg_0 arg_1 arg_2 arg_3)) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_pixel) (liftA2 rem (liftA2 (+) (liftA2 (-) (((readIORef v_pixel) >>= readArray v_original)) (readIORef v_prediction)) (pure (256 :: Int))) (pure (256 :: Int))) >>= uncurry (writeArray v_residuals)
              liftIO $ (liftA2 (+) (readIORef v_col) (pure (1 :: Int))) >>= writeIORef v_col
              pure ()
            liftIO $ (liftA2 (+) (readIORef v_row) (pure (1 :: Int))) >>= writeIORef v_row
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_pixel
          whileIO (liftA2 (<) (readIORef v_pixel) (pure (4096 :: Int))) $ do
            v_a <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_b <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_c <- liftIO ((pure (0 :: Int)) >>= newIORef)
            ifIO (liftA2 (>) (liftA2 rem (readIORef v_pixel) (pure (64 :: Int))) (pure (0 :: Int))) (do
              liftIO $ (((liftA2 (-) (readIORef v_pixel) (pure (1 :: Int))) >>= readArray v_restored)) >>= writeIORef v_a
              pure ()) (do
              pure ())
            ifIO (liftA2 (>=) (readIORef v_pixel) (pure (64 :: Int))) (do
              liftIO $ (((liftA2 (-) (readIORef v_pixel) (pure (64 :: Int))) >>= readArray v_restored)) >>= writeIORef v_b
              ifIO (liftA2 (>) (liftA2 rem (readIORef v_pixel) (pure (64 :: Int))) (pure (0 :: Int))) (do
                liftIO $ (((liftA2 (-) (readIORef v_pixel) (pure (65 :: Int))) >>= readArray v_restored)) >>= writeIORef v_c
                pure ()) (do
                pure ())
              pure ()) (do
              pure ())
            v_mode <- liftIO ((((liftA2 quot (readIORef v_pixel) (pure (64 :: Int))) >>= readArray v_modes)) >>= newIORef)
            v_prediction <- liftIO ((((readIORef v_mode) >>= \arg_0 -> (readIORef v_a) >>= \arg_1 -> (readIORef v_b) >>= \arg_2 -> (readIORef v_c) >>= \arg_3 -> fn_image_predictor arg_0 arg_1 arg_2 arg_3)) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_pixel) (liftA2 rem (liftA2 (+) (((readIORef v_pixel) >>= readArray v_residuals)) (readIORef v_prediction)) (pure (256 :: Int))) >>= uncurry (writeArray v_restored)
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_pixel) >>= readArray v_restored)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_pixel) (pure (1 :: Int))) >>= writeIORef v_pixel
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_frame) (pure (1 :: Int))) >>= writeIORef v_frame
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
