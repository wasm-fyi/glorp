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
  v_ask_at <- newArray (0, 255) 0 :: IO (IOUArray Int Int)
  v_bid_at <- newArray (0, 255) 0 :: IO (IOUArray Int Int)
  v_limit_price <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  v_quantity <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  v_side <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_auction <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_auction) (pure (32 :: Int))) $ do
          v_price <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_price) (pure (256 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_price) (pure (0 :: Int)) >>= uncurry (writeArray v_ask_at)
            liftIO $ liftA2 (,) (readIORef v_price) (pure (0 :: Int)) >>= uncurry (writeArray v_bid_at)
            liftIO $ (liftA2 (+) (readIORef v_price) (pure (1 :: Int))) >>= writeIORef v_price
            pure ()
          v_order <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_total_buy <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_order) (pure (1536 :: Int))) $ do
            v_direction <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_order) (pure (37 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_order) (pure (17 :: Int))) (pure (31 :: Int)))) (liftA2 (*) (readIORef v_auction) (pure (41 :: Int)))) (pure (2 :: Int))) >>= newIORef)
            v_price <- liftIO ((liftA2 (+) (pure (60 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_order) (pure (59 :: Int))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_order) (pure (37 :: Int))) (readIORef v_auction)) (pure (73 :: Int)))) (liftA2 (*) (readIORef v_auction) (pure (19 :: Int)))) (pure (137 :: Int)))) >>= newIORef)
            v_shares <- liftIO ((liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_order) (pure (71 :: Int))) (liftA2 (*) (readIORef v_auction) (pure (31 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_order) (pure (13 :: Int))) (pure (37 :: Int)))) (pure (105 :: Int)))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_order) (readIORef v_price) >>= uncurry (writeArray v_limit_price)
            liftIO $ liftA2 (,) (readIORef v_order) (readIORef v_shares) >>= uncurry (writeArray v_quantity)
            liftIO $ liftA2 (,) (readIORef v_order) (readIORef v_direction) >>= uncurry (writeArray v_side)
            ifIO (liftA2 (==) (readIORef v_direction) (pure (0 :: Int))) (do
              liftIO $ liftA2 (,) (readIORef v_price) (liftA2 (+) (((readIORef v_price) >>= readArray v_ask_at)) (readIORef v_shares)) >>= uncurry (writeArray v_ask_at)
              pure ()) (do
              liftIO $ liftA2 (,) (readIORef v_price) (liftA2 (+) (((readIORef v_price) >>= readArray v_bid_at)) (readIORef v_shares)) >>= uncurry (writeArray v_bid_at)
              liftIO $ (liftA2 (+) (readIORef v_total_buy) (readIORef v_shares)) >>= writeIORef v_total_buy
              pure ())
            liftIO $ (liftA2 (+) (readIORef v_order) (pure (1 :: Int))) >>= writeIORef v_order
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_price
          v_open_sell <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_open_buy <- liftIO ((readIORef v_total_buy) >>= newIORef)
          v_best_count <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_imbalance <- liftIO ((pure (1000000 :: Int)) >>= newIORef)
          v_proximity <- liftIO ((pure (1000000 :: Int)) >>= newIORef)
          v_clearing <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_price) (pure (256 :: Int))) $ do
            liftIO $ (liftA2 (+) (readIORef v_open_sell) (((readIORef v_price) >>= readArray v_ask_at))) >>= writeIORef v_open_sell
            v_count <- liftIO ((readIORef v_open_sell) >>= newIORef)
            ifIO (liftA2 (<) (readIORef v_open_buy) (readIORef v_count)) (do
              liftIO $ (readIORef v_open_buy) >>= writeIORef v_count
              pure ()) (do
              pure ())
            v_diff <- liftIO ((liftA2 (-) (readIORef v_open_buy) (readIORef v_open_sell)) >>= newIORef)
            ifIO (liftA2 (<) (readIORef v_diff) (pure (0 :: Int))) (do
              liftIO $ (liftA2 (-) (pure (0 :: Int)) (readIORef v_diff)) >>= writeIORef v_diff
              pure ()) (do
              pure ())
            v_distance <- liftIO ((liftA2 (-) (readIORef v_price) (liftA2 (+) (pure (119 :: Int)) (liftA2 rem (readIORef v_auction) (pure (16 :: Int))))) >>= newIORef)
            ifIO (liftA2 (<) (readIORef v_distance) (pure (0 :: Int))) (do
              liftIO $ (liftA2 (-) (pure (0 :: Int)) (readIORef v_distance)) >>= writeIORef v_distance
              pure ()) (do
              pure ())
            ifIO (((liftA2 (>) (readIORef v_count) (readIORef v_best_count)) >>= \pass -> if pass then pure True else (((((liftA2 (==) (readIORef v_count) (readIORef v_best_count)) >>= \pass -> if pass then (liftA2 (<) (readIORef v_diff) (readIORef v_imbalance)) else pure False)) >>= \pass -> if pass then pure True else (((liftA2 (==) (readIORef v_count) (readIORef v_best_count)) >>= \pass -> if pass then (((liftA2 (==) (readIORef v_diff) (readIORef v_imbalance)) >>= \pass -> if pass then (liftA2 (<) (readIORef v_distance) (readIORef v_proximity)) else pure False)) else pure False)))))) (do
              liftIO $ (readIORef v_count) >>= writeIORef v_best_count
              liftIO $ (readIORef v_diff) >>= writeIORef v_imbalance
              liftIO $ (readIORef v_distance) >>= writeIORef v_proximity
              liftIO $ (readIORef v_price) >>= writeIORef v_clearing
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (-) (readIORef v_open_buy) (((readIORef v_price) >>= readArray v_bid_at))) >>= writeIORef v_open_buy
            liftIO $ (liftA2 (+) (readIORef v_price) (pure (1 :: Int))) >>= writeIORef v_price
            pure ()
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_clearing) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_best_count) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          v_remaining_buy <- liftIO ((readIORef v_best_count) >>= newIORef)
          v_remaining_sell <- liftIO ((readIORef v_best_count) >>= newIORef)
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_order
          whileIO (liftA2 (<) (readIORef v_order) (pure (1536 :: Int))) $ do
            v_filled <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_shares <- liftIO ((((readIORef v_order) >>= readArray v_quantity)) >>= newIORef)
            ifIO (((liftA2 (==) (((readIORef v_order) >>= readArray v_side)) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (<=) (((readIORef v_order) >>= readArray v_limit_price)) (readIORef v_clearing)) else pure False)) (do
              liftIO $ (readIORef v_remaining_sell) >>= writeIORef v_filled
              ifIO (liftA2 (<) (readIORef v_shares) (readIORef v_filled)) (do
                liftIO $ (readIORef v_shares) >>= writeIORef v_filled
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (-) (readIORef v_remaining_sell) (readIORef v_filled)) >>= writeIORef v_remaining_sell
              pure ()) (do
              pure ())
            ifIO (((liftA2 (==) (((readIORef v_order) >>= readArray v_side)) (pure (1 :: Int))) >>= \pass -> if pass then (liftA2 (>=) (((readIORef v_order) >>= readArray v_limit_price)) (readIORef v_clearing)) else pure False)) (do
              liftIO $ (readIORef v_remaining_buy) >>= writeIORef v_filled
              ifIO (liftA2 (<) (readIORef v_shares) (readIORef v_filled)) (do
                liftIO $ (readIORef v_shares) >>= writeIORef v_filled
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (-) (readIORef v_remaining_buy) (readIORef v_filled)) >>= writeIORef v_remaining_buy
              pure ()) (do
              pure ())
            ifIO (liftA2 (>) (readIORef v_filled) (pure (0 :: Int))) (do
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_order) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_filled) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readIORef v_order) (pure (1 :: Int))) >>= writeIORef v_order
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_auction) (pure (1 :: Int))) >>= writeIORef v_auction
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
