{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Control.Applicative (liftA2)
import Control.Monad (void, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (runExceptT, throwE)
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import Data.IORef
import Data.Word (Word32)
import System.Mem (performGC)

foreign export ccall benchmark :: IO Word32
benchmark :: IO Word32
benchmark = do
  result <- runApplication
  result `seq` performGC
  pure (fromIntegral result)

runApplication :: IO Int
runApplication = do
  v_supply <- newArray (0, 191) 0 :: IO (IOUArray Int Int)
  v_return_water <- newArray (0, 191) 0 :: IO (IOUArray Int Int)
  v_demand <- newArray (0, 191) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_weather <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_weather) (pure (30 :: Int))) $ do
          v_node <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_node) (pure (192 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_node) (pure (0 :: Int)) >>= uncurry (writeArray v_supply)
            liftIO $ liftA2 (,) (readIORef v_node) (pure (0 :: Int)) >>= uncurry (writeArray v_return_water)
            liftIO $ (liftA2 (+) (readIORef v_node) (pure (1 :: Int))) >>= writeIORef v_node
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_node
          whileIO (liftA2 (<) (readIORef v_node) (pure (192 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_node) (liftA2 (+) (pure (520 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (13 :: Int)) (readIORef v_node)) (liftA2 (*) (pure (31 :: Int)) (readIORef v_weather))) (pure (270 :: Int)))) >>= uncurry (writeArray v_supply)
            liftIO $ liftA2 (,) (readIORef v_node) (liftA2 (+) (pure (8 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (11 :: Int)) (readIORef v_node)) (liftA2 (*) (pure (5 :: Int)) (liftA2 quot (readIORef v_weather) (pure (3 :: Int))))) (pure (83 :: Int)))) >>= uncurry (writeArray v_demand)
            liftIO $ (liftA2 (+) (readIORef v_node) (pure (1 :: Int))) >>= writeIORef v_node
          v_sweep <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_sweep) (pure (22 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_node
            whileIO (liftA2 (<) (readIORef v_node) (pure (192 :: Int))) $ do
              v_inlet <- liftIO ((((liftA2 rem (liftA2 (+) (readIORef v_node) (pure (191 :: Int))) (pure (192 :: Int))) >>= readArray v_supply)) >>= newIORef)
              v_outlet <- liftIO ((liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (3 :: Int)) (((readIORef v_node) >>= readArray v_supply))) (readIORef v_inlet)) (liftA2 (*) (pure (4 :: Int)) (liftA2 (-) (pure (780 :: Int)) (((readIORef v_node) >>= readArray v_demand))))) (pure (8 :: Int))) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_node) (liftA2 quot (liftA2 (+) (liftA2 (*) (pure (3 :: Int)) (readIORef v_outlet)) (((liftA2 rem (liftA2 (+) (readIORef v_node) (pure (1 :: Int))) (pure (192 :: Int))) >>= readArray v_return_water))) (pure (4 :: Int))) >>= uncurry (writeArray v_return_water)
              liftIO $ liftA2 (,) (readIORef v_node) (readIORef v_outlet) >>= uncurry (writeArray v_supply)
              liftIO $ (liftA2 (+) (readIORef v_node) (pure (1 :: Int))) >>= writeIORef v_node
            liftIO $ (liftA2 (+) (readIORef v_sweep) (pure (1 :: Int))) >>= writeIORef v_sweep
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_node
          whileIO (liftA2 (<) (readIORef v_node) (pure (192 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (-) (((readIORef v_node) >>= readArray v_supply)) (((readIORef v_node) >>= readArray v_return_water))) (pure (900 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_node) (pure (1 :: Int))) >>= writeIORef v_node
          liftIO $ (liftA2 (+) (readIORef v_weather) (pure (1 :: Int))) >>= writeIORef v_weather
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
