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
  v_cooling <- newArray (0, 31) 0 :: IO (IOUArray Int Int)
  v_evaporator <- newArray (0, 31) 0 :: IO (IOUArray Int Int)
  v_defrost <- newArray (0, 31) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_week <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_week) (pure (46 :: Int))) $ do
          v_circuit <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_circuit) (pure (32 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_circuit) (pure (0 :: Int)) >>= uncurry (writeArray v_cooling)
            liftIO $ liftA2 (,) (readIORef v_circuit) (pure (0 :: Int)) >>= uncurry (writeArray v_defrost)
            liftIO $ (liftA2 (+) (readIORef v_circuit) (pure (1 :: Int))) >>= writeIORef v_circuit
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_circuit
          whileIO (liftA2 (<) (readIORef v_circuit) (pure (32 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_circuit) (liftA2 (+) (pure (190 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (17 :: Int)) (readIORef v_circuit)) (liftA2 (*) (readIORef v_week) (pure (11 :: Int)))) (pure (79 :: Int)))) >>= uncurry (writeArray v_evaporator)
            liftIO $ (liftA2 (+) (readIORef v_circuit) (pure (1 :: Int))) >>= writeIORef v_circuit
            pure ()
          v_clock <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_clock) (pure (1320 :: Int))) $ do
            v_draw <- liftIO ((pure (0 :: Int)) >>= newIORef)
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_circuit
            whileIO (liftA2 (<) (readIORef v_circuit) (pure (32 :: Int))) $ do
              v_ambient <- liftIO ((liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (9 :: Int)) (liftA2 quot (readIORef v_clock) (pure (11 :: Int)))) (liftA2 (*) (readIORef v_week) (pure (7 :: Int)))) (readIORef v_circuit)) (pure (7 :: Int)))) >>= newIORef)
              ifIO (liftA2 (==) (liftA2 rem (liftA2 (+) (readIORef v_clock) (liftA2 (*) (pure (23 :: Int)) (readIORef v_circuit))) (pure (137 :: Int))) (pure (0 :: Int))) (do
                liftIO $ liftA2 (,) (readIORef v_circuit) (liftA2 (+) (pure (4 :: Int)) (liftA2 rem (readIORef v_circuit) (pure (7 :: Int)))) >>= uncurry (writeArray v_defrost)
                pure ()) (do
                pure ())
              ifIO (liftA2 (>) (((readIORef v_circuit) >>= readArray v_defrost)) (pure (0 :: Int))) (do
                liftIO $ liftA2 (,) (readIORef v_circuit) (pure (0 :: Int)) >>= uncurry (writeArray v_cooling)
                liftIO $ liftA2 (,) (readIORef v_circuit) (liftA2 (-) (((readIORef v_circuit) >>= readArray v_defrost)) (pure (1 :: Int))) >>= uncurry (writeArray v_defrost)
                pure ()) (do
                ifIO (liftA2 (>) (((readIORef v_circuit) >>= readArray v_evaporator)) (liftA2 (+) (pure (211 :: Int)) (liftA2 rem (readIORef v_circuit) (pure (11 :: Int))))) (do
                  liftIO $ liftA2 (,) (readIORef v_circuit) (pure (1 :: Int)) >>= uncurry (writeArray v_cooling)
                  pure ()) (do
                  ifIO (liftA2 (<) (((readIORef v_circuit) >>= readArray v_evaporator)) (liftA2 (+) (pure (174 :: Int)) (liftA2 rem (readIORef v_circuit) (pure (7 :: Int))))) (do
                    liftIO $ liftA2 (,) (readIORef v_circuit) (pure (0 :: Int)) >>= uncurry (writeArray v_cooling)
                    pure ()) (do
                    pure ())
                  pure ())
                pure ())
              liftIO $ liftA2 (,) (readIORef v_circuit) (liftA2 (-) (liftA2 (+) (((readIORef v_circuit) >>= readArray v_evaporator)) (readIORef v_ambient)) (liftA2 (*) (((readIORef v_circuit) >>= readArray v_cooling)) (liftA2 (+) (pure (5 :: Int)) (liftA2 rem (readIORef v_circuit) (pure (6 :: Int)))))) >>= uncurry (writeArray v_evaporator)
              liftIO $ (liftA2 (+) (liftA2 (+) (readIORef v_draw) (liftA2 (*) (((readIORef v_circuit) >>= readArray v_cooling)) (liftA2 (+) (pure (83 :: Int)) (readIORef v_circuit)))) (liftA2 (*) (((readIORef v_circuit) >>= readArray v_defrost)) (pure (9 :: Int)))) >>= writeIORef v_draw
              liftIO $ (liftA2 (+) (readIORef v_circuit) (pure (1 :: Int))) >>= writeIORef v_circuit
              pure ()
            ifIO (liftA2 (==) (liftA2 rem (readIORef v_clock) (pure (13 :: Int))) (pure (12 :: Int))) (do
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_draw) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readIORef v_clock) (pure (1 :: Int))) >>= writeIORef v_clock
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_week) (pure (1 :: Int))) >>= writeIORef v_week
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
