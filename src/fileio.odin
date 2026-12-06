package pangolin

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import win "core:sys/windows"

// ---------------------------------------------------------------------------
// Native file dialogs
// ---------------------------------------------------------------------------

Filter :: struct {
	name, pattern: string,
}

FILTERS_OPEN := [?]Filter {
	{"All supported", "*.pxl;" + COMMON_IMAGE_PATTERN + ";*.gpl"},
	{"Pixel project (*.pxl)", "*.pxl"},
	{"Images", COMMON_IMAGE_PATTERN},
	{"All files", "*.*"},
}
FILTERS_PXL := [?]Filter{{"Pixel project (*.pxl)", "*.pxl"}}
FILTERS_PNG := [?]Filter{{"PNG image (*.png)", "*.png"}}
FILTERS_GIF := [?]Filter{{"GIF animation (*.gif)", "*.gif"}}
FILTERS_IMG := [?]Filter{{"Images", COMMON_IMAGE_PATTERN}, {"All files", "*.*"}}
FILTERS_GPL := [?]Filter{{"GIMP palette (*.gpl)", "*.gpl"}, {"All files", "*.*"}}

native_dialog :: proc(save: bool, title: string, filters: []Filter, def_ext, initial: string) -> (path: string, ok: bool) {
	when ODIN_OS == .Windows {
		return native_dialog_windows(save, title, filters, def_ext, initial)
	} else when ODIN_OS == .Darwin {
		return native_dialog_mac(save, title, filters, def_ext, initial, "")
	} else {
		p, pok := native_dialog_zenity(save, title, filters, def_ext, initial)
		if pok && save do p = path_default_ext(p, def_ext)
		return p, pok
	}
}

when ODIN_OS == .Windows {
	native_dialog_windows :: proc(save: bool, title: string, filters: []Filter, def_ext, initial: string) -> (path: string, ok: bool) {
		buf := make([]u16, 32768, context.temp_allocator)
		if initial != "" {
			w := win.utf8_to_utf16(initial, context.temp_allocator)
			copy(buf[:len(buf) - 1], w)
		}
		fbuf := make([dynamic]u16, context.temp_allocator)
		for f in filters {
			append(&fbuf, ..win.utf8_to_utf16(f.name, context.temp_allocator))
			append(&fbuf, 0)
			append(&fbuf, ..win.utf8_to_utf16(f.pattern, context.temp_allocator))
			append(&fbuf, 0)
		}
		append(&fbuf, 0)
		append(&fbuf, 0)

		ofn := win.OPENFILENAMEW {
			lStructSize  = size_of(win.OPENFILENAMEW),
			hwndOwner    = win.HWND(gfx_hwnd()),
			lpstrFilter  = win.wstring(raw_data(fbuf)),
			lpstrFile    = raw_data(buf),
			nMaxFile     = u32(len(buf)),
			lpstrTitle   = win.utf8_to_wstring(title),
			Flags        = win.OFN_EXPLORER | win.OFN_NOCHANGEDIR | win.OFN_HIDEREADONLY | (save ? win.OFN_OVERWRITEPROMPT : (win.OFN_FILEMUSTEXIST | win.OFN_PATHMUSTEXIST)),
			lpstrDefExt  = def_ext != "" ? win.utf8_to_wstring(def_ext) : nil,
		}
		r := save ? win.GetSaveFileNameW(&ofn) : win.GetOpenFileNameW(&ofn)
		if !r {
			return "", false
		}
		s, err := win.wstring_to_utf8(win.wstring(raw_data(buf)), -1, context.allocator)
		if err != nil {
			return "", false
		}
		return s, true
	}
}

