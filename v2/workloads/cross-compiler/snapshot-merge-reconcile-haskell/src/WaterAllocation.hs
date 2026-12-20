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
  scratch <- newArray (0, 14) 0 :: IO (IOUArray Int Int)
  v_keys <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_clocks <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_entries <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_heads <- newArray (0, 2) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (3 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_heads)
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
            whileIO (liftA2 (<) (readArray scratch 4) (pure (1024 :: Int))) $ do
              liftIO $ (liftA2 (+) (readArray scratch 3) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (29 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 2) (pure (7 :: Int)))) (pure (4 :: Int)))) >>= writeArray scratch 3
              liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (1024 :: Int))) (readArray scratch 4)) >>= writeArray scratch 5
              liftIO $ liftA2 (,) (readArray scratch 5) (readArray scratch 3) >>= uncurry (writeArray v_keys)
              liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (17 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (37 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 2) (pure (23 :: Int)))) (pure (213 :: Int)))) >>= uncurry (writeArray v_clocks)
              liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (19 :: Int)))) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int)))) (pure (107 :: Int))) >>= uncurry (writeArray v_entries)
              ifIO (liftA2 (==) (liftA2 rem (liftA2 (+) (liftA2 (+) (readArray scratch 3) (liftA2 (*) (readArray scratch 2) (pure (7 :: Int)))) (readArray scratch 4)) (pure (11 :: Int))) (pure (0 :: Int))) (do
                liftIO $ liftA2 (,) (readArray scratch 5) (pure (0 :: Int)) >>= uncurry (writeArray v_entries)
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 6
          whileIO (liftA2 (>) (readArray scratch 6) (pure (0 :: Int))) $ do
            liftIO $ (pure (8192 :: Int)) >>= writeArray scratch 7
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (pure (3 :: Int))) $ do
              liftIO $ (((readArray scratch 2) >>= readArray v_heads)) >>= writeArray scratch 8
              ifIO (liftA2 (<) (readArray scratch 8) (pure (1024 :: Int))) (do
                liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (1024 :: Int))) (readArray scratch 8)) >>= writeArray scratch 9
                ifIO (liftA2 (<) (((readArray scratch 9) >>= readArray v_keys)) (readArray scratch 7)) (do
                  liftIO $ (((readArray scratch 9) >>= readArray v_keys)) >>= writeArray scratch 7
                  pure ()) (do
                  pure ())
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            ifIO (liftA2 (==) (readArray scratch 7) (pure (8192 :: Int))) (do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
              pure ()) (do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (<) (readArray scratch 2) (pure (3 :: Int))) $ do
                liftIO $ (((readArray scratch 2) >>= readArray v_heads)) >>= writeArray scratch 12
                liftIO $ (pure (1 :: Int)) >>= writeArray scratch 13
                whileIO (((liftA2 (<) (readArray scratch 12) (pure (1024 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 13) (pure (0 :: Int))) else pure False)) $ do
                  liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (1024 :: Int))) (readArray scratch 12)) >>= writeArray scratch 14
                  ifIO (liftA2 (==) (((readArray scratch 14) >>= readArray v_keys)) (readArray scratch 7)) (do
                    ifIO (liftA2 (>=) (((readArray scratch 14) >>= readArray v_clocks)) (readArray scratch 10)) (do
                      liftIO $ (((readArray scratch 14) >>= readArray v_clocks)) >>= writeArray scratch 10
                      liftIO $ (((readArray scratch 14) >>= readArray v_entries)) >>= writeArray scratch 11
                      pure ()) (do
                      pure ())
                    liftIO $ (liftA2 (+) (readArray scratch 12) (pure (1 :: Int))) >>= writeArray scratch 12
                    pure ()) (do
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
                    pure ())
                  pure ()
                liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 12) >>= uncurry (writeArray v_heads)
                liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
                pure ()
              ifIO (liftA2 (>) (readArray scratch 11) (pure (0 :: Int))) (do
                liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 7) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
                liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (liftA2 (*) (readArray scratch 10) (pure (113 :: Int))) (readArray scratch 11)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
                pure ()) (do
                pure ())
              pure ())
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 1) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
