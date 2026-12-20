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
  v_previous_cost <- newArray (0, 7) 0 :: IO (IOUArray Int Int)
  v_step_cost <- newArray (0, 7) 0 :: IO (IOUArray Int Int)
  v_backtrace <- newArray (0, 12287) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_session <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_session) (pure (16 :: Int))) $ do
          v_state <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_state) (pure (8 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_state) (liftA2 (*) (liftA2 rem (liftA2 (+) (readIORef v_state) (readIORef v_session)) (pure (8 :: Int))) (pure (17 :: Int))) >>= uncurry (writeArray v_previous_cost)
            liftIO $ (liftA2 (+) (readIORef v_state) (pure (1 :: Int))) >>= writeIORef v_state
          v_tick <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_tick) (pure (1536 :: Int))) $ do
            v_hidden <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 quot (readIORef v_tick) (pure (21 :: Int))) (readIORef v_session)) (liftA2 (*) (liftA2 quot (readIORef v_tick) (pure (93 :: Int))) (pure (5 :: Int)))) (pure (8 :: Int))) >>= newIORef)
            v_observed <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_hidden) (pure (13 :: Int))) (pure (5 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_tick) (pure (19 :: Int))) (liftA2 (*) (readIORef v_session) (pure (7 :: Int)))) (pure (11 :: Int)))) (pure (37 :: Int))) >>= newIORef)
            whenIO (liftA2 (<) (liftA2 rem (readIORef v_tick) (pure (19 :: Int))) (pure (3 :: Int))) $ do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_tick) (pure (31 :: Int))) (liftA2 (*) (readIORef v_session) (pure (13 :: Int)))) (pure (37 :: Int))) >>= writeIORef v_observed
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_state
            whileIO (liftA2 (<) (readIORef v_state) (pure (8 :: Int))) $ do
              v_emission <- liftIO ((liftA2 (-) (readIORef v_observed) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_state) (pure (13 :: Int))) (pure (10 :: Int))) (pure (37 :: Int)))) >>= newIORef)
              v_choice <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_best <- liftIO ((pure (10000000 :: Int)) >>= newIORef)
              v_prior <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_prior) (pure (8 :: Int))) $ do
                v_change <- liftIO ((liftA2 rem (liftA2 (-) (liftA2 (+) (pure (8 :: Int)) (readIORef v_state)) (readIORef v_prior)) (pure (8 :: Int))) >>= newIORef)
                v_cost <- liftIO ((liftA2 (+) (liftA2 (+) (((readIORef v_prior) >>= readArray v_previous_cost)) (liftA2 (*) (readIORef v_change) (readIORef v_change))) (pure (3 :: Int))) >>= newIORef)
                whenIO (liftA2 (==) (readIORef v_change) (pure (7 :: Int))) $ do
                  liftIO $ (liftA2 (+) (((readIORef v_prior) >>= readArray v_previous_cost)) (pure (6 :: Int))) >>= writeIORef v_cost
                whenIO (liftA2 (<) (readIORef v_cost) (readIORef v_best)) $ do
                  liftIO $ (readIORef v_cost) >>= writeIORef v_best
                  liftIO $ (readIORef v_prior) >>= writeIORef v_choice
                liftIO $ (liftA2 (+) (readIORef v_prior) (pure (1 :: Int))) >>= writeIORef v_prior
              liftIO $ liftA2 (,) (readIORef v_state) (liftA2 (+) (readIORef v_best) (liftA2 (*) (readIORef v_emission) (readIORef v_emission))) >>= uncurry (writeArray v_step_cost)
              liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readIORef v_tick) (pure (8 :: Int))) (readIORef v_state)) (readIORef v_choice) >>= uncurry (writeArray v_backtrace)
              liftIO $ (liftA2 (+) (readIORef v_state) (pure (1 :: Int))) >>= writeIORef v_state
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_state
            whileIO (liftA2 (<) (readIORef v_state) (pure (8 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_state) (((readIORef v_state) >>= readArray v_step_cost)) >>= uncurry (writeArray v_previous_cost)
              liftIO $ (liftA2 (+) (readIORef v_state) (pure (1 :: Int))) >>= writeIORef v_state
            liftIO $ (liftA2 (+) (readIORef v_tick) (pure (1 :: Int))) >>= writeIORef v_tick
          v_best_state <- liftIO ((pure (0 :: Int)) >>= newIORef)
          liftIO $ (pure (1 :: Int)) >>= writeIORef v_state
          whileIO (liftA2 (<) (readIORef v_state) (pure (8 :: Int))) $ do
            whenIO (liftA2 (<) (((readIORef v_state) >>= readArray v_previous_cost)) (((readIORef v_best_state) >>= readArray v_previous_cost))) $ do
              liftIO $ (readIORef v_state) >>= writeIORef v_best_state
            liftIO $ (liftA2 (+) (readIORef v_state) (pure (1 :: Int))) >>= writeIORef v_state
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_best_state) >>= readArray v_previous_cost)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          whileIO (liftA2 (>) (readIORef v_tick) (pure (0 :: Int))) $ do
            liftIO $ (liftA2 (-) (readIORef v_tick) (pure (1 :: Int))) >>= writeIORef v_tick
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_best_state) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (((liftA2 (+) (liftA2 (*) (readIORef v_tick) (pure (8 :: Int))) (readIORef v_best_state)) >>= readArray v_backtrace)) >>= writeIORef v_best_state
          liftIO $ (liftA2 (+) (readIORef v_session) (pure (1 :: Int))) >>= writeIORef v_session
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
