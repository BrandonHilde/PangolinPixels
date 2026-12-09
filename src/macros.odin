package pangolin

import "core:fmt"
import "core:math"
import "core:os"
import "core:reflect"
import "core:slice"
import "core:strconv"
import "core:strings"

// Node macros: Pixels' side. The graph, its file format and the interpreter are shared (shared_macro.odin,
// shared_macro_io.odin); here are the nodes Pixels offers and the code that runs them. See PangolinShared/MacroPlan.md.
// The MCP server (shared_mcp.odin) offers these same nodes to AI agents as its operations, so every node runs without
// a window: none opens a dialog or a file picker, and each says why it failed.
//
// Node ids: cmd.<Cmd> runs a command that needs no settings, fx.<name> changes the colors of the layer with the settings
// of its window, and the rest (sel.*, image.*, layer.*, ...) are commands whose windows ask for settings.

macro_app_id :: proc() -> string {
	return "pixels"
}

macro_dir :: proc() -> string {
	return fmt.tprintf("%smacros/", gfx_data_dir())
}

// A number about the open sprite, for the Document Info node (MACRO_INFO order).
macro_info :: proc(what: int) -> f64 {
	d := doc
	if d == nil do return 0
	switch what {
	case 0:
		return f64(d.w)
	case 1:
		return f64(d.h)
	case 2:
		return f64(len(d.layers))
	case 3:
		return f64(d.active_layer + 1)
	case 4:
		return f64(len(d.frames))
	case 5:
		return f64(d.active_frame + 1)
	}
	return 0
}

// Pixels has no node editor window, so there is nothing to draw the sprite into.
macro_preview :: proc(r: Rect) {
	ctl_well(r)
}

macro_renamed :: proc(old, new: string) {}

// Values for a Text setting to pick from: "layers" lists the open sprite's layer names, top first, each once.
macro_suggest :: proc(what: string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	d := doc
	if what != "layers" || d == nil do return out[:]
	#reverse for &l in d.layers {
		name := strings.clone(name_str(&l.name), context.temp_allocator)
		seen := false
		for o in out do if strings.equal_fold(o, name) do seen = true
		if !seen && name != "" do append(&out, name)
	}
	return out[:]
}

// A copy of the sprite where the Document wire splits: each branch starts from it. The palette isn't part of the
// undo history, so it comes along.
Macro_Snap :: struct {
	s:                          State,
	active_layer, active_frame: int,
	palette:                    [dynamic]Color,
}

macro_snapshot :: proc() -> rawptr {
	if doc == nil do return nil
	sn := new(Macro_Snap)
	sn^ = {state_clone(&doc.s), doc.active_layer, doc.active_frame, slice.clone_to_dynamic(doc.palette[:])}
	return sn
}

macro_restore :: proc(p: rawptr) {
	sn := (^Macro_Snap)(p)
	d := doc
	state_destroy(&d.s)
	d.s = state_clone(&sn.s)
	d.active_layer, d.active_frame = sn.active_layer, sn.active_frame
	clear(&d.palette)
	append(&d.palette, ..sn.palette[:])
	doc_clamp(d)
	doc_touch(d)
}

macro_snapshot_free :: proc(p: rawptr) {
	sn := (^Macro_Snap)(p)
	state_destroy(&sn.s)
	delete(sn.palette)
	free(sn)
}

Macro_Cmd :: struct {
	cmd:  Cmd,
	cat:  string,
	name: string,
}

// Commands that are nodes as they are. The tools (Tool_Pencil ..= Tool_Zoom) are added to these.
MACRO_CMDS := [?]Macro_Cmd {
	{.Cut, "Edit", "Cut"},
	{.Copy, "Edit", "Copy"},
	{.Paste, "Edit", "Paste"},
	{.Delete, "Edit", "Delete"},
	{.Fill_Fg, "Edit", "Fill with Foreground"},
	{.Fill_Bg, "Edit", "Fill with Background"},
	{.Flip_H, "Edit", "Flip Horizontal"},
	{.Flip_V, "Edit", "Flip Vertical"},
	{.Invert_Colors, "Edit", "Invert Colors"},
	{.Grayscale, "Edit", "Grayscale"},
	{.Crop_Sel, "Image", "Crop to Selection"},
	{.Trim, "Image", "Trim Transparent Edges"},
	{.Rotate_CW, "Image", "Rotate 90 CW"},
	{.Rotate_CCW, "Image", "Rotate 90 CCW"},
	{.Rotate_180, "Image", "Rotate 180"},
	{.Flip_Sprite_H, "Image", "Flip Sprite Horizontal"},
	{.Flip_Sprite_V, "Image", "Flip Sprite Vertical"},
	{.Layer_New, "Layer", "New Layer"},
	{.Layer_Dup, "Layer", "Duplicate Layer"},
	{.Layer_Del, "Layer", "Delete Layer"},
	{.Layer_Up, "Layer", "Move Layer Up"},
	{.Layer_Down, "Layer", "Move Layer Down"},
	{.Layer_Merge, "Layer", "Merge Down"},
	{.Layer_Flatten, "Layer", "Flatten"},
	{.Layer_Group_New, "Layer", "New Group"},
	{.Layer_Group, "Layer", "Group Layer"},
	{.Layer_Ungroup, "Layer", "Ungroup"},
	{.Layer_Flip_H, "Layer", "Flip Layer Horizontal"},
	{.Layer_Flip_V, "Layer", "Flip Layer Vertical"},
	{.Layer_Rotate_CW, "Layer", "Rotate Layer 90 CW"},
	{.Layer_Rotate_CCW, "Layer", "Rotate Layer 90 CCW"},
	{.Layer_Rotate_180, "Layer", "Rotate Layer 180"},
	{.Frame_New, "Frame", "New Frame"},
	{.Frame_Dup, "Frame", "Duplicate Frame"},
	{.Frame_Del, "Frame", "Delete Frame"},
	{.Frame_Left, "Frame", "Move Frame Left"},
	{.Frame_Right, "Frame", "Move Frame Right"},
	{.Frame_Reverse, "Frame", "Reverse Frames"},
	{.Frame_Prev, "Frame", "Previous Frame"},
	{.Frame_Next, "Frame", "Next Frame"},
	{.Frame_First, "Frame", "First Frame"},
	{.Frame_Last, "Frame", "Last Frame"},
	{.Select_All, "Select", "Select All"},
	{.Deselect, "Select", "Deselect"},
	{.Invert_Sel, "Select", "Invert Selection"},
	{.Select_Opaque, "Select", "Select Opaque Pixels"},
	{.Palette_From_Sprite, "Palette", "Palette from Sprite"},
	{.Swap_Colors, "Color", "Swap Colors"},
	{.Default_Colors, "Color", "Default Colors"},
	{.Brush_Smaller, "Brush", "Smaller Brush"},
	{.Brush_Bigger, "Brush", "Bigger Brush"},
}

