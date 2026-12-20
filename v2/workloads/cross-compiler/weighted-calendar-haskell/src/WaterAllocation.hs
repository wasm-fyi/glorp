{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Control.Applicative (liftA2)
import Control.Monad (void, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (runExceptT, throwE)
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import Data.IORef
import Data.Word (Word32)

foreign export ccall benchmark :: IO Word32
benchmark :: IO Word32
benchmark = fmap fromIntegral runApplication

runApplication :: IO Int
runApplication = do
  v_start <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  v_finish <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  v_reward <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  v_prev <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  v_optimum <- newArray (0, 384) 0 :: IO (IOUArray Int Int)
  v_take <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_calendar <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_calendar) (pure (60 :: Int))) $ do
          v_i <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_i) (pure (384 :: Int))) $ do
            v_s <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_i) (pure (941 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_i) (pure (17 :: Int))) (pure (53 :: Int)))) (liftA2 (*) (readIORef v_calendar) (pure (829 :: Int)))) (pure (4096 :: Int))) >>= newIORef)
            v_e <- liftIO ((liftA2 (+) (liftA2 (+) (readIORef v_s) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_i) (readIORef v_i)) (liftA2 (*) (readIORef v_calendar) (pure (23 :: Int)))) (pure (127 :: Int)))) (pure (1 :: Int))) >>= newIORef)
            v_w <- liftIO ((liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_i) (pure (127 :: Int))) (liftA2 (*) (readIORef v_calendar) (liftA2 rem (readIORef v_i) (pure (19 :: Int))))) (pure (281 :: Int))) (pure (1 :: Int))) >>= newIORef)
            v_j <- liftIO ((readIORef v_i) >>= newIORef)
            whileIO (((liftA2 (>) (readIORef v_j) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (((liftA2 (-) (readIORef v_j) (pure (1 :: Int))) >>= readArray v_finish)) (readIORef v_e)) else pure False)) $ do
              liftIO $ liftA2 (,) (readIORef v_j) (((liftA2 (-) (readIORef v_j) (pure (1 :: Int))) >>= readArray v_finish)) >>= uncurry (writeArray v_finish)
              liftIO $ liftA2 (,) (readIORef v_j) (((liftA2 (-) (readIORef v_j) (pure (1 :: Int))) >>= readArray v_reward)) >>= uncurry (writeArray v_reward)
              liftIO $ liftA2 (,) (readIORef v_j) (((liftA2 (-) (readIORef v_j) (pure (1 :: Int))) >>= readArray v_start)) >>= uncurry (writeArray v_start)
              liftIO $ (liftA2 (-) (readIORef v_j) (pure (1 :: Int))) >>= writeIORef v_j
              pure ()
            liftIO $ liftA2 (,) (readIORef v_j) (readIORef v_e) >>= uncurry (writeArray v_finish)
            liftIO $ liftA2 (,) (readIORef v_j) (readIORef v_w) >>= uncurry (writeArray v_reward)
            liftIO $ liftA2 (,) (readIORef v_j) (readIORef v_s) >>= uncurry (writeArray v_start)
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_optimum)
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<) (readIORef v_i) (pure (384 :: Int))) $ do
            v_lo <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_hi <- liftIO ((readIORef v_i) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_lo) (readIORef v_hi)) $ do
              v_mid <- liftIO ((liftA2 quot (liftA2 (+) (readIORef v_lo) (readIORef v_hi)) (pure (2 :: Int))) >>= newIORef)
              ifIO (liftA2 (<=) (((readIORef v_mid) >>= readArray v_finish)) (((readIORef v_i) >>= readArray v_start))) (do
                liftIO $ (liftA2 (+) (readIORef v_mid) (pure (1 :: Int))) >>= writeIORef v_lo
                pure ()) (do
                liftIO $ (readIORef v_mid) >>= writeIORef v_hi
                pure ())
              pure ()
            liftIO $ liftA2 (,) (readIORef v_i) (readIORef v_lo) >>= uncurry (writeArray v_prev)
            v_gain <- liftIO ((liftA2 (+) (((readIORef v_i) >>= readArray v_reward)) (((readIORef v_lo) >>= readArray v_optimum))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_i) (pure (0 :: Int)) >>= uncurry (writeArray v_take)
            liftIO $ liftA2 (,) (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) (((readIORef v_i) >>= readArray v_optimum)) >>= uncurry (writeArray v_optimum)
            ifIO (liftA2 (>) (readIORef v_gain) (((readIORef v_i) >>= readArray v_optimum))) (do
              liftIO $ liftA2 (,) (readIORef v_i) (pure (1 :: Int)) >>= uncurry (writeArray v_take)
              liftIO $ liftA2 (,) (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) (readIORef v_gain) >>= uncurry (writeArray v_optimum)
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          liftIO $ (pure (384 :: Int)) >>= writeIORef v_i
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_i) >>= readArray v_optimum)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          whileIO (liftA2 (>) (readIORef v_i) (pure (0 :: Int))) $ do
            v_j <- liftIO ((liftA2 (-) (readIORef v_i) (pure (1 :: Int))) >>= newIORef)
            ifIO (liftA2 (/=) (((readIORef v_j) >>= readArray v_take)) (pure (0 :: Int))) (do
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_j) >>= readArray v_start)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_j) >>= readArray v_finish)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (((readIORef v_j) >>= readArray v_prev)) >>= writeIORef v_i
              pure ()) (do
              liftIO $ (readIORef v_j) >>= writeIORef v_i
              pure ())
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_calendar) (pure (1 :: Int))) >>= writeIORef v_calendar
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
