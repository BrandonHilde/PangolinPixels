package pangolin

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strings"

// The MCP server's Pixels side (see shared_mcp.odin): the document tools, and drawing that the macro nodes don't
// cover: setting single pixels, lines, rectangles, ellipses, curves, the paint bucket and the spray, all through the
// app's own stroke engine, so they respect the selection, the fill pattern and the ink just as the tools do.

mcp_app_instructions :: proc() -> string {
	return `Pangolin Pixels is a pixel-art and sprite editor: layers (and layer groups), frames for animation with tags, a per-sprite palette, selections, non-destructive layer filters. Its own format is .pxl; it opens PNG, JPEG, WebP, BMP, TGA, QOI and GIF (the first frame) as new sprites, and exports PNG (one frame), GIF (the animation), sprite sheets and PNG sequences.
- Draw with set_pixels (exact pixels, also as a grid of characters with a legend), draw_line, draw_rect, draw_ellipse, draw_curve, bucket_fill and spray. They draw hard-edged pixels at size 1 unless you pass size; colors default to the foreground color. Each call is one undo step.
- Drawing goes on the active layer in the active frame; pass layer / frame (indexes from document_info, 0 = bottom layer / first frame) to draw elsewhere: that layer and frame then become the active ones. A hidden or locked layer, or a group, can't be drawn on.
- Layers are listed bottom first: index 0 is the bottom layer. A new sprite has one empty, transparent layer unless a background is given.
- When there is a selection, drawing and the Edit operations stay inside it; Deselect (cmd.Deselect) to work everywhere again.
- The palette (document_info's palette) is the sprite's own: keep to it for a consistent look; palette.Map snaps a layer to it, image.Pixelate turns a picture into pixel art.
- Small sprites come back from get_image scaled up so each pixel shows; read_pixels gives exact colors.`
}

// --mcp without --show: the app with no window, answering requests until stdin closes. The user's settings and macros
// are read; nothing of theirs is written.
mcp_headless :: proc(open: []string) -> int {
	tool_groups_default()
	prefs_load()
	brush_preset_guess(&brush_preset, brush_get())
	macros_refresh()
	d := doc_new(64, 64, "Sprite-1")
	d.modified = false
	add_doc(d)
	set_fg(Color{0, 0, 0, 255})
	for p in open {
		if ok, msg := mcp_app_open(p); !ok do fmt.eprintln(msg)
	}
	mcp_start()
	mcp_serve()
	return 0
}

// ---------------------------------------------------------------------------
// Document
// ---------------------------------------------------------------------------

mcp_app_doc_info :: proc(sb: ^strings.Builder) {
	d := doc
	strings.write_string(sb, `{"name":`)
	json_str(sb, name_str(&d.title))
	strings.write_string(sb, `,"path":`)
	json_str(sb, d.path)
	fmt.sbprintf(sb, `,"modified":%v,"width":%d,"height":%d,"active_layer":%d,"layers":[`, d.modified, d.w, d.h, d.active_layer)
	for &l, i in d.layers {
		if i > 0 do strings.write_byte(sb, ',')
		fmt.sbprintf(sb, `{{"index":%d,"name":`, i)
		json_str(sb, name_str(&l.name))
		fmt.sbprintf(sb, `,"kind":"%s","visible":%v,"locked":%v,"opacity":%d,"blend":"%s"`, l.is_group ? "group" : "pixels", l.visible, l.locked, opacity_percent(l.opacity), l.is_group && l.pass_through ? "Pass Through" : BLEND_NAMES[l.blend])
		if p := layer_parent_index(d.layers[:], i); p >= 0 do fmt.sbprintf(sb, `,"in_group":%d`, p)
		if len(l.filters) > 0 {
			strings.write_string(sb, `,"filters":[`)
			for f, k in l.filters {
				if k > 0 do strings.write_byte(sb, ',')
				info := FILTER_INFO[f.kind]
				fmt.sbprintf(sb, `{{"filter":"%s","on":%v`, info.name, f.enabled)
				if info.has_param do fmt.sbprintf(sb, `,"amount":%d`, f.amount)
				strings.write_byte(sb, '}')
			}
			strings.write_byte(sb, ']')
		}
		strings.write_byte(sb, '}')
	}
	fmt.sbprintf(sb, `],"frames":%d,"active_frame":%d`, len(d.frames), d.active_frame)
	if len(d.frames) <= 256 {
		strings.write_string(sb, `,"frame_ms":[`)
		for f, i in d.frames {
			if i > 0 do strings.write_byte(sb, ',')
			fmt.sbprintf(sb, "%d", f.duration)
		}
		strings.write_byte(sb, ']')
	}
	if len(d.tags) > 0 {
		strings.write_string(sb, `,"tags":[`)
		for &t, i in d.tags {
			if i > 0 do strings.write_byte(sb, ',')
			strings.write_string(sb, `{"name":`)
			json_str(sb, name_str(&t.name))
			fmt.sbprintf(sb, `,"from":%d,"to":%d,"direction":"%s"}}`, t.from, t.to, TAG_DIR_NAMES[t.dir])
		}
		strings.write_byte(sb, ']')
	}
	strings.write_string(sb, `,"selection":`)
	if x0, y0, x1, y1, ok := sel_bounds(d.sel, d.w, d.h); ok {
		fmt.sbprintf(sb, `{{"x":%d,"y":%d,"width":%d,"height":%d}}`, x0, y0, x1 - x0 + 1, y1 - y0 + 1)
	} else {
		strings.write_string(sb, "null")
	}
	strings.write_string(sb, `,"foreground":`)
	json_color(sb, fg)
	strings.write_string(sb, `,"background":`)
	json_color(sb, bg)
	strings.write_string(sb, `,"palette":[`)
	for c, i in d.palette {
		if i > 0 do strings.write_byte(sb, ',')
		json_color(sb, c)
	}
	fmt.sbprintf(sb, `],"undo_steps":%d,"redo_steps":%d}}`, len(d.undo), len(d.redo))
}