// Linux/BSD file picker backed by the Zenity or KDialog helper if present.
when ODIN_OS != .Windows {
	// Zenity's `--file-filter` wants space-separated globs, e.g. "*.png *.jpg".
	zenity_pattern :: proc(p: string, alloc: runtime.Allocator) -> string {
		out, _ := strings.replace_all(p, ";", " ", alloc)
		return out
	}

	native_dialog_zenity :: proc(save: bool, title: string, filters: []Filter, def_ext, initial: string) -> (path: string, ok: bool) {
		// Zenity
		{
			cmd := make([dynamic]string, context.temp_allocator)
			append(&cmd, "zenity", "--file-selection")
			append(&cmd, fmt.tprintf("--title=%s", title))
			if save {
				append(&cmd, "--save", "--confirm-overwrite")
			}
			if initial != "" {
				append(&cmd, fmt.tprintf("--filename=%s", initial))
			}
			for f in filters {
				pat := zenity_pattern(f.pattern, context.temp_allocator)
				append(&cmd, fmt.tprintf("--file-filter=%s | %s", f.name, pat))
			}
			if out, code, err := run_dialog(cmd[:]); err == nil {
				if code != 0 {
					return "", false
				}
				return clone_trim(out), true
			}
		}
		// KDialog fallback
		{
			cmd := make([dynamic]string, context.temp_allocator)
			append(&cmd, "kdialog", fmt.tprintf("--title=%s", title))
			if save {
				append(&cmd, "--getsavefilename")
			} else {
				append(&cmd, "--getopenfilename")
			}
			dir := initial
			pattern_spec := "All files (*)"
			if len(filters) > 0 {
				pattern_spec = fmt.tprintf("%s (%s)", filters[0].name, zenity_pattern(filters[0].pattern, context.temp_allocator))
			}
			append(&cmd, dir, pattern_spec)
			if out, code, err := run_dialog(cmd[:]); err == nil {
				if code != 0 {
					return "", false
				}
				return clone_trim(out), true
			}
		}
		set_status("No file picker could be started: install zenity or kdialog")
		return "", false
	}

	run_dialog :: proc(cmd: []string) -> (stdout: string, exit_code: int, err: os.Error) {
		state, out := process_exec_responsive(cmd) or_return // the window keeps answering while the picker is open
		return string(out), state.exit_code, nil
	}

	clone_trim :: proc(s: string) -> string {
		return strings.clone(strings.trim_space(s))
	}
}

// ---------------------------------------------------------------------------
// Binary helpers
// ---------------------------------------------------------------------------

Writer :: struct {
	b: [dynamic]u8,
}

w8 :: proc(w: ^Writer, v: u8) {
	append(&w.b, v)
}

w16 :: proc(w: ^Writer, v: u16) {
	append(&w.b, u8(v), u8(v >> 8))
}

w32 :: proc(w: ^Writer, v: u32) {
	append(&w.b, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))
}

wstr :: proc(w: ^Writer, s: string) {
	n := min(len(s), 255)
	w8(w, u8(n))
	append(&w.b, ..transmute([]u8)s[:n])
}

wcol :: proc(w: ^Writer, c: Color) {
	append(&w.b, c.r, c.g, c.b, c.a)
}

Reader :: struct {
	d:   []u8,
	pos: int,
	bad: bool,
}

r8 :: proc(r: ^Reader) -> u8 {
	if r.pos >= len(r.d) {
		r.bad = true
		return 0
	}
	v := r.d[r.pos]
	r.pos += 1
	return v
}

r16 :: proc(r: ^Reader) -> u16 {
	a := u16(r8(r))
	b := u16(r8(r))
	return a | b << 8
}

r32 :: proc(r: ^Reader) -> u32 {
	a := u32(r16(r))
	b := u32(r16(r))
	return a | b << 16
}

rstr :: proc(r: ^Reader) -> string {
	n := int(r8(r))
	if r.pos + n > len(r.d) {
		r.bad = true
		return ""
	}
	s := string(r.d[r.pos:r.pos + n])
	r.pos += n
	return s
}

rcol :: proc(r: ^Reader) -> Color {
	c: Color
	c.r = r8(r)
	c.g = r8(r)
	c.b = r8(r)
	c.a = r8(r)
	return c
}

// ---------------------------------------------------------------------------
// Project format (.pxl)
// ---------------------------------------------------------------------------

