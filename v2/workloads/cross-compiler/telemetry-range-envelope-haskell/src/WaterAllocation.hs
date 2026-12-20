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
  scratch <- newArray (0, 13) 0 :: IO (IOUArray Int Int)
  v_floor_tree <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_ceil_tree <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (28 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (2048 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (113 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (31 :: Int))) (pure (73 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (19 :: Int)))) (pure (2048 :: Int))) >>= writeArray scratch 3
            liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 2) (pure (2048 :: Int))) (readArray scratch 3) >>= uncurry (writeArray v_floor_tree)
            liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 2) (pure (2048 :: Int))) (readArray scratch 3) >>= uncurry (writeArray v_ceil_tree)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (2047 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (>) (readArray scratch 2) (pure (0 :: Int))) $ do
            liftIO $ (((liftA2 (*) (pure (2 :: Int)) (readArray scratch 2)) >>= readArray v_floor_tree)) >>= writeArray scratch 4
            liftIO $ (((liftA2 (*) (pure (2 :: Int)) (readArray scratch 2)) >>= readArray v_ceil_tree)) >>= writeArray scratch 5
            ifIO (liftA2 (<) (((liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 2)) (pure (1 :: Int))) >>= readArray v_floor_tree)) (readArray scratch 4)) (do
              liftIO $ (((liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 2)) (pure (1 :: Int))) >>= readArray v_floor_tree)) >>= writeArray scratch 4
              pure ()) (do
              pure ())
            ifIO (liftA2 (>) (((liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 2)) (pure (1 :: Int))) >>= readArray v_ceil_tree)) (readArray scratch 5)) (do
              liftIO $ (((liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 2)) (pure (1 :: Int))) >>= readArray v_ceil_tree)) >>= writeArray scratch 5
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 4) >>= uncurry (writeArray v_floor_tree)
            liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 5) >>= uncurry (writeArray v_ceil_tree)
            liftIO $ (liftA2 (-) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
          whileIO (liftA2 (<) (readArray scratch 6) (pure (4096 :: Int))) $ do
            ifIO (liftA2 (==) (liftA2 rem (readArray scratch 6) (pure (3 :: Int))) (pure (0 :: Int))) (do
              liftIO $ (liftA2 (+) (pure (2048 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (73 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (19 :: Int)))) (pure (2048 :: Int)))) >>= writeArray scratch 2
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (29 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (131 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 6) (pure (13 :: Int))) (pure (337 :: Int)))) (pure (2048 :: Int))) >>= writeArray scratch 7
              liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 7) >>= uncurry (writeArray v_floor_tree)
              liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 7) >>= uncurry (writeArray v_ceil_tree)
              liftIO $ (liftA2 quot (readArray scratch 2) (pure (2 :: Int))) >>= writeArray scratch 2
              whileIO (liftA2 (>) (readArray scratch 2) (pure (0 :: Int))) $ do
                liftIO $ (((liftA2 (*) (pure (2 :: Int)) (readArray scratch 2)) >>= readArray v_floor_tree)) >>= writeArray scratch 8
                liftIO $ (((liftA2 (*) (pure (2 :: Int)) (readArray scratch 2)) >>= readArray v_ceil_tree)) >>= writeArray scratch 9
                ifIO (liftA2 (<) (((liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 2)) (pure (1 :: Int))) >>= readArray v_floor_tree)) (readArray scratch 8)) (do
                  liftIO $ (((liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 2)) (pure (1 :: Int))) >>= readArray v_floor_tree)) >>= writeArray scratch 8
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (>) (((liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 2)) (pure (1 :: Int))) >>= readArray v_ceil_tree)) (readArray scratch 9)) (do
                  liftIO $ (((liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 2)) (pure (1 :: Int))) >>= readArray v_ceil_tree)) >>= writeArray scratch 9
                  pure ()) (do
                  pure ())
                liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 8) >>= uncurry (writeArray v_floor_tree)
                liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 9) >>= uncurry (writeArray v_ceil_tree)
                liftIO $ (liftA2 quot (readArray scratch 2) (pure (2 :: Int))) >>= writeArray scratch 2
                pure ()
              pure ()) (do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (79 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (89 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 6) (pure (17 :: Int))) (pure (189 :: Int)))) (pure (1976 :: Int))) >>= writeArray scratch 10
              liftIO $ (liftA2 (+) (liftA2 (+) (readArray scratch 10) (pure (2 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (71 :: Int)))) >>= writeArray scratch 11
              liftIO $ (liftA2 (+) (readArray scratch 10) (pure (2048 :: Int))) >>= writeArray scratch 10
              liftIO $ (liftA2 (+) (readArray scratch 11) (pure (2048 :: Int))) >>= writeArray scratch 11
              liftIO $ (pure (2048 :: Int)) >>= writeArray scratch 12
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
              whileIO (liftA2 (<) (readArray scratch 10) (readArray scratch 11)) $ do
                ifIO (liftA2 (==) (liftA2 rem (readArray scratch 10) (pure (2 :: Int))) (pure (1 :: Int))) (do
                  ifIO (liftA2 (<) (((readArray scratch 10) >>= readArray v_floor_tree)) (readArray scratch 12)) (do
                    liftIO $ (((readArray scratch 10) >>= readArray v_floor_tree)) >>= writeArray scratch 12
                    pure ()) (do
                    pure ())
                  ifIO (liftA2 (>) (((readArray scratch 10) >>= readArray v_ceil_tree)) (readArray scratch 13)) (do
                    liftIO $ (((readArray scratch 10) >>= readArray v_ceil_tree)) >>= writeArray scratch 13
                    pure ()) (do
                    pure ())
                  liftIO $ (liftA2 (+) (readArray scratch 10) (pure (1 :: Int))) >>= writeArray scratch 10
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (==) (liftA2 rem (readArray scratch 11) (pure (2 :: Int))) (pure (1 :: Int))) (do
                  liftIO $ (liftA2 (-) (readArray scratch 11) (pure (1 :: Int))) >>= writeArray scratch 11
                  ifIO (liftA2 (<) (((readArray scratch 11) >>= readArray v_floor_tree)) (readArray scratch 12)) (do
                    liftIO $ (((readArray scratch 11) >>= readArray v_floor_tree)) >>= writeArray scratch 12
                    pure ()) (do
                    pure ())
                  ifIO (liftA2 (>) (((readArray scratch 11) >>= readArray v_ceil_tree)) (readArray scratch 13)) (do
                    liftIO $ (((readArray scratch 11) >>= readArray v_ceil_tree)) >>= writeArray scratch 13
                    pure ()) (do
                    pure ())
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 quot (readArray scratch 10) (pure (2 :: Int))) >>= writeArray scratch 10
                liftIO $ (liftA2 quot (readArray scratch 11) (pure (2 :: Int))) >>= writeArray scratch 11
                pure ()
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 13) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 12) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 6
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