mcp_app_pixels :: proc(layer: int) -> (pix: []Color, w, h: int, msg: string) {
	d := doc
	if layer >= len(d.layers) do return nil, 0, 0, fmt.tprintf("there are %d layers (0..%d)", len(d.layers), len(d.layers) - 1)
	w, h = d.w, d.h
	if layer < 0 {
		pix = make([]Color, w * h)
		composite(d, d.active_frame, pix)
	} else if d.layers[layer].is_group {
		pix = slice.clone(group_pixels(d, layer, d.active_frame))
	} else {
		pix = slice.clone(layer_pixels(d, &d.layers[layer], d.active_frame))
	}
	return
}

mcp_app_new :: proc(w, h: int, bg: Color, args: json.Object) -> (ok: bool, msg: string) {
	if w > DOC_MAX_SIDE || h > DOC_MAX_SIDE do return false, fmt.tprintf("a sprite can be %d x %d at most", DOC_MAX_SIDE, DOC_MAX_SIDE)
	d := doc_new(w, h, fmt.tprintf("Sprite-%d", len(docs) + 1))
	if bg.a != 0 do for &p in d.layers[0].cels[0].pix do p = bg
	d.modified = false
	add_doc(d)
	return true, ""
}

mcp_app_open :: proc(path: string) -> (ok: bool, msg: string) {
	if !os.exists(path) do return false, fmt.tprintf("there is no file %s", path)
	for d, i in docs {
		if d.path == path {
			switch_doc(i)
			return true, ""
		}
	}
	switch lower_ext(path) {
	case ".pxl":
		data, rok := read_file(path)
		if !rok do return false, fmt.tprintf("could not read %s", path)
		defer delete(data)
		d, dok := project_decode(data)
		if !dok do return false, fmt.tprintf("%s is not a Pangolin Pixels project", path)
		d.path = strings.clone(path)
		name_set(&d.title, path_stem(path))
		add_doc(d)
	case ".gpl":
		// a palette goes to the open sprite, as in the app
		if !palette_load_gpl(doc, path) do return false, fmt.tprintf("could not read a palette from %s", path)
		doc.comp_dirty = true
		return true, ""
	case:
		d, dok := doc_from_image(path)
		if !dok do return false, fmt.tprintf("could not open %s: it can't be read, or is larger than %d x %d", path, DOC_MAX_SIDE, DOC_MAX_SIDE)
		add_doc(d)
	}
	recent_add(path)
	return true, ""
}

mcp_app_save :: proc(path: string) -> (ok: bool, msg: string) {
	d := doc
	p := path
	if p == "" {
		if d.path == "" do return false, "the sprite has no file yet: give a path"
		p = d.path
	}
	return doc_save_to(d, p)
}

mcp_app_export :: proc(path: string, scale_pct: int) -> (ok: bool, msg: string) {
	f: Export_Format
	switch lower_ext(path) {
	case ".png":
		f = .PNG
	case ".gif":
		f = .GIF
	case:
		return false, "the extension must be .png (the current frame) or .gif (the animation). For a sprite sheet or a PNG sequence, run the file.Export operation"
	}
	if scale_pct < 100 || scale_pct > 3200 || scale_pct % 100 != 0 do return false, "scale must be 100, 200, ... 3200: pixel art is exported at whole multiples, so pixels stay sharp"
	curve_commit()
	return export_write(doc, f, path, scale_pct / 100)
}

