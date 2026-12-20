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
  scratch <- newArray (0, 19) 0 :: IO (IOUArray Int Int)
  v_past_input <- newArray (0, 88) 0 :: IO (IOUArray Int Int)
  v_past_output <- newArray (0, 88) 0 :: IO (IOUArray Int Int)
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
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
          whileIO (liftA2 (<) (readArray scratch 8) (pure (8192 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (37 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 8) (pure (41 :: Int))) (pure (17 :: Int)))) (pure (128 :: Int))) >>= writeArray scratch 9
            liftIO $ (liftA2 (+) (liftA2 (+) (pure (160 :: Int)) (liftA2 (*) (readArray scratch 9) (liftA2 (+) (pure (4 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 quot (readArray scratch 8) (pure (641 :: Int))) (readArray scratch 1)) (pure (5 :: Int)))))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (113 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (61 :: Int)))) >>= writeArray scratch 10
            ifIO (liftA2 (>) (readArray scratch 2) (pure (4 :: Int))) (do
              liftIO $ (liftA2 (-) (liftA2 (*) (readArray scratch 2) (readArray scratch 6)) (liftA2 (*) (readArray scratch 4) (readArray scratch 4))) >>= writeArray scratch 11
              liftIO $ (liftA2 (-) (liftA2 (*) (readArray scratch 2) (readArray scratch 7)) (liftA2 (*) (readArray scratch 4) (readArray scratch 5))) >>= writeArray scratch 12
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
              ifIO (liftA2 (>) (readArray scratch 11) (pure (0 :: Int))) (do
                liftIO $ (liftA2 quot (liftA2 (*) (pure (4 :: Int)) (readArray scratch 12)) (readArray scratch 11)) >>= writeArray scratch 13
                pure ()) (do
                pure ())
              liftIO $ (liftA2 quot (readArray scratch 5) (readArray scratch 2)) >>= writeArray scratch 14
              liftIO $ (liftA2 quot (readArray scratch 4) (readArray scratch 2)) >>= writeArray scratch 15
              liftIO $ (liftA2 (+) (readArray scratch 14) (liftA2 quot (liftA2 (*) (readArray scratch 13) (liftA2 (-) (readArray scratch 9) (readArray scratch 15))) (pure (4 :: Int)))) >>= writeArray scratch 16
              liftIO $ (liftA2 (-) (readArray scratch 10) (readArray scratch 16)) >>= writeArray scratch 17
              ifIO (liftA2 (<) (readArray scratch 17) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 17)) >>= writeArray scratch 17
                pure ()) (do
                pure ())
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 17) (pure (31 :: Int))) (liftA2 (*) (pure (4 :: Int)) (readArray scratch 16))) (pure (8192 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              pure ()) (do
              pure ())
            ifIO (liftA2 (==) (readArray scratch 2) (pure (89 :: Int))) (do
              liftIO $ (((readArray scratch 3) >>= readArray v_past_input)) >>= writeArray scratch 18
              liftIO $ (((readArray scratch 3) >>= readArray v_past_output)) >>= writeArray scratch 19
              liftIO $ (liftA2 (-) (readArray scratch 4) (readArray scratch 18)) >>= writeArray scratch 4
              liftIO $ (liftA2 (-) (readArray scratch 5) (readArray scratch 19)) >>= writeArray scratch 5
              liftIO $ (liftA2 (-) (readArray scratch 6) (liftA2 (*) (readArray scratch 18) (readArray scratch 18))) >>= writeArray scratch 6
              liftIO $ (liftA2 (-) (readArray scratch 7) (liftA2 (*) (readArray scratch 18) (readArray scratch 19))) >>= writeArray scratch 7
              pure ()) (do
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ())
            liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 9) >>= uncurry (writeArray v_past_input)
            liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 10) >>= uncurry (writeArray v_past_output)
            liftIO $ (liftA2 (+) (readArray scratch 4) (readArray scratch 9)) >>= writeArray scratch 4
            liftIO $ (liftA2 (+) (readArray scratch 5) (readArray scratch 10)) >>= writeArray scratch 5
            liftIO $ (liftA2 (+) (readArray scratch 6) (liftA2 (*) (readArray scratch 9) (readArray scratch 9))) >>= writeArray scratch 6
            liftIO $ (liftA2 (+) (readArray scratch 7) (liftA2 (*) (readArray scratch 9) (readArray scratch 10))) >>= writeArray scratch 7
            liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) (pure (89 :: Int))) >>= writeArray scratch 3
            liftIO $ (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 8
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