PXL_MAGIC :: "PXLA"
PXL_VERSION :: 3 // 1: no layer filters (still readable), 3: layer groups (after a layer's blend: u32 uid, u32 parent uid, u8 flags: 1 group, 2 pass through, 4 closed)

rle_encode :: proc(w: ^Writer, pix: []Color) {
	tmp := Writer{}
	tmp.b = make([dynamic]u8, context.temp_allocator)
	i := 0
	for i < len(pix) {
		c := pix[i]
		run := 1
		for i + run < len(pix) && run < 65535 && color_eq(pix[i + run], c) {
			run += 1
		}
		w16(&tmp, u16(run))
		wcol(&tmp, c)
		i += run
	}
	w32(w, u32(len(tmp.b)))
	append(&w.b, ..tmp.b[:])
}

rle_decode :: proc(r: ^Reader, pix: []Color) {
	n := int(r32(r))
	end := r.pos + n
	if end > len(r.d) {
		r.bad = true
		return
	}
	i := 0
	for r.pos < end && i < len(pix) {
		run := int(r16(r))
		c := rcol(r)
		for _ in 0 ..< run {
			if i >= len(pix) {
				break
			}
			pix[i] = c
			i += 1
		}
	}
	r.pos = end
}

project_encode :: proc(d: ^Doc) -> []u8 {
	w := Writer{}
	w.b = make([dynamic]u8, context.temp_allocator)
	append(&w.b, ..transmute([]u8)string(PXL_MAGIC))
	w8(&w, PXL_VERSION)
	w32(&w, u32(d.w))
	w32(&w, u32(d.h))
	w32(&w, u32(len(d.frames)))
	for f in d.frames {
		w32(&w, u32(f.duration))
	}
	w32(&w, u32(len(d.layers)))
	for &l in d.layers {
		wstr(&w, name_str(&l.name))
		flags: u8
		if l.visible do flags |= 1
		if l.locked do flags |= 2
		w8(&w, flags)
		w8(&w, l.opacity)
		w8(&w, u8(l.blend))
		w32(&w, u32(l.uid))
		w32(&w, u32(l.parent))
		gf: u8
		if l.is_group do gf |= 1
		if l.pass_through do gf |= 2
		if l.collapsed do gf |= 4
		w8(&w, gf)
		for c in l.cels {
			rle_encode(&w, c.pix)
		}
		w8(&w, u8(min(len(l.filters), 255)))
		for f in l.filters[:min(len(l.filters), 255)] {
			w8(&w, u8(f.kind))
			w8(&w, f.enabled ? 1 : 0)
			w16(&w, u16(i16(f.amount)))
		}
	}
	w32(&w, u32(len(d.tags)))
	for &t in d.tags {
		wstr(&w, name_str(&t.name))
		w32(&w, u32(t.from))
		w32(&w, u32(t.to))
		w8(&w, u8(t.dir))
		wcol(&w, t.color)
	}
	w32(&w, u32(len(d.palette)))
	for c in d.palette {
		wcol(&w, c)
	}
	return w.b[:]
}