mcp_app_docs :: proc() -> (names: []string, active: int) {
	out := make([]string, len(docs), context.temp_allocator)
	for d, i in docs {
		out[i] = fmt.tprintf("%s (%dx%d, %d layer%s, %d frame%s)%s", doc_display_name(d), d.w, d.h, len(d.layers), len(d.layers) == 1 ? "" : "s", len(d.frames), len(d.frames) == 1 ? "" : "s", d.path != "" ? fmt.tprintf(" %s", d.path) : "")
		if d == doc do active = i
	}
	return out, active
}

mcp_app_switch :: proc(i: int) -> bool {
	if i < 0 || i >= len(docs) do return false
	switch_doc(i)
	return true
}

mcp_app_close :: proc(discard: bool) -> (ok: bool, msg: string) {
	if doc.modified && !discard do return false, "the sprite has unsaved changes: save it, or pass discard: true"
	close_doc(doc)
	return true, ""
}

mcp_app_undo :: proc(redo: bool) -> bool {
	d := doc
	curve_commit()
	stop_playback()
	if !(redo ? history_redo(d) : history_undo(d)) do return false
	d.comp_dirty, d.sel_dirty = true, true
	return true
}

// ---------------------------------------------------------------------------
// Drawing
// ---------------------------------------------------------------------------

@(private = "file")
jnum :: proc(v: json.Value) -> (f64, bool) {
	#partial switch x in v {
	case json.Integer:
		return f64(x), true
	case json.Float:
		return x, true
	}
	return 0, false
}

// A pixel from a point that may have fractions: the pixel it lies in.
@(private = "file")
px_of :: proc(p: Vec2) -> IVec {
	return {int(math.floor(p.x)), int(math.floor(p.y))}
}

// One of `names` (any capitals, - and space as _), as its index.
@(private = "file")
pick_name :: proc(s: string, names: []string) -> (int, bool) {
	t, _ := strings.replace_all(strings.to_lower(strings.trim_space(s), context.temp_allocator), "-", "_", context.temp_allocator)
	t, _ = strings.replace_all(t, " ", "_", context.temp_allocator)
	for n, i in names do if n == t do return i, true
	return 0, false
}

// Names an agent gives, in the order of their enums
@(private = "file")
PATTERN_KEYS := [len(Pattern)]string{"solid", "checker", "checker_inverse", "dither", "dots", "lines_h", "lines_v", "diagonal"}

@(private = "file")
MCP_INK_KEYS := [len(Ink)]string{"normal", "replace", "lock_alpha"}

@(private = "file")
AXES := [4]string{"none", "x", "y", "both"}

// The drawing options from the arguments, starting from plain ones (size 1, square, solid, normal ink, no mirror or
// wrap): the app's own tool settings don't change what an agent's call draws. "" or why an argument is wrong.
@(private = "file")
draw_options :: proc(args: json.Object) -> string {
	opts.brush_size, opts.brush_round, opts.pixel_perf, opts.fill_shape = 1, false, false, false
	opts.pattern, opts.ink, opts.sym_x, opts.sym_y, opts.tile = .Solid, .Normal, false, false, .Off
	if v, has := args["size"]; has {
		n, ok := jnum(v)
		if !ok || n < 1 || n > 64 do return "size must be 1..64"
		opts.brush_size = int(n)
	}
	opts.brush_round = mcp_arg_bool(args, "round", false)
	opts.pixel_perf = mcp_arg_bool(args, "pixel_perfect", false)
	if s, has := mcp_arg_str(args, "pattern"); has {
		i, ok := pick_name(s, PATTERN_KEYS[:])
		if !ok do return "pattern must be solid, checker, checker_inverse, dither, dots, lines_h, lines_v or diagonal"
		opts.pattern = Pattern(i)
	}
	if s, has := mcp_arg_str(args, "ink"); has {
		i, ok := pick_name(s, MCP_INK_KEYS[:])
		if !ok do return "ink must be normal, replace or lock_alpha"
		opts.ink = Ink(i)
	}
	if s, has := mcp_arg_str(args, "mirror"); has {
		i, ok := pick_name(s, AXES[:])
		if !ok do return "mirror must be none, x, y or both"
		opts.sym_x, opts.sym_y = i == 1 || i == 3, i == 2 || i == 3
	}
	if s, has := mcp_arg_str(args, "wrap"); has {
		i, ok := pick_name(s, AXES[:])
		if !ok do return "wrap must be none, x, y or both"
		opts.tile = Tile_Mode(i)
	}
	return ""
}

