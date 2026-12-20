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
  v_heights <- newArray (0, 1791) 0 :: IO (IOUArray Int Int)
  v_levels <- newArray (0, 1791) 0 :: IO (IOUArray Int Int)
  v_heap_cell <- newArray (0, 1791) 0 :: IO (IOUArray Int Int)
  v_heap_level <- newArray (0, 1791) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_storm <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_storm) (pure (16 :: Int))) $ do
          v_used <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_cell <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_cell) (pure (1792 :: Int))) $ do
            v_x <- liftIO ((liftA2 rem (readIORef v_cell) (pure (56 :: Int))) >>= newIORef)
            v_y <- liftIO ((liftA2 quot (readIORef v_cell) (pure (56 :: Int))) >>= newIORef)
            v_height <- liftIO ((liftA2 (+) (pure (30 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (37 :: Int))) (liftA2 (*) (readIORef v_y) (pure (19 :: Int)))) (liftA2 (*) (readIORef v_storm) (pure (31 :: Int)))) (pure (35 :: Int)))) >>= newIORef)
            liftIO $ (liftA2 (+) (readIORef v_height) (liftA2 rem (liftA2 (+) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_x) (pure (7 :: Int))) (liftA2 quot (readIORef v_y) (pure (5 :: Int)))) (pure (19 :: Int))) (liftA2 (*) (readIORef v_storm) (pure (13 :: Int)))) (pure (107 :: Int)))) >>= writeIORef v_height
            liftIO $ liftA2 (,) (readIORef v_cell) (readIORef v_height) >>= uncurry (writeArray v_heights)
            liftIO $ liftA2 (,) (readIORef v_cell) (pure (0 :: Int)) >>= uncurry (writeArray v_levels)
            ifIO (((liftA2 (==) (readIORef v_x) (pure (0 :: Int))) >>= \pass -> if pass then pure True else (((liftA2 (==) (readIORef v_x) (pure (55 :: Int))) >>= \pass -> if pass then pure True else (((liftA2 (==) (readIORef v_y) (pure (0 :: Int))) >>= \pass -> if pass then pure True else (liftA2 (==) (readIORef v_y) (pure (31 :: Int))))))))) (do
              liftIO $ liftA2 (,) (readIORef v_cell) (readIORef v_height) >>= uncurry (writeArray v_levels)
              v_slot <- liftIO ((readIORef v_used) >>= newIORef)
              v_sorting <- liftIO ((pure (1 :: Int)) >>= newIORef)
              whileIO (((liftA2 (>) (readIORef v_slot) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readIORef v_sorting) (pure (0 :: Int))) else pure False)) $ do
                v_parent <- liftIO ((liftA2 quot (liftA2 (-) (readIORef v_slot) (pure (1 :: Int))) (pure (2 :: Int))) >>= newIORef)
                ifIO (liftA2 (>) (((readIORef v_parent) >>= readArray v_heap_level)) (readIORef v_height)) (do
                  liftIO $ liftA2 (,) (readIORef v_slot) (((readIORef v_parent) >>= readArray v_heap_level)) >>= uncurry (writeArray v_heap_level)
                  liftIO $ liftA2 (,) (readIORef v_slot) (((readIORef v_parent) >>= readArray v_heap_cell)) >>= uncurry (writeArray v_heap_cell)
                  liftIO $ (readIORef v_parent) >>= writeIORef v_slot
                  pure ()) (do
                  liftIO $ (pure (0 :: Int)) >>= writeIORef v_sorting
                  pure ())
                pure ()
              liftIO $ liftA2 (,) (readIORef v_slot) (readIORef v_height) >>= uncurry (writeArray v_heap_level)
              liftIO $ liftA2 (,) (readIORef v_slot) (readIORef v_cell) >>= uncurry (writeArray v_heap_cell)
              liftIO $ (liftA2 (+) (readIORef v_used) (pure (1 :: Int))) >>= writeIORef v_used
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_cell
            pure ()
          whileIO (liftA2 (>) (readIORef v_used) (pure (0 :: Int))) $ do
            liftIO $ (((pure (0 :: Int)) >>= readArray v_heap_cell)) >>= writeIORef v_cell
            v_height <- liftIO ((((pure (0 :: Int)) >>= readArray v_heap_level)) >>= newIORef)
            liftIO $ (liftA2 (-) (readIORef v_used) (pure (1 :: Int))) >>= writeIORef v_used
            v_replacement <- liftIO ((((readIORef v_used) >>= readArray v_heap_cell)) >>= newIORef)
            v_priority <- liftIO ((((readIORef v_used) >>= readArray v_heap_level)) >>= newIORef)
            v_slot <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_sorting <- liftIO ((pure (1 :: Int)) >>= newIORef)
            whileIO (liftA2 (>) (readIORef v_sorting) (pure (0 :: Int))) $ do
              v_child <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_slot) (pure (2 :: Int))) (pure (1 :: Int))) >>= newIORef)
              ifIO (liftA2 (>=) (readIORef v_child) (readIORef v_used)) (do
                liftIO $ (pure (0 :: Int)) >>= writeIORef v_sorting
                pure ()) (do
                ifIO (liftA2 (<) (liftA2 (+) (readIORef v_child) (pure (1 :: Int))) (readIORef v_used)) (do
                  ifIO (liftA2 (<) (((liftA2 (+) (readIORef v_child) (pure (1 :: Int))) >>= readArray v_heap_level)) (((readIORef v_child) >>= readArray v_heap_level))) (do
                    liftIO $ (liftA2 (+) (readIORef v_child) (pure (1 :: Int))) >>= writeIORef v_child
                    pure ()) (do
                    pure ())
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (<) (((readIORef v_child) >>= readArray v_heap_level)) (readIORef v_priority)) (do
                  liftIO $ liftA2 (,) (readIORef v_slot) (((readIORef v_child) >>= readArray v_heap_level)) >>= uncurry (writeArray v_heap_level)
                  liftIO $ liftA2 (,) (readIORef v_slot) (((readIORef v_child) >>= readArray v_heap_cell)) >>= uncurry (writeArray v_heap_cell)
                  liftIO $ (readIORef v_child) >>= writeIORef v_slot
                  pure ()) (do
                  liftIO $ (pure (0 :: Int)) >>= writeIORef v_sorting
                  pure ())
                pure ())
              pure ()
            liftIO $ liftA2 (,) (readIORef v_slot) (readIORef v_priority) >>= uncurry (writeArray v_heap_level)
            liftIO $ liftA2 (,) (readIORef v_slot) (readIORef v_replacement) >>= uncurry (writeArray v_heap_cell)
            v_direction <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_direction) (pure (4 :: Int))) $ do
              v_neighbor <- liftIO ((readIORef v_cell) >>= newIORef)
              ifIO (((liftA2 (==) (readIORef v_direction) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (liftA2 rem (readIORef v_cell) (pure (56 :: Int))) (pure (0 :: Int))) else pure False)) (do
                liftIO $ (liftA2 (-) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_neighbor
                pure ()) (do
                ifIO (((liftA2 (==) (readIORef v_direction) (pure (1 :: Int))) >>= \pass -> if pass then (liftA2 (<) (liftA2 rem (readIORef v_cell) (pure (56 :: Int))) (pure (55 :: Int))) else pure False)) (do
                  liftIO $ (liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_neighbor
                  pure ()) (do
                  ifIO (((liftA2 (==) (readIORef v_direction) (pure (2 :: Int))) >>= \pass -> if pass then (liftA2 (>=) (readIORef v_cell) (pure (56 :: Int))) else pure False)) (do
                    liftIO $ (liftA2 (-) (readIORef v_cell) (pure (56 :: Int))) >>= writeIORef v_neighbor
                    pure ()) (do
                    ifIO (((liftA2 (==) (readIORef v_direction) (pure (3 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readIORef v_cell) (pure (1736 :: Int))) else pure False)) (do
                      liftIO $ (liftA2 (+) (readIORef v_cell) (pure (56 :: Int))) >>= writeIORef v_neighbor
                      pure ()) (do
                      pure ())
                    pure ())
                  pure ())
                pure ())
              ifIO (liftA2 (==) (((readIORef v_neighbor) >>= readArray v_levels)) (pure (0 :: Int))) (do
                v_cap <- liftIO ((((readIORef v_neighbor) >>= readArray v_heights)) >>= newIORef)
                ifIO (liftA2 (<) (readIORef v_cap) (readIORef v_height)) (do
                  liftIO $ (readIORef v_height) >>= writeIORef v_cap
                  pure ()) (do
                  pure ())
                liftIO $ liftA2 (,) (readIORef v_neighbor) (readIORef v_cap) >>= uncurry (writeArray v_levels)
                liftIO $ (readIORef v_used) >>= writeIORef v_slot
                liftIO $ (pure (1 :: Int)) >>= writeIORef v_sorting
                whileIO (((liftA2 (>) (readIORef v_slot) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readIORef v_sorting) (pure (0 :: Int))) else pure False)) $ do
                  v_parent <- liftIO ((liftA2 quot (liftA2 (-) (readIORef v_slot) (pure (1 :: Int))) (pure (2 :: Int))) >>= newIORef)
                  ifIO (liftA2 (>) (((readIORef v_parent) >>= readArray v_heap_level)) (readIORef v_cap)) (do
                    liftIO $ liftA2 (,) (readIORef v_slot) (((readIORef v_parent) >>= readArray v_heap_level)) >>= uncurry (writeArray v_heap_level)
                    liftIO $ liftA2 (,) (readIORef v_slot) (((readIORef v_parent) >>= readArray v_heap_cell)) >>= uncurry (writeArray v_heap_cell)
                    liftIO $ (readIORef v_parent) >>= writeIORef v_slot
                    pure ()) (do
                    liftIO $ (pure (0 :: Int)) >>= writeIORef v_sorting
                    pure ())
                  pure ()
                liftIO $ liftA2 (,) (readIORef v_slot) (readIORef v_cap) >>= uncurry (writeArray v_heap_level)
                liftIO $ liftA2 (,) (readIORef v_slot) (readIORef v_neighbor) >>= uncurry (writeArray v_heap_cell)
                liftIO $ (liftA2 (+) (readIORef v_used) (pure (1 :: Int))) >>= writeIORef v_used
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_direction) (pure (1 :: Int))) >>= writeIORef v_direction
              pure ()
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_cell
          whileIO (liftA2 (<) (readIORef v_cell) (pure (1792 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (-) (((readIORef v_cell) >>= readArray v_levels)) (((readIORef v_cell) >>= readArray v_heights))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_cell
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_storm) (pure (1 :: Int))) >>= writeIORef v_storm
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