project_decode :: proc(data: []u8) -> (d: ^Doc, ok: bool) {
	if len(data) < 5 || string(data[:4]) != PXL_MAGIC {
		return nil, false
	}
	r := Reader{d = data, pos = 4}
	ver := r8(&r)
	if ver < 1 || ver > PXL_VERSION {
		return nil, false
	}
	w := int(r32(&r))
	h := int(r32(&r))
	if w < 1 || h < 1 || w > DOC_MAX_SIDE || h > DOC_MAX_SIDE {
		return nil, false
	}
	nd := doc_new(w, h)
	// strip the default layer
	for &l in nd.layers {
		layer_destroy(&l)
	}
	clear(&nd.layers)
	clear(&nd.frames)
	clear(&nd.palette)

	nf := int(r32(&r))
	if nf < 1 || nf > DOC_MAX_FRAMES {
		doc_destroy(nd)
		return nil, false
	}
	for _ in 0 ..< nf {
		append(&nd.frames, Frame{int(r32(&r))})
	}
	nl := int(r32(&r))
	if nl < 1 || nl > 4096 {
		doc_destroy(nd)
		return nil, false
	}
	for _ in 0 ..< nl {
		l: Layer
		name_set(&l.name, rstr(&r))
		flags := r8(&r)
		l.visible = flags & 1 != 0
		l.locked = flags & 2 != 0
		l.opacity = r8(&r)
		l.blend = Blend(min(r8(&r), u8(len(Blend) - 1)))
		if ver >= 3 {
			l.uid = int(r32(&r))
			l.parent = int(r32(&r))
			gf := r8(&r)
			l.is_group, l.pass_through, l.collapsed = gf & 1 != 0, gf & 2 != 0, gf & 4 != 0
		}
		for _ in 0 ..< nf {
			c := cel_new(w * h)
			rle_decode(&r, c.pix)
			append(&l.cels, c)
		}
		if ver >= 2 {
			nfilt := int(r8(&r))
			for _ in 0 ..< nfilt {
				f: Layer_Filter
				f.kind = Filter_Kind(min(r8(&r), u8(len(Filter_Kind) - 1)))
				f.enabled = r8(&r) != 0
				f.amount = int(i16(r16(&r)))
				info := FILTER_INFO[f.kind]
				f.amount = clamp(f.amount, info.lo, info.hi)
				append(&l.filters, f)
			}
		}
		append(&nd.layers, l)
	}
	nt := int(r32(&r))
	for _ in 0 ..< min(nt, 4096) {
		t: Tag
		name_set(&t.name, rstr(&r))
		t.from = int(r32(&r))
		t.to = int(r32(&r))
		t.dir = Tag_Dir(min(r8(&r), u8(len(Tag_Dir) - 1)))
		t.color = rcol(&r)
		append(&nd.tags, t)
	}
	np := int(r32(&r))
	for _ in 0 ..< min(np, 4096) {
		append(&nd.palette, rcol(&r))
	}
	if r.bad {
		doc_destroy(nd)
		return nil, false
	}
	if len(nd.palette) == 0 {
		for c in palette_preset(.DB32) {
			append(&nd.palette, c)
		}
	}
	doc_layers_normalize(nd) // uids for layers from older files, and a sound tree
	nd.modified = false
	return nd, true
}

// ---------------------------------------------------------------------------
// Images
// ---------------------------------------------------------------------------

load_image_pixels :: proc(path: string) -> (pix: []Color, w, h: int, ok: bool) {
	data, err := os.read_entire_file_from_path(path, context.allocator)
	if err != nil {
		return
	}
	defer delete(data)
	return decode_image(data)
}

// Pixels reads no image formats of its own beyond the common ones.
decode_image :: proc(data: []u8) -> (pix: []Color, w, h: int, ok: bool) {
	return decode_common_image(data)
}

save_png :: proc(path: string, pix: []Color, w, h: int) -> bool {
	data := encode_png(pix, w, h)
	return data != nil && write_file(path, data)
}

// The largest sprite a project file holds: a larger one could be saved but not opened again.
DOC_MAX_SIDE :: 8192
DOC_MAX_FRAMES :: 100000

doc_from_image :: proc(path: string) -> (d: ^Doc, ok: bool) {
	pix, w, h, lok := load_image_pixels(path)
	if !lok {
		return nil, false
	}
	defer delete(pix)
	if w > DOC_MAX_SIDE || h > DOC_MAX_SIDE do return nil, false
	nd := doc_new(w, h, path_stem(path))
	copy(nd.layers[0].cels[0].pix, pix)
	palette_from_sprite(nd)
	if len(nd.palette) > 64 || len(nd.palette) == 0 {
		palette_set_preset(nd, .DB32)
	}
	nd.modified = false
	return nd, true
}

// ---------------------------------------------------------------------------
// High-level file commands
// ---------------------------------------------------------------------------

show_message :: proc(title, msg: string) {
	name_set(&dialog.msg_title, title)
	name_set(&dialog.msg_text, msg)
	dialog_open(.Message)
}

file_open_dialog :: proc() {
	p, ok := native_dialog(false, "Open", FILTERS_OPEN[:], "", "")
	if ok {
		open_path(p)
		delete(p)
	}
}