// The main and second color (`color`, `color2`: the foreground and background colors when left out).
@(private = "file")
draw_colors :: proc(args: json.Object) -> (main, second: Color, msg: string) {
	ok: bool
	main, ok = mcp_arg_color(args, "color", fg)
	if !ok do return {}, {}, "color must be like \"#ff8800\", a CSS name, \"transparent\" or [r, g, b(, a)]"
	second, ok = mcp_arg_color(args, "color2", bg)
	if !ok do return {}, {}, "color2 must be a color"
	return
}

Draw_Body :: proc(args: json.Object) -> (msg: string, ok: bool)

// Runs a drawing call on the target layer and frame as one undo step; a failure puts the sprite back. The tool options
// are the call's own for its length.
@(private = "file")
mcp_draw :: proc(r: ^Mcp_Result, body: Draw_Body, args: json.Object) {
	if ok, msg := macro_begin(); !ok {
		mcp_fail(r, msg)
		return
	}
	d := doc
	saved := opts
	defer opts = saved
	fail :: proc(r: ^Mcp_Result, msg: string) {
		macro_end(false)
		mcp_fail(r, msg)
	}
	if v, has := args["layer"]; has {
		n, ok := jnum(v)
		if !ok || int(n) < 0 || int(n) >= len(d.layers) {
			fail(r, fmt.tprintf("layer must be 0..%d (document_info lists them, bottom first)", len(d.layers) - 1))
			return
		}
		d.active_layer = int(n)
	}
	if v, has := args["frame"]; has {
		n, ok := jnum(v)
		if !ok || int(n) < 0 || int(n) >= len(d.frames) {
			fail(r, fmt.tprintf("frame must be 0..%d", len(d.frames) - 1))
			return
		}
		set_frame(int(n))
	}
	if p := layer_problem(d); p != "" {
		fail(r, fmt.tprintf("%s (layer %d, %s)", p, d.active_layer, name_str(&d.layers[d.active_layer].name)))
		return
	}
	if m := draw_options(args); m != "" {
		fail(r, m)
		return
	}
	before := slice.clone(cel_read(d, d.active_layer, d.active_frame), context.temp_allocator)
	msg, ok := body(args)
	if stroke.active do stroke_end()
	if !ok {
		fail(r, msg)
		return
	}
	macro_end(true)
	after := cel_read(d, d.active_layer, d.active_frame)
	n := 0
	x0, y0, x1, y1 := d.w, d.h, -1, -1
	for i in 0 ..< len(after) {
		if after[i] == before[i] do continue
		n += 1
		x, y := i % d.w, i / d.w
		x0, y0, x1, y1 = min(x0, x), min(y0, y), max(x1, x), max(y1, y)
	}
	where_ := fmt.tprintf("layer %d (%s), frame %d", d.active_layer, name_str(&d.layers[d.active_layer].name), d.active_frame)
	if n == 0 {
		why := d.sel != nil ? " (there is a selection: drawing stays inside it)" : ""
		mcp_textf(r, "%s Nothing changed on %s: the pixels already looked like that, or the selection, pattern or ink kept the paint off%s.", msg, where_, why)
	} else {
		mcp_textf(r, "%s Changed %d pixel%s in x=%d..%d, y=%d..%d on %s.", msg, n, n == 1 ? "" : "s", x0, x1, y0, y1, where_)
	}
}

