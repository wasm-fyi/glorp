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
  v_occupancy <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_weight_map <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_feature_x <- newArray (0, 175) 0 :: IO (IOUArray Int Int)
  v_feature_y <- newArray (0, 175) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_map_tile <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_map_tile) (pure (18 :: Int))) $ do
          v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pos) (pure (3072 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_pos) (pure (0 :: Int)) >>= uncurry (writeArray v_occupancy)
            v_col <- liftIO ((liftA2 rem (readIORef v_pos) (pure (64 :: Int))) >>= newIORef)
            v_row <- liftIO ((liftA2 quot (readIORef v_pos) (pure (64 :: Int))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_pos) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_col) (pure (17 :: Int))) (liftA2 (*) (readIORef v_row) (pure (29 :: Int)))) (liftA2 (*) (readIORef v_map_tile) (pure (47 :: Int)))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_col) (pure (7 :: Int))) (liftA2 quot (readIORef v_row) (pure (5 :: Int)))) (pure (13 :: Int)))) (pure (11 :: Int))) >>= uncurry (writeArray v_weight_map)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
            pure ()
          v_feature <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_feature) (pure (176 :: Int))) $ do
            v_x <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_feature) (pure (73 :: Int))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_feature) (pure (13 :: Int))) (readIORef v_map_tile)) (pure (17 :: Int)))) (liftA2 (*) (readIORef v_map_tile) (pure (19 :: Int)))) (pure (64 :: Int))) >>= newIORef)
            v_y <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_feature) (pure (31 :: Int))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_feature) (pure (11 :: Int))) (readIORef v_map_tile)) (pure (17 :: Int)))) (liftA2 (*) (readIORef v_map_tile) (pure (73 :: Int)))) (pure (48 :: Int))) >>= newIORef)
            ifIO (liftA2 (<) (liftA2 rem (liftA2 (+) (readIORef v_feature) (readIORef v_map_tile)) (pure (5 :: Int))) (pure (3 :: Int))) (do
              liftIO $ (liftA2 (+) (pure (21 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_feature) (pure (97 :: Int))) (liftA2 (*) (readIORef v_map_tile) (pure (17 :: Int)))) (pure (24 :: Int)))) >>= writeIORef v_x
              liftIO $ (liftA2 (+) (pure (12 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_feature) (pure (53 :: Int))) (liftA2 (*) (readIORef v_map_tile) (pure (43 :: Int)))) (pure (21 :: Int)))) >>= writeIORef v_y
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readIORef v_feature) (readIORef v_x) >>= uncurry (writeArray v_feature_x)
            liftIO $ liftA2 (,) (readIORef v_feature) (readIORef v_y) >>= uncurry (writeArray v_feature_y)
            liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (64 :: Int))) (readIORef v_x)) (liftA2 (+) (((liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (64 :: Int))) (readIORef v_x)) >>= readArray v_occupancy)) (pure (1 :: Int))) >>= uncurry (writeArray v_occupancy)
            liftIO $ (liftA2 (+) (readIORef v_feature) (pure (1 :: Int))) >>= writeIORef v_feature
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_feature
          whileIO (liftA2 (<) (readIORef v_feature) (pure (176 :: Int))) $ do
            v_width <- liftIO ((liftA2 (+) (pure (4 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_feature) (pure (13 :: Int))) (liftA2 (*) (readIORef v_map_tile) (pure (17 :: Int)))) (pure (18 :: Int)))) >>= newIORef)
            v_height <- liftIO ((liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_feature) (pure (43 :: Int))) (liftA2 (*) (readIORef v_map_tile) (pure (31 :: Int)))) (pure (5 :: Int)))) >>= newIORef)
            v_chosen <- liftIO ((pure (8 :: Int)) >>= newIORef)
            v_best_x <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_best_y <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_winning <- liftIO ((pure (1000000 :: Int)) >>= newIORef)
            v_anchor <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_anchor) (pure (8 :: Int))) $ do
              v_left <- liftIO ((((readIORef v_feature) >>= readArray v_feature_x)) >>= newIORef)
              v_top <- liftIO ((((readIORef v_feature) >>= readArray v_feature_y)) >>= newIORef)
              ifIO (liftA2 (==) (liftA2 rem (readIORef v_anchor) (pure (4 :: Int))) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (+) (readIORef v_left) (pure (2 :: Int))) >>= writeIORef v_left
                pure ()) (do
                ifIO (liftA2 (==) (liftA2 rem (readIORef v_anchor) (pure (4 :: Int))) (pure (1 :: Int))) (do
                  liftIO $ (liftA2 (-) (liftA2 (-) (readIORef v_left) (readIORef v_width)) (pure (1 :: Int))) >>= writeIORef v_left
                  pure ()) (do
                  ifIO (liftA2 (==) (liftA2 rem (readIORef v_anchor) (pure (4 :: Int))) (pure (2 :: Int))) (do
                    liftIO $ (liftA2 (-) (readIORef v_left) (liftA2 quot (readIORef v_width) (pure (2 :: Int)))) >>= writeIORef v_left
                    pure ()) (do
                    liftIO $ (liftA2 (-) (readIORef v_left) (liftA2 quot (readIORef v_width) (pure (3 :: Int)))) >>= writeIORef v_left
                    pure ())
                  pure ())
                pure ())
              ifIO (liftA2 (<) (readIORef v_anchor) (pure (4 :: Int))) (do
                liftIO $ (liftA2 (+) (readIORef v_top) (pure (1 :: Int))) >>= writeIORef v_top
                pure ()) (do
                liftIO $ (liftA2 (-) (liftA2 (-) (readIORef v_top) (readIORef v_height)) (pure (1 :: Int))) >>= writeIORef v_top
                pure ())
              ifIO (((liftA2 (>=) (readIORef v_left) (pure (0 :: Int))) >>= \pass -> if pass then (((liftA2 (>=) (readIORef v_top) (pure (0 :: Int))) >>= \pass -> if pass then (((liftA2 (<=) (liftA2 (+) (readIORef v_left) (readIORef v_width)) (pure (64 :: Int))) >>= \pass -> if pass then (liftA2 (<=) (liftA2 (+) (readIORef v_top) (readIORef v_height)) (pure (48 :: Int))) else pure False)) else pure False)) else pure False)) (do
                v_score <- liftIO ((readIORef v_anchor) >>= newIORef)
                v_row <- liftIO ((pure (0 :: Int)) >>= newIORef)
                whileIO (liftA2 (<) (readIORef v_row) (readIORef v_height)) $ do
                  v_col <- liftIO ((pure (0 :: Int)) >>= newIORef)
                  whileIO (liftA2 (<) (readIORef v_col) (readIORef v_width)) $ do
                    liftIO $ (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 (+) (readIORef v_top) (readIORef v_row)) (pure (64 :: Int))) (readIORef v_left)) (readIORef v_col)) >>= writeIORef v_pos
                    liftIO $ (liftA2 (+) (liftA2 (+) (readIORef v_score) (((readIORef v_pos) >>= readArray v_weight_map))) (liftA2 (*) (((readIORef v_pos) >>= readArray v_occupancy)) (pure (31 :: Int)))) >>= writeIORef v_score
                    liftIO $ (liftA2 (+) (readIORef v_col) (pure (1 :: Int))) >>= writeIORef v_col
                    pure ()
                  liftIO $ (liftA2 (+) (readIORef v_row) (pure (1 :: Int))) >>= writeIORef v_row
                  pure ()
                ifIO (liftA2 (<) (readIORef v_score) (readIORef v_winning)) (do
                  liftIO $ (readIORef v_score) >>= writeIORef v_winning
                  liftIO $ (readIORef v_anchor) >>= writeIORef v_chosen
                  liftIO $ (readIORef v_left) >>= writeIORef v_best_x
                  liftIO $ (readIORef v_top) >>= writeIORef v_best_y
                  pure ()) (do
                  pure ())
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_anchor) (pure (1 :: Int))) >>= writeIORef v_anchor
              pure ()
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_chosen) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            ifIO (liftA2 (<) (readIORef v_chosen) (pure (8 :: Int))) (do
              v_row <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_row) (readIORef v_height)) $ do
                v_col <- liftIO ((pure (0 :: Int)) >>= newIORef)
                whileIO (liftA2 (<) (readIORef v_col) (readIORef v_width)) $ do
                  liftIO $ (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 (+) (readIORef v_best_y) (readIORef v_row)) (pure (64 :: Int))) (readIORef v_best_x)) (readIORef v_col)) >>= writeIORef v_pos
                  liftIO $ liftA2 (,) (readIORef v_pos) (liftA2 (+) (((readIORef v_pos) >>= readArray v_occupancy)) (pure (1 :: Int))) >>= uncurry (writeArray v_occupancy)
                  liftIO $ (liftA2 (+) (readIORef v_col) (pure (1 :: Int))) >>= writeIORef v_col
                  pure ()
                liftIO $ (liftA2 (+) (readIORef v_row) (pure (1 :: Int))) >>= writeIORef v_row
                pure ()
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_winning) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (*) (readIORef v_best_y) (pure (64 :: Int))) (readIORef v_best_x)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readIORef v_feature) (pure (1 :: Int))) >>= writeIORef v_feature
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_map_tile) (pure (1 :: Int))) >>= writeIORef v_map_tile
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