// Commands whose windows ask for settings: a node with those settings stands in for them.
MACRO_CMD_NODES := [?]struct {
	cmd: Cmd,
	id:  string,
} {
	{.Canvas_Size, "image.Canvas_Size"},
	{.Scale_Sprite, "image.Size"},
	{.Pixel_Art_Sprite, "image.Pixelate"},
	{.Adjust, "fx.Hue_Saturation"},
	{.Outline, "edit.Outline"},
	{.Replace_Color, "edit.Replace_Color"},
	{.Layer_Props, "layer.Opacity"},
	{.Layer_Vis, "layer.Visible"},
	{.Layer_Lock, "layer.Lock"},
	{.Frame_Props, "frame.Duration"},
	{.Tags, "tag.Add"},
	{.Import_Layer, "layer.Import"},
	{.Palette_Load, "palette.Load"},
	{.Palette_Save, "palette.Save"},
	{.Export, "file.Export"},
	{.Export_PNG_Quick, "file.Export"},
	{.Save, "file.Save"},
	{.Save_As, "file.Save"},
}

// Commands that are not nodes: they ask for a file, open a window, only change the view, or would undo the macro itself.
MACRO_CMD_EXCLUDED := [?]Cmd {
	.None, .New, .Open, .Import_Image, .Import_Sheet, .Pixel_Art_Convert, .Recent_Clear, .Close_Doc, .Exit,
	.Undo, .Redo, .Play, .Zoom_In, .Zoom_Out, .Zoom_Fit, .Zoom_1, .Zoom_2, .Zoom_4, .Zoom_8, .Zoom_16,
	.Toggle_Grid, .Toggle_Snap, .Toggle_Pixel_Grid, .Toggle_Onion, .Toggle_Sym_X, .Toggle_Sym_Y, .Cycle_Tile,
	.Toggle_Checks, .Toggle_Timeline, .Toggle_Files, .Toggle_Preview, .Toggle_Canvas_Mode, .Grid_Settings, .Canvas_Bg,
	.Preferences, .UI_Scale, .Help_Keys, .About, .Ws_Manage, .Ws_Import, .Ws_Export,
}

SEL_MODES := [4]string{"replace", "add", "subtract", "intersect"}
SEL_UNITS := [2]string{"pixels", "percent"}
LAYER_PICKS := [6]string{"name", "above", "below", "top", "bottom", "number"}
ANCHOR_KEYS := [9]string{"top-left", "top", "top-right", "left", "center", "right", "bottom-left", "bottom", "bottom-right"}
// Choice names, in the order of their enums
EXPORT_KEYS := [len(Export_Format)]string{"png", "sheet", "gif", "sequence"}
SHEET_LAYOUT_KEYS := [len(Sheet_Layout)]string{"horizontal", "vertical", "grid"}
INK_KEYS := [len(Ink)]string{"normal", "replace", "lock alpha"}

@(private = "file")
cat: [dynamic]Macro_Def

@(private = "file")
cmd_is_node: #sparse [Cmd]bool

macro_catalogue :: proc() -> []Macro_Def {
	if len(cat) == 0 do macro_catalogue_build()
	return cat[:]
}

// The id of command `c`'s node, if it has one that needs no settings.
macro_cmd_id :: proc(c: Cmd) -> (string, bool) {
	macro_catalogue()
	if !cmd_is_node[c] do return "", false
	return fmt.tprintf("cmd.%v", c), true
}

// A setting's key from its name: "Input black" -> "input_black".
macro_key :: proc(name: string) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for r in strings.to_lower(name, context.temp_allocator) {
		switch r {
		case 'a' ..= 'z', '0' ..= '9':
			strings.write_rune(&sb, r)
		case ' ', '-', '_':
			if strings.builder_len(sb) > 0 do strings.write_byte(&sb, '_')
		}
	}
	return strings.trim_right(strings.to_string(sb), "_")
}

@(private = "file")
keep :: proc(s: string) -> string {
	return strings.clone(s)
}

@(private = "file")
num :: proc(key, name: string, lo, hi, def: f64, suffix, help: string) -> Macro_Setting {
	return {key = key, name = name, type = .Number, lo = lo, hi = hi, def = {num = def}, suffix = suffix, help = help}
}

@(private = "file")
choice :: proc(key, name: string, choices: []string, def: int, help: string) -> Macro_Setting {
	return {key = key, name = name, type = .Choice, choices = choices, def = {num = f64(def)}, help = help}
}

@(private = "file")
flag :: proc(key, name: string, def: bool, help: string) -> Macro_Setting {
	return {key = key, name = name, type = .Bool, def = {num = def ? 1 : 0}, help = help}
}

@(private = "file")
color :: proc(key, name: string, def: Color, help: string) -> Macro_Setting {
	return {key = key, name = name, type = .Color, def = {col = def}, help = help}
}

@(private = "file")
text_setting :: proc(key, name, def, help: string, browse := false) -> Macro_Setting {
	return {key = key, name = name, type = .Text, def = {text = def}, help = help, browse = browse}
}

@(private = "file")
node :: proc(id, name, category, help: string, settings: ..Macro_Setting) {
	s := make([]Macro_Setting, len(settings))
	copy(s, settings)
	append(&cat, Macro_Def{id = id, name = name, category = category, help = help, settings = s})
}

// An enumerated array of names as a slice that lives as long as the program.
@(private = "file")
names_of :: proc(names: []string) -> []string {
	s := make([]string, len(names))
	copy(s, names)
	return s
}

// A tool's name without its key: "Pencil (B)" -> "Pencil".
@(private = "file")
tool_plain_name :: proc(t: Tool) -> string {
	n := TOOL_NAMES[t]
	if i := strings.index(n, " ("); i >= 0 do n = n[:i]
	return n
}