// set_pixels: a list of pixels, points of one color, or a grid of characters with a legend.
@(private = "file")
set_pixels :: proc(args: json.Object) -> (msg: string, ok: bool) {
	main, second, cmsg := draw_colors(args)
	if cmsg != "" do return cmsg, false
	if !mcp_arg_bool(args, "blend", false) do opts.ink = .Replace // exact colors: transparent clears
	if !stroke_begin(false, main, second) do return name_str(&status_msg), false
	d := doc
	set, outside := 0, 0
	put :: proc(d: ^Doc, x, y: int, c: Color, set, outside: ^int) {
		if (x < 0 || y < 0 || x >= d.w || y >= d.h) && opts.tile == .Off {
			outside^ += 1
			return
		}
		stroke.col = c
		stroke_plot(x, y)
		set^ += 1
	}
	given := 0
	if v, has := args["pixels"]; has {
		given += 1
		arr, aok := v.(json.Array)
		if !aok do return "pixels must be a list of {x, y, color}", false
		for e, i in arr {
			x, y: f64
			cv: json.Value
			xok, yok, has_c := false, false, false
			#partial switch p in e {
			case json.Object:
				x, xok = jnum(p["x"])
				y, yok = jnum(p["y"])
				cv, has_c = p["color"]
			case json.Array:
				if len(p) >= 2 {
					x, xok = jnum(p[0])
					y, yok = jnum(p[1])
				}
				if len(p) >= 3 do cv, has_c = p[2], true
			}
			if !xok || !yok do return fmt.tprintf("pixel %d: needs x and y, as {{x, y, color}} or [x, y, color]", i + 1), false
			c := main
			if has_c {
				cc, cok := mcp_color(cv)
				if !cok do return fmt.tprintf("pixel %d: color must be like \"#ff8800\", \"transparent\" or [r, g, b(, a)]", i + 1), false
				c = cc
			}
			put(d, int(math.floor(x)), int(math.floor(y)), c, &set, &outside)
		}
	}
	if v, has := args["points"]; has {
		given += 1
		pts, pok := mcp_points(v)
		if !pok do return "points must be [[x, y], ...]", false
		for p in pts {
			q := px_of(p)
			put(d, q.x, q.y, main, &set, &outside)
		}
	}
	if v, has := args["grid"]; has {
		given += 1
		g, gok := v.(json.Object)
		rows, rok := g["rows"].(json.Array)
		legend, lok := g["legend"].(json.Object)
		if !gok || !rok || !lok do return "grid must be {x, y, rows: [\"..##..\", ...], legend: {\"#\": \"#000000\", ...}}", false
		gx, _ := jnum(g["x"])
		gy, _ := jnum(g["y"])
		cols := make(map[rune]Color, 16, context.temp_allocator)
		for k, lv in legend {
			if strings.rune_count(k) != 1 do return fmt.tprintf("legend key %q must be one character", k), false
			c, cok := mcp_color(lv)
			if !cok do return fmt.tprintf("legend %q: the color must be like \"#ff8800\" or \"transparent\"", k), false
			for ch in k do cols[ch] = c
		}
		for rv, ry in rows {
			row, sok := rv.(json.String)
			if !sok do return fmt.tprintf("grid row %d must be a string", ry + 1), false
			rx := 0
			for ch in string(row) {
				if c, in_legend := cols[ch]; in_legend do put(d, int(gx) + rx, int(gy) + ry, c, &set, &outside)
				rx += 1
			}
		}
	}
	if given == 0 do return "give pixels, points or grid", false
	note := outside > 0 ? fmt.tprintf(" %d outside the %dx%d canvas %s skipped.", outside, d.w, d.h, outside == 1 ? "was" : "were") : ""
	return fmt.tprintf("Set %d pixel%s.%s", set, set == 1 ? "" : "s", note), true
}

// The polyline through `pts`, through the stroke engine (brush size, pixel-perfect).
@(private = "file")
stroke_polyline :: proc(pts: []IVec, closed: bool) {
	stroke_segment(pts[0].x, pts[0].y, pts[0].x, pts[0].y, true)
	for i in 1 ..< len(pts) do stroke_segment(pts[i - 1].x, pts[i - 1].y, pts[i].x, pts[i].y, false)
	if closed && len(pts) > 2 do stroke_segment(pts[len(pts) - 1].x, pts[len(pts) - 1].y, pts[0].x, pts[0].y, false)
}

@(private = "file")
ivec_points :: proc(v: json.Value) -> (out: []IVec, ok: bool) {
	pts := mcp_points(v) or_return
	o := make([]IVec, len(pts), context.temp_allocator)
	for p, i in pts do o[i] = px_of(p)
	return o, true
}

@(private = "file")
draw_line :: proc(args: json.Object) -> (msg: string, ok: bool) {
	pts, pok := ivec_points(args["points"])
	if !pok || len(pts) == 0 do return "points must be [[x, y], ...]: the line runs through them in order", false
	main, second, cmsg := draw_colors(args)
	if cmsg != "" do return cmsg, false
	erase := mcp_arg_bool(args, "erase", false)
	if !stroke_begin(erase, erase ? Color{0, 0, 0, 255} : main, second) do return name_str(&status_msg), false
	stroke_polyline(pts, mcp_arg_bool(args, "closed", false))
	return fmt.tprintf("%s a line through %d point%s.", erase ? "Erased" : "Drew", len(pts), len(pts) == 1 ? "" : "s"), true
}

// The box of a shape: x, y, width, height.
@(private = "file")
shape_box :: proc(args: json.Object) -> (a, b: IVec, ok: bool) {
	x, xok := mcp_arg_num(args, "x")
	y, yok := mcp_arg_num(args, "y")
	w, wok := mcp_arg_num(args, "width")
	h, hok := mcp_arg_num(args, "height")
	if !xok || !yok || !wok || !hok || w < 1 || h < 1 do return
	a = {int(math.floor(x)), int(math.floor(y))}
	b = a + {max(int(math.round(w)), 1) - 1, max(int(math.round(h)), 1) - 1}
	return a, b, true
}

// The colors the shape plotters use: a proc can't capture them.
@(private = "file")
shape_col: Color

@(private = "file")
plot_shape_col :: proc(x, y: int) {
	stroke.col = shape_col
	stroke_plot(x, y)
}

