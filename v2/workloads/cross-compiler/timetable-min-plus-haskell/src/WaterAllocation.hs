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
  v_interchange <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_snapshot <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_snapshot) (pure (16 :: Int))) $ do
          v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pos) (pure (4096 :: Int))) $ do
            v_origin <- liftIO ((liftA2 quot (readIORef v_pos) (pure (64 :: Int))) >>= newIORef)
            v_destination <- liftIO ((liftA2 rem (readIORef v_pos) (pure (64 :: Int))) >>= newIORef)
            v_weight <- liftIO ((pure (8192 :: Int)) >>= newIORef)
            ifIO (liftA2 (==) (readIORef v_origin) (readIORef v_destination)) (do
              liftIO $ (pure (0 :: Int)) >>= writeIORef v_weight
              pure ()) (do
              ifIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_origin) (pure (17 :: Int))) (liftA2 (*) (readIORef v_destination) (pure (31 :: Int)))) (liftA2 (*) (readIORef v_snapshot) (pure (13 :: Int)))) (pure (97 :: Int))) (pure (10 :: Int))) (do
                liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_pos) (pure (29 :: Int))) (liftA2 (*) (readIORef v_snapshot) (pure (43 :: Int)))) (pure (149 :: Int)))) >>= writeIORef v_weight
                pure ()) (do
                ifIO (liftA2 (==) (readIORef v_destination) (liftA2 rem (liftA2 (+) (readIORef v_origin) (pure (1 :: Int))) (pure (64 :: Int)))) (do
                  liftIO $ (liftA2 (+) (pure (8 :: Int)) (liftA2 rem (liftA2 (+) (readIORef v_origin) (readIORef v_snapshot)) (pure (23 :: Int)))) >>= writeIORef v_weight
                  pure ()) (do
                  pure ())
                pure ())
              pure ())
            liftIO $ liftA2 (,) (readIORef v_pos) (readIORef v_weight) >>= uncurry (writeArray v_interchange)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
            pure ()
          v_via <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_via) (pure (64 :: Int))) $ do
            v_origin <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_origin) (pure (64 :: Int))) $ do
              v_first_leg <- liftIO ((((liftA2 (+) (liftA2 (*) (readIORef v_origin) (pure (64 :: Int))) (readIORef v_via)) >>= readArray v_interchange)) >>= newIORef)
              v_destination <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_destination) (pure (64 :: Int))) $ do
                liftIO $ (liftA2 (+) (liftA2 (*) (readIORef v_origin) (pure (64 :: Int))) (readIORef v_destination)) >>= writeIORef v_pos
                v_cost <- liftIO ((liftA2 (+) (readIORef v_first_leg) (((liftA2 (+) (liftA2 (*) (readIORef v_via) (pure (64 :: Int))) (readIORef v_destination)) >>= readArray v_interchange))) >>= newIORef)
                ifIO (liftA2 (<) (readIORef v_cost) (((readIORef v_pos) >>= readArray v_interchange))) (do
                  liftIO $ liftA2 (,) (readIORef v_pos) (readIORef v_cost) >>= uncurry (writeArray v_interchange)
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (readIORef v_destination) (pure (1 :: Int))) >>= writeIORef v_destination
                pure ()
              liftIO $ (liftA2 (+) (readIORef v_origin) (pure (1 :: Int))) >>= writeIORef v_origin
              pure ()
            liftIO $ (liftA2 (+) (readIORef v_via) (pure (1 :: Int))) >>= writeIORef v_via
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_pos
          whileIO (liftA2 (<) (readIORef v_pos) (pure (4096 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_pos) >>= readArray v_interchange)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_snapshot) (pure (1 :: Int))) >>= writeIORef v_snapshot
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