macro_catalogue_build :: proc() {
	for c in MACRO_CMDS {
		node(keep(fmt.tprintf("cmd.%v", c.cmd)), c.name, c.cat, cmd_help(c.cmd))
		cmd_is_node[c.cmd] = true
	}
	for t in Tool.Pencil ..= Tool.Zoom {
		c := Cmd(int(Cmd.Tool_Pencil) + int(t))
		node(keep(fmt.tprintf("cmd.%v", c)), keep(fmt.tprintf("Pick %s", tool_plain_name(t))), "Tools", TOOL_HELP[t])
		cmd_is_node[c] = true
	}

	modes := SEL_MODES[:]
	units := SEL_UNITS[:]
	blends := names_of(blend_names_slice())
	filters := make([]string, len(Filter_Kind))
	for k in Filter_Kind do filters[int(k)] = FILTER_INFO[k].name
	presets := make([]string, len(Palette_Preset))
	for p in Palette_Preset do presets[int(p)] = PALETTE_PRESET_NAMES[p]
	pix_pals := make([]string, len(Pix_Palette))
	for p in Pix_Palette do pix_pals[int(p)] = PIX_PALETTE_NAMES[p]
	dithers := make([]string, len(Dither))
	for k in Dither do dithers[int(k)] = DITHER_NAMES[k]
	patterns := make([]string, len(Pattern))
	for p in Pattern do patterns[int(p)] = PATTERN_NAMES[p]
	tag_dirs := make([]string, len(Tag_Dir))
	for t in Tag_Dir do tag_dirs[int(t)] = TAG_DIR_NAMES[t]

	// selection
	SHAPE_X :: "The left edge of the shape, in sprite pixels or percent of the width."
	SHAPE_Y :: "The top edge of the shape, in sprite pixels or percent of the height."
	SHAPE_W :: "The width of the shape, in sprite pixels or percent of the width."
	SHAPE_H :: "The height of the shape, in sprite pixels or percent of the height."
	UNITS_TIP :: "Pixels, or percent of the sprite's size, so the macro works the same on any size of sprite."
	MODE_TIP :: "Replace the selection, add to it, take the shape away from it, or keep only where they overlap."
	for shape in ([2]string{"Rect", "Ellipse"}) {
		node(keep(fmt.tprintf("sel.%s", shape)), shape == "Rect" ? "Select Rectangle" : "Select Ellipse", "Select",
			shape == "Rect" ? "Select a rectangle of the sprite." : "Select an ellipse that fits the given box.",
			num("x", "Left", -100000, 100000, 0, "", SHAPE_X), num("y", "Top", -100000, 100000, 0, "", SHAPE_Y),
			num("w", "Width", 1, 100000, 16, "", SHAPE_W), num("h", "Height", 1, 100000, 16, "", SHAPE_H),
			choice("units", "Units", units, 0, UNITS_TIP), choice("mode", "Mode", modes, 0, MODE_TIP))
	}
	node("sel.Polygon", "Select Polygon", "Select", "Select the inside of a polygon, like the Lasso: its corners in order, the last joined back to the first.",
		text_setting("points", "Corners", "0,0 15,0 0,15", "The corners in sprite pixels, as \"x,y x,y x,y ...\" (at least three)."),
		choice("mode", "Mode", modes, 0, MODE_TIP))
	node("sel.Wand", "Magic Wand", "Select", "Select the area of similar color around a pixel of the current layer, like the Magic Wand.",
		num("x", "X", 0, 100000, 0, " px", "The pixel to start from: its column."), num("y", "Y", 0, 100000, 0, " px", "The pixel to start from: its row."),
		num("tolerance", "Tolerance", 0, 255, 0, "", "How far a color may be from the start pixel's and still count. 0 takes only the exact color."),
		flag("contiguous", "Contiguous", true, "Only the connected area. Off: every pixel of that color on the layer."),
		choice("mode", "Mode", modes, 0, MODE_TIP))
	node("sel.Color", "Select Color", "Select", "Select every pixel of a color on the current layer.",
		color("color", "Color", {0, 0, 0, 255}, "The color to select."),
		num("tolerance", "Tolerance", 0, 255, 0, "", "How far a color may be from this one and still count. 0 takes only the exact color."),
		choice("mode", "Mode", modes, 0, MODE_TIP))
	node("sel.Grow", "Grow Selection", "Select", "Move the edge of the selection outward.", num("px", "Radius", 1, 500, 1, " px", "How far the edge moves, in sprite pixels."))
	node("sel.Shrink", "Shrink Selection", "Select", "Move the edge of the selection inward.", num("px", "Radius", 1, 500, 1, " px", "How far the edge moves, in sprite pixels."))

	// edit and colors
	node("edit.Fill", "Fill with Color", "Edit", "Fill the selection, or the whole frame of the current layer, with a color.", color("color", "Color", {0, 0, 0, 255}, "The fill color. Transparent clears."))
	node("edit.Outline", "Outline", "Edit", cmd_help(.Outline),
		color("color", "Color", {0, 0, 0, 255}, "The outline color."),
		flag("diagonal", "Include diagonals", false, "Also fill pixels that only touch a drawn pixel at a corner, for a thicker, rounder outline."))
	node("edit.Replace_Color", "Replace Color", "Edit", "Change one color into another on the current layer in this frame (inside the selection, if there is one).",
		color("from", "Replace", {0, 0, 0, 255}, "The color to replace."), color("to", "With", {255, 255, 255, 255}, "The new color."),
		num("tolerance", "Tolerance", 0, 255, 0, "", "How far a color may be from the one to replace and still count. 0 replaces only exact matches."))
	node("edit.Move", "Move Pixels", "Edit", "Move the selected pixels of the current layer (or the whole frame of it) by an offset. What moves off the canvas is lost.",
		num("dx", "Right", -100000, 100000, 1, " px", "How far to move right; negative moves left."), num("dy", "Down", -100000, 100000, 0, " px", "How far to move down; negative moves up."))
	node("edit.Offset", "Offset with Wrap", "Edit", "Shift the whole frame of the current layer, wrapping what goes off one edge round to the other. Good for checking that a tile repeats.",
		num("dx", "Right", -100000, 100000, 8, " px", "How far to shift right; negative shifts left."), num("dy", "Down", -100000, 100000, 8, " px", "How far to shift down; negative shifts up."))
	node("color.Foreground", "Set Foreground Color", "Color", "Make this the foreground color, the one the tools draw with.", color("color", "Color", {0, 0, 0, 255}, "The new foreground color."))
	node("color.Background", "Set Background Color", "Color", "Make this the background color.", color("color", "Color", {255, 255, 255, 255}, "The new background color."))
	node("brush.Size", "Brush Size", "Brush", "Set the size and shape of the brush the pencil, eraser, spray and shape outlines use.",
		num("size", "Size", 1, 64, 1, " px", "The brush width, in sprite pixels."), flag("round", "Round", false, "A round brush; off: square."))
	node("tool.Pattern", "Fill Pattern", "Brush", "Set the pattern the drawing tools paint in.", choice("pattern", "Pattern", patterns, 0, "Solid paints every pixel; the others leave gaps in a regular pattern, for dithering."))
	node("tool.Ink", "Ink", "Brush", "Set how the drawing tools put color down.", choice("ink", "Ink", INK_KEYS[:], 0, "Normal blends see-through colors over what is there; Replace puts the color down exactly; Lock Alpha only recolors pixels that are already drawn."))

	// adjustments, on the current layer in this frame (inside the selection)
	node("fx.Hue_Saturation", "Hue / Saturation / Brightness", "Adjust", cmd_help(.Adjust),
		num("hue", "Hue", -180, 180, 0, " deg", "Turn all colors around the color wheel, by this many degrees."),
		num("saturation", "Saturation", -100, 100, 0, "", "Make the colors more vivid, or fade them towards gray."),
		num("brightness", "Brightness", -100, 100, 0, "", "Make the colors lighter or darker."))
	node("fx.Brightness_Contrast", "Brightness / Contrast", "Adjust", "Make the current layer lighter or darker, and push its colors apart or together.",
		num("brightness", "Brightness", -100, 100, 0, "", FILTER_HELP[.Brightness]), num("contrast", "Contrast", -100, 100, 0, "", FILTER_HELP[.Contrast]))
	node("fx.Posterize", "Posterize", "Adjust", FILTER_HELP[.Posterize], num("levels", "Levels", 2, 16, 4, "", "How many levels each color channel keeps."))
	node("fx.Threshold", "Threshold", "Adjust", FILTER_HELP[.Threshold], num("level", "Level", 0, 255, 128, "", "Pixels brighter than this become white, the rest black."))
	node("fx.Sepia", "Sepia", "Adjust", FILTER_HELP[.Sepia], num("amount", "Strength", 0, 100, 100, "%", "How much of the sepia tint to mix in."))

	// palette
	node("palette.Map", "Snap to Palette", "Palette", "Change every color of the current layer in this frame (inside the selection) to the nearest color of the palette, for good.",
		choice("dither", "Dither", dithers, 0, "None maps each pixel to its nearest color; Ordered and Floyd-Steinberg mix palette colors to stand in for the ones in between."))
	node("palette.Preset", "Palette Preset", "Palette", "Replace the sprite's palette with a built-in one.", choice("preset", "Palette", presets, 0, "The built-in palette."))
	node("palette.Set", "Set Palette", "Palette", "Replace the sprite's palette with a list of colors.",
		text_setting("colors", "Colors", "#000000 #ffffff", "The colors, as #rrggbb, CSS names or rgb(...), separated by spaces, commas or lines."))
	node("palette.Add", "Add Palette Color", "Palette", "Add a color to the end of the sprite's palette, unless it has it already.", color("color", "Color", {0, 0, 0, 255}, "The color to add."))
	node("palette.Load", "Load Palette", "Palette", "Replace the sprite's palette with one from a GIMP .gpl file, without asking.",
		text_setting("path", "File", "", "The .gpl file: a full path, or relative to the sprite's folder.", true))
	node("palette.Save", "Save Palette", "Palette", "Save the sprite's palette as a GIMP .gpl file, without asking.",
		text_setting("path", "File", "{dir}/{name}.gpl", "Where to write it. {dir} is the sprite's folder and {name} its file name.", true))

	// image
	node("image.Size", "Scale Sprite", "Image", "Resize the sprite and everything in it, keeping hard pixel edges. Leave the width or the height at 0 to keep the proportions.",
		num("width", "Width", 0, DOC_MAX_SIDE, 0, " px", "The new width. 0 follows the height, keeping the proportions."),
		num("height", "Height", 0, DOC_MAX_SIDE, 0, " px", "The new height. 0 follows the width, keeping the proportions."))
	node("image.Scale", "Scale Sprite by Percent", "Image", "Resize the sprite by a percentage, keeping hard pixel edges.",
		num("percent", "Scale", 1, 3200, 200, "%", "The new size as a percentage of the current one."))
	node("image.Canvas_Size", "Canvas Size", "Image", "Change the canvas size without scaling the sprite. Leave the width or the height at 0 to keep it.",
		num("width", "Width", 0, DOC_MAX_SIDE, 0, " px", "The new canvas width. 0 keeps the current one."),
		num("height", "Height", 0, DOC_MAX_SIDE, 0, " px", "The new canvas height. 0 keeps the current one."),
		choice("anchor", "Anchor", ANCHOR_KEYS[:], 4, "Where the sprite stays in the new canvas. Space is added, or cut away, on the other sides."))
	node("image.Pixelate", "Convert to Pixel Art", "Image", "Shrink the sprite (every layer and frame) to a small size by averaging, and map its colors to a palette. The palette used becomes the sprite's palette.",
		num("width", "Width", 0, PIXELATE_MAX, 64, " px", "The new width. 0 follows the height, keeping the proportions."),
		num("height", "Height", 0, PIXELATE_MAX, 0, " px", "The new height. 0 follows the width, keeping the proportions."),
		choice("palette", "Palette", pix_pals, 0, "Auto picks the colors from the picture; Current uses the sprite's palette; or a built-in one."),
		num("colors", "Colors", 2, 64, 16, "", "How many colors Auto picks."),
		choice("dither", "Dither", dithers, 0, "None maps each pixel to its nearest color; Ordered and Floyd-Steinberg mix palette colors to stand in for the ones in between."))

	// layers
	pick_name := text_setting("name", "Name", "Layer 1", "The layer's name: pick it from the sprite's layers with the arrow, or type it. Capitals don't matter; if no layer has exactly this name, the first whose name contains it is picked.")
	pick_name.only = "which=name"
	pick_name.suggest = "layers"
	pick_number := num("number", "Number", 1, 10000, 1, "", "The layer's number: 1 is the bottom layer.")
	pick_number.only = "which=number"
	node("layer.Pick", "Pick Layer", "Layer", "Make another layer the current one, so the steps after this work on it: by its name, next to the current one, the top or bottom one, or by its number.",
		choice("which", "Layer", LAYER_PICKS[:], 0, "How to find the layer: by its name, the one above or below the current layer, the top or bottom layer, or by its number."),
		pick_name, pick_number)
	node("layer.Opacity", "Layer Opacity", "Layer", "Set how solid the current layer is drawn over the ones below it.", num("opacity", "Opacity", 0, 100, 100, "%", "100 covers what is below, 0 hides it."))
	node("layer.Blend", "Layer Blend Mode", "Layer", "Set how the current layer mixes with the layers below it. On a group, any mode combines its layers first.", choice("blend", "Blend mode", blends, 0, "Normal just covers what is below."))
	node("layer.Visible", "Show or Hide Layer", "Layer", "Show or hide the current layer.", flag("visible", "Visible", true, "Show the layer. A hidden layer can't be drawn on and isn't exported."))
	node("layer.Lock", "Lock Layer", "Layer", "Lock or unlock the current layer.", flag("locked", "Locked", true, "Protect the layer from the tools."))
	node("layer.Rename", "Rename Layer", "Layer", "Give the current layer a new name.", text_setting("name", "Name", "Layer", "The layer's name in the timeline."))
	node("layer.Add_Filter", "Add Layer Filter", "Layer", "Add a filter to the current layer. It changes how the layer looks without changing its pixels, and can be taken off again.",
		choice("filter", "Filter", filters, 0, "The filter."),
		num("amount", "Amount", -255, 255, 0, "", "The filter's setting: Brightness, Contrast and Saturation -100..100, Hue Shift -180..180 degrees, Sepia and Palette Filter 0..100 strength, Posterize 2..16 levels, Threshold 0..255. Invert and Grayscale have none."))
	node("layer.Clear_Filters", "Remove Layer Filters", "Layer", "Take every filter off the current layer.")
	node("layer.Apply_Filters", "Apply Layer Filters", "Layer", "Make the current layer's filters part of its pixels, in every frame, and take them off.")
	node("layer.Import", "Import Image as Layer", "Layer", "Add an image file as a new layer above the current one, in this frame. Anything outside the canvas is cropped.",
		text_setting("path", "File", "", "The image: a full path, or relative to the sprite's folder.", true),
		num("x", "Left", -100000, 100000, 0, " px", "Where the image's left edge goes."), num("y", "Top", -100000, 100000, 0, " px", "Where the image's top edge goes."))

	// frames
	node("frame.Go", "Go to Frame", "Frame", "Show a frame by its number, so the steps after this work on it.", num("frame", "Frame", 1, DOC_MAX_FRAMES, 1, "", "The frame's number: 1 is the first."))
	node("frame.Duration", "Frame Duration", "Frame", cmd_help(.Frame_Props),
		num("ms", "Duration", 10, 60000, 100, " ms", "How long the frame shows, in thousandths of a second."),
		flag("all", "All frames", false, "Give every frame this duration, not just the current one."))
	node("tag.Add", "Add Tag", "Frame", "Name a range of frames, such as walk or jump, with its playback direction.",
		text_setting("name", "Name", "Tag", "The tag's name."),
		num("from", "From", 1, DOC_MAX_FRAMES, 1, "", "The first frame of the tag: 1 is the first frame."),
		num("to", "To", 1, DOC_MAX_FRAMES, 1, "", "The last frame of the tag."),
		choice("direction", "Direction", tag_dirs, 0, "How the tag plays."),
		color("color", "Color", {90, 200, 120, 255}, "The tag's color in the timeline."))

	// file
	node("file.Export", "Export", "File", "Save a flattened copy for use elsewhere, without asking where: a PNG of this frame, a sprite sheet, an animated GIF or a PNG sequence.",
		choice("format", "Format", EXPORT_KEYS[:], 0, "png: this frame; sheet: all frames in one PNG; gif: an animation; sequence: one PNG per frame (file_000.png, ...)."),
		num("scale", "Scale", 1, 32, 1, "x", "How many pixels wide and tall each sprite pixel is in the file. Pixels stay sharp."),
		{key = "layout", name = "Layout", type = .Choice, choices = SHEET_LAYOUT_KEYS[:], help = "How a sprite sheet's frames are arranged: one row, one column, or a grid that is about square.", only = "format=sheet"},
		{key = "loop", name = "Loop", type = .Bool, def = {num = 1}, help = "The GIF keeps repeating; off: it plays once.", only = "format=gif"},
		text_setting("path", "File", "{dir}/{name}.{ext}", "Where to write it: a full path, or relative to the sprite's folder. {dir} is the sprite's folder, {name} its file name, {frame} the frame number and {ext} the format's extension.", true))
	node("file.Save", "Save", "File", "Save the sprite with all its layers and frames as a .pxl project, without asking where.",
		text_setting("path", "File", "", "Leave it empty to save to the sprite's own file. Or set where to save it: the sprite then belongs to that file. {dir} is the sprite's folder and {name} its file name.", true))
}