@(private = "file")
stamp_shape_col :: proc(x, y: int) {
	stroke.col = shape_col
	brush_stamp(x, y)
}

@(private = "file")
draw_box_shape :: proc(args: json.Object, ellipse: bool) -> (msg: string, ok: bool) {
	a, b, bok := shape_box(args)
	if !bok do return "x, y, width and height are required (width and height at least 1)", false
	main, second, cmsg := draw_colors(args)
	if cmsg != "" do return cmsg, false
	_, has_fill := args["fill_color"]
	filled := mcp_arg_bool(args, "filled", has_fill)
	fill_col, fok := mcp_arg_color(args, "fill_color", main)
	if !fok do return "fill_color must be a color", false
	if !stroke_begin(false, main, second) do return name_str(&status_msg), false
	edge := opts.brush_size > 1 ? stamp_shape_col : plot_shape_col
	if filled {
		shape_col = fill_col
		if ellipse {
			ellipse_points(a.x, a.y, b.x, b.y, true, plot_shape_col, plot_shape_col)
		} else {
			rect_points(a.x, a.y, b.x, b.y, true, plot_shape_col)
		}
	}
	shape_col = main
	if ellipse {
		ellipse_points(a.x, a.y, b.x, b.y, false, plot_shape_col, edge)
	} else {
		rect_points(a.x, a.y, b.x, b.y, false, edge)
	}
	return fmt.tprintf("Drew a%s %s at x=%d..%d, y=%d..%d.", filled ? " filled" : "n outlined", ellipse ? "ellipse" : "rectangle", a.x, b.x, a.y, b.y), true
}

@(private = "file")
draw_curve :: proc(args: json.Object) -> (msg: string, ok: bool) {
	pts, pok := ivec_points(args["points"])
	if !pok || len(pts) < 3 || len(pts) > 4 do return "points must be [[x0, y0], [cx1, cy1], [cx2, cy2], [x1, y1]]: the start, two control points and the end (or three points, with one control point)", false
	main, second, cmsg := draw_colors(args)
	if cmsg != "" do return cmsg, false
	saved := curve
	defer curve = saved
	if len(pts) == 4 {
		curve.p = {pts[0], pts[1], pts[2], pts[3]}
	} else {
		// one control point: the cubic with the same shape as the quadratic curve
		c1 := pts[0] + (pts[1] - pts[0]) * 2 / 3
		c2 := pts[2] + (pts[1] - pts[2]) * 2 / 3
		curve.p = {pts[0], c1, c2, pts[2]}
	}
	samples := curve_samples() // temp memory
	if !stroke_begin(false, main, second) do return name_str(&status_msg), false
	stroke_polyline(samples, false)
	return "Drew a curve.", true
}

@(private = "file")
fill_at :: proc(args: json.Object) -> (msg: string, ok: bool) {
	x, xok := mcp_arg_num(args, "x")
	y, yok := mcp_arg_num(args, "y")
	d := doc
	px, py := int(math.floor(x)), int(math.floor(y))
	if !xok || !yok || px < 0 || py < 0 || px >= d.w || py >= d.h do return fmt.tprintf("x, y must be a pixel of the %dx%d canvas", d.w, d.h), false
	main, second, cmsg := draw_colors(args)
	if cmsg != "" do return cmsg, false
	tol := mcp_arg_int(args, "tolerance", 0)
	if tol < 0 || tol > 255 do return "tolerance must be 0..255", false
	if !stroke_begin(false, main, second) do return name_str(&status_msg), false
	mask := region_select(stroke.orig, d.w, d.h, px, py, tol, mcp_arg_bool(args, "contiguous", true), d.sel)
	defer delete(mask)
	stroke_fill_mask(mask)
	return fmt.tprintf("Filled from %d,%d.", px, py), true
}

@(private = "file")
spray_at :: proc(args: json.Object) -> (msg: string, ok: bool) {
	pts, pok := ivec_points(args["points"])
	if !pok || len(pts) == 0 do return "points must be [[x, y], ...]: where to spray", false
	main, second, cmsg := draw_colors(args)
	if cmsg != "" do return cmsg, false
	if _, has := args["size"]; !has do opts.brush_size = 8
	dens := mcp_arg_int(args, "density", 30)
	if dens < 1 || dens > 100 do return "density must be 1..100", false
	opts.spray_dens = dens
	if !stroke_begin(false, main, second) do return name_str(&status_msg), false
	for p in pts do stroke_spray(p.x, p.y)
	return fmt.tprintf("Sprayed at %d point%s.", len(pts), len(pts) == 1 ? "" : "s"), true
}

