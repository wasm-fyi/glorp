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
  v_input <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_output <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_tokens <- newArray (0, 8191) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_batch <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_batch) (pure (10 :: Int))) $ do
          v_i <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_i) (pure (4096 :: Int))) $ do
            v_channel <- liftIO ((liftA2 rem (liftA2 quot (readIORef v_i) (pure (19 :: Int))) (pure (6 :: Int))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_i) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 rem (readIORef v_i) (pure (19 :: Int))) (pure (59 :: Int))) (liftA2 (*) (readIORef v_channel) (pure (41 :: Int)))) (readIORef v_batch)) (pure (251 :: Int))) >>= uncurry (writeArray v_input)
            ifIO (liftA2 (<) (liftA2 rem (readIORef v_i) (pure (277 :: Int))) (pure (11 :: Int))) (do
              liftIO $ liftA2 (,) (readIORef v_i) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_i) (pure (199 :: Int))) (liftA2 (*) (readIORef v_batch) (pure (143 :: Int)))) (pure (251 :: Int))) >>= uncurry (writeArray v_input)
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          v_used <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_i) (pure (4096 :: Int))) $ do
            v_best <- liftIO ((pure (3 :: Int)) >>= newIORef)
            v_offset <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_distance <- liftIO ((pure (1 :: Int)) >>= newIORef)
            whileIO (((liftA2 (<=) (readIORef v_distance) (pure (256 :: Int))) >>= \pass -> if pass then (liftA2 (<=) (readIORef v_distance) (readIORef v_i)) else pure False)) $ do
              ifIO (liftA2 (==) (((liftA2 (-) (readIORef v_i) (readIORef v_distance)) >>= readArray v_input)) (((readIORef v_i) >>= readArray v_input))) (do
                v_length <- liftIO ((pure (1 :: Int)) >>= newIORef)
                whileIO (((liftA2 (<) (readIORef v_length) (pure (31 :: Int))) >>= \pass -> if pass then (((liftA2 (<) (liftA2 (+) (readIORef v_i) (readIORef v_length)) (pure (4096 :: Int))) >>= \pass -> if pass then (liftA2 (==) (((liftA2 (-) (liftA2 (+) (readIORef v_i) (readIORef v_length)) (readIORef v_distance)) >>= readArray v_input)) (((liftA2 (+) (readIORef v_i) (readIORef v_length)) >>= readArray v_input))) else pure False)) else pure False)) $ do
                  liftIO $ (liftA2 (+) (readIORef v_length) (pure (1 :: Int))) >>= writeIORef v_length
                  pure ()
                ifIO (liftA2 (>) (readIORef v_length) (readIORef v_best)) (do
                  liftIO $ (readIORef v_length) >>= writeIORef v_best
                  liftIO $ (readIORef v_distance) >>= writeIORef v_offset
                  pure ()) (do
                  pure ())
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_distance) (pure (1 :: Int))) >>= writeIORef v_distance
              pure ()
            ifIO (liftA2 (==) (readIORef v_offset) (pure (0 :: Int))) (do
              liftIO $ liftA2 (,) (readIORef v_used) (((readIORef v_i) >>= readArray v_input)) >>= uncurry (writeArray v_tokens)
              liftIO $ (liftA2 (+) (readIORef v_used) (pure (1 :: Int))) >>= writeIORef v_used
              liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
              pure ()) (do
              liftIO $ liftA2 (,) (readIORef v_used) (liftA2 (+) (pure (256 :: Int)) (readIORef v_best)) >>= uncurry (writeArray v_tokens)
              liftIO $ liftA2 (,) (liftA2 (+) (readIORef v_used) (pure (1 :: Int))) (readIORef v_offset) >>= uncurry (writeArray v_tokens)
              liftIO $ (liftA2 (+) (readIORef v_used) (pure (2 :: Int))) >>= writeIORef v_used
              liftIO $ (liftA2 (+) (readIORef v_i) (readIORef v_best)) >>= writeIORef v_i
              pure ())
            pure ()
          v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<) (readIORef v_i) (readIORef v_used)) $ do
            v_token <- liftIO ((((readIORef v_i) >>= readArray v_tokens)) >>= newIORef)
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_token) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            ifIO (liftA2 (<) (readIORef v_token) (pure (256 :: Int))) (do
              liftIO $ liftA2 (,) (readIORef v_pos) (readIORef v_token) >>= uncurry (writeArray v_output)
              liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
              pure ()) (do
              v_distance <- liftIO ((((readIORef v_i) >>= readArray v_tokens)) >>= newIORef)
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_distance) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
              v_left <- liftIO ((liftA2 (-) (readIORef v_token) (pure (256 :: Int))) >>= newIORef)
              whileIO (liftA2 (>) (readIORef v_left) (pure (0 :: Int))) $ do
                liftIO $ liftA2 (,) (readIORef v_pos) (((liftA2 (-) (readIORef v_pos) (readIORef v_distance)) >>= readArray v_output)) >>= uncurry (writeArray v_output)
                liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
                liftIO $ (liftA2 (-) (readIORef v_left) (pure (1 :: Int))) >>= writeIORef v_left
                pure ()
              pure ())
            pure ()
          ifIO (liftA2 (/=) (readIORef v_pos) (pure (4096 :: Int))) (do
            liftIO (fmap negate (pure (1 :: Int))) >>= throwE
            pure ()) (do
            pure ())
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<) (readIORef v_i) (readIORef v_pos)) $ do
            ifIO (liftA2 (/=) (((readIORef v_i) >>= readArray v_output)) (((readIORef v_i) >>= readArray v_input))) (do
              liftIO (fmap negate (pure (1 :: Int))) >>= throwE
              pure ()) (do
              pure ())
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_i) >>= readArray v_output)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_batch) (pure (1 :: Int))) >>= writeIORef v_batch
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
