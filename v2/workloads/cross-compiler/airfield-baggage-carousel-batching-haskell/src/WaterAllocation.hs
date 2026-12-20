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
  v_bags <- newArray (0, 84) 0 :: IO (IOUArray Int Int)
  v_exchanges <- newArray (0, 84) 0 :: IO (IOUArray Int Int)
  v_failures <- newArray (0, 84) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (31 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (85 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_bags)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_exchanges)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_failures)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (1910 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 3)) (liftA2 (*) (pure (5 :: Int)) (liftA2 quot (readArray scratch 3) (pure (13 :: Int))))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (85 :: Int))) >>= writeArray scratch 2
            liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 2) (pure (23 :: Int))) (pure (85 :: Int))) >>= writeArray scratch 4
            liftIO $ (liftA2 (+) (pure (7 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (147 :: Int)))) >>= writeArray scratch 5
            ifIO (((liftA2 (>) (liftA2 (+) (((readArray scratch 2) >>= readArray v_bags)) (readArray scratch 5)) (pure (161 :: Int))) >>= \pass -> if pass then (liftA2 (<=) (liftA2 (+) (((readArray scratch 4) >>= readArray v_bags)) (readArray scratch 5)) (pure (161 :: Int))) else pure False)) (do
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_exchanges)) (readArray scratch 5)) >>= uncurry (writeArray v_exchanges)
              liftIO $ (readArray scratch 4) >>= writeArray scratch 2
              pure ()) (do
              pure ())
            ifIO (liftA2 (>) (liftA2 (+) (((readArray scratch 2) >>= readArray v_bags)) (readArray scratch 5)) (pure (161 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_failures)) (readArray scratch 5)) >>= uncurry (writeArray v_failures)
              pure ()) (do
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_bags)) (readArray scratch 5)) >>= uncurry (writeArray v_bags)
              pure ())
            ifIO (liftA2 (==) (liftA2 rem (readArray scratch 3) (pure (3 :: Int))) (pure (2 :: Int))) (do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 3)) (readArray scratch 1)) (pure (85 :: Int))) >>= writeArray scratch 6
              liftIO $ liftA2 (,) (readArray scratch 6) (liftA2 quot (((readArray scratch 6) >>= readArray v_bags)) (pure (3 :: Int))) >>= uncurry (writeArray v_bags)
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (85 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (liftA2 (+) (((readArray scratch 2) >>= readArray v_bags)) (liftA2 (*) (pure (3 :: Int)) (((readArray scratch 2) >>= readArray v_exchanges)))) (liftA2 (*) (pure (11 :: Int)) (((readArray scratch 2) >>= readArray v_failures)))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
