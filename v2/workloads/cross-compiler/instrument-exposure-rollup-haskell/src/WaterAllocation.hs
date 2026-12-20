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
  v_luminance <- newArray (0, 20479) 0 :: IO (IOUArray Int Int)
  v_usable <- newArray (0, 20479) 0 :: IO (IOUArray Int Int)
  v_tile_exposure <- newArray (0, 79) 0 :: IO (IOUArray Int Int)
  v_tile_saturation <- newArray (0, 79) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_frame <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_frame) (pure (18 :: Int))) $ do
          v_i <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_i) (pure (20480 :: Int))) $ do
            v_x <- liftIO ((liftA2 rem (readIORef v_i) (pure (160 :: Int))) >>= newIORef)
            v_y <- liftIO ((liftA2 quot (readIORef v_i) (pure (160 :: Int))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_i) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (31 :: Int))) (liftA2 (*) (readIORef v_y) (pure (19 :: Int)))) (liftA2 (*) (liftA2 (*) (readIORef v_x) (readIORef v_y)) (pure (13 :: Int)))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_x) (pure (17 :: Int))) (readIORef v_frame)) (pure (47 :: Int)))) (pure (1024 :: Int))) >>= uncurry (writeArray v_luminance)
            v_mask_value <- liftIO ((pure (1 :: Int)) >>= newIORef)
            whenIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (11 :: Int))) (liftA2 (*) (readIORef v_y) (pure (17 :: Int)))) (liftA2 (*) (readIORef v_frame) (pure (31 :: Int)))) (pure (73 :: Int))) (pure (7 :: Int))) $ do
              liftIO $ (pure (0 :: Int)) >>= writeIORef v_mask_value
            liftIO $ liftA2 (,) (readIORef v_i) (readIORef v_mask_value) >>= uncurry (writeArray v_usable)
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<) (readIORef v_i) (pure (80 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_i) (pure (0 :: Int)) >>= uncurry (writeArray v_tile_exposure)
            liftIO $ liftA2 (,) (readIORef v_i) (pure (0 :: Int)) >>= uncurry (writeArray v_tile_saturation)
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<) (readIORef v_i) (pure (20480 :: Int))) $ do
            v_x <- liftIO ((liftA2 rem (readIORef v_i) (pure (160 :: Int))) >>= newIORef)
            v_y <- liftIO ((liftA2 quot (readIORef v_i) (pure (160 :: Int))) >>= newIORef)
            v_tile <- liftIO ((liftA2 (+) (liftA2 quot (readIORef v_x) (pure (16 :: Int))) (liftA2 (*) (pure (10 :: Int)) (liftA2 quot (readIORef v_y) (pure (16 :: Int))))) >>= newIORef)
            v_reading <- liftIO ((((readIORef v_i) >>= readArray v_luminance)) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_tile) (liftA2 (+) (((readIORef v_tile) >>= readArray v_tile_exposure)) (liftA2 (*) (readIORef v_reading) (((readIORef v_i) >>= readArray v_usable)))) >>= uncurry (writeArray v_tile_exposure)
            whenIO (((liftA2 (>=) (readIORef v_reading) (pure (984 :: Int))) >>= \pass -> if pass then (liftA2 (>) (((readIORef v_i) >>= readArray v_usable)) (pure (0 :: Int))) else pure False)) $ do
              liftIO $ liftA2 (,) (readIORef v_tile) (liftA2 (+) (((readIORef v_tile) >>= readArray v_tile_saturation)) (pure (1 :: Int))) >>= uncurry (writeArray v_tile_saturation)
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<) (readIORef v_i) (pure (80 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_i) >>= readArray v_tile_exposure)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_i) >>= readArray v_tile_saturation)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
          liftIO $ (liftA2 (+) (readIORef v_frame) (pure (1 :: Int))) >>= writeIORef v_frame
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
