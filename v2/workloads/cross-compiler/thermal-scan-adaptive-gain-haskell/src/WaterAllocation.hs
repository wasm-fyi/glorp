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
  scratch <- newArray (0, 9) 0 :: IO (IOUArray Int Int)
  v_band_exposure <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (16 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_band_exposure)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (16384 :: Int))) $ do
            liftIO $ (liftA2 rem (readArray scratch 3) (pure (128 :: Int))) >>= writeArray scratch 4
            liftIO $ (liftA2 quot (readArray scratch 3) (pure (128 :: Int))) >>= writeArray scratch 5
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (73 :: Int)) (readArray scratch 4)) (liftA2 (*) (pure (47 :: Int)) (readArray scratch 5))) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 1))) (liftA2 (*) (liftA2 (*) (readArray scratch 4) (readArray scratch 5)) (pure (3 :: Int)))) (pure (4096 :: Int))) >>= writeArray scratch 6
            liftIO $ (liftA2 (+) (pure (80 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 4)) (liftA2 (*) (pure (5 :: Int)) (readArray scratch 1))) (pure (240 :: Int)))) >>= writeArray scratch 7
            liftIO $ (liftA2 (+) (pure (4 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 quot (readArray scratch 4) (pure (8 :: Int))) (readArray scratch 1)) (pure (7 :: Int)))) >>= writeArray scratch 8
            liftIO $ (liftA2 (-) (readArray scratch 6) (readArray scratch 7)) >>= writeArray scratch 9
            ifIO (liftA2 (<) (readArray scratch 9) (pure (0 :: Int))) (do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
              pure ()) (do
              pure ())
            ifIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (29 :: Int)) (readArray scratch 4)) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 5))) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 1))) (pure (119 :: Int))) (pure (21 :: Int))) (do
              liftIO $ (liftA2 (+) (liftA2 quot (readArray scratch 9) (pure (4 :: Int))) (pure (704 :: Int))) >>= writeArray scratch 9
              pure ()) (do
              liftIO $ (liftA2 quot (liftA2 (*) (readArray scratch 9) (readArray scratch 8)) (pure (8 :: Int))) >>= writeArray scratch 9
              pure ())
            ifIO (liftA2 (>) (readArray scratch 9) (pure (4095 :: Int))) (do
              liftIO $ (pure (4095 :: Int)) >>= writeArray scratch 9
              pure ()) (do
              pure ())
            liftIO $ (liftA2 quot (readArray scratch 4) (pure (8 :: Int))) >>= writeArray scratch 2
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_band_exposure)) (readArray scratch 9)) >>= uncurry (writeArray v_band_exposure)
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (16 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 2) >>= readArray v_band_exposure)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
