package pangolin

import "core:fmt"
import "core:strings"

// Open documents and the active one.
docs: [dynamic]^Doc
doc: ^Doc

cur_tool: Tool = .Pencil
prev_tool: Tool = .Pencil

fg: Color = {0, 0, 0, 255}
bg: Color = {255, 255, 255, 255}
// HSV of the foreground colour (kept separately so hue survives grey colours).
fg_h, fg_s, fg_v: f32

opts := Options {
	brush_size  = 1,
	pixel_perf  = false,
	tolerance   = 0,
	contiguous  = true,
	spray_dens  = 30,
	onion_prev  = 1,
	onion_next  = 1,
	onion_alpha = 40,
	pixel_grid  = true,
	grid_w      = 16,
	grid_h      = 16,
	show_checks = true,
	sym_guides  = true,
	ink         = .Normal,
	pattern     = .Solid,
	pressure    = .Size,
}

// Colours painted with lately, newest first
RECENT_MAX :: 16
recent: [dynamic]Color

recent_push :: proc(c: Color) {
	for x, i in recent {
		if x == c {
			ordered_remove(&recent, i)
			break
		}
	}
	inject_at(&recent, 0, c)
	if len(recent) > RECENT_MAX {
		resize(&recent, RECENT_MAX)
	}
}

// Status bar message
status_msg: Name
status_t: f32

// UI toggles
canvas_mode := false // Tab: hide the side panels, tabs, timeline and status bar, leaving only the top bars
show_preview := true
preview_zoom := 0 // 0 = auto
bg_mode := 0 // canvas background: 0 checker, 1 black, 2 white, 3 gray, 4 custom colour
bg_custom := Color{40, 40, 56, 255}

// Internal clipboard (RGBA region + mask)
Clip :: struct {
	w, h: int,
	x, y: int, // original position
	pix:  []Color,
}
clip: Clip

want_quit: bool

set_status :: proc(s: string) {
	name_set(&status_msg, s)
	status_t = 4
}

set_statusf :: proc(format: string, args: ..any) {
	set_status(fmt.tprintf(format, ..args))
}

set_fg :: proc(c: Color) {
	color_link_clear()
	fg = c
	h, s, v := rgb_to_hsv(c)
	if s > 0.001 && v > 0.001 {
		fg_h = h
	}
	fg_s, fg_v = s, v
}

set_fg_hsv :: proc(h, s, v: f32, a: u8) {
	color_link_clear()
	fg_h, fg_s, fg_v = h, s, v
	fg = hsv_to_rgb(h, s, v, a)
}

// Colour-group swatch the colour picker is editing (picked from the toolbar), or -1.
color_link_g, color_link_i := -1, -1

color_link_clear :: proc() {
	color_link_g, color_link_i = -1, -1
}

// Makes colour `ci` of group `gi` the foreground colour and the one the picker edits.
color_link_set :: proc(gi, ci: int) {
	set_fg(tool_groups[gi].colors[ci])
	color_link_g, color_link_i = gi, ci
}

color_linked :: proc() -> ^Color {
	if color_link_g < 0 || color_link_g >= len(tool_groups) do return nil
	g := &tool_groups[color_link_g]
	if color_link_i < 0 || color_link_i >= len(g.colors) do return nil
	return &g.colors[color_link_i]
}

// The colour picker's edits: change the foreground colour and the linked group colour with it.
picker_set_fg :: proc(c: Color) {
	g, i := color_link_g, color_link_i
	set_fg(c)
	color_link_g, color_link_i = g, i
	if lc := color_linked(); lc != nil do lc^ = fg
}

picker_set_fg_hsv :: proc(h, s, v: f32, a: u8) {
	g, i := color_link_g, color_link_i
	set_fg_hsv(h, s, v, a)
	color_link_g, color_link_i = g, i
	if lc := color_linked(); lc != nil do lc^ = fg
}

doc_title :: proc(d: ^Doc) -> string {
	return name_str(&d.title)
}

add_doc :: proc(d: ^Doc) {
	curve_commit() // a curve still being shaped belongs to the sprite that was in front
	append(&docs, d)
	doc = d
	stop_playback()
	doc_fit_view_next(d)
}

doc_fit_view_next :: proc(d: ^Doc) {
	d.view_init = false
}

switch_doc :: proc(i: int) {
	if i >= 0 && i < len(docs) {
		curve_commit()
		doc = docs[i]
		stop_playback()
		doc.comp_dirty = true
	}
}

doc_index :: proc(d: ^Doc) -> int {
	for x, i in docs {
		if x == d {
			return i
		}
	}
	return -1
}

close_doc :: proc(d: ^Doc) {
	curve_commit()
	i := doc_index(d)
	if i < 0 {
		return
	}
	ordered_remove(&docs, i)
	doc_destroy(d)
	if len(docs) == 0 {
		nd := doc_new(64, 64)
		append(&docs, nd)
		doc = nd
	} else {
		doc = docs[clamp(i, 0, len(docs) - 1)]
	}
	doc.comp_dirty = true
	doc.view_init = false
	stop_playback()
}

set_frame :: proc(f: int) {
	nf := clamp(f, 0, len(doc.frames) - 1)
	if nf != doc.active_frame {
		curve_commit()
		doc.active_frame = nf
		doc.comp_dirty = true
	}
}

// Display name with modified marker.
doc_display_name :: proc(d: ^Doc) -> string {
	return fmt.tprintf("%s%s", name_str(&d.title), d.modified ? "*" : "")
}

path_basename :: proc(p: string) -> string {
	i := strings.last_index_any(p, "/\\")
	if i >= 0 {
		return p[i + 1:]
	}
	return p
}

path_stem :: proc(p: string) -> string {
	b := path_basename(p)
	i := strings.last_index_byte(b, '.')
	if i > 0 {
		return b[:i]
	}
	return b
}

path_ext :: proc(p: string) -> string {
	b := path_basename(p)
	i := strings.last_index_byte(b, '.')
	if i >= 0 {
		return b[i:]
	}
	return ""
}

path_dir :: proc(p: string) -> string {
	i := strings.last_index_any(p, "/\\")
	if i >= 0 {
		return p[:i]
	}
	return ""
}
