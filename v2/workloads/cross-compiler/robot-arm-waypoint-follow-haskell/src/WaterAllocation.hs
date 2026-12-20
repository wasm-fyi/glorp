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
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_arm_sine p_angle = fmap (either id id) . runExceptT $ do
        v_angle <- liftIO (newIORef p_angle)
        v_q <- liftIO ((liftA2 rem (liftA2 (+) (readIORef v_angle) (pure (72 :: Int))) (pure (24 :: Int))) >>= newIORef)
        v_sign <- liftIO ((pure (1 :: Int)) >>= newIORef)
        ifIO (liftA2 (>=) (readIORef v_q) (pure (12 :: Int))) (do
          liftIO $ (liftA2 (-) (readIORef v_q) (pure (12 :: Int))) >>= writeIORef v_q
          liftIO $ (fmap negate (pure (1 :: Int))) >>= writeIORef v_sign
          pure ()) (do
          pure ())
        ifIO (liftA2 (>) (readIORef v_q) (pure (6 :: Int))) (do
          liftIO $ (liftA2 (-) (pure (12 :: Int)) (readIORef v_q)) >>= writeIORef v_q
          pure ()) (do
          pure ())
        v_y <- liftIO ((pure (0 :: Int)) >>= newIORef)
        ifIO (liftA2 (==) (readIORef v_q) (pure (1 :: Int))) (do
          liftIO $ (pure (265 :: Int)) >>= writeIORef v_y
          pure ()) (do
          ifIO (liftA2 (==) (readIORef v_q) (pure (2 :: Int))) (do
            liftIO $ (pure (512 :: Int)) >>= writeIORef v_y
            pure ()) (do
            ifIO (liftA2 (==) (readIORef v_q) (pure (3 :: Int))) (do
              liftIO $ (pure (724 :: Int)) >>= writeIORef v_y
              pure ()) (do
              ifIO (liftA2 (==) (readIORef v_q) (pure (4 :: Int))) (do
                liftIO $ (pure (887 :: Int)) >>= writeIORef v_y
                pure ()) (do
                ifIO (liftA2 (==) (readIORef v_q) (pure (5 :: Int))) (do
                  liftIO $ (pure (989 :: Int)) >>= writeIORef v_y
                  pure ()) (do
                  ifIO (liftA2 (==) (readIORef v_q) (pure (6 :: Int))) (do
                    liftIO $ (pure (1024 :: Int)) >>= writeIORef v_y
                    pure ()) (do
                    pure ())
                  pure ())
                pure ())
              pure ())
            pure ())
          pure ())
        liftIO (liftA2 (*) (readIORef v_sign) (readIORef v_y)) >>= throwE
        pure ()
        pure (0 :: Int)
      fn_arm_error p_first p_second p_last p_x p_y = fmap (either id id) . runExceptT $ do
        v_first <- liftIO (newIORef p_first)
        v_second <- liftIO (newIORef p_second)
        v_last <- liftIO (newIORef p_last)
        v_x <- liftIO (newIORef p_x)
        v_y <- liftIO (newIORef p_y)
        v_a1 <- liftIO ((readIORef v_first) >>= newIORef)
        v_a2 <- liftIO ((liftA2 (+) (readIORef v_first) (readIORef v_second)) >>= newIORef)
        v_a3 <- liftIO ((liftA2 (+) (liftA2 (+) (readIORef v_first) (readIORef v_second)) (readIORef v_last)) >>= newIORef)
        v_dx <- liftIO ((liftA2 (-) (liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (*) (((liftA2 (+) (readIORef v_a1) (pure (6 :: Int))) >>= \arg_0 -> fn_arm_sine arg_0)) (pure (83 :: Int))) (liftA2 (*) (((liftA2 (+) (readIORef v_a2) (pure (6 :: Int))) >>= \arg_0 -> fn_arm_sine arg_0)) (pure (61 :: Int)))) (liftA2 (*) (((liftA2 (+) (readIORef v_a3) (pure (6 :: Int))) >>= \arg_0 -> fn_arm_sine arg_0)) (pure (43 :: Int)))) (pure (1024 :: Int))) (readIORef v_x)) >>= newIORef)
        v_dy <- liftIO ((liftA2 (-) (liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (*) (((readIORef v_a1) >>= \arg_0 -> fn_arm_sine arg_0)) (pure (83 :: Int))) (liftA2 (*) (((readIORef v_a2) >>= \arg_0 -> fn_arm_sine arg_0)) (pure (61 :: Int)))) (liftA2 (*) (((readIORef v_a3) >>= \arg_0 -> fn_arm_sine arg_0)) (pure (43 :: Int)))) (pure (1024 :: Int))) (readIORef v_y)) >>= newIORef)
        liftIO (liftA2 (+) (liftA2 (*) (readIORef v_dx) (readIORef v_dx)) (liftA2 (*) (readIORef v_dy) (readIORef v_dy))) >>= throwE
        pure ()
        pure (0 :: Int)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_cell <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_cell) (pure (34 :: Int))) $ do
          v_a <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_b <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_c <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_waypoint <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_waypoint) (pure (160 :: Int))) $ do
            v_x <- liftIO ((liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_waypoint) (pure (71 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_waypoint) (pure (17 :: Int))) (pure (19 :: Int)))) (liftA2 (*) (readIORef v_cell) (pure (83 :: Int)))) (pure (273 :: Int))) (pure (136 :: Int))) >>= newIORef)
            v_y <- liftIO ((liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_waypoint) (pure (119 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_waypoint) (pure (11 :: Int))) (pure (31 :: Int)))) (liftA2 (*) (readIORef v_cell) (pure (53 :: Int)))) (pure (273 :: Int))) (pure (136 :: Int))) >>= newIORef)
            v_error_value <- liftIO ((((readIORef v_a) >>= \arg_0 -> (readIORef v_b) >>= \arg_1 -> (readIORef v_c) >>= \arg_2 -> (readIORef v_x) >>= \arg_3 -> (readIORef v_y) >>= \arg_4 -> fn_arm_error arg_0 arg_1 arg_2 arg_3 arg_4)) >>= newIORef)
            v_trial <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_trial) (pure (9 :: Int))) $ do
              v_candidate <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_winner <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_best <- liftIO ((readIORef v_error_value) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_candidate) (pure (6 :: Int))) $ do
                v_direction <- liftIO ((pure (1 :: Int)) >>= newIORef)
                ifIO (liftA2 (==) (liftA2 rem (readIORef v_candidate) (pure (2 :: Int))) (pure (0 :: Int))) (do
                  liftIO $ (fmap negate (pure (1 :: Int))) >>= writeIORef v_direction
                  pure ()) (do
                  pure ())
                v_aa <- liftIO ((readIORef v_a) >>= newIORef)
                v_bb <- liftIO ((readIORef v_b) >>= newIORef)
                v_cc <- liftIO ((readIORef v_c) >>= newIORef)
                ifIO (liftA2 (<) (readIORef v_candidate) (pure (2 :: Int))) (do
                  liftIO $ (liftA2 (+) (readIORef v_a) (readIORef v_direction)) >>= writeIORef v_aa
                  pure ()) (do
                  ifIO (liftA2 (<) (readIORef v_candidate) (pure (4 :: Int))) (do
                    liftIO $ (liftA2 (+) (readIORef v_b) (readIORef v_direction)) >>= writeIORef v_bb
                    pure ()) (do
                    liftIO $ (liftA2 (+) (readIORef v_c) (readIORef v_direction)) >>= writeIORef v_cc
                    pure ())
                  pure ())
                v_score <- liftIO ((liftA2 (+) (((readIORef v_aa) >>= \arg_0 -> (readIORef v_bb) >>= \arg_1 -> (readIORef v_cc) >>= \arg_2 -> (readIORef v_x) >>= \arg_3 -> (readIORef v_y) >>= \arg_4 -> fn_arm_error arg_0 arg_1 arg_2 arg_3 arg_4)) (pure (1 :: Int))) >>= newIORef)
                ifIO (liftA2 (<) (readIORef v_score) (readIORef v_best)) (do
                  liftIO $ (readIORef v_score) >>= writeIORef v_best
                  liftIO $ (liftA2 (+) (readIORef v_candidate) (pure (1 :: Int))) >>= writeIORef v_winner
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (readIORef v_candidate) (pure (1 :: Int))) >>= writeIORef v_candidate
                pure ()
              ifIO (liftA2 (>) (readIORef v_winner) (pure (0 :: Int))) (do
                v_adjustment <- liftIO ((pure (1 :: Int)) >>= newIORef)
                ifIO (liftA2 (==) (liftA2 rem (readIORef v_winner) (pure (2 :: Int))) (pure (1 :: Int))) (do
                  liftIO $ (fmap negate (pure (1 :: Int))) >>= writeIORef v_adjustment
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (<=) (readIORef v_winner) (pure (2 :: Int))) (do
                  liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (readIORef v_a) (pure (24 :: Int))) (readIORef v_adjustment)) (pure (24 :: Int))) >>= writeIORef v_a
                  pure ()) (do
                  ifIO (liftA2 (<=) (readIORef v_winner) (pure (4 :: Int))) (do
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (readIORef v_b) (pure (24 :: Int))) (readIORef v_adjustment)) (pure (24 :: Int))) >>= writeIORef v_b
                    pure ()) (do
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (readIORef v_c) (pure (24 :: Int))) (readIORef v_adjustment)) (pure (24 :: Int))) >>= writeIORef v_c
                    pure ())
                  pure ())
                liftIO $ (liftA2 (-) (readIORef v_best) (pure (1 :: Int))) >>= writeIORef v_error_value
                pure ()) (do
                liftIO $ (pure (9 :: Int)) >>= writeIORef v_trial
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_trial) (pure (1 :: Int))) >>= writeIORef v_trial
              pure ()
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_a) (pure (576 :: Int))) (liftA2 (*) (readIORef v_b) (pure (24 :: Int)))) (readIORef v_c)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_error_value) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_waypoint) (pure (1 :: Int))) >>= writeIORef v_waypoint
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_cell
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
