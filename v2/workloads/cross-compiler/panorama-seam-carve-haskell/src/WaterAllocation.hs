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
  v_pixels <- newArray (0, 5119) 0 :: IO (IOUArray Int Int)
  v_costs <- newArray (0, 5119) 0 :: IO (IOUArray Int Int)
  v_parents <- newArray (0, 5119) 0 :: IO (IOUArray Int Int)
  v_seam <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_frame <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_frame) (pure (8 :: Int))) $ do
          v_y <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_y) (pure (64 :: Int))) $ do
            v_x <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_x) (pure (80 :: Int))) $ do
              liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (80 :: Int))) (readIORef v_x)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_x) (readIORef v_x)) (liftA2 (*) (readIORef v_y) (pure (31 :: Int)))) (liftA2 (*) (liftA2 (*) (readIORef v_x) (readIORef v_y)) (pure (3 :: Int)))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_x) (pure (11 :: Int))) (liftA2 quot (readIORef v_y) (pure (9 :: Int)))) (pure (17 :: Int)))) (liftA2 (*) (readIORef v_frame) (liftA2 (+) (pure (101 :: Int)) (readIORef v_x)))) (pure (256 :: Int))) >>= uncurry (writeArray v_pixels)
              liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
            liftIO $ (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) >>= writeIORef v_y
          v_width <- liftIO ((pure (80 :: Int)) >>= newIORef)
          whileIO (liftA2 (>) (readIORef v_width) (pure (74 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_y
            whileIO (liftA2 (<) (readIORef v_y) (pure (64 :: Int))) $ do
              v_x <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_x) (readIORef v_width)) $ do
                v_p <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (80 :: Int))) (readIORef v_x)) >>= newIORef)
                v_l <- liftIO ((readIORef v_p) >>= newIORef)
                v_r <- liftIO ((readIORef v_p) >>= newIORef)
                v_u <- liftIO ((readIORef v_p) >>= newIORef)
                v_d <- liftIO ((readIORef v_p) >>= newIORef)
                whenIO (liftA2 (>) (readIORef v_x) (pure (0 :: Int))) $ do
                  liftIO $ (liftA2 (-) (readIORef v_p) (pure (1 :: Int))) >>= writeIORef v_l
                whenIO (liftA2 (<) (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) (readIORef v_width)) $ do
                  liftIO $ (liftA2 (+) (readIORef v_p) (pure (1 :: Int))) >>= writeIORef v_r
                whenIO (liftA2 (>) (readIORef v_y) (pure (0 :: Int))) $ do
                  liftIO $ (liftA2 (-) (readIORef v_p) (pure (80 :: Int))) >>= writeIORef v_u
                whenIO (liftA2 (<) (readIORef v_y) (pure (63 :: Int))) $ do
                  liftIO $ (liftA2 (+) (readIORef v_p) (pure (80 :: Int))) >>= writeIORef v_d
                v_gx <- liftIO ((liftA2 (-) (((readIORef v_r) >>= readArray v_pixels)) (((readIORef v_l) >>= readArray v_pixels))) >>= newIORef)
                v_gy <- liftIO ((liftA2 (-) (((readIORef v_d) >>= readArray v_pixels)) (((readIORef v_u) >>= readArray v_pixels))) >>= newIORef)
                v_energy <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_gx) (readIORef v_gx)) (liftA2 (*) (readIORef v_gy) (readIORef v_gy))) >>= newIORef)
                v_parent <- liftIO ((readIORef v_x) >>= newIORef)
                whenIO (liftA2 (>) (readIORef v_y) (pure (0 :: Int))) $ do
                  whenIO (liftA2 (>) (readIORef v_x) (pure (0 :: Int))) $ do
                    liftIO $ (liftA2 (-) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_parent
                  whenIO (liftA2 (<) (((readIORef v_u) >>= readArray v_costs)) (((liftA2 (+) (liftA2 (-) (liftA2 (*) (readIORef v_y) (pure (80 :: Int))) (pure (80 :: Int))) (readIORef v_parent)) >>= readArray v_costs))) $ do
                    liftIO $ (readIORef v_x) >>= writeIORef v_parent
                  whenIO (liftA2 (<) (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) (readIORef v_width)) $ do
                    whenIO (liftA2 (<) (((liftA2 (+) (readIORef v_u) (pure (1 :: Int))) >>= readArray v_costs)) (((liftA2 (+) (liftA2 (-) (liftA2 (*) (readIORef v_y) (pure (80 :: Int))) (pure (80 :: Int))) (readIORef v_parent)) >>= readArray v_costs))) $ do
                      liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_parent
                  liftIO $ (liftA2 (+) (readIORef v_energy) (((liftA2 (+) (liftA2 (-) (liftA2 (*) (readIORef v_y) (pure (80 :: Int))) (pure (80 :: Int))) (readIORef v_parent)) >>= readArray v_costs))) >>= writeIORef v_energy
                liftIO $ liftA2 (,) (readIORef v_p) (readIORef v_energy) >>= uncurry (writeArray v_costs)
                liftIO $ liftA2 (,) (readIORef v_p) (readIORef v_parent) >>= uncurry (writeArray v_parents)
                liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
              liftIO $ (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) >>= writeIORef v_y
            v_best <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_candidate <- liftIO ((pure (1 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_candidate) (readIORef v_width)) $ do
              whenIO (liftA2 (<) (((liftA2 (+) (pure (5040 :: Int)) (readIORef v_candidate)) >>= readArray v_costs)) (((liftA2 (+) (pure (5040 :: Int)) (readIORef v_best)) >>= readArray v_costs))) $ do
                liftIO $ (readIORef v_candidate) >>= writeIORef v_best
              liftIO $ (liftA2 (+) (readIORef v_candidate) (pure (1 :: Int))) >>= writeIORef v_candidate
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 rem (((liftA2 (+) (pure (5040 :: Int)) (readIORef v_best)) >>= readArray v_costs)) (pure (16777213 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (pure (64 :: Int)) >>= writeIORef v_y
            whileIO (liftA2 (>) (readIORef v_y) (pure (0 :: Int))) $ do
              liftIO $ (liftA2 (-) (readIORef v_y) (pure (1 :: Int))) >>= writeIORef v_y
              liftIO $ liftA2 (,) (readIORef v_y) (readIORef v_best) >>= uncurry (writeArray v_seam)
              liftIO $ (((liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (80 :: Int))) (readIORef v_best)) >>= readArray v_parents)) >>= writeIORef v_best
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_y
            whileIO (liftA2 (<) (readIORef v_y) (pure (64 :: Int))) $ do
              v_x <- liftIO ((((readIORef v_y) >>= readArray v_seam)) >>= newIORef)
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_x) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              whileIO (liftA2 (<) (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) (readIORef v_width)) $ do
                liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (80 :: Int))) (readIORef v_x)) (((liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (80 :: Int))) (readIORef v_x)) (pure (1 :: Int))) >>= readArray v_pixels)) >>= uncurry (writeArray v_pixels)
                liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
              liftIO $ (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) >>= writeIORef v_y
            liftIO $ (liftA2 (-) (readIORef v_width) (pure (1 :: Int))) >>= writeIORef v_width
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_y
          whileIO (liftA2 (<) (readIORef v_y) (pure (64 :: Int))) $ do
            v_x <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_x) (readIORef v_width)) $ do
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (80 :: Int))) (readIORef v_x)) >>= readArray v_pixels)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
            liftIO $ (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) >>= writeIORef v_y
          liftIO $ (liftA2 (+) (readIORef v_frame) (pure (1 :: Int))) >>= writeIORef v_frame
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