// The layer called `name` (any capitals), else the first whose name contains it, or -1. The top one first, as listed.
layer_by_name :: proc(d: ^Doc, name: string) -> int {
	#reverse for &l, i in d.layers do if strings.equal_fold(name_str(&l.name), name) do return i
	low := strings.to_lower(name, context.temp_allocator)
	#reverse for &l, i in d.layers do if strings.contains(strings.to_lower(name_str(&l.name), context.temp_allocator), low) do return i
	return -1
}

// Why the pixels of the current layer can't be changed, or "".
layer_problem :: proc(d: ^Doc) -> string {
	l := &d.layers[d.active_layer]
	if l.is_group do return "the current layer is a group: pick a layer in it"
	if l.locked do return "the current layer is locked"
	if !l.visible do return "the current layer is hidden"
	return ""
}

// Runs one node. `args` are its settings in the order of `def.settings`.
macro_exec :: proc(def: ^Macro_Def, args: []Macro_Value) -> (ok: bool, msg: string) {
	d := doc
	kind, _, name := strings.partition(def.id, ".")
	if kind == "cmd" {
		c, cok := reflect.enum_from_name(Cmd, name)
		if !cok || !cmd_is_node[c] do return false, "unknown command"
		return macro_exec_cmd(d, c)
	}
	switch def.id {
	case "sel.Rect", "sel.Ellipse":
		x, y, w, h := args[0].num, args[1].num, args[2].num, args[3].num
		if macro_int(args, 4) == 1 {
			x, w = x * f64(d.w) / 100, w * f64(d.w) / 100
			y, h = y * f64(d.h) / 100, h * f64(d.h) / 100
		}
		x0, y0 := int(math.round(x)), int(math.round(y))
		x1, y1 := x0 + max(int(math.round(w)), 1) - 1, y0 + max(int(math.round(h)), 1) - 1
		shape := def.id == "sel.Ellipse" ? mask_ellipse(d.w, d.h, x0, y0, x1, y1) : mask_rect(d.w, d.h, x0, y0, x1, y1)
		if x1 < 0 || y1 < 0 || x0 >= d.w || y0 >= d.h do for &v in shape do v = 0 // mask_rect clamps a box off the canvas onto it
		return sel_apply(d, shape, macro_int(args, 5))
	case "sel.Polygon":
		pts := make([dynamic]IVec, context.temp_allocator)
		corners, _ := strings.replace_all(args[0].text, ";", " ", context.temp_allocator)
		for f in strings.fields(corners, context.temp_allocator) {
			xs, _, ys := strings.partition(f, ",")
			x, xok := strconv.parse_f64(xs)
			y, yok := strconv.parse_f64(ys)
			if !xok || !yok do return false, fmt.tprintf("%q is not a corner: write them as x,y x,y ...", f)
			append(&pts, IVec{int(math.round(x)), int(math.round(y))})
		}
		if len(pts) < 3 do return false, "a polygon needs at least three corners"
		return sel_apply(d, mask_polygon(d.w, d.h, pts[:]), macro_int(args, 1))
	case "sel.Wand":
		x, y := macro_int(args, 0), macro_int(args, 1)
		if x < 0 || y < 0 || x >= d.w || y >= d.h do return false, fmt.tprintf("%d,%d is outside the %dx%d sprite", x, y, d.w, d.h)
		pix := cel_read(d, d.active_layer, d.active_frame)
		return sel_apply(d, region_select(pix, d.w, d.h, x, y, macro_int(args, 2), macro_bool(args, 3), nil), macro_int(args, 4))
	case "sel.Color":
		pix := cel_read(d, d.active_layer, d.active_frame)
		m := make([]u8, d.w * d.h)
		tol := macro_int(args, 1)
		for p, i in pix do if color_match(p, args[0].col, tol) do m[i] = 1
		return sel_apply(d, m, macro_int(args, 2))
	case "sel.Grow", "sel.Shrink":
		if d.sel == nil do return false, "there is no selection"
		m := sel_grow(d.sel, d.w, d.h, macro_int(args, 0), def.id == "sel.Grow")
		if !slice.any_of(m, 1) {
			delete(m)
			return false, "it shrinks the selection away (no selection would mean everything)"
		}
		history_push(d)
		doc_sel_set(d, m)
	case "edit.Fill":
		if p := layer_problem(d); p != "" do return false, p
		edit_fill(args[0].col)
	case "edit.Outline":
		if p := layer_problem(d); p != "" do return false, p
		edit_outline(args[0].col, macro_bool(args, 1))
	case "edit.Replace_Color":
		if p := layer_problem(d); p != "" do return false, p
		edit_replace_color(args[0].col, args[1].col, macro_int(args, 2))
	case "edit.Move":
		if p := layer_problem(d); p != "" do return false, p
		edit_nudge(macro_int(args, 0), macro_int(args, 1))
	case "edit.Offset":
		if p := layer_problem(d); p != "" do return false, p
		edit_offset_wrap(macro_int(args, 0), macro_int(args, 1))
	case "color.Foreground":
		set_fg(args[0].col)
	case "color.Background":
		bg = args[0].col
	case "brush.Size":
		opts.brush_size = clamp(macro_int(args, 0), 1, 64)
		opts.brush_round = macro_bool(args, 1)
	case "tool.Pattern":
		opts.pattern = Pattern(clamp(macro_int(args, 0), 0, len(Pattern) - 1))
	case "tool.Ink":
		opts.ink = Ink(clamp(macro_int(args, 0), 0, len(Ink) - 1))
	case "fx.Hue_Saturation":
		pix, src, fmsg := fx_begin(d)
		if pix == nil do return false, fmsg
		edit_adjust(src, pix, macro_int(args, 0), macro_int(args, 1), macro_int(args, 2))
		doc_touch(d)
	case "fx.Brightness_Contrast":
		return fx_filters(d, {{kind = .Brightness, enabled = true, amount = macro_int(args, 0)}, {kind = .Contrast, enabled = true, amount = macro_int(args, 1)}})
	case "fx.Posterize":
		return fx_filters(d, {{kind = .Posterize, enabled = true, amount = macro_int(args, 0)}})
	case "fx.Threshold":
		return fx_filters(d, {{kind = .Threshold, enabled = true, amount = macro_int(args, 0)}})
	case "fx.Sepia":
		return fx_filters(d, {{kind = .Sepia, enabled = true, amount = macro_int(args, 0)}})
	case "palette.Map":
		if len(d.palette) == 0 do return false, "the palette is empty"
		pix, src, fmsg := fx_begin(d)
		if pix == nil do return false, fmsg
		out := make([]Color, len(src), context.temp_allocator)
		quantize(src, out, d.w, d.h, d.palette[:], Dither(clamp(macro_int(args, 0), 0, len(Dither) - 1)))
		for i in 0 ..< len(pix) do if in_sel(i) && src[i].a != 0 do pix[i] = Color{out[i].r, out[i].g, out[i].b, src[i].a}
		doc_touch(d)
	case "palette.Preset":
		palette_set_preset(d, Palette_Preset(clamp(macro_int(args, 0), 0, len(Palette_Preset) - 1)))
		doc_touch(d)
	case "palette.Set":
		cols := css_color_list(args[0].text)
		if len(cols) == 0 do return false, "no colors were found in the text"
		if len(cols) > 256 do return false, "a palette holds 256 colors at most"
		clear(&d.palette)
		append(&d.palette, ..cols)
		d.pal_sel = 0
		doc_touch(d)
	case "palette.Add":
		for c in d.palette do if c == args[0].col do return true, ""
		if len(d.palette) >= 256 do return false, "the palette is full (256 colors)"
		append(&d.palette, args[0].col)
		doc_touch(d)
	case "palette.Load":
		path, pok, pmsg := macro_export_path(d, args[0].text, "gpl")
		if !pok do return false, pmsg
		if !palette_load_gpl(d, path) do return false, fmt.tprintf("could not read a palette from %s", path)
		doc_touch(d)
	case "palette.Save":
		path, pok, pmsg := macro_export_path(d, args[0].text, "gpl")
		if !pok do return false, pmsg
		if !palette_save_gpl(d, path) do return false, fmt.tprintf("could not write %s", path)
		return true, fmt.tprintf("Saved the palette to %s", path_basename(path))
	case "image.Size", "image.Scale":
		w, h: int
		if def.id == "image.Scale" {
			p := macro_int(args, 0)
			w, h = max(d.w * p / 100, 1), max(d.h * p / 100, 1)
		} else {
			w, h = macro_int(args, 0), macro_int(args, 1)
			if w <= 0 && h <= 0 do return false, "give it a width or a height"
			if w <= 0 do w = max(int(f64(d.w) * f64(h) / f64(d.h) + 0.5), 1)
			if h <= 0 do h = max(int(f64(d.h) * f64(w) / f64(d.w) + 0.5), 1)
		}
		if w > DOC_MAX_SIDE || h > DOC_MAX_SIDE do return false, fmt.tprintf("the sprite would be larger than %d pixels", DOC_MAX_SIDE)
		if w != d.w || h != d.h do doc_scale(d, w, h)
	case "image.Canvas_Size":
		w, h := macro_int(args, 0), macro_int(args, 1)
		if w <= 0 do w = d.w
		if h <= 0 do h = d.h
		a := clamp(macro_int(args, 2), 0, 8)
		if w != d.w || h != d.h do doc_resize(d, w, h, (w - d.w) * (a % 3) / 2, (h - d.h) * (a / 3) / 2)
	case "image.Pixelate":
		return pixelate_in_place(d, macro_int(args, 0), macro_int(args, 1), Pix_Palette(clamp(macro_int(args, 2), 0, len(Pix_Palette) - 1)), macro_int(args, 3), Dither(clamp(macro_int(args, 4), 0, len(Dither) - 1)))
	case "layer.Pick":
		i := d.active_layer
		switch LAYER_PICKS[clamp(macro_int(args, 0), 0, len(LAYER_PICKS) - 1)] {
		case "name":
			want := strings.trim_space(args[1].text)
			if want == "" do return false, "give the name of the layer to pick"
			i = layer_by_name(d, want)
			if i < 0 do return false, fmt.tprintf("there is no layer called %s", want)
		case "above":
			i += 1
		case "below":
			i -= 1
		case "top":
			i = len(d.layers) - 1
		case "bottom":
			i = 0
		case "number":
			i = macro_int(args, 2) - 1
		}
		if i < 0 || i >= len(d.layers) do return false, "there is no such layer"
		d.active_layer = i
	case "layer.Opacity", "layer.Blend", "layer.Visible", "layer.Lock", "layer.Rename":
		history_push(d)
		l := &d.layers[d.active_layer]
		switch def.id {
		case "layer.Opacity":
			l.opacity = opacity_from_percent(clamp(macro_int(args, 0), 0, 100))
		case "layer.Blend":
			l.blend = Blend(clamp(macro_int(args, 0), 0, len(Blend) - 1))
			l.pass_through = false // a group with a blend mode combines its layers first
		case "layer.Visible":
			l.visible = macro_bool(args, 0)
		case "layer.Lock":
			l.locked = macro_bool(args, 0)
		case "layer.Rename":
			n := strings.trim_space(args[0].text)
			if n == "" do return false, "give the layer a name"
			name_set(&l.name, n)
		}
		doc_touch(d)
	case "layer.Add_Filter":
		k := Filter_Kind(clamp(macro_int(args, 0), 0, len(Filter_Kind) - 1))
		info := FILTER_INFO[k]
		f := filter_make(k)
		if info.has_param {
			a := macro_int(args, 1)
			if a < info.lo || a > info.hi do return false, fmt.tprintf("%s takes an amount of %d..%d", info.name, info.lo, info.hi)
			f.amount = a
		}
		history_push(d)
		append(&d.layers[d.active_layer].filters, f)
		doc_touch(d)
	case "layer.Clear_Filters":
		if len(d.layers[d.active_layer].filters) > 0 {
			history_push(d)
			clear(&d.layers[d.active_layer].filters)
			doc_touch(d)
		}
	case "layer.Apply_Filters":
		l := &d.layers[d.active_layer]
		if l.is_group do return false, "the current layer is a group: its filters apply to its layers combined"
		if len(l.filters) > 0 {
			history_push(d)
			for f in 0 ..< len(d.frames) {
				baked := layer_pixels(d, l, f)
				copy(cel_write(d, d.active_layer, f), baked)
			}
			clear(&l.filters)
			doc_touch(d)
		}
	case "layer.Import":
		path, pok, pmsg := macro_input_path(d, args[0].text)
		if !pok do return false, pmsg
		pix, w, h, lok := load_image_pixels(path)
		if !lok do return false, fmt.tprintf("could not read an image from %s", path)
		defer delete(pix)
		ox, oy := macro_int(args, 1), macro_int(args, 2)
		history_push(d)
		l := layer_make(path_stem(path), len(d.frames), d.w * d.h)
		for y in max(-oy, 0) ..< min(h, d.h - oy) {
			for x in max(-ox, 0) ..< min(w, d.w - ox) {
				l.cels[d.active_frame].pix[(y + oy) * d.w + x + ox] = pix[y * w + x]
			}
		}
		d.active_layer = layer_insert_above(d, l, d.active_layer)
		doc_touch(d)
	case "frame.Go":
		f := macro_int(args, 0) - 1
		if f < 0 || f >= len(d.frames) do return false, fmt.tprintf("there is no frame %d: the sprite has %d", f + 1, len(d.frames))
		set_frame(f)
	case "frame.Duration":
		history_push(d)
		ms := clamp(macro_int(args, 0), 10, 60000)
		if macro_bool(args, 1) {
			for &f in d.frames do f.duration = ms
		} else {
			d.frames[d.active_frame].duration = ms
		}
		d.modified = true
	case "tag.Add":
		from, to := macro_int(args, 1) - 1, macro_int(args, 2) - 1
		if from < 0 || to < from || to >= len(d.frames) do return false, fmt.tprintf("the frames must be 1..%d, from no later than to", len(d.frames))
		n := strings.trim_space(args[0].text)
		if n == "" do return false, "give the tag a name"
		history_push(d)
		t := Tag{from = from, to = to, dir = Tag_Dir(clamp(macro_int(args, 3), 0, len(Tag_Dir) - 1)), color = args[4].col}
		name_set(&t.name, n)
		append(&d.tags, t)
		d.modified = true
	case "file.Save":
		path := d.path
		if t := strings.trim_space(args[0].text); t != "" {
			p, pok, pmsg := macro_export_path(d, t, "pxl")
			if !pok do return false, pmsg
			path = p
		} else if path == "" {
			return false, "the sprite has never been saved: choose a file in the Save node"
		}
		return doc_save_to(d, path)
	case "file.Export":
		f := Export_Format(clamp(macro_int(args, 0), 0, len(Export_Format) - 1))
		ext := f == .GIF ? "gif" : "png"
		path, pok, pmsg := macro_export_path(d, args[4].text, ext)
		if !pok do return false, pmsg
		saved_layout, saved_loop := export_layout, export_gif_loop
		defer export_layout, export_gif_loop = saved_layout, saved_loop
		export_layout = Sheet_Layout(clamp(macro_int(args, 2), 0, len(Sheet_Layout) - 1))
		export_gif_loop = macro_bool(args, 3)
		return export_write(d, f, path, macro_int(args, 1))
	case:
		return false, "unknown node"
	}
	return true, ""
}

