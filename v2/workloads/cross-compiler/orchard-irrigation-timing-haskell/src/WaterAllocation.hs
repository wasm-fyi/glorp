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
  scratch <- newArray (0, 6) 0 :: IO (IOUArray Int Int)
  v_moisture <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  v_duty <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  v_flow <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (36 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (128 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_duty)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_flow)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (128 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (19 :: Int)) (readArray scratch 2)) (liftA2 (*) (pure (23 :: Int)) (readArray scratch 1))) (pure (213 :: Int))) (pure (310 :: Int))) >>= uncurry (writeArray v_moisture)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (218 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (pure (128 :: Int))) $ do
              liftIO $ (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 2)) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 3))) (liftA2 (*) (readArray scratch 1) (pure (5 :: Int)))) (pure (14 :: Int))) (pure (2 :: Int))) >>= writeArray scratch 4
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 3)) (liftA2 (*) (readArray scratch 1) (pure (19 :: Int)))) (pure (89 :: Int))) >>= writeArray scratch 5
              ifIO (liftA2 (<) (readArray scratch 5) (pure (9 :: Int))) (do
                liftIO $ (liftA2 (-) (readArray scratch 4) (pure (17 :: Int))) >>= writeArray scratch 4
                pure ()) (do
                pure ())
              ifIO (((liftA2 (<) (((readArray scratch 2) >>= readArray v_moisture)) (pure (290 :: Int))) >>= \pass -> if pass then (liftA2 (<) (((readArray scratch 2) >>= readArray v_duty)) (pure (5 :: Int))) else pure False)) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_duty)) (pure (1 :: Int))) >>= uncurry (writeArray v_duty)
                pure ()) (do
                ifIO (((liftA2 (>) (((readArray scratch 2) >>= readArray v_moisture)) (pure (431 :: Int))) >>= \pass -> if pass then (liftA2 (>) (((readArray scratch 2) >>= readArray v_duty)) (pure (0 :: Int))) else pure False)) (do
                  liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (-) (((readArray scratch 2) >>= readArray v_duty)) (pure (1 :: Int))) >>= uncurry (writeArray v_duty)
                  pure ()) (do
                  pure ())
                pure ())
              liftIO $ (liftA2 (*) (((readArray scratch 2) >>= readArray v_duty)) (liftA2 (+) (pure (3 :: Int)) (liftA2 rem (readArray scratch 2) (pure (4 :: Int))))) >>= writeArray scratch 6
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_flow)) (readArray scratch 6)) >>= uncurry (writeArray v_flow)
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (liftA2 (-) (((readArray scratch 2) >>= readArray v_moisture)) (readArray scratch 4)) (readArray scratch 6)) >>= uncurry (writeArray v_moisture)
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (128 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (liftA2 (+) (((readArray scratch 2) >>= readArray v_moisture)) (liftA2 (*) (((readArray scratch 2) >>= readArray v_flow)) (pure (3 :: Int)))) (((readArray scratch 2) >>= readArray v_duty))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
