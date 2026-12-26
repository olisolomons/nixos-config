{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE TypeSynonymInstances #-}

module SexpLayout
  ( SexpTree (..)
  , ChildZipper (..)
  , ContainerFocus (..)
  , SexpLayout (..)
  , SexpMsg (..)
  , sexpLayout
  ) where

import Control.Applicative ((<|>))
import Data.List (elemIndex)
import Data.List.NonEmpty (NonEmpty (..))
import qualified Data.List.NonEmpty as NE
import Data.Maybe (fromMaybe, mapMaybe)
import qualified Data.Set as Set
import XMonad
import qualified XMonad.StackSet as W

-- | Non-empty focus zipper over siblings (leftSiblings stored in reverse order).
data ChildZipper a = ChildZipper
  { leftSiblings  :: [a]
  , focusedChild  :: a
  , rightSiblings :: [a]
  }
  deriving (Show, Read, Eq)

-- | Whether sexp focus is on the container itself or on its focused child.
data ContainerFocus
  = FocusContainer
  | FocusOnChild
  deriving (Show, Read, Eq)

data SexpTree subl a
  = Leaf a
  | Container
      { sublayout :: subl a
      , zipper    :: ChildZipper (SexpTree subl a)
      , focusMode :: ContainerFocus
      }
  deriving (Show, Read, Eq)

data SexpLayout subl a = SexpLayout
  { defaultLayout :: subl a
  , tree          :: Maybe (SexpTree subl a)
  , lastFocused   :: Maybe a
  }
  deriving (Show, Read)

data SexpMsg
  = SexpNext
  | SexpPrev
  | FocusParent
  | FocusChild
  deriving (Show, Eq)

instance Message SexpMsg

sexpLayout :: subl a -> SexpLayout subl a
sexpLayout lay = SexpLayout
  { defaultLayout = lay
  , tree          = Nothing
  , lastFocused   = Nothing
  }

-- | Reconstruct ordered non-empty list of children from a zipper.
zipperToNonEmpty :: ChildZipper a -> NonEmpty a
zipperToNonEmpty (ChildZipper ls f rs) =
  case reverse ls of
    []     -> f :| rs
    (x:xs) -> x :| (xs ++ [f] ++ rs)

-- | Append items to the right of the zipper without changing the focused child.
zipperAppend :: ChildZipper a -> [a] -> ChildZipper a
zipperAppend (ChildZipper ls f rs) extra =
  ChildZipper ls f (rs ++ extra)

-- | Replace the currently focused child in a zipper.
zipperSetFocused :: a -> ChildZipper a -> ChildZipper a
zipperSetFocused f' (ChildZipper ls _ rs) = ChildZipper ls f' rs

-- | All leaves in depth-first left-to-right order.
leaves :: SexpTree subl a -> NonEmpty a
leaves (Leaf w) = w :| []
leaves (Container _ z _) = zipperToNonEmpty z >>= leaves

-- | True if target window exists anywhere inside the subtree.
containsWindow :: Eq a => a -> SexpTree subl a -> Bool
containsWindow target t = target `elem` leaves t

-- | Find child index in a list containing target window.
findChildIndexContaining :: Eq a => a -> [SexpTree subl a] -> Maybe Int
findChildIndexContaining target = go 0
  where
    go _ [] = Nothing
    go i (c : rest)
      | containsWindow target c = Just i
      | otherwise               = go (i + 1) rest

-- | Prune closed windows and empty containers without index arithmetic.
pruneTree :: Ord a => Set.Set a -> SexpTree subl a -> Maybe (SexpTree subl a)
pruneTree live (Leaf w)
  | Set.member w live = Just (Leaf w)
  | otherwise         = Nothing
pruneTree live (Container sub (ChildZipper ls f rs) mode) =
  let ls' = mapMaybe (pruneTree live) ls
      rs' = mapMaybe (pruneTree live) rs
   in case pruneTree live f of
        Just f' ->
          Just (Container sub (ChildZipper ls' f' rs') mode)
        Nothing ->
          case (rs', ls') of
            (r : restR, _) ->
              Just (Container sub (ChildZipper ls' r restR) mode)
            ([], l : restL) ->
              -- l is head of surviving leftSiblings (closest to old focus).
              Just (Container sub (ChildZipper restL l []) mode)
            ([], []) ->
              Nothing

-- | Point zipper focus along the path from root to target window.
focusWindowCursor :: Eq a => a -> SexpTree subl a -> SexpTree subl a
focusWindowCursor _ leaf@(Leaf _) = leaf
focusWindowCursor target (Container sub z mode) =
  let ordered = NE.toList (zipperToNonEmpty z)
   in case findChildIndexContaining target ordered of
        Nothing -> Container sub z mode
        Just idx ->
          let z1 = focusZipperIndex idx z
              f' = focusWindowCursor target (focusedChild z1)
              z2 = zipperSetFocused f' z1
           in Container sub z2 FocusOnChild

-- | Insert new leaves into the sexp-focused container, or into the parent if a Leaf is focused.
insertNewLeaves :: [SexpTree subl a] -> SexpTree subl a -> SexpTree subl a
insertNewLeaves [] t = t
insertNewLeaves _newNodes leaf@(Leaf _) = leaf
insertNewLeaves newNodes (Container sub z FocusContainer) =
  Container sub (zipperAppend z newNodes) FocusContainer
insertNewLeaves newNodes (Container sub z FocusOnChild) =
  case focusedChild z of
    Leaf _ ->
      Container sub (zipperAppend z newNodes) FocusOnChild
    child@(Container _ _ FocusContainer) ->
      let child' = insertNewLeaves newNodes child
       in Container sub (zipperSetFocused child' z) FocusOnChild
    child@(Container _ _ FocusOnChild) ->
      let child' = insertNewLeaves newNodes child
       in Container sub (zipperSetFocused child' z) FocusOnChild

-- | Reconcile tree with XMonad's live Stack without clobbering explicit container focus.
syncTree
  :: Ord a
  => subl a
  -> Maybe a
  -> Maybe a
  -> Maybe (SexpTree subl a)
  -> W.Stack a
  -> SexpTree subl a
syncTree defSub prevFocused curFocused mTree stack =
  let ws = W.integrate stack
      live = Set.fromList ws
      pruned = mTree >>= pruneTree live
      baseTree = case pruned of
        Just t ->
          let existing = Set.fromList (NE.toList (leaves t))
              added = [Leaf w | w <- ws, not (Set.member w existing)]
           in insertNewLeaves added t
        Nothing ->
          case map Leaf ws of
            []     -> Container defSub (ChildZipper [] (Leaf (W.focus stack)) []) FocusContainer
            (x:xs) -> Container defSub (zipperFromNonEmpty 0 (x :| xs)) FocusOnChild
   in case curFocused of
        Just f | Just f /= prevFocused -> focusWindowCursor f baseTree
        _                             -> baseTree

-- | Set the deepest active FocusOnChild container along the focus chain to FocusContainer.
focusParentTree :: SexpTree subl a -> (SexpTree subl a, Bool)
focusParentTree leaf@(Leaf _) = (leaf, False)
focusParentTree (Container sub z FocusContainer) =
  (Container sub z FocusContainer, False)
focusParentTree (Container sub z FocusOnChild) =
  let (f', steppedDeeper) = focusParentTree (focusedChild z)
   in if steppedDeeper
        then (Container sub (zipperSetFocused f' z) FocusOnChild, True)
        else (Container sub z FocusContainer, True)

-- | Step focus one level deeper into the sexp-focused container.
focusChildTree :: Eq a => Maybe a -> SexpTree subl a -> (SexpTree subl a, Maybe a)
focusChildTree _ leaf@(Leaf w) = (leaf, Just w)
focusChildTree mWin (Container sub z FocusContainer) =
  let ordered = NE.toList (zipperToNonEmpty z)
      chosenIdx = fromMaybe 0 (mWin >>= (`findChildIndexContaining` ordered))
      z1 = focusZipperIndex chosenIdx z
      (f', mTarget) = case focusedChild z1 of
        leaf@(Leaf w) -> (leaf, Just w)
        subC          -> focusChildTree mWin subC
   in (Container sub (zipperSetFocused f' z1) FocusOnChild, mTarget)
focusChildTree mWin (Container sub z FocusOnChild) =
  let (f', mTarget) = focusChildTree mWin (focusedChild z)
   in (Container sub (zipperSetFocused f' z) FocusOnChild, mTarget)

-- | Forward a sublayout message to the active container.
forwardToFocusedContainer
  :: (LayoutClass subl Window)
  => SomeMessage
  -> SexpTree subl Window
  -> X (Maybe (SexpTree subl Window))
forwardToFocusedContainer _ (Leaf w) = return (Just (Leaf w))
forwardToFocusedContainer msg (Container sub z FocusContainer) = do
  mSub' <- handleMessage sub msg
  return $ (\sub' -> Container sub' z FocusContainer) <$> mSub'
forwardToFocusedContainer msg (Container sub z FocusOnChild) =
  case focusedChild z of
    Leaf _ -> do
      mSub' <- handleMessage sub msg
      return $ (\sub' -> Container sub' z FocusOnChild) <$> mSub'
    child@(Container _ _ _) -> do
      mChild' <- forwardToFocusedContainer msg child
      return $ (\child' -> Container sub (zipperSetFocused child' z) FocusOnChild) <$> mChild'

-- | Representative window for a child subtree.
repWindow :: Eq a => a -> SexpTree subl a -> a
repWindow focused t
  | focused `elem` leaves t = focused
  | otherwise               = NE.head (leaves t)

-- | Build a Stack from a non-empty list, placing `active` in W.focus.
makeStack :: Eq a => a -> NonEmpty a -> W.Stack a
makeStack active (x :| xs) =
  let allItems = x : xs
      foc = if active `elem` allItems then active else x
      (before, rest) = break (== foc) allItems
      after = case rest of
        (_ : ys) -> ys
        []       -> []
   in W.Stack foc (reverse before) after

-- | Recursively compute window rectangles and update sublayout states.
evalTree
  :: (LayoutClass subl Window)
  => Window
  -> Rectangle
  -> SexpTree subl Window
  -> X (SexpTree subl Window, [(Window, Rectangle)])
evalTree _ rect leaf@(Leaf w) =
  return (leaf, [(w, rect)])
evalTree focused rect (Container sub z mode) = do
  let ordered = NE.toList (zipperToNonEmpty z)
      keyed = [(repWindow focused c, c) | c <- ordered]
      reps = NE.fromList (map fst keyed)
      activeRep = repWindow focused (Container sub z mode)
      miniStack = makeStack activeRep reps
  (rects, mSub') <- doLayout sub rect miniStack
  let sub' = fromMaybe sub mSub'
  results <- mapM
    (\(rw, r) -> case lookup rw keyed of
      Just child -> evalTree focused r child
      Nothing    -> return (Leaf rw, [(rw, r)])
    )
    rects
  let updatedMap = [(repWindow focused c', c') | (c', _) <- results]
      rebuiltOrdered = [fromMaybe c (lookup rw updatedMap) | (rw, c) <- keyed]
      curIdx = length (leftSiblings z)
      z' = case rebuiltOrdered of
        []     -> z
        (y:ys) -> zipperFromNonEmpty curIdx (y :| ys)
      placements = concatMap snd results
  return (Container sub' z' mode, placements)

-- | Step focus across depth-first leaves and align the sexp cursor to that leaf.
stepLeaf :: (LayoutClass subl Window) => SexpLayout subl Window -> Int -> X (Maybe (SexpLayout subl Window))
stepLeaf lay delta =
  case tree lay of
    Nothing -> return Nothing
    Just t -> do
      let ws = NE.toList (leaves t)
          n = length ws
      if n == 0
        then return Nothing
        else do
          mCur <- gets (W.peek . windowset)
          let idx = fromMaybe 0 (mCur >>= (`elemIndex` ws))
              target = ws !! ((idx + delta) `mod` n)
              t' = focusWindowCursor target t
          windows (W.focusWindow target)
          return (Just lay { tree = Just t', lastFocused = Just target })

handleSexpMsg
  :: (LayoutClass subl Window)
  => SexpLayout subl Window
  -> SexpMsg
  -> X (Maybe (SexpLayout subl Window))
handleSexpMsg lay SexpNext = stepLeaf lay 1
handleSexpMsg lay SexpPrev = stepLeaf lay (-1)
handleSexpMsg lay FocusParent =
  case tree lay of
    Nothing -> return Nothing
    Just t ->
      let (t', changed) = focusParentTree t
       in if changed
            then return (Just lay { tree = Just t' })
            else return Nothing
handleSexpMsg lay FocusChild =
  case tree lay of
    Nothing -> return Nothing
    Just t -> do
      mWin <- gets (W.peek . windowset)
      let (t', mTarget) = focusChildTree mWin t
      case mTarget of
        Just w  -> windows (W.focusWindow w)
        Nothing -> return ()
      return (Just lay { tree = Just t', lastFocused = mTarget <|> lastFocused lay })

instance (LayoutClass subl Window, Read (subl Window), Show (subl Window))
    => LayoutClass (SexpLayout subl) Window where
  emptyLayout lay _rect =
    return ([], Just lay { tree = Nothing, lastFocused = Nothing })

  doLayout lay rect stack = do
    let focused = W.focus stack
        synced = syncTree (defaultLayout lay) (lastFocused lay) (Just focused) (tree lay) stack
    (evaluated, placements) <- evalTree focused rect synced
    return (placements, Just lay { tree = Just evaluated, lastFocused = Just focused })

  handleMessage lay msg =
    case fromMessage msg of
      Just sexpMsg -> handleSexpMsg lay sexpMsg
      Nothing      ->
        case tree lay of
          Nothing -> return Nothing
          Just t  -> do
            mT' <- forwardToFocusedContainer msg t
            return $ (\t' -> lay { tree = Just t' }) <$> mT'