@(private = "file")
macro_exec_cmd :: proc(d: ^Doc, c: Cmd) -> (ok: bool, msg: string) {
	l := &d.layers[d.active_layer]
	#partial switch c {
	case .Cut, .Delete, .Fill_Fg, .Fill_Bg, .Flip_H, .Flip_V, .Invert_Colors, .Grayscale:
		if p := layer_problem(d); p != "" do return false, p
	case .Paste:
		if clip.pix == nil do return false, "the clipboard is empty"
		if p := layer_problem(d); p != "" do return false, p
	case .Crop_Sel:
		if d.sel == nil do return false, "there is no selection"
	case .Layer_Del:
		s := layer_span_start(d.layers[:], d.active_layer)
		if d.active_layer - s + 1 >= len(d.layers) do return false, "it is the only layer"
	case .Layer_Merge:
		if !l.is_group && layer_merge_target(d) < 0 do return false, "there is no layer below in its group to merge into"
	case .Layer_Ungroup:
		if !l.is_group do return false, "the current layer is not a group"
	case .Frame_Del:
		if len(d.frames) < 2 do return false, "it is the only frame"
	}
	run_cmd(c)
	return true, ""
}

// Combines `shape` (heap memory, taken over) with the selection by `mode` (Sel_Mode order). Fails when nothing would
// be selected, unless subtracting: an empty selection is no selection, which lets the tools work everywhere.
sel_apply :: proc(d: ^Doc, shape: []u8, mode: int) -> (ok: bool, msg: string) {
	defer delete(shape)
	m := Sel_Mode(clamp(mode, 0, len(Sel_Mode) - 1))
	out := sel_combine(d.sel, shape, m)
	if m != .Subtract && !slice.any_of(out, 1) { // (masks hold 0 or 1)
		delete(out)
		return false, "it selects no pixels"
	}
	history_push(d)
	doc_sel_set(d, out)
	return true, ""
}

