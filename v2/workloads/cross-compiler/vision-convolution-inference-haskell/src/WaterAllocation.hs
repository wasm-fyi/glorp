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
  v_pixels <- newArray (0, 1727) 0 :: IO (IOUArray Int Int)
  v_weights <- newArray (0, 161) 0 :: IO (IOUArray Int Int)
  v_features <- newArray (0, 2903) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_image_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_image_id) (pure (24 :: Int))) $ do
          v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pos) (pure (1728 :: Int))) $ do
            v_channel <- liftIO ((liftA2 rem (readIORef v_pos) (pure (3 :: Int))) >>= newIORef)
            v_x <- liftIO ((liftA2 rem (liftA2 quot (readIORef v_pos) (pure (3 :: Int))) (pure (24 :: Int))) >>= newIORef)
            v_y <- liftIO ((liftA2 quot (readIORef v_pos) (pure (72 :: Int))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_pos) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (71 :: Int))) (liftA2 (*) (readIORef v_y) (pure (43 :: Int)))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_x) (pure (7 :: Int))) (liftA2 quot (readIORef v_y) (pure (5 :: Int)))) (pure (11 :: Int)))) (liftA2 (*) (readIORef v_image_id) (pure (37 :: Int)))) (liftA2 (*) (readIORef v_channel) (pure (53 :: Int)))) (pure (127 :: Int))) (pure (63 :: Int))) >>= uncurry (writeArray v_pixels)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_pos
          whileIO (liftA2 (<) (readIORef v_pos) (pure (162 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_pos) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_pos) (pure (19 :: Int))) (liftA2 (*) (readIORef v_image_id) (pure (3 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_pos) (pure (17 :: Int))) (pure (7 :: Int)))) (pure (17 :: Int))) (pure (8 :: Int))) >>= uncurry (writeArray v_weights)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
          v_y <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_y) (pure (22 :: Int))) $ do
            v_x <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_x) (pure (22 :: Int))) $ do
              v_output_channel <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_output_channel) (pure (6 :: Int))) $ do
                v_sum <- liftIO ((liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_output_channel) (pure (71 :: Int))) (liftA2 (*) (readIORef v_image_id) (pure (31 :: Int)))) (pure (256 :: Int))) (pure (128 :: Int))) >>= newIORef)
                v_channel <- liftIO ((pure (0 :: Int)) >>= newIORef)
                whileIO (liftA2 (<) (readIORef v_channel) (pure (3 :: Int))) $ do
                  whenIO (liftA2 (==) (liftA2 rem (readIORef v_channel) (pure (2 :: Int))) (liftA2 rem (readIORef v_output_channel) (pure (2 :: Int)))) $ do
                    v_index <- liftIO ((pure (0 :: Int)) >>= newIORef)
                    whileIO (liftA2 (<) (readIORef v_index) (pure (9 :: Int))) $ do
                      v_source_pos <- liftIO ((liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 (+) (readIORef v_y) (liftA2 quot (readIORef v_index) (pure (3 :: Int)))) (pure (72 :: Int))) (liftA2 (*) (liftA2 (+) (readIORef v_x) (liftA2 rem (readIORef v_index) (pure (3 :: Int)))) (pure (3 :: Int)))) (readIORef v_channel)) >>= newIORef)
                      v_filter_pos <- liftIO ((liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_output_channel) (pure (27 :: Int))) (liftA2 (*) (readIORef v_channel) (pure (9 :: Int)))) (readIORef v_index)) >>= newIORef)
                      liftIO $ (liftA2 (+) (readIORef v_sum) (liftA2 (*) (((readIORef v_source_pos) >>= readArray v_pixels)) (((readIORef v_filter_pos) >>= readArray v_weights)))) >>= writeIORef v_sum
                      liftIO $ (liftA2 (+) (readIORef v_index) (pure (1 :: Int))) >>= writeIORef v_index
                  liftIO $ (liftA2 (+) (readIORef v_channel) (pure (1 :: Int))) >>= writeIORef v_channel
                liftIO $ (liftA2 quot (readIORef v_sum) (pure (16 :: Int))) >>= writeIORef v_sum
                whenIO (liftA2 (<) (readIORef v_sum) (pure (0 :: Int))) $ do
                  liftIO $ (pure (0 :: Int)) >>= writeIORef v_sum
                whenIO (liftA2 (>) (readIORef v_sum) (pure (255 :: Int))) $ do
                  liftIO $ (pure (255 :: Int)) >>= writeIORef v_sum
                liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (22 :: Int))) (readIORef v_x)) (pure (6 :: Int))) (readIORef v_output_channel)) (readIORef v_sum) >>= uncurry (writeArray v_features)
                liftIO $ (liftA2 (+) (readIORef v_output_channel) (pure (1 :: Int))) >>= writeIORef v_output_channel
              liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
            liftIO $ (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) >>= writeIORef v_y
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_y
          whileIO (liftA2 (<) (readIORef v_y) (pure (22 :: Int))) $ do
            v_x <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_x) (pure (22 :: Int))) $ do
              v_channel <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_channel) (pure (6 :: Int))) $ do
                v_p <- liftIO ((liftA2 (+) (liftA2 (*) (liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (22 :: Int))) (readIORef v_x)) (pure (6 :: Int))) (readIORef v_channel)) >>= newIORef)
                v_value <- liftIO ((((readIORef v_p) >>= readArray v_features)) >>= newIORef)
                whenIO (liftA2 (>) (((liftA2 (+) (readIORef v_p) (pure (6 :: Int))) >>= readArray v_features)) (readIORef v_value)) $ do
                  liftIO $ (((liftA2 (+) (readIORef v_p) (pure (6 :: Int))) >>= readArray v_features)) >>= writeIORef v_value
                whenIO (liftA2 (>) (((liftA2 (+) (readIORef v_p) (pure (132 :: Int))) >>= readArray v_features)) (readIORef v_value)) $ do
                  liftIO $ (((liftA2 (+) (readIORef v_p) (pure (132 :: Int))) >>= readArray v_features)) >>= writeIORef v_value
                whenIO (liftA2 (>) (((liftA2 (+) (readIORef v_p) (pure (138 :: Int))) >>= readArray v_features)) (readIORef v_value)) $ do
                  liftIO $ (((liftA2 (+) (readIORef v_p) (pure (138 :: Int))) >>= readArray v_features)) >>= writeIORef v_value
                liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_value) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
                liftIO $ (liftA2 (+) (readIORef v_channel) (pure (1 :: Int))) >>= writeIORef v_channel
              liftIO $ (liftA2 (+) (readIORef v_x) (pure (2 :: Int))) >>= writeIORef v_x
            liftIO $ (liftA2 (+) (readIORef v_y) (pure (2 :: Int))) >>= writeIORef v_y
          liftIO $ (liftA2 (+) (readIORef v_image_id) (pure (1 :: Int))) >>= writeIORef v_image_id
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
