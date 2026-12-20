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
  v_occupancy <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  v_base_section <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  v_revenue <- newArray (0, 7) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (71 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (64 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_base_section)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_occupancy)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (8 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 3) (pure (0 :: Int)) >>= uncurry (writeArray v_revenue)
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (64 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (3 :: Int)) (readArray scratch 2)) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 1))) (pure (8 :: Int))) >>= uncurry (writeArray v_base_section)
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 2)) (liftA2 (*) (pure (13 :: Int)) (readArray scratch 1))) (pure (40 :: Int))) >>= uncurry (writeArray v_occupancy)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          whileIO (liftA2 (<) (readArray scratch 4) (pure (243 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (67 :: Int))) (liftA2 (*) (pure (19 :: Int)) (readArray scratch 1))) (pure (8 :: Int))) >>= writeArray scratch 5
            liftIO $ (liftA2 (+) (pure (7 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (29 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (37 :: Int)))) >>= writeArray scratch 6
            liftIO $ (liftA2 (+) (pure (47 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (204 :: Int)))) >>= writeArray scratch 7
            liftIO $ (pure (64 :: Int)) >>= writeArray scratch 8
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (pure (64 :: Int))) $ do
              ifIO (((liftA2 (==) (((readArray scratch 2) >>= readArray v_base_section)) (readArray scratch 5)) >>= \pass -> if pass then (((liftA2 (<=) (liftA2 (+) (((readArray scratch 2) >>= readArray v_occupancy)) (readArray scratch 6)) (pure (100 :: Int))) >>= \pass -> if pass then (liftA2 (>=) (((readArray scratch 2) >>= readArray v_occupancy)) (readArray scratch 9)) else pure False)) else pure False)) (do
                liftIO $ (((readArray scratch 2) >>= readArray v_occupancy)) >>= writeArray scratch 9
                liftIO $ (readArray scratch 2) >>= writeArray scratch 8
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            ifIO (liftA2 (<) (readArray scratch 8) (pure (64 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (+) (((readArray scratch 8) >>= readArray v_occupancy)) (readArray scratch 6)) >>= uncurry (writeArray v_occupancy)
              liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 (+) (((readArray scratch 5) >>= readArray v_revenue)) (liftA2 (*) (readArray scratch 6) (readArray scratch 7))) >>= uncurry (writeArray v_revenue)
              pure ()) (do
              liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 (+) (((readArray scratch 5) >>= readArray v_revenue)) (liftA2 quot (readArray scratch 7) (pure (3 :: Int)))) >>= uncurry (writeArray v_revenue)
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (8 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 3) >>= readArray v_revenue)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
