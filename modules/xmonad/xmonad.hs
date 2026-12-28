import qualified Data.Map.Strict as M
import Data.Monoid ((<>))
import System.Environment (getExecutablePath)
import XMonad
import qualified XMonad.Actions.CopyWindow as Copy
import XMonad.Actions.Submap (submap)
import XMonad.Hooks.EwmhDesktops (ewmh, ewmhFullscreen, setEwmhFullscreenHooks)
import XMonad.Hooks.ManageDocks (avoidStruts)
import XMonad.Hooks.StatusBar
  ( defToggleStrutsKey,
    statusBarProp,
    withEasySB,
  )
import XMonad.Layout.Accordion (Accordion (Accordion))
import XMonad.Layout.LayoutModifier (ModifiedLayout)
import XMonad.Layout.MultiToggle (EOT (..), Toggle (..), mkToggle, (??))
import XMonad.Layout.MultiToggle.Instances (StdTransformers (..))
import XMonad.Layout.NoBorders (Ambiguity (..), SmartBorder, With (Union), lessBorders, noBorders, smartBorders)
import XMonad.Layout.Renamed
import XMonad.Layout.Spiral (spiral)
import XMonad.Operations (restart)
import qualified XMonad.StackSet as W
import XMonad.Util.EZConfig (mkKeymap)
import qualified XMonad.Util.Hacks as Hacks
import XMonad.Util.Run (runInTerm)
import XMonad.Layout.Decoration (ModifiedLayout)
import SexpLayout(sexpLayout)

main :: IO ()
main =
  xmonad $
    setEwmhFullscreenHooks idHook idHook . ewmhFullscreen . ewmh $ -- tell apps that we support fullscreen without actually making them fill the screen when they request it. (Looking at you, firefox)
      withEasySB (statusBarProp "xmobar" (pure def)) defToggleStrutsKey $
        Hacks.javaHack $
          def
            { modMask = mod4Mask,
              terminal = "alacritty",
              layoutHook = myLayout,
              handleEventHook =
                handleEventHook def
                  <> Hacks.trayerPaddingXmobarEventHook,
              keys = myKeys
            }

myLayout =
  lessBorders (Combine Union Screen OnlyFloat)
    $ mkToggle (NBFULL ?? NOBORDERS ?? EOT)
      . avoidStruts
    $ SexpLayout.sexpLayout (fullLayout ||| verticalAccordionLayout ||| horizontalAccordionLayout)

fullLayout = noBorders Full

verticalAccordionLayout = Mirror horizontalAccordionLayout

horizontalAccordionLayout :: ModifiedLayout SmartBorder Tall Window
horizontalAccordionLayout = smartBorders $ Tall 0 (3 / 100) (1 / 2)

windowSubmap conf =
  mkSubmap
    conf
    ( ("<Escape>", return ())
        : [ (key, action >> windowSubmap conf)
          | (key, action) <-
              [ ("w", sendMessage . JumpToLayout $ description fullLayout),
                ("v", sendMessage . JumpToLayout $ description verticalAccordionLayout),
                ("s", sendMessage . JumpToLayout $ description horizontalAccordionLayout),
                -- moving
                ("j", windows W.focusDown), -- %! Move focus to the next window
                ("k", windows W.focusUp), -- %! Move focus to the previous window
                ("S-j", windows W.swapDown), -- %! Swap the focused window with the next window
                ("S-k", windows W.swapUp), -- %! Swap the focused window with the previous window
                -- resizing the master/slave ratio
                ("h", sendMessage Shrink), -- %! Shrink the master area
                ("l", sendMessage Expand), -- %! Expand the master area
                ("<F5>", setLayout $ XMonad.layoutHook conf), -- %!  Reset the layouts on the current workspace to default
                ("f", sendMessage $ Toggle NBFULL)
              ]
          ]
    )

mkSubmap :: XConfig Layout -> [(String, X ())] -> X ()
mkSubmap conf = submap . mkKeymap conf

