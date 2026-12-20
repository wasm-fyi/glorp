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
  v_wear <- newArray (0, 71) 0 :: IO (IOUArray Int Int)
  v_installed <- newArray (0, 71) 0 :: IO (IOUArray Int Int)
  v_renewals <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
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
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (72 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_wear)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_installed)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (12 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 3) (pure (0 :: Int)) >>= uncurry (writeArray v_renewals)
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          liftIO $ (liftA2 rem (readArray scratch 1) (pure (72 :: Int))) >>= writeArray scratch 5
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
          whileIO (liftA2 (<) (readArray scratch 4) (pure (2550 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (29 :: Int)) (readArray scratch 4)) (liftA2 (*) (pure (7 :: Int)) (liftA2 quot (readArray scratch 4) (pure (11 :: Int))))) (liftA2 (*) (pure (5 :: Int)) (readArray scratch 1))) (pure (12 :: Int))) >>= writeArray scratch 3
            liftIO $ (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 4)) (liftA2 (*) (pure (3 :: Int)) (readArray scratch 1))) (pure (35 :: Int)))) >>= writeArray scratch 7
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
            whileIO (((liftA2 (<) (readArray scratch 8) (pure (72 :: Int))) >>= \pass -> if pass then (liftA2 (==) (readArray scratch 9) (pure (0 :: Int))) else pure False)) $ do
              liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 5) (readArray scratch 8)) (pure (72 :: Int))) >>= writeArray scratch 2
              ifIO (liftA2 (==) (liftA2 rem (readArray scratch 2) (pure (12 :: Int))) (readArray scratch 3)) (do
                ifIO (liftA2 (<) (liftA2 (+) (((readArray scratch 2) >>= readArray v_wear)) (readArray scratch 7)) (pure (210 :: Int))) (do
                  liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_wear)) (readArray scratch 7)) >>= uncurry (writeArray v_wear)
                  liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_installed)) (pure (1 :: Int))) >>= uncurry (writeArray v_installed)
                  liftIO $ (readArray scratch 2) >>= writeArray scratch 5
                  liftIO $ (liftA2 (+) (liftA2 (+) (readArray scratch 6) (readArray scratch 8)) (readArray scratch 7)) >>= writeArray scratch 6
                  liftIO $ (pure (1 :: Int)) >>= writeArray scratch 9
                  pure ()) (do
                  liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_wear)
                  liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 (+) (((readArray scratch 3) >>= readArray v_renewals)) (pure (1 :: Int))) >>= uncurry (writeArray v_renewals)
                  liftIO $ (liftA2 (+) (liftA2 (+) (readArray scratch 6) (pure (23 :: Int))) (readArray scratch 8)) >>= writeArray scratch 6
                  pure ())
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 8
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (12 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 3) >>= readArray v_renewals)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (72 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (((readArray scratch 2) >>= readArray v_installed)) (((readArray scratch 2) >>= readArray v_wear))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 6) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