// Schema parts every drawing tool takes.
DRAW_TARGET :: `"layer":{"type":"integer","minimum":0,"description":"Draw on this layer (index from document_info, 0 = bottom); it becomes the active layer. Default: the active layer."},"frame":{"type":"integer","minimum":0,"description":"Draw in this frame (0 = first); it becomes the active frame. Default: the active frame."}`
DRAW_COLOR :: `"color":{"type":["string","array"],"description":"\"#rrggbb\", \"#rrggbbaa\", a CSS name, \"transparent\" or [r, g, b(, a)]. Default: the foreground color."},"color2":{"type":["string","array"],"description":"The second color of the dither pattern. Default: the background color."}`
DRAW_OPTS :: `"pattern":{"type":"string","enum":["solid","checker","checker_inverse","dither","dots","lines_h","lines_v","diagonal"],"description":"Paint only some pixels, in a regular pattern (dither alternates color and color2). Default solid."},"ink":{"type":"string","enum":["normal","replace","lock_alpha"],"description":"normal blends see-through colors over what is there; replace puts the color down exactly (alpha too); lock_alpha only recolors pixels that are already drawn. Default normal."},"mirror":{"type":"string","enum":["none","x","y","both"],"description":"Also draw mirrored across the middle of the sprite: x mirrors left to right."},"wrap":{"type":"string","enum":["none","x","y","both"],"description":"Tiled mode: what goes off one edge comes back on the other, for seamless tiles."}`
DRAW_SIZE :: `"size":{"type":"integer","minimum":1,"maximum":64,"description":"Brush width in pixels (default 1)."},"round":{"type":"boolean","description":"Round brush instead of square (for size above 2)."}`

