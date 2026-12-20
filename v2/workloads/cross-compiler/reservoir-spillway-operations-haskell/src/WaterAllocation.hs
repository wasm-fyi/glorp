{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Control.Applicative (liftA2)
import Control.Monad (void, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (runExceptT, throwE)
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import System.Mem (performGC)
import Data.Word (Word32)

foreign export ccall benchmark :: IO Word32
benchmark :: IO Word32
benchmark = do
  value <- runApplication
  value `seq` performGC
  pure (fromIntegral value)

runApplication :: IO Int
runApplication = do
  scratch <- newArray (0, 18) 0 :: IO (IOUArray Int Int)
  v_pool <- newArray (0, 47) 0 :: IO (IOUArray Int Int)
  v_previous_release <- newArray (0, 47) 0 :: IO (IOUArray Int Int)
  v_capacity <- newArray (0, 47) 0 :: IO (IOUArray Int Int)
  v_irrigation_shortfall <- newArray (0, 47) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
        whileIO (liftA2 (<) (readArray scratch 1) (pure (24 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (48 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (pure (11000 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (1717 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (1277 :: Int)))) (pure (27001 :: Int)))) >>= uncurry (writeArray v_capacity)
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 quot (liftA2 (*) (((readArray scratch 2) >>= readArray v_capacity)) (pure (2 :: Int))) (pure (3 :: Int))) >>= uncurry (writeArray v_pool)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_previous_release)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_irrigation_shortfall)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (365 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (13 :: Int))) (liftA2 quot (readArray scratch 3) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (97 :: Int))) >>= writeArray scratch 5
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (pure (48 :: Int))) $ do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (151 :: Int))) (liftA2 (*) (readArray scratch 2) (pure (83 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (47 :: Int)))) (pure (989 :: Int))) >>= writeArray scratch 8
              ifIO (((liftA2 (>) (readArray scratch 5) (pure (78 :: Int))) >>= \pass -> if pass then (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 3) (pure (7 :: Int)))) (pure (39 :: Int))) (pure (23 :: Int))) else pure False)) (do
                liftIO $ (liftA2 (+) (liftA2 (+) (readArray scratch 8) (pure (1017 :: Int))) (liftA2 (*) (readArray scratch 5) (pure (43 :: Int)))) >>= writeArray scratch 8
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (pure (850 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (59 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (173 :: Int)))) (liftA2 (*) (readArray scratch 3) (pure (23 :: Int)))) (pure (2400 :: Int)))) >>= writeArray scratch 9
              liftIO $ (liftA2 (+) (liftA2 (+) (((readArray scratch 2) >>= readArray v_pool)) (readArray scratch 4)) (readArray scratch 8)) >>= writeArray scratch 10
              liftIO $ (liftA2 quot (((readArray scratch 2) >>= readArray v_capacity)) (pure (7 :: Int))) >>= writeArray scratch 11
              liftIO $ (liftA2 (+) (liftA2 quot (liftA2 (-) (readArray scratch 10) (readArray scratch 11)) (pure (6 :: Int))) (liftA2 (*) (liftA2 rem (readArray scratch 2) (pure (11 :: Int))) (pure (73 :: Int)))) >>= writeArray scratch 12
              liftIO $ (readArray scratch 12) >>= writeArray scratch 13
              liftIO $ (liftA2 (+) (pure (230 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (17 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (200 :: Int)))) >>= writeArray scratch 14
              ifIO (liftA2 (>) (readArray scratch 13) (liftA2 (+) (((readArray scratch 2) >>= readArray v_previous_release)) (readArray scratch 14))) (do
                liftIO $ (liftA2 (+) (((readArray scratch 2) >>= readArray v_previous_release)) (readArray scratch 14)) >>= writeArray scratch 13
                pure ()) (do
                pure ())
              ifIO (liftA2 (<) (readArray scratch 13) (liftA2 (-) (((readArray scratch 2) >>= readArray v_previous_release)) (readArray scratch 14))) (do
                liftIO $ (liftA2 (-) (((readArray scratch 2) >>= readArray v_previous_release)) (readArray scratch 14)) >>= writeArray scratch 13
                pure ()) (do
                pure ())
              ifIO (liftA2 (<) (readArray scratch 13) (pure (0 :: Int))) (do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
                pure ()) (do
                pure ())
              ifIO (liftA2 (>) (readArray scratch 13) (readArray scratch 10)) (do
                liftIO $ (readArray scratch 10) >>= writeArray scratch 13
                pure ()) (do
                pure ())
              ifIO (liftA2 (>) (readArray scratch 13) (pure (3460 :: Int))) (do
                liftIO $ (pure (3460 :: Int)) >>= writeArray scratch 13
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (-) (readArray scratch 10) (readArray scratch 13)) >>= writeArray scratch 15
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 16
              ifIO (liftA2 (>) (readArray scratch 15) (((readArray scratch 2) >>= readArray v_capacity))) (do
                liftIO $ (liftA2 (-) (readArray scratch 15) (((readArray scratch 2) >>= readArray v_capacity))) >>= writeArray scratch 16
                liftIO $ (((readArray scratch 2) >>= readArray v_capacity)) >>= writeArray scratch 15
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 13) (readArray scratch 16)) >>= writeArray scratch 17
              ifIO (liftA2 (<) (readArray scratch 17) (readArray scratch 9)) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (-) (liftA2 (+) (((readArray scratch 2) >>= readArray v_irrigation_shortfall)) (readArray scratch 9)) (readArray scratch 17)) >>= uncurry (writeArray v_irrigation_shortfall)
                pure ()) (do
                pure ())
              liftIO $ (readArray scratch 9) >>= writeArray scratch 18
              ifIO (liftA2 (>) (readArray scratch 18) (liftA2 quot (readArray scratch 17) (pure (3 :: Int)))) (do
                liftIO $ (liftA2 quot (readArray scratch 17) (pure (3 :: Int))) >>= writeArray scratch 18
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (-) (readArray scratch 17) (readArray scratch 18)) >>= writeArray scratch 4
              liftIO $ (liftA2 (+) (readArray scratch 6) (liftA2 (*) (readArray scratch 13) (liftA2 (+) (pure (12 :: Int)) (liftA2 quot (readArray scratch 15) (pure (1024 :: Int)))))) >>= writeArray scratch 6
              liftIO $ (liftA2 (+) (readArray scratch 7) (readArray scratch 16)) >>= writeArray scratch 7
              liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 15) >>= uncurry (writeArray v_pool)
              liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 13) >>= uncurry (writeArray v_previous_release)
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 6) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 7) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (48 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 2) >>= readArray v_pool)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 2) >>= readArray v_irrigation_shortfall)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