// The selection moved outward (grow) or inward by `r` pixels, round (heap memory). Outside the canvas counts as
// selected when shrinking, so a selection that reaches the edge stays there.
sel_grow :: proc(sel: []u8, w, h, r: int, grow: bool) -> []u8 {
	out := make([]u8, w * h)
	r2 := r * r + r // a little rounder than a pure circle, so radius 1 reaches the diagonals
	for y in 0 ..< h {
		for x in 0 ..< w {
			on := sel[y * w + x] != 0
			if on == grow {
				out[y * w + x] = on ? 1 : 0
				continue
			}
			// grow: an unselected pixel joins if a selected one is near; shrink: a selected one leaves if an unselected one is
			hit := false
			search: for dy in -r ..= r {
				for dx in -r ..= r {
					if dx * dx + dy * dy > r2 do continue
					nx, ny := x + dx, y + dy
					if nx < 0 || ny < 0 || nx >= w || ny >= h do continue
					if (sel[ny * w + nx] != 0) == grow {
						hit = true
						break search
					}
				}
			}
			out[y * w + x] = (grow ? hit : !hit) ? 1 : 0
		}
	}
	return out
}

// Starts a color change of the current layer in this frame: its pixels to write and a copy of them as they were.
@(private = "file")
fx_begin :: proc(d: ^Doc) -> (pix, src: []Color, msg: string) {
	if p := layer_problem(d); p != "" do return nil, nil, p
	history_push(d)
	pix = cel_write(d, d.active_layer, d.active_frame)
	src = slice.clone(pix, context.temp_allocator)
	return pix, src, ""
}

