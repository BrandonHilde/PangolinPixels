# Pangolin Pixels: the full guide

Everything Pangolin Pixels does, in detail. For a quick introduction and the downloads, see the [README](README.md);
for building it yourself, [DEVELOPING.md](DEVELOPING.md).

## Features
- **Tool groups**: the toolbar is made of editable groups, each with its own hotkey (1 Draw, 2 Shapes, 3 Select,
  4 View by default). Pressing a group's hotkey picks the tool last used from it; pressing it again cycles through the
  group. The group's **+** button adds
  - tools, and the **Grid**, **Mirror**, **Tiled Mode** and **Onion Skin** switches: clicking a switch turns it on and
    shows its settings in the options bar (clicking it again turns it off; picking a tool brings the tool's settings back);
  - or colors (the foreground color, the sprite's palette or a preset), making a color group whose hotkey cycles the
    foreground color; clicking one of its colors lets the color picker edit it;
  - or dither patterns, making a pattern group whose hotkey cycles the pattern (a lone pattern toggles on and off).

  Click a group's keycap to assign a hotkey, rename or remove it, or give it **its own brush settings** (size, shape,
  pixel-perfect, fill, pattern, ink, spray density), loaded whenever one of its tools is picked; a dot marks such groups.
  Or choose **Use for pen eraser**: the pen's eraser end then uses that group's tool (one group at most).
  Drag a group by its header to move it up or down the toolbar. The + menu lists tools kind by kind (drawing, shapes,
  fill, selection, move, view, switches), and a tool added to a group goes in beside the group's tools of the same kind.
  Right-click an item to remove it. Groups are remembered between sessions.
- **Workspaces** (Workspaces menu): switch the whole tool set-up at once. Built in: Default, Animation, Tiles (grid,
  tiling and snapping) and Shading (a pixel-perfect line art group, a shading group with its own brush, dither
  patterns). Save your own, delete them, or export / import them as `.pxws` files.
- **Canvas mode** (Tab): hides the side panels, tabs, timeline and status bar; a bar along the bottom shows every group
  as `[key] -> current tool`.
- **Tools**: pencil (optional pixel-perfect), eraser, line, rectangle, ellipse, **bezier curve**, paint bucket, eyedropper, rectangular /
  elliptical marquee, lasso, magic wand, move, spray, hand, zoom. Left/right mouse = foreground/background color.
- **Brush options**: size 1-64, square/round, dither patterns (checker, dots, lines, Fg/Bg dither), ink modes
  (normal / replace / lock alpha), horizontal + vertical mirroring, tiled drawing (X / Y / both).
- **Layers & animation**: unlimited layers (opacity, 9 blend modes, lock, visibility, merge, flatten), layer groups (Ctrl+G groups
  the layer, Ctrl+Shift+G ungroups; pass-through or blended as one, Merge Group), frames with
  per-frame duration, copy-on-write cels, tags (forward / reverse / ping-pong), onion skin (previous / next frame,
  opacity), playback. Drag a layer in the timeline to reorder it; right-click it for the layer menu. The current layer's
  blend mode and opacity are also in the right panel, above its filters.
- **File browser**: the switch at the right of the timeline's bar shows the timeline, shows thumbnails of a folder's
  images and projects, or hides the panel. Drag a thumbnail onto the canvas to add it as a layer where you drop it, or
  onto the tab bar to open it as a new sprite (double-click does that too). Double-click a folder to go into it.
  Right-click a file or folder to open it, show it in the system's file manager or copy its path; right-click the empty
  space to open the folder being browsed in the file manager.
- **Grid and snapping**: a custom grid (size and offset) that marquee selections and rectangle / ellipse shapes snap to
  in whole cells, line ends to grid crossings, and moves (drag or arrow keys) in whole cells while Snap to Grid is on
  (Ctrl+Shift+;). Snapping only applies while a tool is in use.
- **Navigator**: the whole sprite at an integer zoom with the visible area marked; click or drag to move the view.
- **Pen tablets**: Windows Ink (Wacom, Huion, Surface, ...) and Linux (SDL pen events) tablets drive the pointer
  directly. The pen's eraser end erases with any drawing tool, or uses the tool of the group set to **Use for pen eraser**.
  **Pen pressure** (the **Pen:** list in the options bar of the pencil, eraser and spray) sets what pressing harder changes:
  the brush size (from 1 pixel up to **Size**, the default), the paint's opacity, both, or nothing. Within one stroke a
  lighter touch never weakens what a firmer one painted. Shapes and the mouse always use the full brush.
  Set `PANGOLIN_PEN_DEBUG=1` on Linux to print pen events.
- **Selections**: add / subtract / intersect (Shift / Alt), move with content (Alt = copy), cut / copy / paste, flip,
  invert, crop to selection.
- **Color**: HSV picker, RGB sliders, hex entry, alpha, per-sprite palettes with presets (DB32, PICO-8, Sweetie 16,
  Endesga 32, Game Boy, ...), palette from sprite, GIMP `.gpl` import/export, recently painted colors. The palette's
  **Presets** menu pastes colors copied as text (web colors: `#264653`, `#f80`, `rgb(42, 157, 143)`, `hsl(...)`, names
  such as `teal`, in any list, stylesheet or JSON), copies the palette as hex codes, and saves it as a preset of your
  own (kept as `.gpl` files in the `palettes` folder next to the settings), listed in the same menu to bring back or delete.
- **Layer filters**: non-destructive, reorderable filter stack per layer ("Add Filter" under the palette): brightness, contrast, hue,
  saturation, invert, grayscale, sepia, posterize, threshold, and a **Palette Filter** that remaps every color to the nearest
  color of the current palette (perceptual distance), with adjustable strength. Saved in `.pxl`, applied to export,
  and baked in when layers are merged (Merge Down, Ctrl+E) or flattened.
- **Image to pixel art** (File > Convert Image to Pixel Art..., Edit > Convert to Pixel Art... for the open sprite, or
  `PangolinPixels.exe --convert photo.jpg`): area-averages
  any image down to a target size (e.g. 64x64, aspect lock optional) and maps it onto a palette (auto median-cut with
  2-64 colors, the current palette, or any preset), with optional ordered or Floyd-Steinberg dithering and a live preview.
- **Sprite ops**: canvas size (with anchor), scale, rotate, flip, trim, outline, hue/saturation/brightness (live
  preview), invert, grayscale, replace color.
- **Layer flip and rotate**: Layer > Flip Layer Horizontal / Vertical and Rotate Layer 90 CW / 90 CCW / 180 change
  the current layer (a group: the layers in it) in every frame, around the middle of the sprite, and leave the other
  layers and the canvas alone. On a sprite that isn't square, what a quarter turn moves past the edge is cut off.
  (Edit > Flip does the current cel or the selection; Sprite > Rotate and Flip do every layer.)
- **Files**: native `.pxl` project, PNG / JPG (built-in decoder: progressive, CMYK, EXIF rotation, any size) / WebP (lossy, lossless, first frame of an animation) / BMP / TGA / GIF / QOI import,
  import as layer, import sprite sheet; export PNG, sprite sheet, PNG sequence, animated GIF (median-cut quantiser).
  Multiple documents in tabs; unsaved-change prompts; 256 steps of undo. A sprite is at most 8192 x 8192 pixels.
- **Canvas background**: checkerboard or any solid color (View > Canvas Background, or the swatch in the options bar); remembered between sessions.
- **Tooltips**: every control says what it is, and with the pointer left on it, what it does.
- **UI scale** (View > UI Scale): Auto fits the screen the window is on, or a slider sets it from 50% to 500%, with text and
  icons drawn sharp at the screen's resolution. Sprite pixels stay even at every scale. Panels take up at most a share of
  the window, so a large interface stays usable.
- Settings are kept in `pixels.cfg` in the settings folder (next to the program when that folder can be written, otherwise your user data folder; `--version` prints which) (`pangolin.cfg` and `pixel.cfg` are read if it does not exist yet).

## Shortcuts (F1 in the app shows the full list)
| | |
|-|-|
| B / E / L / R / O / P / G / I | pencil / eraser / line / rect / ellipse / curve / bucket / eyedropper |
| M, Shift+M / Q / W / V / S / H / Z | marquee / ellipse marquee / lasso / wand / move / spray / hand / zoom |
| X / D / [ ] | swap colors / default colors / brush size |
| Space (hold) / Alt (hold) | pan / temporary eyedropper |
| Mouse wheel / Shift+wheel / Ctrl+wheel | zoom / pan horizontally / pan vertically |
| Ctrl+Z / Ctrl+Y | undo / redo |
| Ctrl+N / O / S / Shift+S / Shift+E | new / open / save / save as / export |
| Ctrl+Shift+N (or Shift+N) / Ctrl+J / Alt+N | new layer / duplicate layer / new frame |
| Enter, `,` `.` | play, previous / next frame |
| Home, End (or Shift+`,` Shift+`.`) | first / last frame |
| Shift+X / Shift+Y / Shift+T | mirror X / mirror Y / cycle tiling |
| Ctrl+; / Ctrl+Shift+' / Alt+O | grid / pixel grid / onion skin |
| Ctrl+Shift+; | snap to grid |
| 1-4 (editable) | tool group hotkeys |
| Tab | canvas mode |
| Ctrl+1-5, Ctrl+0 | zoom 100%-1600%, fit |

## Customising the interface
The interface is laid out and styled with CSS through [OdinUI](https://gitlab.com/patrick.pixelshuffle/odinui). The
default theme is [assets/ui/theme.css](assets/ui/theme.css). To change it, create `theme.css` in the settings folder (next to the program when that folder can be written, otherwise your user data folder; `--version` prints which):
it is applied on top of the default theme and reloaded while the program runs, so it only needs what you change.

```css
:root     { --accent: #f6aa68; --accent-tint: rgba(246, 170, 104, 0.22); --panel: #1f2430; }
#body     { flex-direction: row-reverse; }   /* tools on the right, color and palette on the left */
#right    { width: 300px; }
#timeline { height: 220px; }
```

The color variables in `:root` also drive the parts the program draws itself (canvas surroundings, timeline,
dialogs, menus). Icons are SVG files in `assets/icons` (shared with Pangolin Paints), built into the executable and
drawn as a font (`font-family: icons`), so `color` and `font-size` style them like text.

## AI agents
AI agents such as Claude can use Pangolin Pixels as an API, through the [Model Context Protocol](https://modelcontextprotocol.io)
or plain HTTP. There are two ways to connect one.

### Local API: the app you have open
Turn on **Edit > Preferences > Local API access for AI agents**. While it's on, the app answers on
`http://127.0.0.1:7840`, an address only this computer can reach. Web pages can't use it, and it's off until you turn it on.
The agent works on the sprite in front of you, so you watch each change as it happens, and Edit > Undo takes back
anything it did. The status bar says what the agent just did.

Nothing needs installing: click **Copy for agent** in Preferences and paste the sentence to your agent. It tells the
agent the address, and the agent reads the instructions from the app itself (`GET http://127.0.0.1:7840/` explains every
tool and how to call it, with `curl` examples). Agents that speak MCP can use `http://127.0.0.1:7840/mcp` instead, for
example `claude mcp add --transport http pangolin-pixels http://127.0.0.1:7840/mcp`. Each Pangolin app has its own port
(Pixels 7840, Paints 7841, Scales 7842); change it in Preferences if another program already uses it.

### MCP: the agent starts its own copy
An MCP client can start the program itself with `--mcp` and talk to it over standard input and output:

- `PangolinPixels --mcp` runs with no window. The agent gets its own sprites to work on. Your settings are read,
  and nothing of yours is changed. Good for automation, such as working through a folder of files.
- `PangolinPixels --mcp --show` opens the usual window as well. The window closes when the agent's session ends, asking first
  if anything is unsaved.

To add it to Claude Code (use the full path to the program; on Windows `PangolinPixels-console.exe`, on macOS
`PangolinPixels.app/Contents/MacOS/PangolinPixels`):

```sh
claude mcp add pangolin-pixels -- /path/to/PangolinPixels --mcp
```

Other MCP clients (Claude Desktop and so on) take the same command in their settings:

```json
{ "mcpServers": { "pangolin-pixels": { "command": "/path/to/PangolinPixels", "args": ["--mcp"] } } }
```

### What the agent can do
Both ways offer the same tools:

| Tool | What it does |
|---|---|
| `document_info` | The sprite as JSON: size, file, layers (bottom first), frames and tags, selection, colors, palette |
| `get_image`, `read_pixels` | See the sprite (a PNG, scaled up so each pixel shows), or exact pixel colors |
| `list_operations`, `run_operations` | Selections, fills, outlines, color replacement, filters, palettes, image and canvas size, pixelate, layers, frames, tags and export. A list of them runs as one undo step, and if one fails the sprite is put back |
| `set_pixels` | Exact pixels: a list of points and colors, or rows of characters with a color legend |
| `draw_line`, `draw_rect`, `draw_ellipse`, `draw_curve`, `bucket_fill`, `spray` | The drawing tools, with brush size, patterns, dithering, ink modes, mirror and wrap |
| `new_document`, `open_document`, `save_document`, `export_image` | Files: Pixels' own format, PNG and GIF (sprite sheets and PNG sequences through `file.Export`) |
| `list_documents`, `switch_document`, `close_document`, `undo`, `redo`, `history` | Open sprites and history: `history` lists the agent's changes, and `undo` can go back to just after one |

Each tool call that changes the sprite is one step in Edit > Undo.

## License
BSD 3-Clause. See [LICENSE](LICENSE).
