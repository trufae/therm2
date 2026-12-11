# Keybindings

| Shortcut | Action |
| --- | --- |
| ⌘N / ⌘T | New window / tab |
| ⌘, | Preferences |
| ⌘D / ⇧⌘D | Split left–right / top–bottom |
| ⌘W / ⇧⌘W / ⌥⌘W | Close pane / tab / window |
| ⌘1…9 | Select tab |
| ⌘; | Open the current tab editor and focus its title field |
| ⌃⌘1…9 | Move current pane to that tab, or a new tab if missing |
| ⇧⌘[ / ⇧⌘] | Previous / next tab |
| ⌘J / ⌘K | Next / previous pane within the current tab |
| ⇧⌘N / ⇧⌘P | Swap current pane with next / previous pane |
| ⇧⌘H / J / K / L | Move nearest divider left / up / down / right |
| ⌘Enter | Instant fullscreen |
| ⇧⌘Enter | Maximize current pane / restore splits |
| ⇧⌘G | Toggle Ignore Notch in Fullscreen |
| ⇧⌘F | Toggle Always on Top |
| ⌘+ / ⌘− / ⌘0 | Increase / decrease / reset active pane's font |
| ⌘F | Find in active terminal |
| ⌘C / ⌘V | Copy selection / paste |

Fast fullscreen temporarily disables Always on Top so other apps can cover Therm2
when switching with ⌘Tab. Leaving fullscreen restores the previous window level.

## Mouse and modifiers

Focus follows the mouse between panes in the active window. Drag the thin dividers to resize.

Pane navigation and swapping use the same order within the current tab and wrap at
both ends. Swapping keeps focus on the current terminal as it moves, preserving running
sessions and split sizes.

Moving a pane to another existing tab adds it as a left–right split beside that tab's
active pane and follows it there, preserving its running session. The source tab closes
if it becomes empty. If the requested tab does not exist, one new tab is appended with
the moved pane. Choosing the current tab does nothing.

Option uses the native keyboard layout for text, including Spanish ⌥º for `\`, ⌥3
for `#`, and dead-key accents. Use Escape followed by a letter to send Meta with
that letter. On non-text keys such as Page Up and F5, Option acts as Alt. In
legacy mode, Option+Left and Option+Right send word movement, and Option+Up and
Option+Down send the regular cursor keys.

Ctrl+Esc sends the Escape byte in legacy mode. Programs that request
disambiguation through the Kitty keyboard protocol receive Ctrl+Esc as a
distinct key.

Pinch over a pane to change its font size. Pinch and ⌘+/⌘− share the same 4–1024 point
range; ⌘0 restores the default size from Preferences (initially 13 points), and ⌘= also
increases the size. Pinch travel accumulates smoothly, with glyph caches rebuilt only
when the size crosses a whole-point step.

Holding a key repeats it using the system repeat rate and delay; the app disables the
macOS press-and-hold accent picker, while dead-key composition remains available.

Page Up and Page Down go to the running program, including at a shell prompt. Use
Shift+Page Up and Shift+Page Down to scroll the local history. Programs that enable
the Kitty keyboard protocol also receive the shifted keys.

## Titles

Tabs divide the full width equally, without scrolling. Labels start empty and combine
all nonempty terminal titles in their tab, separated by ` · `. Programs and shells can
set these titles with OSC 0 or OSC 2; the window title follows the focused terminal.

```sh
printf '\033]2;build\007'  # set this terminal's title
printf '\033]2;\007'       # clear it
```
