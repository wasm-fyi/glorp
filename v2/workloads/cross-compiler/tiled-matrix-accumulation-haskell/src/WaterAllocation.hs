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
  v_left_map <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_right_map <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_product_map <- newArray (0, 2303) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_run_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_run_id) (pure (18 :: Int))) $ do
          v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pos) (pure (3072 :: Int))) $ do
            v_row <- liftIO ((liftA2 quot (readIORef v_pos) (pure (64 :: Int))) >>= newIORef)
            v_col <- liftIO ((liftA2 rem (readIORef v_pos) (pure (64 :: Int))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_pos) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (47 :: Int)) (readIORef v_row)) (liftA2 (*) (pure (71 :: Int)) (readIORef v_col))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_row) (pure (7 :: Int))) (liftA2 quot (readIORef v_col) (pure (11 :: Int)))) (pure (31 :: Int)))) (liftA2 (*) (readIORef v_run_id) (pure (19 :: Int)))) (pure (117 :: Int))) (pure (57 :: Int))) >>= uncurry (writeArray v_left_map)
            liftIO $ liftA2 (,) (readIORef v_pos) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (71 :: Int)) (readIORef v_row)) (liftA2 (*) (pure (31 :: Int)) (readIORef v_col))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_row) (pure (9 :: Int))) (liftA2 quot (readIORef v_col) (pure (7 :: Int)))) (pure (19 :: Int)))) (liftA2 (*) (readIORef v_run_id) (pure (31 :: Int)))) (pure (117 :: Int))) (pure (57 :: Int))) >>= uncurry (writeArray v_right_map)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_pos
          whileIO (liftA2 (<) (readIORef v_pos) (pure (2304 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_pos) (pure (0 :: Int)) >>= uncurry (writeArray v_product_map)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
          v_block_row <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_block_row) (pure (48 :: Int))) $ do
            v_block_col <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_block_col) (pure (48 :: Int))) $ do
              v_block_inner <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_block_inner) (pure (64 :: Int))) $ do
                v_row <- liftIO ((readIORef v_block_row) >>= newIORef)
                whileIO (liftA2 (<) (readIORef v_row) (liftA2 (+) (readIORef v_block_row) (pure (8 :: Int)))) $ do
                  v_col <- liftIO ((readIORef v_block_col) >>= newIORef)
                  whileIO (liftA2 (<) (readIORef v_col) (liftA2 (+) (readIORef v_block_col) (pure (8 :: Int)))) $ do
                    v_value <- liftIO ((((liftA2 (+) (liftA2 (*) (readIORef v_row) (pure (48 :: Int))) (readIORef v_col)) >>= readArray v_product_map)) >>= newIORef)
                    v_inner <- liftIO ((readIORef v_block_inner) >>= newIORef)
                    whileIO (liftA2 (<) (readIORef v_inner) (liftA2 (+) (readIORef v_block_inner) (pure (8 :: Int)))) $ do
                      liftIO $ (liftA2 (+) (readIORef v_value) (liftA2 (*) (((liftA2 (+) (liftA2 (*) (readIORef v_row) (pure (64 :: Int))) (readIORef v_inner)) >>= readArray v_left_map)) (((liftA2 (+) (liftA2 (*) (readIORef v_col) (pure (64 :: Int))) (readIORef v_inner)) >>= readArray v_right_map)))) >>= writeIORef v_value
                      liftIO $ (liftA2 (+) (readIORef v_inner) (pure (1 :: Int))) >>= writeIORef v_inner
                    liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readIORef v_row) (pure (48 :: Int))) (readIORef v_col)) (readIORef v_value) >>= uncurry (writeArray v_product_map)
                    liftIO $ (liftA2 (+) (readIORef v_col) (pure (1 :: Int))) >>= writeIORef v_col
                  liftIO $ (liftA2 (+) (readIORef v_row) (pure (1 :: Int))) >>= writeIORef v_row
                liftIO $ (liftA2 (+) (readIORef v_block_inner) (pure (8 :: Int))) >>= writeIORef v_block_inner
              liftIO $ (liftA2 (+) (readIORef v_block_col) (pure (8 :: Int))) >>= writeIORef v_block_col
            liftIO $ (liftA2 (+) (readIORef v_block_row) (pure (8 :: Int))) >>= writeIORef v_block_row
          v_row <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_row) (pure (48 :: Int))) $ do
            v_col <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_largest <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_accumulated <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_col) (pure (48 :: Int))) $ do
              v_value <- liftIO ((((liftA2 (+) (liftA2 (*) (readIORef v_row) (pure (48 :: Int))) (readIORef v_col)) >>= readArray v_product_map)) >>= newIORef)
              liftIO $ (liftA2 (+) (readIORef v_accumulated) (readIORef v_value)) >>= writeIORef v_accumulated
              whenIO (liftA2 (<) (readIORef v_value) (pure (0 :: Int))) $ do
                liftIO $ (liftA2 (-) (pure (0 :: Int)) (readIORef v_value)) >>= writeIORef v_value
              whenIO (liftA2 (>) (readIORef v_value) (readIORef v_largest)) $ do
                liftIO $ (readIORef v_value) >>= writeIORef v_largest
              liftIO $ (liftA2 (+) (readIORef v_col) (pure (1 :: Int))) >>= writeIORef v_col
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_largest) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (readIORef v_accumulated) (pure (11000000 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_row) (pure (1 :: Int))) >>= writeIORef v_row
          liftIO $ (liftA2 (+) (readIORef v_run_id) (pure (1 :: Int))) >>= writeIORef v_run_id
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
