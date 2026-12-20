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
  scratch <- newArray (0, 27) 0 :: IO (IOUArray Int Int)
  v_delta_x <- newArray (0, 287) 0 :: IO (IOUArray Int Int)
  v_delta_y <- newArray (0, 287) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (34 :: Int))) $ do
          liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int))) (pure (41 :: Int))) (pure (73 :: Int))) (pure (36 :: Int))) >>= writeArray scratch 2
          liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 1) (pure (19 :: Int))) (pure (71 :: Int))) (pure (85 :: Int))) (pure (42 :: Int))) >>= writeArray scratch 3
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          whileIO (liftA2 (<) (readArray scratch 4) (pure (288 :: Int))) $ do
            liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (37 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (17 :: Int))) (pure (19 :: Int)))) (pure (11 :: Int))) (pure (5 :: Int))) >>= writeArray scratch 5
            liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (47 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (43 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (19 :: Int))) (pure (31 :: Int)))) (pure (13 :: Int))) (pure (6 :: Int))) >>= writeArray scratch 6
            ifIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (71 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (97 :: Int))) (pure (27 :: Int))) (do
              liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (71 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (119 :: Int))) (pure (59 :: Int))) >>= writeArray scratch 5
              liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (37 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (73 :: Int)))) (pure (139 :: Int))) (pure (69 :: Int))) >>= writeArray scratch 6
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (+) (readArray scratch 2) (readArray scratch 5)) >>= uncurry (writeArray v_delta_x)
            liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (+) (readArray scratch 3) (readArray scratch 6)) >>= uncurry (writeArray v_delta_y)
            liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
          liftIO $ (pure (10000000 :: Int)) >>= writeArray scratch 9
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
          whileIO (liftA2 (<) (readArray scratch 7) (pure (80 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 7) (pure (71 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (288 :: Int))) >>= writeArray scratch 12
            liftIO $ (((readArray scratch 12) >>= readArray v_delta_x)) >>= writeArray scratch 13
            liftIO $ (((readArray scratch 12) >>= readArray v_delta_y)) >>= writeArray scratch 14
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 15
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 16
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
            whileIO (liftA2 (<) (readArray scratch 4) (pure (288 :: Int))) $ do
              liftIO $ (liftA2 (-) (((readArray scratch 4) >>= readArray v_delta_x)) (readArray scratch 13)) >>= writeArray scratch 17
              liftIO $ (liftA2 (-) (((readArray scratch 4) >>= readArray v_delta_y)) (readArray scratch 14)) >>= writeArray scratch 18
              liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 17) (readArray scratch 17)) (liftA2 (*) (readArray scratch 18) (readArray scratch 18))) >>= writeArray scratch 19
              ifIO (liftA2 (<=) (readArray scratch 19) (pure (113 :: Int))) (do
                liftIO $ (liftA2 (+) (readArray scratch 15) (pure (1 :: Int))) >>= writeArray scratch 15
                liftIO $ (liftA2 (+) (readArray scratch 16) (readArray scratch 19)) >>= writeArray scratch 16
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
              pure ()
            ifIO (((liftA2 (>) (readArray scratch 15) (readArray scratch 8)) >>= \pass -> if pass then pure True else (((liftA2 (==) (readArray scratch 15) (readArray scratch 8)) >>= \pass -> if pass then (liftA2 (<) (readArray scratch 16) (readArray scratch 9)) else pure False)))) (do
              liftIO $ (readArray scratch 15) >>= writeArray scratch 8
              liftIO $ (readArray scratch 16) >>= writeArray scratch 9
              liftIO $ (readArray scratch 13) >>= writeArray scratch 10
              liftIO $ (readArray scratch 14) >>= writeArray scratch 11
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 20
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 21
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          whileIO (liftA2 (<) (readArray scratch 4) (pure (288 :: Int))) $ do
            liftIO $ (((readArray scratch 4) >>= readArray v_delta_x)) >>= writeArray scratch 22
            liftIO $ (((readArray scratch 4) >>= readArray v_delta_y)) >>= writeArray scratch 23
            liftIO $ (liftA2 (-) (readArray scratch 22) (readArray scratch 10)) >>= writeArray scratch 24
            liftIO $ (liftA2 (-) (readArray scratch 23) (readArray scratch 11)) >>= writeArray scratch 25
            ifIO (liftA2 (<=) (liftA2 (+) (liftA2 (*) (readArray scratch 24) (readArray scratch 24)) (liftA2 (*) (readArray scratch 25) (readArray scratch 25))) (pure (113 :: Int))) (do
              liftIO $ (liftA2 (+) (readArray scratch 20) (readArray scratch 22)) >>= writeArray scratch 20
              liftIO $ (liftA2 (+) (readArray scratch 21) (readArray scratch 23)) >>= writeArray scratch 21
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
            pure ()
          liftIO $ (liftA2 quot (readArray scratch 20) (readArray scratch 8)) >>= writeArray scratch 26
          liftIO $ (liftA2 quot (readArray scratch 21) (readArray scratch 8)) >>= writeArray scratch 27
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (readArray scratch 26) (pure (1024 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (readArray scratch 27) (pure (1024 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 8) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 9) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
