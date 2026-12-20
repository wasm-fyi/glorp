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
  v_energy <- newArray (0, 191) 0 :: IO (IOUArray Int Int)
  v_price <- newArray (0, 192) 0 :: IO (IOUArray Int Int)
  v_cheaper <- newArray (0, 192) 0 :: IO (IOUArray Int Int)
  v_station_stack <- newArray (0, 192) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_route <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_route) (pure (32 :: Int))) $ do
          v_i <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_capacity <- liftIO ((liftA2 (+) (pure (30 :: Int)) (liftA2 rem (readIORef v_route) (pure (11 :: Int)))) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_i) (pure (192 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_i) (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_i) (pure (17 :: Int))) (liftA2 (*) (readIORef v_route) (pure (11 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_i) (pure (9 :: Int))) (pure (23 :: Int)))) (pure (13 :: Int)))) >>= uncurry (writeArray v_energy)
            liftIO $ liftA2 (,) (readIORef v_i) (liftA2 (+) (pure (3 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_i) (pure (31 :: Int))) (liftA2 (*) (readIORef v_route) (pure (23 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_i) (pure (11 :: Int))) (pure (17 :: Int)))) (pure (113 :: Int)))) >>= uncurry (writeArray v_price)
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          liftIO $ liftA2 (,) (pure (192 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_price)
          liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (192 :: Int)) >>= uncurry (writeArray v_station_stack)
          v_used <- liftIO ((pure (1 :: Int)) >>= newIORef)
          liftIO $ (pure (192 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (>) (readIORef v_i) (pure (0 :: Int))) $ do
            liftIO $ (liftA2 (-) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            v_dropping <- liftIO ((pure (1 :: Int)) >>= newIORef)
            whileIO (((liftA2 (>) (readIORef v_used) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readIORef v_dropping) (pure (0 :: Int))) else pure False)) $ do
              v_ahead <- liftIO ((((liftA2 (-) (readIORef v_used) (pure (1 :: Int))) >>= readArray v_station_stack)) >>= newIORef)
              ifIO (liftA2 (>=) (((readIORef v_ahead) >>= readArray v_price)) (((readIORef v_i) >>= readArray v_price))) (do
                liftIO $ (liftA2 (-) (readIORef v_used) (pure (1 :: Int))) >>= writeIORef v_used
                pure ()) (do
                liftIO $ (pure (0 :: Int)) >>= writeIORef v_dropping
                pure ())
              pure ()
            liftIO $ liftA2 (,) (readIORef v_i) (((liftA2 (-) (readIORef v_used) (pure (1 :: Int))) >>= readArray v_station_stack)) >>= uncurry (writeArray v_cheaper)
            liftIO $ liftA2 (,) (readIORef v_used) (readIORef v_i) >>= uncurry (writeArray v_station_stack)
            liftIO $ (liftA2 (+) (readIORef v_used) (pure (1 :: Int))) >>= writeIORef v_used
            pure ()
          v_stored <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_expense <- liftIO ((pure (0 :: Int)) >>= newIORef)
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<) (readIORef v_i) (pure (192 :: Int))) $ do
            v_desired <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_j <- liftIO ((readIORef v_i) >>= newIORef)
            whileIO (((liftA2 (<) (readIORef v_j) (((readIORef v_i) >>= readArray v_cheaper))) >>= \pass -> if pass then (liftA2 (<) (readIORef v_desired) (readIORef v_capacity)) else pure False)) $ do
              liftIO $ (liftA2 (+) (readIORef v_desired) (((readIORef v_j) >>= readArray v_energy))) >>= writeIORef v_desired
              liftIO $ (liftA2 (+) (readIORef v_j) (pure (1 :: Int))) >>= writeIORef v_j
              pure ()
            ifIO (liftA2 (>) (readIORef v_desired) (readIORef v_capacity)) (do
              liftIO $ (readIORef v_capacity) >>= writeIORef v_desired
              pure ()) (do
              pure ())
            ifIO (liftA2 (>) (readIORef v_desired) (readIORef v_stored)) (do
              liftIO $ (liftA2 (+) (readIORef v_expense) (liftA2 (*) (liftA2 (-) (readIORef v_desired) (readIORef v_stored)) (((readIORef v_i) >>= readArray v_price)))) >>= writeIORef v_expense
              liftIO $ (readIORef v_desired) >>= writeIORef v_stored
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (-) (readIORef v_stored) (((readIORef v_i) >>= readArray v_energy))) >>= writeIORef v_stored
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_expense) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (liftA2 (+) (readIORef v_route) (pure (1 :: Int))) >>= writeIORef v_route
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
