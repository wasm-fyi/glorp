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
  v_branch_zero <- newArray (0, 8191) 0 :: IO (IOUArray Int Int)
  v_branch_one <- newArray (0, 8191) 0 :: IO (IOUArray Int Int)
  v_gateway <- newArray (0, 8191) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_zone <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_zone) (pure (32 :: Int))) $ do
          v_index <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_index) (pure (8192 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_index) (pure (0 :: Int)) >>= uncurry (writeArray v_branch_zero)
            liftIO $ liftA2 (,) (readIORef v_index) (pure (0 :: Int)) >>= uncurry (writeArray v_branch_one)
            liftIO $ liftA2 (,) (readIORef v_index) (pure (0 :: Int)) >>= uncurry (writeArray v_gateway)
            liftIO $ (liftA2 (+) (readIORef v_index) (pure (1 :: Int))) >>= writeIORef v_index
            pure ()
          v_next_node <- liftIO ((pure (2 :: Int)) >>= newIORef)
          v_entry_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_entry_id) (pure (432 :: Int))) $ do
            v_address <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_entry_id) (pure (9337 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_entry_id) (pure (17 :: Int))) (pure (9871 :: Int)))) (liftA2 (*) (readIORef v_zone) (pure (9677 :: Int)))) (pure (65536 :: Int))) >>= newIORef)
            v_length <- liftIO ((liftA2 (+) (pure (3 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_entry_id) (pure (37 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_entry_id) (pure (23 :: Int))) (pure (19 :: Int)))) (liftA2 (*) (readIORef v_zone) (pure (13 :: Int)))) (pure (14 :: Int)))) >>= newIORef)
            v_cursor <- liftIO ((pure (1 :: Int)) >>= newIORef)
            v_power <- liftIO ((pure (32768 :: Int)) >>= newIORef)
            v_depth <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_depth) (readIORef v_length)) $ do
              v_bit <- liftIO ((liftA2 rem (liftA2 quot (readIORef v_address) (readIORef v_power)) (pure (2 :: Int))) >>= newIORef)
              v_child <- liftIO ((((readIORef v_cursor) >>= readArray v_branch_zero)) >>= newIORef)
              ifIO (liftA2 (==) (readIORef v_bit) (pure (1 :: Int))) (do
                liftIO $ (((readIORef v_cursor) >>= readArray v_branch_one)) >>= writeIORef v_child
                pure ()) (do
                pure ())
              ifIO (liftA2 (==) (readIORef v_child) (pure (0 :: Int))) (do
                liftIO $ (readIORef v_next_node) >>= writeIORef v_child
                liftIO $ (liftA2 (+) (readIORef v_next_node) (pure (1 :: Int))) >>= writeIORef v_next_node
                ifIO (liftA2 (==) (readIORef v_bit) (pure (0 :: Int))) (do
                  liftIO $ liftA2 (,) (readIORef v_cursor) (readIORef v_child) >>= uncurry (writeArray v_branch_zero)
                  pure ()) (do
                  liftIO $ liftA2 (,) (readIORef v_cursor) (readIORef v_child) >>= uncurry (writeArray v_branch_one)
                  pure ())
                pure ()) (do
                pure ())
              liftIO $ (readIORef v_child) >>= writeIORef v_cursor
              liftIO $ (liftA2 quot (readIORef v_power) (pure (2 :: Int))) >>= writeIORef v_power
              liftIO $ (liftA2 (+) (readIORef v_depth) (pure (1 :: Int))) >>= writeIORef v_depth
              pure ()
            liftIO $ liftA2 (,) (readIORef v_cursor) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_entry_id) (pure (113 :: Int))) (liftA2 (*) (readIORef v_zone) (pure (71 :: Int)))) (pure (251 :: Int)))) >>= uncurry (writeArray v_gateway)
            liftIO $ (liftA2 (+) (readIORef v_entry_id) (pure (1 :: Int))) >>= writeIORef v_entry_id
            pure ()
          v_query_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_query_id) (pure (3072 :: Int))) $ do
            v_address <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_query_id) (pure (9311 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_query_id) (pure (19 :: Int))) (pure (673 :: Int)))) (liftA2 (*) (readIORef v_zone) (pure (397 :: Int)))) (pure (65536 :: Int))) >>= newIORef)
            v_depth <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_cursor <- liftIO ((pure (1 :: Int)) >>= newIORef)
            v_power <- liftIO ((pure (32768 :: Int)) >>= newIORef)
            v_selected <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_longest <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (((liftA2 (>) (readIORef v_cursor) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readIORef v_depth) (pure (16 :: Int))) else pure False)) $ do
              v_bit <- liftIO ((liftA2 rem (liftA2 quot (readIORef v_address) (readIORef v_power)) (pure (2 :: Int))) >>= newIORef)
              ifIO (liftA2 (==) (readIORef v_bit) (pure (0 :: Int))) (do
                liftIO $ (((readIORef v_cursor) >>= readArray v_branch_zero)) >>= writeIORef v_cursor
                pure ()) (do
                liftIO $ (((readIORef v_cursor) >>= readArray v_branch_one)) >>= writeIORef v_cursor
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_depth) (pure (1 :: Int))) >>= writeIORef v_depth
              ifIO (liftA2 (>) (readIORef v_cursor) (pure (0 :: Int))) (do
                ifIO (liftA2 (>) (((readIORef v_cursor) >>= readArray v_gateway)) (pure (0 :: Int))) (do
                  liftIO $ (((readIORef v_cursor) >>= readArray v_gateway)) >>= writeIORef v_selected
                  liftIO $ (readIORef v_depth) >>= writeIORef v_longest
                  pure ()) (do
                  pure ())
                pure ()) (do
                pure ())
              liftIO $ (liftA2 quot (readIORef v_power) (pure (2 :: Int))) >>= writeIORef v_power
              pure ()
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (*) (readIORef v_selected) (pure (32 :: Int))) (readIORef v_longest)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_query_id) (pure (1 :: Int))) >>= writeIORef v_query_id
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_zone) (pure (1 :: Int))) >>= writeIORef v_zone
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
