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
  v_vertices_x <- newArray (0, 19) 0 :: IO (IOUArray Int Int)
  v_vertices_y <- newArray (0, 19) 0 :: IO (IOUArray Int Int)
  v_crossings <- newArray (0, 19) 0 :: IO (IOUArray Int Int)
  v_coverage <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_glyph <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_glyph) (pure (48 :: Int))) $ do
          v_vertex <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_vertex) (pure (20 :: Int))) $ do
            v_x <- liftIO ((liftA2 (+) (pure (18 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_vertex) (pure (37 :: Int))) (liftA2 (*) (readIORef v_glyph) (pure (17 :: Int)))) (pure (29 :: Int)))) >>= newIORef)
            v_y <- liftIO ((liftA2 (+) (pure (8 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_vertex) (pure (73 :: Int))) (liftA2 (*) (readIORef v_glyph) (pure (23 :: Int)))) (pure (112 :: Int)))) >>= newIORef)
            ifIO (liftA2 (>=) (liftA2 rem (readIORef v_vertex) (pure (10 :: Int))) (pure (5 :: Int))) (do
              liftIO $ (liftA2 (-) (pure (102 :: Int)) (readIORef v_x)) >>= writeIORef v_x
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readIORef v_vertex) (readIORef v_x) >>= uncurry (writeArray v_vertices_x)
            liftIO $ liftA2 (,) (readIORef v_vertex) (readIORef v_y) >>= uncurry (writeArray v_vertices_y)
            liftIO $ (liftA2 (+) (readIORef v_vertex) (pure (1 :: Int))) >>= writeIORef v_vertex
            pure ()
          v_row <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_row) (pure (64 :: Int))) $ do
            v_col <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_col) (pure (64 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_col) (pure (0 :: Int)) >>= uncurry (writeArray v_coverage)
              liftIO $ (liftA2 (+) (readIORef v_col) (pure (1 :: Int))) >>= writeIORef v_col
              pure ()
            v_subpixel <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_subpixel) (pure (2 :: Int))) $ do
              v_position <- liftIO ((liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readIORef v_row)) (readIORef v_subpixel)) >>= newIORef)
              v_n <- liftIO ((pure (0 :: Int)) >>= newIORef)
              liftIO $ (pure (0 :: Int)) >>= writeIORef v_vertex
              whileIO (liftA2 (<) (readIORef v_vertex) (pure (20 :: Int))) $ do
                v_next_vertex <- liftIO ((liftA2 (+) (readIORef v_vertex) (pure (1 :: Int))) >>= newIORef)
                ifIO (liftA2 (==) (liftA2 rem (readIORef v_vertex) (pure (10 :: Int))) (pure (9 :: Int))) (do
                  liftIO $ (liftA2 (-) (readIORef v_vertex) (pure (9 :: Int))) >>= writeIORef v_next_vertex
                  pure ()) (do
                  pure ())
                v_low <- liftIO ((readIORef v_vertex) >>= newIORef)
                v_high <- liftIO ((readIORef v_next_vertex) >>= newIORef)
                ifIO (liftA2 (>) (((readIORef v_low) >>= readArray v_vertices_y)) (((readIORef v_high) >>= readArray v_vertices_y))) (do
                  liftIO $ (readIORef v_next_vertex) >>= writeIORef v_low
                  liftIO $ (readIORef v_vertex) >>= writeIORef v_high
                  pure ()) (do
                  pure ())
                v_y_low <- liftIO ((((readIORef v_low) >>= readArray v_vertices_y)) >>= newIORef)
                v_y_high <- liftIO ((((readIORef v_high) >>= readArray v_vertices_y)) >>= newIORef)
                ifIO (((liftA2 (>=) (readIORef v_position) (readIORef v_y_low)) >>= \pass -> if pass then (liftA2 (<) (readIORef v_position) (readIORef v_y_high)) else pure False)) (do
                  v_x_low <- liftIO ((((readIORef v_low) >>= readArray v_vertices_x)) >>= newIORef)
                  v_x_high <- liftIO ((((readIORef v_high) >>= readArray v_vertices_x)) >>= newIORef)
                  v_dy <- liftIO ((liftA2 (-) (readIORef v_y_high) (readIORef v_y_low)) >>= newIORef)
                  v_numerator <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_x_low) (liftA2 (-) (readIORef v_y_high) (readIORef v_position))) (liftA2 (*) (readIORef v_x_high) (liftA2 (-) (readIORef v_position) (readIORef v_y_low)))) >>= newIORef)
                  v_crossing <- liftIO ((liftA2 quot (readIORef v_numerator) (readIORef v_dy)) >>= newIORef)
                  v_slot <- liftIO ((readIORef v_n) >>= newIORef)
                  v_moving <- liftIO ((pure (1 :: Int)) >>= newIORef)
                  whileIO (((liftA2 (>) (readIORef v_slot) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readIORef v_moving) (pure (0 :: Int))) else pure False)) $ do
                    ifIO (liftA2 (>) (((liftA2 (-) (readIORef v_slot) (pure (1 :: Int))) >>= readArray v_crossings)) (readIORef v_crossing)) (do
                      liftIO $ liftA2 (,) (readIORef v_slot) (((liftA2 (-) (readIORef v_slot) (pure (1 :: Int))) >>= readArray v_crossings)) >>= uncurry (writeArray v_crossings)
                      liftIO $ (liftA2 (-) (readIORef v_slot) (pure (1 :: Int))) >>= writeIORef v_slot
                      pure ()) (do
                      liftIO $ (pure (0 :: Int)) >>= writeIORef v_moving
                      pure ())
                    pure ()
                  liftIO $ liftA2 (,) (readIORef v_slot) (readIORef v_crossing) >>= uncurry (writeArray v_crossings)
                  liftIO $ (liftA2 (+) (readIORef v_n) (pure (1 :: Int))) >>= writeIORef v_n
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (readIORef v_vertex) (pure (1 :: Int))) >>= writeIORef v_vertex
                pure ()
              v_pair_index <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (liftA2 (+) (readIORef v_pair_index) (pure (1 :: Int))) (readIORef v_n)) $ do
                v_px <- liftIO ((((readIORef v_pair_index) >>= readArray v_crossings)) >>= newIORef)
                v_stop <- liftIO ((((liftA2 (+) (readIORef v_pair_index) (pure (1 :: Int))) >>= readArray v_crossings)) >>= newIORef)
                whileIO (liftA2 (<) (readIORef v_px) (readIORef v_stop)) $ do
                  liftIO $ (liftA2 quot (readIORef v_px) (pure (2 :: Int))) >>= writeIORef v_col
                  liftIO $ liftA2 (,) (readIORef v_col) (liftA2 (+) (((readIORef v_col) >>= readArray v_coverage)) (pure (1 :: Int))) >>= uncurry (writeArray v_coverage)
                  liftIO $ (liftA2 (+) (readIORef v_px) (pure (1 :: Int))) >>= writeIORef v_px
                  pure ()
                liftIO $ (liftA2 (+) (readIORef v_pair_index) (pure (2 :: Int))) >>= writeIORef v_pair_index
                pure ()
              liftIO $ (liftA2 (+) (readIORef v_subpixel) (pure (1 :: Int))) >>= writeIORef v_subpixel
              pure ()
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_col
            whileIO (liftA2 (<) (readIORef v_col) (pure (64 :: Int))) $ do
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_col) >>= readArray v_coverage)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (liftA2 (+) (readIORef v_col) (pure (1 :: Int))) >>= writeIORef v_col
              pure ()
            liftIO $ (liftA2 (+) (readIORef v_row) (pure (1 :: Int))) >>= writeIORef v_row
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_glyph) (pure (1 :: Int))) >>= writeIORef v_glyph
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
