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
  v_district_energy <- newArray (0, 71) 0 :: IO (IOUArray Int Int)
  v_district_revenue <- newArray (0, 71) 0 :: IO (IOUArray Int Int)
  v_service_class <- newArray (0, 71) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (72 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_district_energy)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_district_revenue)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_service_class)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (4096 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (97 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (19 :: Int))) (pure (43 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (72 :: Int))) >>= writeArray scratch 2
            liftIO $ (liftA2 (+) (pure (40 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (97 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (7 :: Int))) (pure (137 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (41 :: Int)))) (pure (931 :: Int)))) >>= writeArray scratch 4
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (24 :: Int))) >>= writeArray scratch 5
            liftIO $ (liftA2 (+) (pure (17 :: Int)) (liftA2 rem (readArray scratch 2) (pure (9 :: Int)))) >>= writeArray scratch 6
            ifIO (((liftA2 (>=) (readArray scratch 5) (pure (16 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readArray scratch 5) (pure (21 :: Int))) else pure False)) (do
              liftIO $ (liftA2 (+) (readArray scratch 6) (pure (11 :: Int))) >>= writeArray scratch 6
              pure ()) (do
              pure ())
            ifIO (liftA2 (==) (liftA2 rem (liftA2 (+) (readArray scratch 3) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (37 :: Int))) (pure (0 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (-) (((readArray scratch 2) >>= readArray v_district_revenue)) (liftA2 (*) (readArray scratch 4) (readArray scratch 6))) >>= uncurry (writeArray v_district_revenue)
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (-) (((readArray scratch 2) >>= readArray v_district_energy)) (readArray scratch 4)) >>= uncurry (writeArray v_district_energy)
              pure ()) (do
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_district_revenue)) (liftA2 (*) (readArray scratch 4) (readArray scratch 6))) >>= uncurry (writeArray v_district_revenue)
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_district_energy)) (readArray scratch 4)) >>= uncurry (writeArray v_district_energy)
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_service_class)) (pure (1 :: Int))) >>= uncurry (writeArray v_service_class)
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (72 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (((readArray scratch 2) >>= readArray v_district_energy)) (pure (1000000 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (((readArray scratch 2) >>= readArray v_district_revenue)) (pure (3000000 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 2) >>= readArray v_service_class)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
