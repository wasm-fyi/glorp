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
  scratch <- newArray (0, 12) 0 :: IO (IOUArray Int Int)
  v_ground <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_exposed <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (3072 :: Int))) $ do
            liftIO $ (liftA2 rem (readArray scratch 2) (pure (64 :: Int))) >>= writeArray scratch 3
            liftIO $ (liftA2 quot (readArray scratch 2) (pure (64 :: Int))) >>= writeArray scratch 4
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (liftA2 (+) (pure (45 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (5 :: Int))) (liftA2 quot (readArray scratch 4) (pure (7 :: Int)))) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (53 :: Int)))) (pure (173 :: Int)))) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (37 :: Int)))) (pure (57 :: Int)))) >>= uncurry (writeArray v_ground)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_exposed)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
          whileIO (liftA2 (<) (readArray scratch 5) (pure (4 :: Int))) $ do
            liftIO $ (liftA2 (+) (pure (3 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (19 :: Int)))) (pure (27 :: Int)))) >>= writeArray scratch 6
            liftIO $ (pure (48 :: Int)) >>= writeArray scratch 7
            liftIO $ (pure (64 :: Int)) >>= writeArray scratch 8
            ifIO (liftA2 (>) (readArray scratch 5) (pure (1 :: Int))) (do
              liftIO $ (pure (64 :: Int)) >>= writeArray scratch 7
              liftIO $ (pure (48 :: Int)) >>= writeArray scratch 8
              pure ()) (do
              pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
            whileIO (liftA2 (<) (readArray scratch 9) (readArray scratch 7)) $ do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
              whileIO (liftA2 (<) (readArray scratch 10) (readArray scratch 8)) $ do
                liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 9) (pure (64 :: Int))) (readArray scratch 10)) >>= writeArray scratch 2
                ifIO (liftA2 (==) (readArray scratch 5) (pure (1 :: Int))) (do
                  liftIO $ (liftA2 (-) (liftA2 (+) (liftA2 (*) (readArray scratch 9) (pure (64 :: Int))) (pure (63 :: Int))) (readArray scratch 10)) >>= writeArray scratch 2
                  pure ()) (do
                  ifIO (liftA2 (==) (readArray scratch 5) (pure (2 :: Int))) (do
                    liftIO $ (liftA2 (+) (liftA2 (*) (pure (64 :: Int)) (readArray scratch 10)) (readArray scratch 9)) >>= writeArray scratch 2
                    pure ()) (do
                    ifIO (liftA2 (==) (readArray scratch 5) (pure (3 :: Int))) (do
                      liftIO $ (liftA2 (+) (liftA2 (*) (pure (64 :: Int)) (liftA2 (-) (pure (47 :: Int)) (readArray scratch 10))) (readArray scratch 9)) >>= writeArray scratch 2
                      pure ()) (do
                      pure ())
                    pure ())
                  pure ())
                liftIO $ (liftA2 (+) (liftA2 (*) (((readArray scratch 2) >>= readArray v_ground)) (pure (16 :: Int))) (liftA2 (*) (readArray scratch 6) (readArray scratch 10))) >>= writeArray scratch 12
                ifIO (liftA2 (>=) (readArray scratch 12) (readArray scratch 11)) (do
                  liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (liftA2 (+) (((readArray scratch 2) >>= readArray v_exposed)) (pure (20 :: Int))) (readArray scratch 6)) >>= uncurry (writeArray v_exposed)
                  liftIO $ (readArray scratch 12) >>= writeArray scratch 11
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (readArray scratch 10) (pure (1 :: Int))) >>= writeArray scratch 10
                pure ()
              liftIO $ (liftA2 (+) (readArray scratch 9) (pure (1 :: Int))) >>= writeArray scratch 9
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (3072 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 2) >>= readArray v_exposed)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
