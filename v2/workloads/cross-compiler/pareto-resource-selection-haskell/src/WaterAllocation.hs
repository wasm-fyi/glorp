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
  v_list_head <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  v_list_next <- newArray (0, 1024) 0 :: IO (IOUArray Int Int)
  v_latency <- newArray (0, 1024) 0 :: IO (IOUArray Int Int)
  v_energy <- newArray (0, 1024) 0 :: IO (IOUArray Int Int)
  v_min_energy <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  v_accepted <- newArray (0, 1024) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (38 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (128 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_list_head)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (256 :: Int)) >>= uncurry (writeArray v_min_energy)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<=) (readArray scratch 3) (pure (1024 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (47 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (19 :: Int))) (pure (31 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (53 :: Int)))) (pure (128 :: Int))) >>= writeArray scratch 2
            liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (13 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (29 :: Int))) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (79 :: Int)))) (pure (128 :: Int))) >>= uncurry (writeArray v_latency)
            liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (37 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (11 :: Int))) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (43 :: Int)))) (pure (256 :: Int))) >>= uncurry (writeArray v_energy)
            liftIO $ liftA2 (,) (readArray scratch 3) (((readArray scratch 2) >>= readArray v_list_head)) >>= uncurry (writeArray v_list_next)
            liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 3) >>= uncurry (writeArray v_list_head)
            liftIO $ liftA2 (,) (readArray scratch 3) (pure (0 :: Int)) >>= uncurry (writeArray v_accepted)
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (128 :: Int))) $ do
            liftIO $ (((readArray scratch 2) >>= readArray v_list_head)) >>= writeArray scratch 3
            whileIO (liftA2 (>) (readArray scratch 3) (pure (0 :: Int))) $ do
              liftIO $ (((readArray scratch 3) >>= readArray v_latency)) >>= writeArray scratch 4
              liftIO $ (((readArray scratch 3) >>= readArray v_energy)) >>= writeArray scratch 5
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 6
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
              whileIO (liftA2 (<=) (readArray scratch 7) (readArray scratch 4)) $ do
                ifIO (liftA2 (<=) (((readArray scratch 7) >>= readArray v_min_energy)) (readArray scratch 5)) (do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
                pure ()
              liftIO $ (((readArray scratch 2) >>= readArray v_list_head)) >>= writeArray scratch 8
              whileIO (((liftA2 (>) (readArray scratch 8) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 6) (pure (0 :: Int))) else pure False)) $ do
                liftIO $ (((readArray scratch 8) >>= readArray v_latency)) >>= writeArray scratch 9
                liftIO $ (((readArray scratch 8) >>= readArray v_energy)) >>= writeArray scratch 10
                ifIO (((liftA2 (<=) (readArray scratch 9) (readArray scratch 4)) >>= \pass -> if pass then (liftA2 (<=) (readArray scratch 10) (readArray scratch 5)) else pure False)) (do
                  ifIO (((liftA2 (<) (readArray scratch 9) (readArray scratch 4)) >>= \pass -> if pass then pure True else (liftA2 (<) (readArray scratch 10) (readArray scratch 5)))) (do
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
                    pure ()) (do
                    pure ())
                  pure ()) (do
                  pure ())
                liftIO $ (((readArray scratch 8) >>= readArray v_list_next)) >>= writeArray scratch 8
                pure ()
              liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 6) >>= uncurry (writeArray v_accepted)
              liftIO $ (((readArray scratch 3) >>= readArray v_list_next)) >>= writeArray scratch 3
              pure ()
            liftIO $ (((readArray scratch 2) >>= readArray v_list_head)) >>= writeArray scratch 3
            whileIO (liftA2 (>) (readArray scratch 3) (pure (0 :: Int))) $ do
              liftIO $ (((readArray scratch 3) >>= readArray v_latency)) >>= writeArray scratch 11
              liftIO $ (((readArray scratch 3) >>= readArray v_energy)) >>= writeArray scratch 12
              ifIO (liftA2 (<) (readArray scratch 12) (((readArray scratch 11) >>= readArray v_min_energy))) (do
                liftIO $ liftA2 (,) (readArray scratch 11) (readArray scratch 12) >>= uncurry (writeArray v_min_energy)
                pure ()) (do
                pure ())
              liftIO $ (((readArray scratch 3) >>= readArray v_list_next)) >>= writeArray scratch 3
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<=) (readArray scratch 3) (pure (1024 :: Int))) $ do
            ifIO (liftA2 (==) (((readArray scratch 3) >>= readArray v_accepted)) (pure (1 :: Int))) (do
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 3) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (liftA2 (*) (((readArray scratch 3) >>= readArray v_latency)) (pure (256 :: Int))) (((readArray scratch 3) >>= readArray v_energy))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 1) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