mcp_app_tools :: proc(out: ^[dynamic]Mcp_Tool) {
	append(out, ..[]Mcp_Tool {
		{
			name = "set_pixels",
			title = "Set pixels",
			help = "Sets single pixels of the active layer, as one undo step: a list of pixels each with its own color, points of one color, or a grid of characters with a legend (the handiest for drawing a sprite). Colors are put down exactly (\"transparent\" clears a pixel) unless blend is true. Stays inside the selection, if there is one.",
			schema = `{"type":"object","properties":{
"pixels":{"type":"array","description":"[{\"x\":0,\"y\":0,\"color\":\"#ff0000\"}, ...] or [[x, y, color], ...]. A pixel without a color takes color.","items":{"type":["object","array"]}},
"points":{"type":"array","description":"[[x, y], ...]: pixels all set to color.","items":{"type":"array","items":{"type":"number"}}},
"grid":{"type":"object","description":"Rows of characters, each character one pixel, placed with its top-left at x, y. Characters not in the legend (such as . or space) are left alone.","properties":{"x":{"type":"integer"},"y":{"type":"integer"},"rows":{"type":"array","items":{"type":"string"},"description":"Top row first, e.g. [\"..##..\", \".#oo#.\"]."},"legend":{"type":"object","additionalProperties":{"type":["string","array"]},"description":"Character to color, e.g. {\"#\": \"#1a1c2c\", \"o\": \"#ffcd75\", \"x\": \"transparent\"}."}},"required":["rows","legend"]},
"blend":{"type":"boolean","description":"Blend see-through colors over what is there instead of setting them exactly (default false)."},
` + DRAW_COLOR + `,` + DRAW_TARGET + `,"mirror":{"type":"string","enum":["none","x","y","both"]},"wrap":{"type":"string","enum":["none","x","y","both"]}}}`,
			call = proc(args: json.Object, r: ^Mcp_Result) {mcp_draw(r, set_pixels, args)},
		},
		{
			name = "draw_line",
			title = "Draw line",
			help = "Draws a line through points on the active layer, like the pencil (or erases along it), as one undo step. Lines are hard-edged pixels; with pixel_perfect, size 1 lines lose their doubled corners.",
			schema = `{"type":"object","properties":{
"points":{"type":"array","minItems":1,"description":"[[x, y], ...]: the line runs through them in order. One point draws a dot.","items":{"type":"array","items":{"type":"number"}}},
"closed":{"type":"boolean","description":"Join the last point back to the first."},
"erase":{"type":"boolean","description":"Erase to transparent along the line instead of drawing."},
"pixel_perfect":{"type":"boolean","description":"Remove L-shaped doubled corners from size 1 lines, the clean pixel-art look."},
` + DRAW_SIZE + `,` + DRAW_COLOR + `,` + DRAW_OPTS + `,` + DRAW_TARGET + `},"required":["points"]}`,
			call = proc(args: json.Object, r: ^Mcp_Result) {mcp_draw(r, draw_line, args)},
		},
		{
			name = "draw_rect",
			title = "Draw rectangle",
			help = "Draws a rectangle on the active layer: outlined, filled, or filled with an outline of another color. One undo step.",
			schema = `{"type":"object","properties":{
"x":{"type":"integer","description":"Left column."},"y":{"type":"integer","description":"Top row."},"width":{"type":"integer","minimum":1},"height":{"type":"integer","minimum":1},
"filled":{"type":"boolean","description":"Fill it (default false, or true when fill_color is given)."},
"fill_color":{"type":["string","array"],"description":"The inside's color, when it differs from the outline's (color)."},
` + DRAW_SIZE + `,` + DRAW_COLOR + `,` + DRAW_OPTS + `,` + DRAW_TARGET + `},"required":["x","y","width","height"]}`,
			call = proc(args: json.Object, r: ^Mcp_Result) {mcp_draw(r, proc(a: json.Object) -> (string, bool) {return draw_box_shape(a, false)}, args)},
		},
		{
			name = "draw_ellipse",
			title = "Draw ellipse",
			help = "Draws an ellipse (a circle when width = height) that fits the box, on the active layer: outlined, filled, or filled with an outline of another color. One undo step.",
			schema = `{"type":"object","properties":{
"x":{"type":"integer","description":"Left column of the box."},"y":{"type":"integer","description":"Top row of the box."},"width":{"type":"integer","minimum":1},"height":{"type":"integer","minimum":1},
"filled":{"type":"boolean","description":"Fill it (default false, or true when fill_color is given)."},
"fill_color":{"type":["string","array"],"description":"The inside's color, when it differs from the outline's (color)."},
` + DRAW_SIZE + `,` + DRAW_COLOR + `,` + DRAW_OPTS + `,` + DRAW_TARGET + `},"required":["x","y","width","height"]}`,
			call = proc(args: json.Object, r: ^Mcp_Result) {mcp_draw(r, proc(a: json.Object) -> (string, bool) {return draw_box_shape(a, true)}, args)},
		},
		{
			name = "draw_curve",
			title = "Draw curve",
			help = "Draws a smooth Bezier curve on the active layer, like the curve tool: from the first point to the last, bent toward the control points between. One undo step.",
			schema = `{"type":"object","properties":{
"points":{"type":"array","minItems":3,"maxItems":4,"description":"[[x0, y0], [cx1, cy1], [cx2, cy2], [x1, y1]]: start, two control points, end. Three points: start, one control point, end.","items":{"type":"array","items":{"type":"number"}}},
"pixel_perfect":{"type":"boolean","description":"Remove L-shaped doubled corners from size 1 curves."},
` + DRAW_SIZE + `,` + DRAW_COLOR + `,` + DRAW_OPTS + `,` + DRAW_TARGET + `},"required":["points"]}`,
			call = proc(args: json.Object, r: ^Mcp_Result) {mcp_draw(r, draw_curve, args)},
		},
		{
			name = "bucket_fill",
			title = "Bucket fill",
			help = "Fills the area of the same color around a pixel of the active layer, like the paint bucket (inside the selection, if there is one). One undo step.",
			schema = `{"type":"object","properties":{
"x":{"type":"integer"},"y":{"type":"integer"},
"tolerance":{"type":"integer","minimum":0,"maximum":255,"description":"How far a color may be from the clicked pixel's and still be filled (default 0: only the exact color)."},
"contiguous":{"type":"boolean","description":"Only the connected area (default true); false fills every pixel of that color on the layer."},
` + DRAW_COLOR + `,"pattern":{"type":"string","enum":["solid","checker","checker_inverse","dither","dots","lines_h","lines_v","diagonal"]},"ink":{"type":"string","enum":["normal","replace","lock_alpha"]},` + DRAW_TARGET + `},"required":["x","y"]}`,
			call = proc(args: json.Object, r: ^Mcp_Result) {mcp_draw(r, fill_at, args)},
		},
		{
			name = "spray",
			title = "Spray",
			help = "Sprays random speckles around each point on the active layer, like the spray can: for texture such as grass, dirt or stars. Random, so each call differs. One undo step.",
			schema = `{"type":"object","properties":{
"points":{"type":"array","minItems":1,"description":"[[x, y], ...]: one burst at each.","items":{"type":"array","items":{"type":"number"}}},
"size":{"type":"integer","minimum":1,"maximum":64,"description":"Diameter of each burst (default 8)."},
"density":{"type":"integer","minimum":1,"maximum":100,"description":"How many speckles a burst has, as a percentage of its area (default 30)."},
` + DRAW_COLOR + `,` + DRAW_OPTS + `,` + DRAW_TARGET + `},"required":["points"]}`,
			call = proc(args: json.Object, r: ^Mcp_Result) {mcp_draw(r, spray_at, args)},
		},
	})
}
