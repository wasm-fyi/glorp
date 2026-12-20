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
  scratch <- newArray (0, 10) 0 :: IO (IOUArray Int Int)
  v_required <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_stock <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_ordered <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (40 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (512 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_required)
            ifIO (liftA2 (>) (readArray scratch 2) (pure (463 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (pure (20 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (71 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (127 :: Int)))) >>= uncurry (writeArray v_required)
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (19 :: Int))) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (43 :: Int)))) (pure (93 :: Int))) >>= uncurry (writeArray v_stock)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_ordered)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (512 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (>) (readArray scratch 2) (pure (0 :: Int))) $ do
            liftIO $ (liftA2 (-) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            liftIO $ (liftA2 (-) (((readArray scratch 2) >>= readArray v_required)) (((readArray scratch 2) >>= readArray v_stock))) >>= writeArray scratch 3
            ifIO (liftA2 (>) (readArray scratch 3) (pure (0 :: Int))) (do
              liftIO $ (liftA2 (+) (pure (3 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (41 :: Int)))) >>= writeArray scratch 4
              liftIO $ (liftA2 (*) (liftA2 quot (liftA2 (-) (liftA2 (+) (readArray scratch 3) (readArray scratch 4)) (pure (1 :: Int))) (readArray scratch 4)) (readArray scratch 4)) >>= writeArray scratch 5
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (readArray scratch 5) (pure (1000003 :: Int))) >>= uncurry (writeArray v_ordered)
              ifIO (liftA2 (>) (readArray scratch 2) (pure (0 :: Int))) (do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
                liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (97 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (5 :: Int)))) >>= writeArray scratch 7
                whileIO (liftA2 (<) (readArray scratch 6) (readArray scratch 7)) $ do
                  liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (liftA2 (+) (pure (17 :: Int)) (liftA2 (*) (readArray scratch 6) (pure (31 :: Int))))) (liftA2 (*) (readArray scratch 1) (pure (19 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (11 :: Int))) (pure (7 :: Int)))) (readArray scratch 2)) >>= writeArray scratch 8
                  liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (7 :: Int)))) (readArray scratch 1)) (pure (5 :: Int)))) >>= writeArray scratch 9
                  liftIO $ (liftA2 (+) (((readArray scratch 8) >>= readArray v_required)) (liftA2 (*) (readArray scratch 5) (readArray scratch 9))) >>= writeArray scratch 10
                  ifIO (liftA2 (>) (readArray scratch 10) (pure (8000000 :: Int))) (do
                    liftIO $ (pure (8000000 :: Int)) >>= writeArray scratch 10
                    pure ()) (do
                    pure ())
                  liftIO $ liftA2 (,) (readArray scratch 8) (readArray scratch 10) >>= uncurry (writeArray v_required)
                  liftIO $ (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 6
                  pure ()
                pure ()) (do
                pure ())
              pure ()) (do
              pure ())
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (512 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 2) >>= readArray v_ordered)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
