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
  v_queue_head <- newArray (0, 7) 0 :: IO (IOUArray Int Int)
  v_queue_tail <- newArray (0, 7) 0 :: IO (IOUArray Int Int)
  v_remaining <- newArray (0, 8192) 0 :: IO (IOUArray Int Int)
  v_arrival <- newArray (0, 8192) 0 :: IO (IOUArray Int Int)
  v_next_ticket <- newArray (0, 8192) 0 :: IO (IOUArray Int Int)
  v_promoted <- newArray (0, 8192) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_desk <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_desk) (pure (34 :: Int))) $ do
          v_queue_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_queue_id) (pure (8 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_queue_id) (pure (0 :: Int)) >>= uncurry (writeArray v_queue_head)
            liftIO $ liftA2 (,) (readIORef v_queue_id) (pure (0 :: Int)) >>= uncurry (writeArray v_queue_tail)
            liftIO $ (liftA2 (+) (readIORef v_queue_id) (pure (1 :: Int))) >>= writeIORef v_queue_id
            pure ()
          v_next_id <- liftIO ((pure (1 :: Int)) >>= newIORef)
          v_tick <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_finished <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_waiting <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_tick) (pure (4880 :: Int))) $ do
            ifIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_tick) (pure (19 :: Int))) (liftA2 (*) (readIORef v_desk) (pure (17 :: Int)))) (pure (13 :: Int))) (pure (4 :: Int))) (do
              v_ticket <- liftIO ((readIORef v_next_id) >>= newIORef)
              liftIO $ (liftA2 (+) (readIORef v_next_id) (pure (1 :: Int))) >>= writeIORef v_next_id
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_ticket) (pure (71 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_ticket) (pure (17 :: Int))) (pure (53 :: Int)))) (liftA2 (*) (readIORef v_desk) (pure (31 :: Int)))) (pure (8 :: Int))) >>= writeIORef v_queue_id
              liftIO $ liftA2 (,) (readIORef v_ticket) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_ticket) (pure (43 :: Int))) (liftA2 (*) (readIORef v_desk) (pure (17 :: Int)))) (pure (13 :: Int)))) >>= uncurry (writeArray v_remaining)
              liftIO $ liftA2 (,) (readIORef v_ticket) (readIORef v_tick) >>= uncurry (writeArray v_arrival)
              liftIO $ liftA2 (,) (readIORef v_ticket) (pure (0 :: Int)) >>= uncurry (writeArray v_promoted)
              liftIO $ liftA2 (,) (readIORef v_ticket) (pure (0 :: Int)) >>= uncurry (writeArray v_next_ticket)
              ifIO (liftA2 (==) (((readIORef v_queue_id) >>= readArray v_queue_head)) (pure (0 :: Int))) (do
                liftIO $ liftA2 (,) (readIORef v_queue_id) (readIORef v_ticket) >>= uncurry (writeArray v_queue_head)
                pure ()) (do
                v_tail_pos <- liftIO ((((readIORef v_queue_id) >>= readArray v_queue_tail)) >>= newIORef)
                liftIO $ liftA2 (,) (readIORef v_tail_pos) (readIORef v_ticket) >>= uncurry (writeArray v_next_ticket)
                pure ())
              liftIO $ liftA2 (,) (readIORef v_queue_id) (readIORef v_ticket) >>= uncurry (writeArray v_queue_tail)
              pure ()) (do
              pure ())
            liftIO $ (pure (7 :: Int)) >>= writeIORef v_queue_id
            whileIO (liftA2 (>) (readIORef v_queue_id) (pure (0 :: Int))) $ do
              v_ticket <- liftIO ((((readIORef v_queue_id) >>= readArray v_queue_head)) >>= newIORef)
              ifIO (((liftA2 (>) (readIORef v_ticket) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (liftA2 (-) (readIORef v_tick) (((readIORef v_ticket) >>= readArray v_arrival))) (liftA2 (-) (pure (240 :: Int)) (liftA2 (*) (pure (17 :: Int)) (readIORef v_queue_id)))) else pure False)) (do
                liftIO $ liftA2 (,) (readIORef v_queue_id) (((readIORef v_ticket) >>= readArray v_next_ticket)) >>= uncurry (writeArray v_queue_head)
                ifIO (liftA2 (==) (((readIORef v_queue_id) >>= readArray v_queue_head)) (pure (0 :: Int))) (do
                  liftIO $ liftA2 (,) (readIORef v_queue_id) (pure (0 :: Int)) >>= uncurry (writeArray v_queue_tail)
                  pure ()) (do
                  pure ())
                liftIO $ liftA2 (,) (readIORef v_ticket) (pure (0 :: Int)) >>= uncurry (writeArray v_next_ticket)
                liftIO $ liftA2 (,) (readIORef v_ticket) (liftA2 (+) (((readIORef v_ticket) >>= readArray v_promoted)) (pure (1 :: Int))) >>= uncurry (writeArray v_promoted)
                v_faster <- liftIO ((liftA2 (-) (readIORef v_queue_id) (pure (1 :: Int))) >>= newIORef)
                ifIO (liftA2 (==) (((readIORef v_faster) >>= readArray v_queue_head)) (pure (0 :: Int))) (do
                  liftIO $ liftA2 (,) (readIORef v_faster) (readIORef v_ticket) >>= uncurry (writeArray v_queue_head)
                  pure ()) (do
                  v_tail_pos <- liftIO ((((readIORef v_faster) >>= readArray v_queue_tail)) >>= newIORef)
                  liftIO $ liftA2 (,) (readIORef v_tail_pos) (readIORef v_ticket) >>= uncurry (writeArray v_next_ticket)
                  pure ())
                liftIO $ liftA2 (,) (readIORef v_faster) (readIORef v_ticket) >>= uncurry (writeArray v_queue_tail)
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (-) (readIORef v_queue_id) (pure (1 :: Int))) >>= writeIORef v_queue_id
              pure ()
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_queue_id
            v_scheduled <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (((liftA2 (<) (readIORef v_queue_id) (pure (8 :: Int))) >>= \pass -> if pass then (liftA2 (==) (readIORef v_scheduled) (pure (0 :: Int))) else pure False)) $ do
              ifIO (liftA2 (/=) (((readIORef v_queue_id) >>= readArray v_queue_head)) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (+) (readIORef v_queue_id) (pure (1 :: Int))) >>= writeIORef v_scheduled
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_queue_id) (pure (1 :: Int))) >>= writeIORef v_queue_id
              pure ()
            ifIO (liftA2 (>) (readIORef v_scheduled) (pure (0 :: Int))) (do
              liftIO $ (liftA2 (-) (readIORef v_scheduled) (pure (1 :: Int))) >>= writeIORef v_queue_id
              v_ticket <- liftIO ((((readIORef v_queue_id) >>= readArray v_queue_head)) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_ticket) (liftA2 (-) (((readIORef v_ticket) >>= readArray v_remaining)) (pure (1 :: Int))) >>= uncurry (writeArray v_remaining)
              liftIO $ liftA2 (,) (readIORef v_queue_id) (((readIORef v_ticket) >>= readArray v_next_ticket)) >>= uncurry (writeArray v_queue_head)
              ifIO (liftA2 (==) (((readIORef v_queue_id) >>= readArray v_queue_head)) (pure (0 :: Int))) (do
                liftIO $ liftA2 (,) (readIORef v_queue_id) (pure (0 :: Int)) >>= uncurry (writeArray v_queue_tail)
                pure ()) (do
                pure ())
              ifIO (liftA2 (==) (((readIORef v_ticket) >>= readArray v_remaining)) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (+) (readIORef v_finished) (pure (1 :: Int))) >>= writeIORef v_finished
                liftIO $ (liftA2 (-) (liftA2 (+) (readIORef v_waiting) (readIORef v_tick)) (((readIORef v_ticket) >>= readArray v_arrival))) >>= writeIORef v_waiting
                liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_ticket) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
                liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_ticket) >>= readArray v_promoted)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
                pure ()) (do
                liftIO $ liftA2 (,) (readIORef v_ticket) (pure (0 :: Int)) >>= uncurry (writeArray v_next_ticket)
                ifIO (liftA2 (==) (((readIORef v_queue_id) >>= readArray v_queue_head)) (pure (0 :: Int))) (do
                  liftIO $ liftA2 (,) (readIORef v_queue_id) (readIORef v_ticket) >>= uncurry (writeArray v_queue_head)
                  pure ()) (do
                  v_tail_pos <- liftIO ((((readIORef v_queue_id) >>= readArray v_queue_tail)) >>= newIORef)
                  liftIO $ liftA2 (,) (readIORef v_tail_pos) (readIORef v_ticket) >>= uncurry (writeArray v_next_ticket)
                  pure ())
                liftIO $ liftA2 (,) (readIORef v_queue_id) (readIORef v_ticket) >>= uncurry (writeArray v_queue_tail)
                pure ())
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readIORef v_tick) (pure (1 :: Int))) >>= writeIORef v_tick
            pure ()
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_finished) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_waiting) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (liftA2 (+) (readIORef v_desk) (pure (1 :: Int))) >>= writeIORef v_desk
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
