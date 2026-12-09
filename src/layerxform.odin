package pangolin

import "core:fmt"
import "core:math"

// ---------------------------------------------------------------------------
// Layer > Flip and Rotate: mirror or turn the current layer (a group: the layers in it) in every frame, around the
// middle of the sprite, leaving the other layers and the canvas alone. Sprite > Rotate and Flip do every layer; Edit >
// Flip does the current cel or the selection. What a quarter turn moves past the canvas edge (on a sprite that isn't
// square) is cut off.
// ---------------------------------------------------------------------------

Layer_Xform :: enum {
	Flip_H,
	Flip_V,
	Rot_CW,
	Rot_CCW,
	Rot_180,
}

LAYER_XFORM_DONE := [Layer_Xform]string {
	.Flip_H  = "flipped horizontally",
	.Flip_V  = "flipped vertically",
	.Rot_CW  = "turned 90 clockwise",
	.Rot_CCW = "turned 90 counter-clockwise",
	.Rot_180 = "turned 180",
}

// Mirrors or turns the current layer, or the layers in the current group, in every frame. False, with the reason,
// when nothing changed.
layer_transform :: proc(d: ^Doc, k: Layer_Xform) -> (ok: bool, why: string) {
	a := d.active_layer
	targets := make([dynamic]int, 0, len(d.layers), context.temp_allocator)
	locked := 0
	for &l, i in d.layers {
		if l.is_group || !(i == a || d.layers[a].is_group && layer_in_group(d.layers[:], i, a)) do continue
		if l.locked {
			locked += 1
			continue
		}
		append(&targets, i)
	}
	if len(targets) == 0 {
		return false, locked > 0 ? "the layer is locked" : "the group has no layers in it"
	}
	w, h := d.w, d.h
	// a quarter turn keeps the middle; when that falls between pixels, a clockwise turn rounds down and a
	// counter-clockwise one up, so turning one way and back puts every pixel where it was
	half :: proc(v: int, up: bool) -> int {return int(up ? math.ceil(f64(v) / 2) : math.floor(f64(v) / 2))}
	n0 := [2]int{half(w - h, k == .Rot_CCW), half(h - w, k == .Rot_CCW)}
	history_push(d)
	tmp := make([]Color, w * h)
	defer delete(tmp)
	for li in targets {
		for f in 0 ..< len(d.frames) {
			pix := cel_write(d, li, f)
			copy(tmp, pix)
			for &p in pix do p = {}
			for y in 0 ..< h {
				for x in 0 ..< w {
					c := tmp[y * w + x]
					if c.a == 0 do continue
					nx, ny := x, y
					switch k {
					case .Flip_H: nx = w - 1 - x
					case .Flip_V: ny = h - 1 - y
					case .Rot_180: nx, ny = w - 1 - x, h - 1 - y
					case .Rot_CW: nx, ny = n0.x + (h - 1 - y), n0.y + x
					case .Rot_CCW: nx, ny = n0.x + y, n0.y + (w - 1 - x)
					}
					if nx >= 0 && ny >= 0 && nx < w && ny < h do pix[ny * w + nx] = c
				}
			}
		}
	}
	doc_touch(d)
	n := len(targets)
	msg := fmt.tprintf("%s %s", n == 1 ? name_str(&d.layers[targets[0]].name) : fmt.tprintf("%d layers", n), LAYER_XFORM_DONE[k])
	if locked > 0 do msg = fmt.tprintf("%s (%d locked left alone)", msg, locked)
	set_status(msg)
	return true, ""
}

layer_transform_cmd :: proc(d: ^Doc, k: Layer_Xform) {
	if ok, why := layer_transform(d, k); !ok do set_status(fmt.tprintf("Nothing changed: %s", why))
}