// Layer filters applied for good to the current layer in this frame, inside the selection.
@(private = "file")
fx_filters :: proc(d: ^Doc, filters: []Layer_Filter) -> (ok: bool, msg: string) {
	pix, src, fmsg := fx_begin(d)
	if pix == nil do return false, fmsg
	out := slice.clone(src, context.temp_allocator)
	for f in filters do filter_apply(out, f, d.palette[:])
	for i in 0 ..< len(pix) do if in_sel(i) do pix[i] = out[i]
	doc_touch(d)
	return true, ""
}

// Convert to Pixel Art on the sprite itself: every layer and frame shrunk to w x h by averaging and mapped to the
// palette, which then becomes the sprite's (unless it is the sprite's own).
pixelate_in_place :: proc(d: ^Doc, want_w, want_h: int, pal_kind: Pix_Palette, colors: int, dither: Dither) -> (ok: bool, msg: string) {
	w, h := want_w, want_h
	if w <= 0 && h <= 0 do return false, "give it a width or a height"
	if w <= 0 do w = max(int(f64(d.w) * f64(h) / f64(d.h) + 0.5), 1)
	if h <= 0 do h = max(int(f64(d.h) * f64(w) / f64(d.w) + 0.5), 1)
	if w > PIXELATE_MAX || h > PIXELATE_MAX do return false, fmt.tprintf("the size can be %d pixels at most", PIXELATE_MAX)
	pal := make([dynamic]Color, context.temp_allocator)
	switch pal_kind {
	case .Auto:
		comp := make([]Color, d.w * d.h, context.temp_allocator)
		composite(d, d.active_frame, comp)
		small := make([]Color, w * h, context.temp_allocator)
		pixelate_scale(comp, d.w, d.h, small, w, h)
		median_cut(small, clamp(colors, 2, 64), &pal)
	case .Current:
		for c in d.palette do if c.a != 0 do append(&pal, Color{c.r, c.g, c.b, 255})
		if len(pal) == 0 do return false, "the palette is empty"
	case .DB32, .Pico8, .Sweetie16, .Endesga32, .Gameboy, .Grayscale16, .Rainbow:
		append(&pal, ..palette_preset(Palette_Preset(int(pal_kind) - int(Pix_Palette.DB32))))
	}
	history_push(d)
	tmp := make([]Color, w * h, context.temp_allocator)
	for &l in d.layers {
		for f in 0 ..< len(l.cels) {
			old := l.cels[f]
			n := cel_new(w * h)
			if !l.is_group {
				pixelate_scale(old.pix, d.w, d.h, tmp, w, h)
				quantize(tmp, n.pix, w, h, pal[:], dither)
			}
			cel_release(old)
			l.cels[f] = n
		}
	}
	doc_sel_clear(d)
	d.w, d.h = w, h
	if pal_kind != .Current && len(pal) > 0 {
		clear(&d.palette)
		append(&d.palette, ..pal[:])
		d.pal_sel = 0
	}
	doc_clamp(d)
	doc_touch(d)
	d.view_init = false
	return true, ""
}