lower_ext :: proc(p: string) -> string {
	return strings.to_lower(path_ext(p), context.temp_allocator)
}

open_path :: proc(path: string) {
	// already open? switch to it
	for d, i in docs {
		if d.path == path {
			switch_doc(i)
			return
		}
	}
	ext := lower_ext(path)
	switch ext {
	case ".pxl":
		data, ok := read_file(path)
		if !ok {
			show_message("Open", fmt.tprintf("Cannot read %s", path))
			return
		}
		defer delete(data)
		d, dok := project_decode(data)
		if !dok {
			show_message("Open", "This is not a valid project file.")
			return
		}
		d.path = strings.clone(path)
		name_set(&d.title, path_stem(path))
		add_doc(d)
		recent_add(path)
		set_statusf("Opened %s", path_basename(path))
	case ".gpl":
		if palette_load_gpl(doc, path) {
			set_status("Palette loaded")
		} else {
			show_message("Palette", "Could not read palette.")
		}
	case:
		d, ok := doc_from_image(path)
		if !ok {
			show_message("Open", fmt.tprintf("Cannot open %s: it can't be read, or is larger than %d x %d.", path_basename(path), DOC_MAX_SIDE, DOC_MAX_SIDE))
			return
		}
		add_doc(d)
		recent_add(path)
		set_statusf("Imported %s", path_basename(path))
	}
}

file_save :: proc(d: ^Doc, save_as: bool) -> bool {
	path := d.path
	if path == "" || save_as {
		initial := fmt.tprintf("%s.pxl", name_str(&d.title))
		p, ok := native_dialog(true, "Save project", FILTERS_PXL[:], "pxl", initial)
		if !ok {
			return false
		}
		path = p
	}
	data := project_encode(d)
	if !write_file(path, data) {
		show_message("Save", fmt.tprintf("Could not write %s", path))
		return false
	}
	if path != d.path {
		if d.path != "" {
			delete(d.path)
		}
		d.path = strings.clone(path)
		if save_as || true {
			name_set(&d.title, path_stem(path))
		}
	}
	d.modified = false
	recent_add(path)
	set_statusf("Saved %s", path_basename(path))
	return true
}

Import_Kind :: enum {
	Image,
	Layer,
	Sheet,
}

sheet_path: string

file_import_dialog :: proc(kind: Import_Kind) {
	p, ok := native_dialog(false, "Import image", FILTERS_IMG[:], "", "")
	if !ok {
		return
	}
	switch kind {
	case .Image:
		open_path(p)
	case .Layer:
		import_as_layer(p)
	case .Sheet:
		if sheet_path != "" {
			delete(sheet_path)
		}
		sheet_path = p
		dialog_open(.Import_Sheet)
		return
	}
	delete(p)
}

// Without `center` the image goes in the top left corner; with it, its middle lands on that pixel.
import_as_layer :: proc(path: string, center: Maybe(IVec) = nil) {
	pix, w, h, ok := load_image_pixels(path)
	if !ok {
		show_message("Import", "Cannot read image.")
		return
	}
	defer delete(pix)
	ox, oy := 0, 0
	if c, has := center.?; has {
		ox, oy = image_place(w, h, c)
	}
	history_push(doc)
	l := layer_make(path_stem(path), len(doc.frames), doc.w * doc.h)
	for y in max(-oy, 0) ..< min(h, doc.h - oy) {
		for x in max(-ox, 0) ..< min(w, doc.w - ox) {
			l.cels[doc.active_frame].pix[(y + oy) * doc.w + x + ox] = pix[y * w + x]
		}
	}
	layer_insert_above(doc, l, doc.active_layer) // in the active layer's group, with an id of its own
	doc_touch(doc)
	cropped := ox < 0 || oy < 0 || ox + w > doc.w || oy + h > doc.h
	set_status(cropped ? "Imported as layer (cropped to the canvas)" : "Imported as layer")
}

