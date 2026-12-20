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
  v_base_map <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_horizontal <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_result_map <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_ridge <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  v_boundary <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_district <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_district) (pure (22 :: Int))) $ do
          v_x <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_x) (pure (3072 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_x) (pure (16384 :: Int)) >>= uncurry (writeArray v_base_map)
            ifIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (97 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_x) (pure (29 :: Int))) (pure (43 :: Int)))) (liftA2 (*) (pure (17 :: Int)) (readIORef v_district))) (pure (199 :: Int))) (pure (4 :: Int))) (do
              liftIO $ liftA2 (,) (readIORef v_x) (pure (0 :: Int)) >>= uncurry (writeArray v_base_map)
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
            pure ()
          v_axis <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_axis) (pure (2 :: Int))) $ do
            v_lines <- liftIO ((pure (48 :: Int)) >>= newIORef)
            v_span <- liftIO ((pure (64 :: Int)) >>= newIORef)
            v_stride <- liftIO ((pure (1 :: Int)) >>= newIORef)
            ifIO (liftA2 (==) (readIORef v_axis) (pure (1 :: Int))) (do
              liftIO $ (pure (64 :: Int)) >>= writeIORef v_lines
              liftIO $ (pure (48 :: Int)) >>= writeIORef v_span
              liftIO $ (pure (64 :: Int)) >>= writeIORef v_stride
              pure ()) (do
              pure ())
            v_line_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_line_id) (readIORef v_lines)) $ do
              v_origin <- liftIO ((liftA2 (*) (readIORef v_line_id) (pure (64 :: Int))) >>= newIORef)
              ifIO (liftA2 (==) (readIORef v_axis) (pure (1 :: Int))) (do
                liftIO $ (readIORef v_line_id) >>= writeIORef v_origin
                pure ()) (do
                pure ())
              v_size <- liftIO ((pure (1 :: Int)) >>= newIORef)
              liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_ridge)
              liftIO $ liftA2 (,) (pure (0 :: Int)) (fmap negate (pure (16384 :: Int))) >>= uncurry (writeArray v_boundary)
              v_pos <- liftIO ((pure (1 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_pos) (readIORef v_span)) $ do
                v_p <- liftIO ((liftA2 (+) (readIORef v_origin) (liftA2 (*) (readIORef v_pos) (readIORef v_stride))) >>= newIORef)
                v_current <- liftIO ((((readIORef v_p) >>= readArray v_base_map)) >>= newIORef)
                ifIO (liftA2 (==) (readIORef v_axis) (pure (1 :: Int))) (do
                  liftIO $ (((readIORef v_p) >>= readArray v_horizontal)) >>= writeIORef v_current
                  pure ()) (do
                  pure ())
                v_start_at <- liftIO ((pure (0 :: Int)) >>= newIORef)
                v_searching <- liftIO ((pure (1 :: Int)) >>= newIORef)
                whileIO (liftA2 (>) (readIORef v_searching) (pure (0 :: Int))) $ do
                  v_prior <- liftIO ((((liftA2 (-) (readIORef v_size) (pure (1 :: Int))) >>= readArray v_ridge)) >>= newIORef)
                  v_q <- liftIO ((liftA2 (+) (readIORef v_origin) (liftA2 (*) (readIORef v_prior) (readIORef v_stride))) >>= newIORef)
                  v_previous <- liftIO ((((readIORef v_q) >>= readArray v_base_map)) >>= newIORef)
                  ifIO (liftA2 (==) (readIORef v_axis) (pure (1 :: Int))) (do
                    liftIO $ (((readIORef v_q) >>= readArray v_horizontal)) >>= writeIORef v_previous
                    pure ()) (do
                    pure ())
                  v_numerator <- liftIO ((liftA2 (-) (liftA2 (-) (liftA2 (+) (readIORef v_current) (liftA2 (*) (readIORef v_pos) (readIORef v_pos))) (readIORef v_previous)) (liftA2 (*) (readIORef v_prior) (readIORef v_prior))) >>= newIORef)
                  v_denominator <- liftIO ((liftA2 (*) (pure (2 :: Int)) (liftA2 (-) (readIORef v_pos) (readIORef v_prior))) >>= newIORef)
                  liftIO $ (liftA2 quot (readIORef v_numerator) (readIORef v_denominator)) >>= writeIORef v_start_at
                  ifIO (((liftA2 (>) (readIORef v_numerator) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (liftA2 rem (readIORef v_numerator) (readIORef v_denominator)) (pure (0 :: Int))) else pure False)) (do
                    liftIO $ (liftA2 (+) (readIORef v_start_at) (pure (1 :: Int))) >>= writeIORef v_start_at
                    pure ()) (do
                    pure ())
                  ifIO (liftA2 (>) (readIORef v_start_at) (((liftA2 (-) (readIORef v_size) (pure (1 :: Int))) >>= readArray v_boundary))) (do
                    liftIO $ (pure (0 :: Int)) >>= writeIORef v_searching
                    pure ()) (do
                    liftIO $ (liftA2 (-) (readIORef v_size) (pure (1 :: Int))) >>= writeIORef v_size
                    pure ())
                  pure ()
                liftIO $ liftA2 (,) (readIORef v_size) (readIORef v_pos) >>= uncurry (writeArray v_ridge)
                liftIO $ liftA2 (,) (readIORef v_size) (readIORef v_start_at) >>= uncurry (writeArray v_boundary)
                liftIO $ (liftA2 (+) (readIORef v_size) (pure (1 :: Int))) >>= writeIORef v_size
                liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
                pure ()
              v_v <- liftIO ((pure (0 :: Int)) >>= newIORef)
              liftIO $ (pure (0 :: Int)) >>= writeIORef v_pos
              whileIO (liftA2 (<) (readIORef v_pos) (readIORef v_span)) $ do
                v_next_id <- liftIO ((liftA2 (+) (readIORef v_v) (pure (1 :: Int))) >>= newIORef)
                v_choosing <- liftIO ((pure (1 :: Int)) >>= newIORef)
                whileIO (((liftA2 (<) (readIORef v_next_id) (readIORef v_size)) >>= \pass -> if pass then (liftA2 (>) (readIORef v_choosing) (pure (0 :: Int))) else pure False)) $ do
                  ifIO (liftA2 (<=) (((readIORef v_next_id) >>= readArray v_boundary)) (readIORef v_pos)) (do
                    liftIO $ (readIORef v_next_id) >>= writeIORef v_v
                    liftIO $ (liftA2 (+) (readIORef v_next_id) (pure (1 :: Int))) >>= writeIORef v_next_id
                    pure ()) (do
                    liftIO $ (pure (0 :: Int)) >>= writeIORef v_choosing
                    pure ())
                  pure ()
                v_source_id <- liftIO ((((readIORef v_v) >>= readArray v_ridge)) >>= newIORef)
                v_delta <- liftIO ((liftA2 (-) (readIORef v_pos) (readIORef v_source_id)) >>= newIORef)
                v_q <- liftIO ((liftA2 (+) (readIORef v_origin) (liftA2 (*) (readIORef v_source_id) (readIORef v_stride))) >>= newIORef)
                v_p <- liftIO ((liftA2 (+) (readIORef v_origin) (liftA2 (*) (readIORef v_pos) (readIORef v_stride))) >>= newIORef)
                ifIO (liftA2 (==) (readIORef v_axis) (pure (0 :: Int))) (do
                  liftIO $ liftA2 (,) (readIORef v_p) (liftA2 (+) (((readIORef v_q) >>= readArray v_base_map)) (liftA2 (*) (readIORef v_delta) (readIORef v_delta))) >>= uncurry (writeArray v_horizontal)
                  pure ()) (do
                  liftIO $ liftA2 (,) (readIORef v_p) (liftA2 (+) (((readIORef v_q) >>= readArray v_horizontal)) (liftA2 (*) (readIORef v_delta) (readIORef v_delta))) >>= uncurry (writeArray v_result_map)
                  pure ())
                liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
                pure ()
              liftIO $ (liftA2 (+) (readIORef v_line_id) (pure (1 :: Int))) >>= writeIORef v_line_id
              pure ()
            liftIO $ (liftA2 (+) (readIORef v_axis) (pure (1 :: Int))) >>= writeIORef v_axis
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_x
          whileIO (liftA2 (<) (readIORef v_x) (pure (3072 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_x) >>= readArray v_result_map)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_district) (pure (1 :: Int))) >>= writeIORef v_district
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