myKeys :: XConfig Layout -> M.Map (KeyMask, KeySym) (X ())
myKeys conf =
  mkKeymap conf $
    [ ("M-s", spawn "dmenu_run"), -- %! Launch dmenu
      ("M-S-q", Copy.kill1), -- %! Close the focused window
      ("M-<F5>", restart "/run/current-system/sw/bin/xmonad-x86_64-linux" True),
      -- move focus up or down the window stack
      ("M-<Tab>", windows W.focusDown), -- %! Move focus to the next window
      ("M-S-<Tab>", windows W.focusUp), -- %! Move focus to the previous window
      -- floating layer support
      ("M-t", withFocused $ windows . W.sink), -- %! Push window back into tiling
      -- increase or decrease number of windows in the master area
      ("M-,", sendMessage (IncMasterN 1)), -- %! Increment the number of windows in the master area
      ("M-.", sendMessage (IncMasterN (-1))), -- %! Deincrement the number of windows in the master area

      -- ==== additional keys ====
      ("M-w", windowSubmap conf),
      -- brightness
      ("M-z", brightnessSubmap conf),
      -- volume
      ("M-C-z", audioSubmap conf),
      -- mpris audio
      ("<XF86AudioPlay>", spawn "playerctl play-pause"),
      ("<XF86AudioStop>", spawn "playerctl stop"),
      ("<XF86AudioPrev>", spawn "playerctl position 5-"),
      ("<XF86AudioNext>", spawn "playerctl position 5+"),
      -- power options
      ("M-x s", spawn "systemctl suspend"),
      ("M-x u", spawn "systemctl poweroff"),
      ("M-x r", spawn "systemctl reboot"),
      -- - lock
      ("M-x l", spawn "light-locker-command -l"),
      -- - log out
      ("M-x S-l", spawn "pkill -u $USER"),
      -- custom launching
      ("M-r t", spawn $ XMonad.terminal conf),
      ("M-r f", spawn "firefox"),
      ("M-r M-t p", runInTerm "" "python3"),
      -- notification managment
      ("M-n n", spawn "dunstctl close"),
      ("M-n S-n", spawn "dunstctl close-all"),
      ("M-n <XF86AudioPlay>", spawn "dunstctl set-paused false"),
      ("M-n <XF86AudioStop>", spawn "dunstctl set-paused true"),
      -- screenshot
      ("<Print>", spawn "flameshot gui"),
      ("M-<Print>", spawn "flameshot"),
      ("S-<Print>", spawn "killall flameshot"),
      -- copy window
      ("M-`", windows Copy.copyToAll),
      ("M-S-`", Copy.killAllOtherCopies)
    ]
      ++
      -- mod-[1..9] %! Switch to workspace N
      -- mod-shift-[1..9] %! Move client to workspace N
      [ ("M" <> maybeShift <> "-" <> [k], windows $ f i)
      | (i, k) <- zip (XMonad.workspaces conf) ['1' .. '9'],
        (f, maybeShift) <- [(W.greedyView, ""), (W.shift, "-S")]
      ]
      ++
      -- mod-alt-[1..4] %! move to screen
      [ ("M-M1-" <> [k], screenWorkspace sc >>= flip whenJust (windows . W.view))
      | (k, sc) <- zip ['1' .. '4'] [0 ..]
      ]

brightnessSubmap :: XConfig Layout -> X ()
brightnessSubmap conf =
  mkSubmap
    conf
    [ ("q", spawn "brightnessctl set 2%+" >> brightnessSubmap conf),
      ("a", spawn "brightnessctl set 2%- --min-value 1" >> brightnessSubmap conf),
      ("z", spawn "brightnessctl set 1"),
      ("M-z", spawn "brightnessctl set 1"),
      ("<Escape>", return ())
    ]

audioSubmap :: XConfig Layout -> X ()
audioSubmap conf =
  mkSubmap
    conf
    [ ("q", spawn "pactl set-sink-volume @DEFAULT_SINK@ +10%" >> audioSubmap conf),
      ("a", spawn "pactl set-sink-volume @DEFAULT_SINK@ -10%" >> audioSubmap conf),
      ("z", spawn "pactl set-sink-mute @DEFAULT_SINK@ 0"),
      ("S-z", spawn "pactl set-sink-mute @DEFAULT_SINK@ 1"),
      ("<Escape>", return ())
    ]