// Slice the image at `sheet_path` into frames of fw x fh.
import_sheet :: proc(fw, fh: int) {
	pix, w, h, ok := load_image_pixels(sheet_path)
	if !ok {
		show_message("Import", "Cannot read image.")
		return
	}
	defer delete(pix)
	fw := clamp(fw, 1, w)
	fh := clamp(fh, 1, h)
	cols, rows := w / fw, h / fh
	if cols < 1 || rows < 1 {
		return
	}
	if cols * rows > DOC_MAX_FRAMES {
		show_message("Import", fmt.tprintf("That would be %d frames. A sprite holds %d at most: use a larger frame size.", cols * rows, DOC_MAX_FRAMES))
		return
	}
	nd := doc_new(fw, fh, path_stem(sheet_path))
	clear(&nd.frames)
	for &l in nd.layers {
		layer_destroy(&l)
	}
	clear(&nd.layers)
	l := layer_make("Layer 1", 0, 0)
	for ry in 0 ..< rows {
		for cx in 0 ..< cols {
			c := cel_new(fw * fh)
			for y in 0 ..< fh {
				for x in 0 ..< fw {
					c.pix[y * fw + x] = pix[(ry * fh + y) * w + cx * fw + x]
				}
			}
			append(&l.cels, c)
			append(&nd.frames, Frame{100})
		}
	}
	append(&nd.layers, l)
	nd.modified = false
	add_doc(nd)
	set_statusf("Imported %d frames", len(nd.frames))
}

file_palette_load :: proc() {
	p, ok := native_dialog(false, "Load palette", FILTERS_GPL[:], "gpl", "")
	if ok {
		if palette_load_gpl(doc, p) {
			set_status("Palette loaded")
		} else {
			show_message("Palette", "Could not read palette file.")
		}
		delete(p)
	}
}

file_palette_save :: proc() {
	p, ok := native_dialog(true, "Save palette", FILTERS_GPL[:], "gpl", "palette.gpl")
	if ok {
		if palette_save_gpl(doc, p) {
			set_status("Palette saved")
		} else {
			show_message("Palette", "Could not write palette file.")
		}
		delete(p)
	}
}

// ---------------------------------------------------------------------------
// Export
// ---------------------------------------------------------------------------

Export_Format :: enum {
	PNG,
	Sheet,
	GIF,
	Sequence,
}

EXPORT_FORMAT_NAMES := [Export_Format]string {
	.PNG      = "PNG (current frame)",
	.Sheet    = "Sprite sheet (PNG)",
	.GIF      = "Animated GIF",
	.Sequence = "PNG sequence",
}

Sheet_Layout :: enum {
	Horizontal,
	Vertical,
	Grid,
}

SHEET_LAYOUT_NAMES := [Sheet_Layout]string {
	.Horizontal = "Horizontal strip",
	.Vertical   = "Vertical strip",
	.Grid       = "Grid (square-ish)",
}

export_layout: Sheet_Layout
export_gif_loop := true
export_range_tag := false

frame_pixels_scaled :: proc(d: ^Doc, f, scale: int) -> []Color {
	base := make([]Color, d.w * d.h, context.temp_allocator)
	composite(d, f, base)
	if scale == 1 {
		return base
	}
	nw, nh := d.w * scale, d.h * scale
	out := make([]Color, nw * nh, context.temp_allocator)
	for y in 0 ..< nh {
		for x in 0 ..< nw {
			out[y * nw + x] = base[(y / scale) * d.w + x / scale]
		}
	}
	return out
}

export_frame_range :: proc(d: ^Doc) -> (lo, hi: int) {
	lo, hi = 0, len(d.frames) - 1
	if export_range_tag && play_tag >= 0 && play_tag < len(d.tags) {
		lo = clamp(d.tags[play_tag].from, 0, hi)
		hi = clamp(d.tags[play_tag].to, lo, hi)
	}
	return
}

