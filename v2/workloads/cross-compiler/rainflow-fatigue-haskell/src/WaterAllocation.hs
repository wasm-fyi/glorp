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
  scratch <- newArray (0, 16) 0 :: IO (IOUArray Int Int)
  v_extrema <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_cycle_histogram <- newArray (0, 143) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (32 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (144 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_cycle_histogram)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
          whileIO (liftA2 (<) (readArray scratch 6) (pure (3072 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (*) (readArray scratch 6) (liftA2 (+) (pure (3 :: Int)) (liftA2 rem (readArray scratch 1) (pure (5 :: Int))))) (pure (190 :: Int))) >>= writeArray scratch 7
            ifIO (liftA2 (>) (readArray scratch 7) (pure (95 :: Int))) (do
              liftIO $ (liftA2 (-) (pure (190 :: Int)) (readArray scratch 7)) >>= writeArray scratch 7
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (liftA2 (+) (pure (768 :: Int)) (liftA2 (*) (readArray scratch 7) (liftA2 (+) (pure (5 :: Int)) (liftA2 rem (liftA2 quot (readArray scratch 6) (pure (317 :: Int))) (pure (5 :: Int)))))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (71 :: Int)))) (pure (143 :: Int)))) >>= writeArray scratch 8
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
            ifIO (liftA2 (>) (readArray scratch 8) (readArray scratch 5)) (do
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 9
              pure ()) (do
              ifIO (liftA2 (<) (readArray scratch 8) (readArray scratch 5)) (do
                liftIO $ (pure (2 :: Int)) >>= writeArray scratch 9
                pure ()) (do
                pure ())
              pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
            ifIO (liftA2 (==) (readArray scratch 6) (pure (0 :: Int))) (do
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 10
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
              liftIO $ (readArray scratch 8) >>= writeArray scratch 5
              pure ()) (do
              ifIO (((liftA2 (/=) (readArray scratch 4) (pure (0 :: Int))) >>= \pass -> if pass then (((liftA2 (/=) (readArray scratch 9) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (/=) (readArray scratch 4) (readArray scratch 9)) else pure False)) else pure False)) (do
                liftIO $ (pure (1 :: Int)) >>= writeArray scratch 10
                pure ()) (do
                pure ())
              pure ())
            ifIO (liftA2 (>) (readArray scratch 10) (pure (0 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 5) >>= uncurry (writeArray v_extrema)
              liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 11
              whileIO (((liftA2 (>=) (readArray scratch 3) (pure (4 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 11) (pure (0 :: Int))) else pure False)) $ do
                liftIO $ (liftA2 (-) (((liftA2 (-) (readArray scratch 3) (pure (3 :: Int))) >>= readArray v_extrema)) (((liftA2 (-) (readArray scratch 3) (pure (4 :: Int))) >>= readArray v_extrema))) >>= writeArray scratch 12
                liftIO $ (liftA2 (-) (((liftA2 (-) (readArray scratch 3) (pure (2 :: Int))) >>= readArray v_extrema)) (((liftA2 (-) (readArray scratch 3) (pure (3 :: Int))) >>= readArray v_extrema))) >>= writeArray scratch 13
                liftIO $ (liftA2 (-) (((liftA2 (-) (readArray scratch 3) (pure (1 :: Int))) >>= readArray v_extrema)) (((liftA2 (-) (readArray scratch 3) (pure (2 :: Int))) >>= readArray v_extrema))) >>= writeArray scratch 14
                ifIO (liftA2 (<) (readArray scratch 12) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 12)) >>= writeArray scratch 12
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (<) (readArray scratch 13) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 13)) >>= writeArray scratch 13
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (<) (readArray scratch 14) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 14)) >>= writeArray scratch 14
                  pure ()) (do
                  pure ())
                ifIO (((liftA2 (<=) (readArray scratch 13) (readArray scratch 12)) >>= \pass -> if pass then (liftA2 (<=) (readArray scratch 13) (readArray scratch 14)) else pure False)) (do
                  liftIO $ (liftA2 quot (readArray scratch 13) (pure (8 :: Int))) >>= writeArray scratch 2
                  liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_cycle_histogram)) (pure (2 :: Int))) >>= uncurry (writeArray v_cycle_histogram)
                  liftIO $ liftA2 (,) (liftA2 (-) (readArray scratch 3) (pure (3 :: Int))) (((liftA2 (-) (readArray scratch 3) (pure (1 :: Int))) >>= readArray v_extrema)) >>= uncurry (writeArray v_extrema)
                  liftIO $ (liftA2 (-) (readArray scratch 3) (pure (2 :: Int))) >>= writeArray scratch 3
                  pure ()) (do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
                  pure ())
                pure ()
              pure ()) (do
              pure ())
            ifIO (liftA2 (>) (readArray scratch 9) (pure (0 :: Int))) (do
              liftIO $ (readArray scratch 9) >>= writeArray scratch 4
              pure ()) (do
              pure ())
            liftIO $ (readArray scratch 8) >>= writeArray scratch 5
            liftIO $ (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 6
            pure ()
          ifIO (liftA2 (/=) (readArray scratch 5) (((liftA2 (-) (readArray scratch 3) (pure (1 :: Int))) >>= readArray v_extrema))) (do
            liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 5) >>= uncurry (writeArray v_extrema)
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()) (do
            pure ())
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 15
          whileIO (liftA2 (<) (readArray scratch 15) (readArray scratch 3)) $ do
            liftIO $ (liftA2 (-) (((readArray scratch 15) >>= readArray v_extrema)) (((liftA2 (-) (readArray scratch 15) (pure (1 :: Int))) >>= readArray v_extrema))) >>= writeArray scratch 16
            ifIO (liftA2 (<) (readArray scratch 16) (pure (0 :: Int))) (do
              liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 16)) >>= writeArray scratch 16
              pure ()) (do
              pure ())
            liftIO $ (liftA2 quot (readArray scratch 16) (pure (8 :: Int))) >>= writeArray scratch 2
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_cycle_histogram)) (pure (1 :: Int))) >>= uncurry (writeArray v_cycle_histogram)
            liftIO $ (liftA2 (+) (readArray scratch 15) (pure (1 :: Int))) >>= writeArray scratch 15
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (144 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 2) >>= readArray v_cycle_histogram)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
