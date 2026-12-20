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
  v_trans <- newArray (0, 24575) 0 :: IO (IOUArray Int Int)
  v_links <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_lengths <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_document <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_document) (pure (26 :: Int))) $ do
          v_i <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_i) (pure (24576 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_i) (pure (0 :: Int)) >>= uncurry (writeArray v_trans)
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          liftIO $ liftA2 (,) (pure (1 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_links)
          liftIO $ liftA2 (,) (pure (1 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_lengths)
          v_used <- liftIO ((pure (2 :: Int)) >>= newIORef)
          v_last <- liftIO ((pure (1 :: Int)) >>= newIORef)
          v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pos) (pure (1440 :: Int))) $ do
            v_symbol <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_pos) (pure (31 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_pos) (pure (13 :: Int))) (pure (19 :: Int)))) (liftA2 (*) (readIORef v_document) (liftA2 rem (readIORef v_pos) (pure (37 :: Int))))) (pure (8 :: Int))) >>= newIORef)
            v_fresh <- liftIO ((readIORef v_used) >>= newIORef)
            liftIO $ (liftA2 (+) (readIORef v_used) (pure (1 :: Int))) >>= writeIORef v_used
            liftIO $ liftA2 (,) (readIORef v_fresh) (liftA2 (+) (((readIORef v_last) >>= readArray v_lengths)) (pure (1 :: Int))) >>= uncurry (writeArray v_lengths)
            v_cursor <- liftIO ((readIORef v_last) >>= newIORef)
            v_updating <- liftIO ((pure (1 :: Int)) >>= newIORef)
            whileIO (((liftA2 (>) (readIORef v_cursor) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readIORef v_updating) (pure (0 :: Int))) else pure False)) $ do
              v_edge <- liftIO ((liftA2 (+) (liftA2 (*) (pure (8 :: Int)) (readIORef v_cursor)) (readIORef v_symbol)) >>= newIORef)
              ifIO (liftA2 (==) (((readIORef v_edge) >>= readArray v_trans)) (pure (0 :: Int))) (do
                liftIO $ liftA2 (,) (readIORef v_edge) (readIORef v_fresh) >>= uncurry (writeArray v_trans)
                liftIO $ (((readIORef v_cursor) >>= readArray v_links)) >>= writeIORef v_cursor
                pure ()) (do
                liftIO $ (pure (0 :: Int)) >>= writeIORef v_updating
                pure ())
              pure ()
            ifIO (liftA2 (==) (readIORef v_cursor) (pure (0 :: Int))) (do
              liftIO $ liftA2 (,) (readIORef v_fresh) (pure (1 :: Int)) >>= uncurry (writeArray v_links)
              pure ()) (do
              v_target <- liftIO ((((liftA2 (+) (liftA2 (*) (pure (8 :: Int)) (readIORef v_cursor)) (readIORef v_symbol)) >>= readArray v_trans)) >>= newIORef)
              ifIO (liftA2 (==) (liftA2 (+) (((readIORef v_cursor) >>= readArray v_lengths)) (pure (1 :: Int))) (((readIORef v_target) >>= readArray v_lengths))) (do
                liftIO $ liftA2 (,) (readIORef v_fresh) (readIORef v_target) >>= uncurry (writeArray v_links)
                pure ()) (do
                v_copy <- liftIO ((readIORef v_used) >>= newIORef)
                liftIO $ (liftA2 (+) (readIORef v_used) (pure (1 :: Int))) >>= writeIORef v_used
                liftIO $ liftA2 (,) (readIORef v_copy) (liftA2 (+) (((readIORef v_cursor) >>= readArray v_lengths)) (pure (1 :: Int))) >>= uncurry (writeArray v_lengths)
                liftIO $ liftA2 (,) (readIORef v_copy) (((readIORef v_target) >>= readArray v_links)) >>= uncurry (writeArray v_links)
                liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
                whileIO (liftA2 (<) (readIORef v_i) (pure (8 :: Int))) $ do
                  liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (pure (8 :: Int)) (readIORef v_copy)) (readIORef v_i)) (((liftA2 (+) (liftA2 (*) (pure (8 :: Int)) (readIORef v_target)) (readIORef v_i)) >>= readArray v_trans)) >>= uncurry (writeArray v_trans)
                  liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
                  pure ()
                liftIO $ (pure (1 :: Int)) >>= writeIORef v_updating
                whileIO (((liftA2 (>) (readIORef v_cursor) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readIORef v_updating) (pure (0 :: Int))) else pure False)) $ do
                  v_edge <- liftIO ((liftA2 (+) (liftA2 (*) (pure (8 :: Int)) (readIORef v_cursor)) (readIORef v_symbol)) >>= newIORef)
                  ifIO (liftA2 (==) (((readIORef v_edge) >>= readArray v_trans)) (readIORef v_target)) (do
                    liftIO $ liftA2 (,) (readIORef v_edge) (readIORef v_copy) >>= uncurry (writeArray v_trans)
                    liftIO $ (((readIORef v_cursor) >>= readArray v_links)) >>= writeIORef v_cursor
                    pure ()) (do
                    liftIO $ (pure (0 :: Int)) >>= writeIORef v_updating
                    pure ())
                  pure ()
                liftIO $ liftA2 (,) (readIORef v_target) (readIORef v_copy) >>= uncurry (writeArray v_links)
                liftIO $ liftA2 (,) (readIORef v_fresh) (readIORef v_copy) >>= uncurry (writeArray v_links)
                pure ())
              pure ())
            liftIO $ (readIORef v_fresh) >>= writeIORef v_last
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
            pure ()
          v_query_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_query_id) (pure (512 :: Int))) $ do
            v_origin <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_query_id) (pure (71 :: Int))) (liftA2 (*) (readIORef v_document) (pure (29 :: Int)))) (pure (1384 :: Int))) >>= newIORef)
            v_size <- liftIO ((liftA2 (+) (pure (3 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_query_id) (pure (31 :: Int))) (liftA2 (*) (readIORef v_document) (pure (21 :: Int)))) (pure (53 :: Int)))) >>= newIORef)
            v_state <- liftIO ((pure (1 :: Int)) >>= newIORef)
            v_matched <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (((liftA2 (<) (readIORef v_matched) (readIORef v_size)) >>= \pass -> if pass then (liftA2 (>) (readIORef v_state) (pure (0 :: Int))) else pure False)) $ do
              liftIO $ (liftA2 (+) (readIORef v_origin) (readIORef v_matched)) >>= writeIORef v_pos
              v_symbol <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_pos) (pure (31 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_pos) (pure (13 :: Int))) (pure (19 :: Int)))) (liftA2 (*) (readIORef v_document) (liftA2 rem (readIORef v_pos) (pure (37 :: Int))))) (pure (8 :: Int))) >>= newIORef)
              ifIO (((liftA2 (==) (liftA2 rem (readIORef v_query_id) (pure (3 :: Int))) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (==) (readIORef v_matched) (liftA2 quot (readIORef v_size) (pure (2 :: Int)))) else pure False)) (do
                liftIO $ (liftA2 rem (liftA2 (+) (readIORef v_symbol) (pure (3 :: Int))) (pure (8 :: Int))) >>= writeIORef v_symbol
                pure ()) (do
                pure ())
              liftIO $ (((liftA2 (+) (liftA2 (*) (pure (8 :: Int)) (readIORef v_state)) (readIORef v_symbol)) >>= readArray v_trans)) >>= writeIORef v_state
              ifIO (liftA2 (>) (readIORef v_state) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (+) (readIORef v_matched) (pure (1 :: Int))) >>= writeIORef v_matched
                pure ()) (do
                pure ())
              pure ()
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_matched) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_query_id) (pure (1 :: Int))) >>= writeIORef v_query_id
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_document) (pure (1 :: Int))) >>= writeIORef v_document
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
