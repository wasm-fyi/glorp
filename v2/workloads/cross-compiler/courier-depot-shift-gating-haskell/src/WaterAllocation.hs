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
  v_accepted <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  v_waits <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  v_active_staff <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (33 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (64 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_accepted)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_waits)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_active_staff)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (360 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (pure (64 :: Int))) $ do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 2)) (liftA2 (*) (pure (29 :: Int)) (readArray scratch 3))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (17 :: Int))) (readArray scratch 1))) (pure (91 :: Int))) >>= writeArray scratch 4
              liftIO $ (liftA2 (+) (((readArray scratch 2) >>= readArray v_waits)) (readArray scratch 4)) >>= writeArray scratch 5
              ifIO (((liftA2 (>) (readArray scratch 5) (pure (81 :: Int))) >>= \pass -> if pass then (liftA2 (<) (((readArray scratch 2) >>= readArray v_active_staff)) (pure (6 :: Int))) else pure False)) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_active_staff)) (pure (1 :: Int))) >>= uncurry (writeArray v_active_staff)
                pure ()) (do
                ifIO (((liftA2 (<) (readArray scratch 5) (pure (29 :: Int))) >>= \pass -> if pass then (liftA2 (>) (((readArray scratch 2) >>= readArray v_active_staff)) (pure (0 :: Int))) else pure False)) (do
                  liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (-) (((readArray scratch 2) >>= readArray v_active_staff)) (pure (1 :: Int))) >>= uncurry (writeArray v_active_staff)
                  pure ()) (do
                  pure ())
                pure ())
              liftIO $ (liftA2 (+) (liftA2 (+) (pure (14 :: Int)) (liftA2 (*) (((readArray scratch 2) >>= readArray v_active_staff)) (pure (6 :: Int)))) (liftA2 rem (readArray scratch 2) (pure (11 :: Int)))) >>= writeArray scratch 6
              ifIO (liftA2 (>) (readArray scratch 6) (readArray scratch 5)) (do
                liftIO $ (readArray scratch 5) >>= writeArray scratch 6
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (-) (readArray scratch 5) (readArray scratch 6)) >>= uncurry (writeArray v_waits)
              ifIO (liftA2 (>) (((readArray scratch 2) >>= readArray v_waits)) (pure (137 :: Int))) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (137 :: Int)) >>= uncurry (writeArray v_waits)
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_accepted)) (readArray scratch 6)) >>= uncurry (writeArray v_accepted)
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (64 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (liftA2 (+) (((readArray scratch 2) >>= readArray v_accepted)) (liftA2 (*) (pure (91 :: Int)) (((readArray scratch 2) >>= readArray v_waits)))) (((readArray scratch 2) >>= readArray v_active_staff))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