// Saves the sprite as a .pxl project, without asking anything.
doc_save_to :: proc(d: ^Doc, path: string) -> (ok: bool, msg: string) {
	p := path
	if lower_ext(p) != ".pxl" do p = fmt.tprintf("%s.pxl", p)
	curve_commit()
	data := project_encode(d) // temp memory
	if !write_file(p, data) do return false, fmt.tprintf("could not write %s", p)
	if p != d.path {
		if d.path != "" do delete(d.path)
		d.path = strings.clone(p)
		name_set(&d.title, path_stem(p))
	}
	d.modified = false
	recent_add(p)
	return true, fmt.tprintf("Saved %s (%d KB)", p, (len(data) + 1023) / 1024)
}

@(private = "file")
path_is_abs :: proc(p: string) -> bool {
	return strings.has_prefix(p, "/") || strings.has_prefix(p, "\\") || (len(p) > 2 && p[1] == ':')
}

// A file to read: a full path, or one relative to the sprite's folder.
macro_input_path :: proc(d: ^Doc, text: string) -> (path: string, ok: bool, msg: string) {
	p := strings.trim_space(text)
	if p == "" do return "", false, "give the file"
	if !path_is_abs(p) {
		if d.path == "" do return "", false, "the sprite has never been saved, so the file needs a full path"
		p = fmt.tprintf("%s/%s", path_dir(d.path), p)
	}
	return p, true, ""
}

// A path from its template: {dir} the sprite's folder, {name} its file name, {frame} the frame number, {ext} the
// format's extension. The file gets the extension `ext`, whatever was typed.
macro_export_path :: proc(d: ^Doc, tmpl, ext: string) -> (path: string, ok: bool, msg: string) {
	dir := d.path != "" ? path_dir(d.path) : ""
	name := d.path != "" ? path_stem(d.path) : name_str(&d.title)
	if strings.contains(tmpl, "{dir}") && dir == "" {
		return "", false, "the sprite has never been saved, so {dir} is not a folder yet"
	}
	p := tmpl
	p, _ = strings.replace_all(p, "{dir}", dir, context.temp_allocator)
	p, _ = strings.replace_all(p, "{name}", name, context.temp_allocator)
	p, _ = strings.replace_all(p, "{frame}", fmt.tprintf("%03d", d.active_frame + 1), context.temp_allocator)
	p, _ = strings.replace_all(p, "{ext}", ext, context.temp_allocator)
	p = strings.trim_space(p)
	if p == "" || strings.has_suffix(p, "/") || strings.has_suffix(p, "\\") do return "", false, "the file name is empty"
	if !path_is_abs(p) {
		if dir == "" do return "", false, "the sprite has never been saved, so the file needs a full path"
		p = fmt.tprintf("%s/%s", dir, p)
	}
	if folder := path_dir(p); folder != "" && !os.is_dir(folder) do return "", false, fmt.tprintf("there is no folder %s", folder)
	if path_ext(p) == "" {
		p = fmt.tprintf("%s.%s", p, ext)
	} else if lower_ext(p) != fmt.tprintf(".%s", ext) {
		p = fmt.tprintf("%s.%s", strings.trim_suffix(p, path_ext(p)), ext)
	}
	return p, true, ""
}

// ---------------------------------------------------------------------------
// Running
// ---------------------------------------------------------------------------

@(private = "file")
macro_doc: ^Doc

// What a failed macro puts back besides the undo snapshot: the palette, the current layer and frame, and the
// unsaved-changes mark.
@(private = "file")
macro_saved: struct {
	palette:                    [dynamic]Color,
	active_layer, active_frame: int,
	modified:                   bool,
}

macro_begin :: proc() -> (ok: bool, msg: string) {
	if doc == nil do return false, "there is no sprite open"
	if dialog.kind != .None do return false, mcp_window_open(dialog.kind)
	if drag.active do return false, "the mouse is still drawing on the sprite"
	curve_commit()
	stop_playback()
	d := doc
	clear(&macro_saved.palette)
	append(&macro_saved.palette, ..d.palette[:])
	macro_saved.active_layer, macro_saved.active_frame, macro_saved.modified = d.active_layer, d.active_frame, d.modified
	history_push(d)
	d.history_hold += 1
	macro_doc = d
	return true, ""
}

macro_end :: proc(keep: bool) {
	d := macro_doc
	macro_doc = nil
	if d == nil do return
	d.history_hold -= 1
	if !keep {
		history_revert(d)
		clear(&d.palette)
		append(&d.palette, ..macro_saved.palette[:])
		d.active_layer, d.active_frame = macro_saved.active_layer, macro_saved.active_frame
		d.modified = macro_saved.modified
		doc_clamp(d)
	}
	d.comp_dirty = true
	d.sel_dirty = true
}
