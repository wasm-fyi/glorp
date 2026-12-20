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
  v_terms <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  v_required <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  v_seen <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_volume <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_volume) (pure (26 :: Int))) $ do
          v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pos) (pure (2048 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_pos) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_pos) (pure (23 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_pos) (pure (11 :: Int))) (pure (73 :: Int)))) (liftA2 (*) (readIORef v_volume) (pure (19 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_pos) (pure (91 :: Int))) (readIORef v_volume))) (pure (64 :: Int))) >>= uncurry (writeArray v_terms)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
          v_request <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_request) (pure (80 :: Int))) $ do
            v_term <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_term) (pure (64 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_term) (pure (0 :: Int)) >>= uncurry (writeArray v_required)
              liftIO $ liftA2 (,) (readIORef v_term) (pure (0 :: Int)) >>= uncurry (writeArray v_seen)
              liftIO $ (liftA2 (+) (readIORef v_term) (pure (1 :: Int))) >>= writeIORef v_term
            v_remaining <- liftIO ((liftA2 (+) (pure (5 :: Int)) (liftA2 rem (readIORef v_request) (pure (11 :: Int)))) >>= newIORef)
            v_size <- liftIO ((readIORef v_remaining) >>= newIORef)
            v_keyword <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_keyword) (readIORef v_size)) $ do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_request) (pure (137 :: Int))) (liftA2 (*) (readIORef v_keyword) (pure (71 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_keyword) (pure (3 :: Int))) (pure (31 :: Int)))) (liftA2 (*) (readIORef v_volume) (pure (97 :: Int)))) (pure (64 :: Int))) >>= writeIORef v_term
              liftIO $ liftA2 (,) (readIORef v_term) (liftA2 (+) (((readIORef v_term) >>= readArray v_required)) (pure (1 :: Int))) >>= uncurry (writeArray v_required)
              liftIO $ (liftA2 (+) (readIORef v_keyword) (pure (1 :: Int))) >>= writeIORef v_keyword
            v_left <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_right <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_best <- liftIO ((pure (2049 :: Int)) >>= newIORef)
            v_earliest <- liftIO ((pure (2048 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_right) (pure (2048 :: Int))) $ do
              liftIO $ (((readIORef v_right) >>= readArray v_terms)) >>= writeIORef v_term
              whenIO (liftA2 (<) (((readIORef v_term) >>= readArray v_seen)) (((readIORef v_term) >>= readArray v_required))) $ do
                liftIO $ (liftA2 (-) (readIORef v_remaining) (pure (1 :: Int))) >>= writeIORef v_remaining
              liftIO $ liftA2 (,) (readIORef v_term) (liftA2 (+) (((readIORef v_term) >>= readArray v_seen)) (pure (1 :: Int))) >>= uncurry (writeArray v_seen)
              whileIO (liftA2 (==) (readIORef v_remaining) (pure (0 :: Int))) $ do
                v_length <- liftIO ((liftA2 (+) (liftA2 (-) (readIORef v_right) (readIORef v_left)) (pure (1 :: Int))) >>= newIORef)
                whenIO (liftA2 (<) (readIORef v_length) (readIORef v_best)) $ do
                  liftIO $ (readIORef v_length) >>= writeIORef v_best
                  liftIO $ (readIORef v_left) >>= writeIORef v_earliest
                liftIO $ (((readIORef v_left) >>= readArray v_terms)) >>= writeIORef v_term
                liftIO $ liftA2 (,) (readIORef v_term) (liftA2 (-) (((readIORef v_term) >>= readArray v_seen)) (pure (1 :: Int))) >>= uncurry (writeArray v_seen)
                whenIO (liftA2 (<) (((readIORef v_term) >>= readArray v_seen)) (((readIORef v_term) >>= readArray v_required))) $ do
                  liftIO $ (liftA2 (+) (readIORef v_remaining) (pure (1 :: Int))) >>= writeIORef v_remaining
                liftIO $ (liftA2 (+) (readIORef v_left) (pure (1 :: Int))) >>= writeIORef v_left
              liftIO $ (liftA2 (+) (readIORef v_right) (pure (1 :: Int))) >>= writeIORef v_right
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_earliest) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_best) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_request) (pure (1 :: Int))) >>= writeIORef v_request
          liftIO $ (liftA2 (+) (readIORef v_volume) (pure (1 :: Int))) >>= writeIORef v_volume
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
