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
  v_mass <- newArray (0, 89) 0 :: IO (IOUArray Int Int)
  v_overflow <- newArray (0, 89) 0 :: IO (IOUArray Int Int)
  v_transferred <- newArray (0, 89) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (90 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_mass)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_overflow)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_transferred)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (3810 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (13 :: Int)) (readArray scratch 3)) (liftA2 (*) (pure (19 :: Int)) (liftA2 quot (readArray scratch 3) (pure (7 :: Int))))) (liftA2 (*) (pure (23 :: Int)) (readArray scratch 1))) (pure (90 :: Int))) >>= writeArray scratch 2
            liftIO $ (liftA2 (+) (pure (24 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (5 :: Int)) (readArray scratch 3)) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 1))) (pure (263 :: Int)))) >>= writeArray scratch 4
            liftIO $ (readArray scratch 4) >>= writeArray scratch 5
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
            whileIO (((liftA2 (>) (readArray scratch 5) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readArray scratch 6) (pure (4 :: Int))) else pure False)) $ do
              liftIO $ (liftA2 (-) (liftA2 (+) (pure (1078 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (61 :: Int)) (readArray scratch 2)) (liftA2 (*) (pure (19 :: Int)) (readArray scratch 1))) (pure (642 :: Int)))) (((readArray scratch 2) >>= readArray v_mass))) >>= writeArray scratch 7
              liftIO $ (readArray scratch 5) >>= writeArray scratch 8
              ifIO (liftA2 (<) (readArray scratch 7) (readArray scratch 8)) (do
                liftIO $ (readArray scratch 7) >>= writeArray scratch 8
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_mass)) (readArray scratch 8)) >>= uncurry (writeArray v_mass)
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_transferred)) (liftA2 (*) (readArray scratch 6) (readArray scratch 8))) >>= uncurry (writeArray v_transferred)
              liftIO $ (liftA2 (-) (readArray scratch 5) (readArray scratch 8)) >>= writeArray scratch 5
              liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 2) (pure (11 :: Int))) (pure (90 :: Int))) >>= writeArray scratch 2
              liftIO $ (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 6
              pure ()
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_overflow)) (readArray scratch 5)) >>= uncurry (writeArray v_overflow)
            ifIO (liftA2 (==) (liftA2 rem (readArray scratch 3) (pure (7 :: Int))) (pure (6 :: Int))) (do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (37 :: Int)) (readArray scratch 3)) (readArray scratch 1)) (pure (90 :: Int))) >>= writeArray scratch 9
              liftIO $ liftA2 (,) (readArray scratch 9) (liftA2 quot (((readArray scratch 9) >>= readArray v_mass)) (pure (4 :: Int))) >>= uncurry (writeArray v_mass)
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (90 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (liftA2 (+) (((readArray scratch 2) >>= readArray v_mass)) (liftA2 (*) (pure (5 :: Int)) (((readArray scratch 2) >>= readArray v_overflow)))) (((readArray scratch 2) >>= readArray v_transferred))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
