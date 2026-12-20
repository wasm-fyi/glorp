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
  v_zone_light <- newArray (0, 95) 0 :: IO (IOUArray Int Int)
  v_lighting_minutes <- newArray (0, 95) 0 :: IO (IOUArray Int Int)
  v_curtain <- newArray (0, 95) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_day <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_day) (pure (30 :: Int))) $ do
          v_room <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_room) (pure (96 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_room) (pure (0 :: Int)) >>= uncurry (writeArray v_lighting_minutes)
            liftIO $ liftA2 (,) (readIORef v_room) (pure (0 :: Int)) >>= uncurry (writeArray v_curtain)
            liftIO $ (liftA2 (+) (readIORef v_room) (pure (1 :: Int))) >>= writeIORef v_room
            pure ()
          v_hour <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_hour) (pure (112 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_room
            whileIO (liftA2 (<) (readIORef v_room) (pure (96 :: Int))) $ do
              v_shade <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_room) (pure (37 :: Int))) (liftA2 (*) (pure (7 :: Int)) (liftA2 quot (readIORef v_hour) (pure (5 :: Int))))) (liftA2 (*) (readIORef v_day) (pure (19 :: Int)))) (pure (77 :: Int))) >>= newIORef)
              v_solar <- liftIO ((liftA2 (+) (pure (48 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_hour) (pure (31 :: Int))) (liftA2 (*) (readIORef v_day) (pure (11 :: Int)))) (pure (137 :: Int)))) >>= newIORef)
              ifIO (liftA2 (<) (readIORef v_shade) (pure (28 :: Int))) (do
                liftIO $ (liftA2 quot (liftA2 (*) (readIORef v_solar) (liftA2 (+) (pure (23 :: Int)) (readIORef v_shade))) (pure (63 :: Int))) >>= writeIORef v_solar
                pure ()) (do
                pure ())
              v_desired <- liftIO ((liftA2 (+) (liftA2 rem (liftA2 (+) (readIORef v_room) (liftA2 (*) (pure (3 :: Int)) (readIORef v_day))) (pure (37 :: Int))) (pure (101 :: Int))) >>= newIORef)
              ifIO (((liftA2 (>) (readIORef v_solar) (liftA2 (+) (readIORef v_desired) (pure (19 :: Int)))) >>= \pass -> if pass then (liftA2 (<) (((readIORef v_room) >>= readArray v_curtain)) (pure (4 :: Int))) else pure False)) (do
                liftIO $ liftA2 (,) (readIORef v_room) (liftA2 (+) (((readIORef v_room) >>= readArray v_curtain)) (pure (1 :: Int))) >>= uncurry (writeArray v_curtain)
                pure ()) (do
                ifIO (((liftA2 (<) (readIORef v_solar) (liftA2 (-) (readIORef v_desired) (pure (12 :: Int)))) >>= \pass -> if pass then (liftA2 (>) (((readIORef v_room) >>= readArray v_curtain)) (pure (0 :: Int))) else pure False)) (do
                  liftIO $ liftA2 (,) (readIORef v_room) (liftA2 (-) (((readIORef v_room) >>= readArray v_curtain)) (pure (1 :: Int))) >>= uncurry (writeArray v_curtain)
                  pure ()) (do
                  pure ())
                pure ())
              liftIO $ liftA2 (,) (readIORef v_room) (liftA2 quot (liftA2 (*) (readIORef v_solar) (liftA2 (-) (pure (8 :: Int)) (((readIORef v_room) >>= readArray v_curtain)))) (pure (8 :: Int))) >>= uncurry (writeArray v_zone_light)
              liftIO $ (liftA2 (+) (readIORef v_room) (pure (1 :: Int))) >>= writeIORef v_room
              pure ()
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_room
            whileIO (liftA2 (<) (readIORef v_room) (pure (96 :: Int))) $ do
              v_diffuse <- liftIO ((liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (*) (((readIORef v_room) >>= readArray v_zone_light)) (pure (6 :: Int))) (((liftA2 rem (liftA2 (+) (readIORef v_room) (pure (95 :: Int))) (pure (96 :: Int))) >>= readArray v_zone_light))) (((liftA2 rem (liftA2 (+) (readIORef v_room) (pure (1 :: Int))) (pure (96 :: Int))) >>= readArray v_zone_light))) (pure (8 :: Int))) >>= newIORef)
              ifIO (liftA2 (>=) (readIORef v_diffuse) (pure (96 :: Int))) (do
                liftIO $ liftA2 (,) (readIORef v_room) (liftA2 (+) (((readIORef v_room) >>= readArray v_lighting_minutes)) (pure (5 :: Int))) >>= uncurry (writeArray v_lighting_minutes)
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_room) (pure (1 :: Int))) >>= writeIORef v_room
              pure ()
            liftIO $ (liftA2 (+) (readIORef v_hour) (pure (1 :: Int))) >>= writeIORef v_hour
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_room
          whileIO (liftA2 (<) (readIORef v_room) (pure (96 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (*) (((readIORef v_room) >>= readArray v_lighting_minutes)) (pure (3 :: Int))) (((readIORef v_room) >>= readArray v_curtain))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_room) (pure (1 :: Int))) >>= writeIORef v_room
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_day) (pure (1 :: Int))) >>= writeIORef v_day
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