export_run :: proc(format: Export_Format, scale: int, _unused: bool) {
	d := doc
	base := name_str(&d.title)
	if d.path != "" {
		base = path_stem(d.path)
	}
	p: string
	ok: bool
	switch format {
	case .PNG:
		p, ok = native_dialog(true, "Export PNG", FILTERS_PNG[:], "png", fmt.tprintf("%s.png", base))
	case .Sheet:
		p, ok = native_dialog(true, "Export sprite sheet", FILTERS_PNG[:], "png", fmt.tprintf("%s_sheet.png", base))
	case .GIF:
		p, ok = native_dialog(true, "Export GIF", FILTERS_GIF[:], "gif", fmt.tprintf("%s.gif", base))
	case .Sequence:
		p, ok = native_dialog(true, "Export PNG sequence (base name)", FILTERS_PNG[:], "png", fmt.tprintf("%s.png", base))
	}
	if !ok do return
	defer delete(p)
	if wok, msg := export_write(d, format, p, scale); wok {
		set_status(msg)
	} else {
		show_message(format == .Sequence ? "Export failed" : "Export", fmt.tprintf("%s.", msg))
	}
}

// Writes the export to `path` without asking anything (a PNG sequence: `path` without its extension, then _000.png ...).
// `msg` says what was written, or why it failed.
export_write :: proc(d: ^Doc, format: Export_Format, path: string, scale: int) -> (ok: bool, msg: string) {
	scale := clamp(scale, 1, 32)
	switch format {
	case .PNG:
		pix := frame_pixels_scaled(d, d.active_frame, scale)
		if !save_png(path, pix, d.w * scale, d.h * scale) do return false, "Failed to write PNG"
		return true, fmt.tprintf("Exported %s", path_basename(path))
	case .Sheet:
		lo, hi := export_frame_range(d)
		n := hi - lo + 1
		cols, rows := n, 1
		switch export_layout {
		case .Horizontal:
		case .Vertical:
			cols, rows = 1, n
		case .Grid:
			cols = 1
			for cols * cols < n do cols += 1
			rows = (n + cols - 1) / cols
		}
		fw, fh := d.w * scale, d.h * scale
		sw, sh := fw * cols, fh * rows
		sheet := make([]Color, sw * sh, context.temp_allocator)
		for i in 0 ..< n {
			fp := frame_pixels_scaled(d, lo + i, scale)
			ox, oy := (i % cols) * fw, (i / cols) * fh
			for y in 0 ..< fh {
				for x in 0 ..< fw {
					sheet[(oy + y) * sw + ox + x] = fp[y * fw + x]
				}
			}
		}
		if !save_png(path, sheet, sw, sh) do return false, "Failed to write PNG"
		return true, fmt.tprintf("Exported %d frames to %s", n, path_basename(path))
	case .GIF:
		data := gif_encode(d, scale, export_gif_loop)
		if data == nil || !write_file(path, data) do return false, "Failed to write GIF"
		return true, fmt.tprintf("Exported %s", path_basename(path))
	case .Sequence:
		stem := path[:len(path) - len(path_ext(path))]
		lo, hi := export_frame_range(d)
		count := 0
		for f in lo ..= hi {
			fp := frame_pixels_scaled(d, f, scale)
			name := fmt.tprintf("%s_%03d.png", stem, f - lo)
			if save_png(name, fp, d.w * scale, d.h * scale) {
				count += 1
			}
		}
		if total := hi - lo + 1; count != total {
			return false, fmt.tprintf("Only %d of the %d PNG files could be written", count, total)
		}
		return true, fmt.tprintf("Exported %d PNG files", count)
	}
	return false, "unknown format"
}

// ---------------------------------------------------------------------------
// GIF encoder
// ---------------------------------------------------------------------------

gif_encode :: proc(d: ^Doc, scale: int, loop: bool) -> []u8 {
	lo, hi := export_frame_range(d)
	n := hi - lo + 1
	comps := make([][]Color, n, context.temp_allocator)
	delays := make([]int, n, context.temp_allocator)
	for i in 0 ..< n {
		comps[i] = frame_pixels_scaled(d, lo + i, 1)
		delays[i] = d.frames[lo + i].duration
	}
	return gif_encode_frames(comps, d.w, d.h, scale, delays, loop)
}
