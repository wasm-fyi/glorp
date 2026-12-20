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
  scratch <- newArray (0, 21) 0 :: IO (IOUArray Int Int)
  v_buckets <- newArray (0, 255) 0 :: IO (IOUArray Int Int)
  v_next_point <- newArray (0, 2048) 0 :: IO (IOUArray Int Int)
  v_point_x <- newArray (0, 2048) 0 :: IO (IOUArray Int Int)
  v_point_y <- newArray (0, 2048) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (28 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (256 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_buckets)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<=) (readArray scratch 3) (pure (2048 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (109 :: Int))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (37 :: Int))) (readArray scratch 1)) (pure (43 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (71 :: Int)))) (pure (1024 :: Int))) >>= writeArray scratch 4
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (157 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (19 :: Int))) (pure (31 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (37 :: Int)))) (pure (1024 :: Int))) >>= writeArray scratch 5
            liftIO $ (liftA2 (+) (liftA2 (*) (liftA2 quot (readArray scratch 5) (pure (64 :: Int))) (pure (16 :: Int))) (liftA2 quot (readArray scratch 4) (pure (64 :: Int)))) >>= writeArray scratch 2
            liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 4) >>= uncurry (writeArray v_point_x)
            liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 5) >>= uncurry (writeArray v_point_y)
            liftIO $ liftA2 (,) (readArray scratch 3) (((readArray scratch 2) >>= readArray v_buckets)) >>= uncurry (writeArray v_next_point)
            liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 3) >>= uncurry (writeArray v_buckets)
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
          whileIO (liftA2 (<) (readArray scratch 6) (pure (160 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (71 :: Int))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readArray scratch 6) (pure (11 :: Int))) (readArray scratch 1)) (pure (37 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (1024 :: Int))) >>= writeArray scratch 7
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (193 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 6) (pure (17 :: Int))) (pure (47 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (53 :: Int)))) (pure (1024 :: Int))) >>= writeArray scratch 8
            liftIO $ (liftA2 (+) (pure (14 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (119 :: Int)))) >>= writeArray scratch 9
            liftIO $ (liftA2 (*) (readArray scratch 9) (readArray scratch 9)) >>= writeArray scratch 10
            liftIO $ (liftA2 (+) (readArray scratch 10) (pure (1 :: Int))) >>= writeArray scratch 11
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
            liftIO $ (pure (15 :: Int)) >>= writeArray scratch 14
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 15
            liftIO $ (pure (15 :: Int)) >>= writeArray scratch 16
            ifIO (liftA2 (>=) (readArray scratch 7) (readArray scratch 9)) (do
              liftIO $ (liftA2 quot (liftA2 (-) (readArray scratch 7) (readArray scratch 9)) (pure (64 :: Int))) >>= writeArray scratch 15
              pure ()) (do
              pure ())
            ifIO (liftA2 (>=) (readArray scratch 8) (readArray scratch 9)) (do
              liftIO $ (liftA2 quot (liftA2 (-) (readArray scratch 8) (readArray scratch 9)) (pure (64 :: Int))) >>= writeArray scratch 13
              pure ()) (do
              pure ())
            ifIO (liftA2 (<) (liftA2 (+) (readArray scratch 7) (readArray scratch 9)) (pure (1024 :: Int))) (do
              liftIO $ (liftA2 quot (liftA2 (+) (readArray scratch 7) (readArray scratch 9)) (pure (64 :: Int))) >>= writeArray scratch 16
              pure ()) (do
              pure ())
            ifIO (liftA2 (<) (liftA2 (+) (readArray scratch 8) (readArray scratch 9)) (pure (1024 :: Int))) (do
              liftIO $ (liftA2 quot (liftA2 (+) (readArray scratch 8) (readArray scratch 9)) (pure (64 :: Int))) >>= writeArray scratch 14
              pure ()) (do
              pure ())
            liftIO $ (readArray scratch 13) >>= writeArray scratch 17
            whileIO (liftA2 (<=) (readArray scratch 17) (readArray scratch 14)) $ do
              liftIO $ (readArray scratch 15) >>= writeArray scratch 18
              whileIO (liftA2 (<=) (readArray scratch 18) (readArray scratch 16)) $ do
                liftIO $ (((liftA2 (+) (liftA2 (*) (pure (16 :: Int)) (readArray scratch 17)) (readArray scratch 18)) >>= readArray v_buckets)) >>= writeArray scratch 3
                whileIO (liftA2 (>) (readArray scratch 3) (pure (0 :: Int))) $ do
                  liftIO $ (liftA2 (-) (readArray scratch 7) (((readArray scratch 3) >>= readArray v_point_x))) >>= writeArray scratch 19
                  liftIO $ (liftA2 (-) (readArray scratch 8) (((readArray scratch 3) >>= readArray v_point_y))) >>= writeArray scratch 20
                  liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 19) (readArray scratch 19)) (liftA2 (*) (readArray scratch 20) (readArray scratch 20))) >>= writeArray scratch 21
                  ifIO (liftA2 (<=) (readArray scratch 21) (readArray scratch 10)) (do
                    liftIO $ (liftA2 (+) (readArray scratch 12) (pure (1 :: Int))) >>= writeArray scratch 12
                    ifIO (liftA2 (<) (readArray scratch 21) (readArray scratch 11)) (do
                      liftIO $ (readArray scratch 21) >>= writeArray scratch 11
                      pure ()) (do
                      pure ())
                    pure ()) (do
                    pure ())
                  liftIO $ (((readArray scratch 3) >>= readArray v_next_point)) >>= writeArray scratch 3
                  pure ()
                liftIO $ (liftA2 (+) (readArray scratch 18) (pure (1 :: Int))) >>= writeArray scratch 18
                pure ()
              liftIO $ (liftA2 (+) (readArray scratch 17) (pure (1 :: Int))) >>= writeArray scratch 17
              pure ()
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 12) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 11) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 6
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
