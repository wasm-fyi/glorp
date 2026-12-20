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
  v_input_values <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  v_full_width <- newArray (0, 32) 0 :: IO (IOUArray Int Int)
  v_packed_bytes <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_patches <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  v_patch_signatures <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_page <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_page) (pure (32 :: Int))) $ do
          v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pos) (pure (2048 :: Int))) $ do
            v_value <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_pos) (pure (73 :: Int))) (liftA2 (*) (readIORef v_page) (pure (97 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_pos) (pure (31 :: Int))) (pure (191 :: Int)))) (liftA2 (+) (pure (31 :: Int)) (liftA2 (*) (pure (29 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 quot (readIORef v_pos) (pure (128 :: Int))) (readIORef v_page)) (pure (13 :: Int)))))) >>= newIORef)
            ifIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_pos) (pure (31 :: Int))) (liftA2 (*) (readIORef v_page) (pure (13 :: Int)))) (pure (97 :: Int))) (pure (4 :: Int))) (do
              liftIO $ (liftA2 (+) (liftA2 (+) (readIORef v_value) (pure (5300 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_pos) (pure (131 :: Int))) (liftA2 (*) (readIORef v_page) (pure (173 :: Int)))) (pure (32768 :: Int)))) >>= writeIORef v_value
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readIORef v_pos) (readIORef v_value) >>= uncurry (writeArray v_input_values)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
            pure ()
          v_block_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_used <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_total_width <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_write_index <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_accumulator <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_factor <- liftIO ((pure (1 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_block_id) (pure (32 :: Int))) $ do
            v_index <- liftIO ((liftA2 (*) (readIORef v_block_id) (pure (64 :: Int))) >>= newIORef)
            v_width <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_power <- liftIO ((pure (1 :: Int)) >>= newIORef)
            v_more <- liftIO ((pure (1 :: Int)) >>= newIORef)
            whileIO (liftA2 (>) (readIORef v_more) (pure (0 :: Int))) $ do
              v_spikes <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_sample <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_sample) (pure (64 :: Int))) $ do
                ifIO (liftA2 (>=) (((liftA2 (+) (readIORef v_index) (readIORef v_sample)) >>= readArray v_input_values)) (readIORef v_power)) (do
                  liftIO $ (liftA2 (+) (readIORef v_spikes) (pure (1 :: Int))) >>= writeIORef v_spikes
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (readIORef v_sample) (pure (1 :: Int))) >>= writeIORef v_sample
                pure ()
              ifIO (liftA2 (<=) (readIORef v_spikes) (pure (8 :: Int))) (do
                liftIO $ (pure (0 :: Int)) >>= writeIORef v_more
                pure ()) (do
                liftIO $ (liftA2 (+) (readIORef v_width) (pure (1 :: Int))) >>= writeIORef v_width
                liftIO $ (liftA2 (*) (readIORef v_power) (pure (2 :: Int))) >>= writeIORef v_power
                pure ())
              pure ()
            liftIO $ liftA2 (,) (readIORef v_block_id) (readIORef v_power) >>= uncurry (writeArray v_full_width)
            liftIO $ (liftA2 (+) (readIORef v_total_width) (liftA2 (*) (pure (64 :: Int)) (readIORef v_width))) >>= writeIORef v_total_width
            v_sample <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_sample) (pure (64 :: Int))) $ do
              v_value <- liftIO ((((liftA2 (+) (readIORef v_index) (readIORef v_sample)) >>= readArray v_input_values)) >>= newIORef)
              liftIO $ (liftA2 (+) (readIORef v_accumulator) (liftA2 (*) (liftA2 rem (readIORef v_value) (readIORef v_power)) (readIORef v_factor))) >>= writeIORef v_accumulator
              liftIO $ (liftA2 (*) (readIORef v_factor) (readIORef v_power)) >>= writeIORef v_factor
              whileIO (liftA2 (>=) (readIORef v_factor) (pure (256 :: Int))) $ do
                liftIO $ liftA2 (,) (readIORef v_write_index) (liftA2 rem (readIORef v_accumulator) (pure (256 :: Int))) >>= uncurry (writeArray v_packed_bytes)
                liftIO $ (liftA2 quot (readIORef v_accumulator) (pure (256 :: Int))) >>= writeIORef v_accumulator
                liftIO $ (liftA2 quot (readIORef v_factor) (pure (256 :: Int))) >>= writeIORef v_factor
                liftIO $ (liftA2 (+) (readIORef v_write_index) (pure (1 :: Int))) >>= writeIORef v_write_index
                pure ()
              ifIO (liftA2 (>=) (readIORef v_value) (readIORef v_power)) (do
                liftIO $ liftA2 (,) (readIORef v_used) (readIORef v_value) >>= uncurry (writeArray v_patches)
                liftIO $ liftA2 (,) (readIORef v_used) (liftA2 (+) (readIORef v_index) (readIORef v_sample)) >>= uncurry (writeArray v_patch_signatures)
                liftIO $ (liftA2 (+) (readIORef v_used) (pure (1 :: Int))) >>= writeIORef v_used
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_sample) (pure (1 :: Int))) >>= writeIORef v_sample
              pure ()
            liftIO $ (liftA2 (+) (readIORef v_block_id) (pure (1 :: Int))) >>= writeIORef v_block_id
            pure ()
          ifIO (liftA2 (>) (readIORef v_factor) (pure (1 :: Int))) (do
            liftIO $ liftA2 (,) (readIORef v_write_index) (readIORef v_accumulator) >>= uncurry (writeArray v_packed_bytes)
            pure ()) (do
            pure ())
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_total_width) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_used) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_pos
          v_next_patch <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_read_index <- liftIO ((pure (0 :: Int)) >>= newIORef)
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_accumulator
          liftIO $ (pure (1 :: Int)) >>= writeIORef v_factor
          whileIO (liftA2 (<) (readIORef v_pos) (pure (2048 :: Int))) $ do
            v_width_index <- liftIO ((liftA2 quot (readIORef v_pos) (pure (64 :: Int))) >>= newIORef)
            v_power <- liftIO ((((readIORef v_width_index) >>= readArray v_full_width)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_factor) (readIORef v_power)) $ do
              liftIO $ (liftA2 (+) (readIORef v_accumulator) (liftA2 (*) (((readIORef v_read_index) >>= readArray v_packed_bytes)) (readIORef v_factor))) >>= writeIORef v_accumulator
              liftIO $ (liftA2 (*) (readIORef v_factor) (pure (256 :: Int))) >>= writeIORef v_factor
              liftIO $ (liftA2 (+) (readIORef v_read_index) (pure (1 :: Int))) >>= writeIORef v_read_index
              pure ()
            v_value <- liftIO ((liftA2 rem (readIORef v_accumulator) (readIORef v_power)) >>= newIORef)
            liftIO $ (liftA2 quot (readIORef v_accumulator) (readIORef v_power)) >>= writeIORef v_accumulator
            liftIO $ (liftA2 quot (readIORef v_factor) (readIORef v_power)) >>= writeIORef v_factor
            ifIO (liftA2 (<) (readIORef v_next_patch) (readIORef v_used)) (do
              ifIO (liftA2 (==) (((readIORef v_next_patch) >>= readArray v_patch_signatures)) (readIORef v_pos)) (do
                liftIO $ (((readIORef v_next_patch) >>= readArray v_patches)) >>= writeIORef v_value
                liftIO $ (liftA2 (+) (readIORef v_next_patch) (pure (1 :: Int))) >>= writeIORef v_next_patch
                pure ()) (do
                pure ())
              pure ()) (do
              pure ())
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_value) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_page) (pure (1 :: Int))) >>= writeIORef v_page
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
