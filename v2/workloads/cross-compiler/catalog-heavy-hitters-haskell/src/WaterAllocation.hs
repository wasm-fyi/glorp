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
  scratch <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_keys <- newArray (0, 14) 0 :: IO (IOUArray Int Int)
  v_scores <- newArray (0, 14) 0 :: IO (IOUArray Int Int)
  v_exact <- newArray (0, 14) 0 :: IO (IOUArray Int Int)
  v_orders <- newArray (0, 19199) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (15 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_keys)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_scores)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_exact)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (19200 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (83 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (91 :: Int))) (pure (31 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (37 :: Int)))) (pure (8192 :: Int))) >>= writeArray scratch 4
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (31 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (41 :: Int))) (pure (9 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (89 :: Int))) >>= writeArray scratch 5
            ifIO (liftA2 (<) (readArray scratch 5) (pure (35 :: Int))) (do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int))) (liftA2 (*) (liftA2 rem (readArray scratch 5) (pure (3 :: Int))) (pure (79 :: Int)))) (pure (8192 :: Int))) >>= writeArray scratch 4
              pure ()) (do
              ifIO (liftA2 (<) (readArray scratch 5) (pure (51 :: Int))) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int))) (liftA2 (*) (liftA2 rem (readArray scratch 5) (pure (5 :: Int))) (pure (7 :: Int)))) (pure (8192 :: Int))) >>= writeArray scratch 4
                pure ()) (do
                pure ())
              pure ())
            liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 4) >>= uncurry (writeArray v_orders)
            liftIO $ (pure (15 :: Int)) >>= writeArray scratch 6
            liftIO $ (pure (15 :: Int)) >>= writeArray scratch 7
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (pure (15 :: Int))) $ do
              ifIO (((liftA2 (==) (((readArray scratch 2) >>= readArray v_scores)) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (==) (readArray scratch 6) (pure (15 :: Int))) else pure False)) (do
                liftIO $ (readArray scratch 2) >>= writeArray scratch 6
                pure ()) (do
                pure ())
              ifIO (((liftA2 (>) (((readArray scratch 2) >>= readArray v_scores)) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (==) (((readArray scratch 2) >>= readArray v_keys)) (readArray scratch 4)) else pure False)) (do
                liftIO $ (readArray scratch 2) >>= writeArray scratch 7
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            ifIO (liftA2 (<) (readArray scratch 7) (pure (15 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (+) (((readArray scratch 7) >>= readArray v_scores)) (pure (1 :: Int))) >>= uncurry (writeArray v_scores)
              pure ()) (do
              ifIO (liftA2 (<) (readArray scratch 6) (pure (15 :: Int))) (do
                liftIO $ liftA2 (,) (readArray scratch 6) (pure (1 :: Int)) >>= uncurry (writeArray v_scores)
                liftIO $ liftA2 (,) (readArray scratch 6) (readArray scratch 4) >>= uncurry (writeArray v_keys)
                pure ()) (do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
                whileIO (liftA2 (<) (readArray scratch 2) (pure (15 :: Int))) $ do
                  liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (-) (((readArray scratch 2) >>= readArray v_scores)) (pure (1 :: Int))) >>= uncurry (writeArray v_scores)
                  liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
                  pure ()
                pure ())
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (19200 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (pure (15 :: Int))) $ do
              ifIO (((liftA2 (>) (((readArray scratch 2) >>= readArray v_scores)) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (==) (((readArray scratch 2) >>= readArray v_keys)) (((readArray scratch 3) >>= readArray v_orders))) else pure False)) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_exact)) (pure (1 :: Int))) >>= uncurry (writeArray v_exact)
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 9
          whileIO (liftA2 (>) (readArray scratch 9) (pure (0 :: Int))) $ do
            liftIO $ (pure (8192 :: Int)) >>= writeArray scratch 10
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (pure (15 :: Int))) $ do
              ifIO (((liftA2 (>) (((readArray scratch 2) >>= readArray v_exact)) (pure (1200 :: Int))) >>= \pass -> if pass then (((liftA2 (>=) (((readArray scratch 2) >>= readArray v_keys)) (readArray scratch 8)) >>= \pass -> if pass then (liftA2 (<) (((readArray scratch 2) >>= readArray v_keys)) (readArray scratch 10)) else pure False)) else pure False)) (do
                liftIO $ (((readArray scratch 2) >>= readArray v_keys)) >>= writeArray scratch 10
                liftIO $ (((readArray scratch 2) >>= readArray v_exact)) >>= writeArray scratch 11
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            ifIO (liftA2 (<) (readArray scratch 10) (pure (8192 :: Int))) (do
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 10) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 11) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              liftIO $ (liftA2 (+) (readArray scratch 10) (pure (1 :: Int))) >>= writeArray scratch 8
              pure ()) (do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
              pure ())
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 1) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
