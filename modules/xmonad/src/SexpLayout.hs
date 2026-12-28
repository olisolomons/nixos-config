{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE TypeSynonymInstances #-}

module SexpLayout
  ( SexpTree (..),
    ContainerFocus (..),
    SexpLayout (..),
    sexpLayout,
    -- Exported for unit testing
    pruneTree,
    insertNewLeaves,
    focusWindow,
  )
where

import Control.Applicative ((<|>))
import Data.List.NonEmpty (NonEmpty (..))
import qualified Data.List.NonEmpty as NE
import Data.Maybe (fromMaybe, mapMaybe)
import qualified Data.Set as Set
import XMonad
import qualified XMonad.StackSet as W

-- | Whether sexp focus is on the container itself or on its focused child.
data ContainerFocus
  = FocusContainer
  | FocusOnChild
  deriving (Show, Read, Eq)

data SexpTree subl a
  = Leaf a
  | Container
      { sublayout :: subl a,
        stack :: W.Stack (SexpTree subl a),
        focusMode :: ContainerFocus
      }
  deriving (Show, Read, Eq)

-- | Replace the first element matching `p` (returning `Just updated`) and focus it in the W.Stack.
focusAndReplaceFirst :: (a -> Maybe a) -> W.Stack a -> Maybe (W.Stack a)
focusAndReplaceFirst p stk = go [] (W.integrate stk)
  where
    go _ [] = Nothing
    go before (x : after) =
      case p x of
        Just x' -> Just (W.Stack x' before after)
        Nothing -> go (x : before) after

data SexpLayout subl a = SexpLayout
  { defaultLayout :: subl a,
    tree :: Maybe (SexpTree subl a),
    lastFocused :: Maybe a
  }
  deriving (Show, Read)

sexpLayout :: subl a -> SexpLayout subl a
sexpLayout lay =
  SexpLayout
    { defaultLayout = lay,
      tree = Nothing,
      lastFocused = Nothing
    }

-- | All leaves in depth-first left-to-right order.
leaves :: SexpTree subl a -> NonEmpty a
leaves (Leaf w) = w :| []
leaves (Container _ stk _) = NE.fromList (W.integrate stk) >>= leaves

containsWindow :: (Eq a) => a -> SexpTree subl a -> Bool
containsWindow target t = target `elem` leaves t

-- | Prune closed windows and empty containers while preserving zipper focus.
pruneTree :: (Ord a) => Set.Set a -> SexpTree subl a -> Maybe (SexpTree subl a)
pruneTree live (Leaf w)
  | Set.member w live = Just (Leaf w)
  | otherwise = Nothing
pruneTree live (Container sub (W.Stack f up down) mode) =
  let up' = mapMaybe (pruneTree live) up
      down' = mapMaybe (pruneTree live) down
   in case pruneTree live f of
        Just f' ->
          Just (Container sub (W.Stack f' up' down') mode)
        Nothing ->
          case (down', up') of
            (d : restD, _) ->
              Just (Container sub (W.Stack d up' restD) mode)
            ([], u : restU) ->
              Just (Container sub (W.Stack u restU []) mode)
            ([], []) ->
              Nothing

-- | Point zipper focus along the path from root to target window.
focusWindow :: (Eq a, Eq (subl a)) => a -> SexpTree subl a -> SexpTree subl a
focusWindow _ leaf@(Leaf _) = leaf
focusWindow target tree = fromMaybe tree (focusWindow' target tree)

focusWindow' :: (Eq a) => a -> SexpTree subl a -> Maybe (SexpTree subl a)
focusWindow' target leaf@(Leaf w)
  | w == target = Just leaf
  | otherwise = Nothing
focusWindow' target (Container sub stk mode) =
  (\stk' -> Container sub stk' FocusOnChild) <$> focusAndReplaceFirst (focusWindow' target) stk

-- | Append new leaves into the focused container, or into the parent if a Leaf is focused.
insertNewLeaves :: [SexpTree subl a] -> SexpTree subl a -> SexpTree subl a
insertNewLeaves [] t = t
insertNewLeaves _ leaf@(Leaf _) = leaf
insertNewLeaves newNodes (Container sub stk FocusContainer) =
  Container sub (stk {W.down = W.down stk ++ newNodes}) FocusContainer
insertNewLeaves newNodes (Container sub stk FocusOnChild) =
  case W.focus stk of
    Leaf _ ->
      Container sub (stk {W.down = W.down stk ++ newNodes}) FocusOnChild
    child ->
      let child' = insertNewLeaves newNodes child
       in Container sub (stk {W.focus = child'}) FocusOnChild

-- | Reconcile the stored tree with XMonad's live Stack.
syncTree ::
  (Eq a, Eq (subl a), Ord a) =>
  subl a ->
  Maybe a ->
  a ->
  Maybe (SexpTree subl a) ->
  W.Stack a ->
  SexpTree subl a
syncTree defSub prevFocused curFocused mTree stack =
  let ws = W.integrate stack
      live = Set.fromList ws
      pruned = mTree >>= pruneTree live
      baseTree = case pruned of
        Just t ->
          let existing = Set.fromList (NE.toList (leaves t))
              added = [Leaf w | w <- ws, not (Set.member w existing)]
           in insertNewLeaves added t
        Nothing -> Container defSub (fmap Leaf stack) FocusOnChild
   in if Just curFocused /= prevFocused then focusWindow curFocused baseTree else baseTree

-- | Representative window for a child subtree.
repWindow :: (Eq a) => a -> SexpTree subl a -> a
repWindow focused t
  | focused `elem` leaves t = focused
  | otherwise = NE.head (leaves t)

-- | Recursively compute window rectangles and update sublayout states.
evalTree ::
  (LayoutClass subl Window) =>
  Window ->
  Rectangle ->
  SexpTree subl Window ->
  X (SexpTree subl Window, [(Window, Rectangle)])
evalTree _ rect leaf@(Leaf w) =
  return (leaf, [(w, rect)])
evalTree focused rect (Container sub stk mode) = do
  let reps = fmap (repWindow focused) stk
  (rects, mSub') <- doLayout sub rect reps
  let sub' = fromMaybe sub mSub'
  evaluated <-
    mapM
      ( \child -> case lookup (repWindow focused child) rects of
          Just r -> evalTree focused r child
          Nothing -> return (child, [])
      )
      stk
  let stk' = fmap fst evaluated
      placements = concatMap snd (W.integrate evaluated)
  return (Container sub' stk' mode, placements)

instance
  (LayoutClass subl Window, Read (subl Window), Show (subl Window), Eq (subl Window)) =>
  LayoutClass (SexpLayout subl) Window
  where
  emptyLayout lay _rect =
    return ([], Just lay {tree = Nothing, lastFocused = Nothing})

  doLayout lay rect stack = do
    let focused = W.focus stack
        synced = syncTree (defaultLayout lay) (lastFocused lay) focused (tree lay) stack
    (evaluated, placements) <- evalTree focused rect synced
    return (placements, Just lay {tree = Just evaluated, lastFocused = Just focused})
