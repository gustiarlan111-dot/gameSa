class_name Actor
extends Node2D
## A character standing in the world (player, partner or NPC). position = foot point in map pixels.
## Port of game/Actor.java: 24-phase walk cycle, 8-way facing for Arland/Sofia, idle breathing,
## gait bounce/sway, soft contact shadow. Sprite sheets come from characters/<id>/.

const FW := 48
const FH := 72
const DIR_DOWN := 0
const DIR_LEFT := 1
const DIR_RIGHT := 2
const DIR_UP := 3

var character := ""
var dir := DIR_DOWN
var facing8 := 0
var walking := false
var sprinting := false
var anim := 0.0
var life := 0.0
var motion_blend := 0.0
var turn_impulse := 0.0
var pose = null            # pose name or null
var pose_time := 0.0
var pose_dur := 0.0
var emote = null
var emote_time := 0.0
var _emote_dur := 1.8
var alpha := 1.0
var ground_kind := "stone"   # footstep surface for dust/pollen puffs ("grass"|"gravel"|"wood"|"stone")
var in_rain := false         # spawns rain-puddle footstep splashes outdoors in rain
const POSES := ["sit", "wave", "give", "reach", "bow", "hold_l", "hold_r", "cheer",
		"hug", "lean", "photo", "highfive", "dance", "read", "water", "sweep",
		"senang", "malu", "sedih", "marah", "kaget"]       # U3b emotions (rows 16-20 of poses_v53)
var _emote_sprite: Sprite2D
var style := {"cadence": 1.0, "bounce": 1.0, "sway": 1.0, "breathing": 1.0, "phase": 0.0, "scale": 1.0}

var _sprite: Sprite2D
var _shadow: Sprite2D
var _sheets := {}     # name -> {tex, cols, rows, k}
var lean := 0.0              # forward lean while running (radians, + = toward the walking side)
var squash := 1.0            # vertical squash/stretch on starting and stopping (springs back to 1)
var _squash_v := 0.0
var _was_walking := false
var _last_step := 0
var _puffs: Array = []       # dust puffs kicked up while running: {node, pos, t}
var _hearts: Array = []      # drifting mini-hearts while walking hand-in-hand
var _heart_t := 2.2
static var _heart_tex: Texture2D
# U3b: both characters drawn together from assets/characters/couple (hand in hand while walking, a hug),
# an umbrella in the rain, and hiding while the other half of the couple draws the pair
var couple := ""             # "", "hand" or "hug"
var couple_time := 0.0       # > 0: the couple pose ends by itself after this many seconds
var couple_dx := 0.0         # extra x offset of the pair sprite (hug: centre between the two)
var couple_dir := -1         # hug: fixed sheet row, -1 = follow dir
var hidden_by_couple := false
var _hide_t := 0.0
var acting := false          # the current pose is a reaction to a dialog line (Acting), not a cutscene pose
var umbrella := false
var _umb: Sprite2D
const CFW := 80              # couple frame width (world px); FH is the same
# x of this character inside the pair frame, per dir (down, left, right, up), world px from the centre
const COUPLE_X := {"arland": [10.4, 6.7, 6.7, -10.4], "sofia": [-10.4, -9.8, -3.6, 10.4]}
static var _puff_tex: Texture2D

const STYLES := {
	"arland": [1.06, 1.15, .95, 1.0, .7, 1.0], "sofia": [.96, .82, .72, .85, 2.2, 1.0],
	"raka": [1.03, .74, .75, .92, 1.0, 1.03], "rini": [1.08, .86, .83, .80, 3.5, 1.0],
	"sari": [.80, .34, .36, .63, 5.0, .95], "melati": [.92, .65, .60, .80, 2.1, 1.02],
	"tigor": [.92, .53, .57, 1.0, 4.8, 1.10], "laras": [.92, .45, .45, .62, 1.7, .99],
	"dito": [1.23, 1.50, 1.19, 1.15, 2.5, .98], "wulan": [.88, .60, .55, .70, 4.2, 1.0],
}


func setup(id: String) -> Actor:
	character = id
	var s: Array = STYLES.get(id, [1.0, 1.0, 1.0, 1.0, float(abs(id.hash()) % 60) / 10.0, 1.0])
	style = {"cadence": s[0], "bounce": s[1], "sway": s[2], "breathing": s[3], "phase": s[4], "scale": s[5]}
	life = randf() * 10.0
	_shadow = Sprite2D.new()
	_shadow.texture = load("res://assets/fx/contact_shadow_v37.png") if ResourceLoader.exists("res://assets/fx/contact_shadow_v37.png") else null
	_shadow.modulate = Color(1, 1, 1, 0.9)
	_shadow.set_meta("flat", true)
	add_child(_shadow)
	_sprite = Sprite2D.new()
	_sprite.centered = false
	add_child(_sprite)
	if _shadow.texture:
		_shadow.scale = Vector2(26.0 / _shadow.texture.get_width(), 10.0 / _shadow.texture.get_height())
	_umb = Sprite2D.new()
	_umb.visible = false
	_umb.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	add_child(_umb)
	_emote_sprite = Sprite2D.new()
	_emote_sprite.visible = false
	_emote_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_emote_sprite)
	_update_frame()
	return self


func set_pose(p: String, seconds: float, is_acting := false) -> void:
	pose = p; pose_time = 0.0; pose_dur = seconds; acting = is_acting


func clear_pose() -> void:
	pose = null; pose_time = 0.0; pose_dur = 0.0; acting = false


## U3b: draw the couple together ("hand" / "hug") or go back to the single sprite (""). seconds > 0
## ends it by itself. Only Arland and Sofia have couple sheets.
func set_couple(kind: String, seconds := 0.0, dx := 0.0, row := -1) -> void:
	couple = kind if character in COUPLE_X else ""
	couple_time = seconds; couple_dx = dx; couple_dir = row


## Hidden while the other half of the couple draws the pair (a hug), back after `seconds`.
func hide_for(seconds: float) -> void:
	hidden_by_couple = true; _hide_t = seconds


func set_umbrella(on: bool) -> void:
	if on == umbrella:
		return
	umbrella = on
	if on and _umb.texture == null:
		var i := absi(character.hash()) % 4
		_umb.texture = Data.tex("fx/umbrella_%d.png" % i)


func show_emote(e: String, seconds: float) -> void:
	emote = e; emote_time = seconds; _emote_dur = maxf(0.2, seconds)
	_emote_sprite.texture = Data.tex("ui/emote_%s.png" % e)


func face_to(other: Node2D) -> void:
	if other != null:
		face(other.position.x - position.x, other.position.y - position.y)


func _sheet(name: String) -> Dictionary:
	if _sheets.has(name):
		return _sheets[name]
	var out := {}
	for k in [2, 1]:
		var p := "res://assets/characters/%s/%s%s.png" % [character, name, "@2x" if k == 2 else ""]
		if ResourceLoader.exists(p):
			var t: Texture2D = load(p)
			out = {"tex": t, "k": k, "cols": t.get_width() / (FW * k), "rows": t.get_height() / (FH * k)}
			break
	_sheets[name] = out
	return out


func face(dx: float, dy: float) -> void:
	if absf(dx) + absf(dy) < 0.0001:
		return
	var nf := posmod(int(round(atan2(-dx, dy) / (PI / 4.0))), 8)
	if nf != facing8:
		turn_impulse = minf(.9, turn_impulse + .35)
		_squash_v += 0.22
	facing8 = nf
	if absf(dx) > absf(dy):
		dir = DIR_LEFT if dx < 0 else DIR_RIGHT
	elif dy != 0:
		dir = DIR_UP if dy < 0 else DIR_DOWN


func dir_name() -> String:
	return ["down", "left", "right", "up"][dir]


static func dir_of(s: String) -> int:
	return {"left": DIR_LEFT, "right": DIR_RIGHT, "up": DIR_UP}.get(s, DIR_DOWN)


func _process(delta: float) -> void:
	var dt := clampf(delta, 0.0, 0.08)
	life += dt
	motion_blend = clampf(motion_blend + ((1.0 if walking else 0.0) - motion_blend) * (1.0 - exp(-dt * (12.0 if walking else 9.5))), 0, 1)
	turn_impulse = maxf(0.0, turn_impulse - dt * 3.8)
	if walking:
		anim = fmod(anim + dt * (32.0 if sprinting else 24.0) * style.cadence, 24.0)
	# start / stop: a small stretch when setting off, a squash when stopping, spring back
	if walking != _was_walking:
		_squash_v += -0.9 if not walking else 0.6
		_was_walking = walking
	_squash_v += (1.0 - squash) * 180.0 * dt
	_squash_v *= exp(-dt * 14.0)
	squash = clampf(squash + _squash_v * dt, 0.9, 1.08)
	# lean into a run (sideways views lean along the motion, front/back views barely)
	var want_lean := 0.0
	if walking and sprinting:
		want_lean = 0.09 if dir == DIR_RIGHT else -0.09 if dir == DIR_LEFT else 0.0
	lean = lerpf(lean, want_lean, 1.0 - exp(-dt * 10.0))
	# dust puffs while running, or soft rain-puddle splashes whenever walking in the rain
	var step := int(anim / 6.0)
	if walking and step != _last_step and (sprinting or in_rain):
		_spawn_puff(in_rain and not sprinting)
	_last_step = step
	_update_puffs(dt)
	_update_couple_hearts(dt)
	if emote_time > 0:
		emote_time -= dt
		if emote_time <= 0:
			emote = null
	if _hide_t > 0.0:
		_hide_t -= dt
		if _hide_t <= 0.0:
			hidden_by_couple = false; _hide_t = 0.0
	if couple_time > 0.0:
		couple_time -= dt
		if couple_time <= 0.0:
			couple = ""; couple_time = 0.0
	if pose != null:
		pose_time += dt
		if walking and pose != "hold_l" and pose != "hold_r":
			clear_pose()
		elif pose_dur > 0 and pose_time >= pose_dur:
			clear_pose()
	_update_frame()


func _update_frame() -> void:
	if couple != "" and _couple_frame():
		return
	var eight := character == "arland" or character == "sofia"
	var vdir8: int = facing8 if (facing8 & 1) == 1 else [0, 2, 6, 4][dir]
	var sh: Dictionary
	var row: int
	var col: int
	if eight:
		sh = _sheet("walk_8dir_v53" if walking else "idle_8dir_v53")
		if walking and sprinting:
			var rs := _sheet("run_8dir_v53")        # U3b: a real run cycle when it exists
			if not rs.is_empty():
				sh = rs
		row = vdir8
	else:
		sh = _sheet("walk_v53" if walking else "idle_v53")
		row = dir
	if sh.is_empty():
		sh = _sheet("walk")
		row = dir
	if sh.is_empty():
		return
	col = posmod(int(anim * sh.cols / 24.0) if walking and sh.cols < 24 else int(anim) if walking else int((life + style.phase) * 3.0), sh.cols)
	var pi: int = POSES.find(pose) if pose != null else -1
	if pi >= 0:
		var ps := _sheet("poses_v53")
		if ps.is_empty():
			ps = _sheet("poses")
		if not ps.is_empty() and pi < ps.rows:
			var anim_pose: bool = pose in ["wave", "cheer", "hug", "lean", "photo", "highfive", "dance", "read", "water", "sweep"] or (pose in ["hold_l", "hold_r"] and walking)
			var f := (int((anim if walking else pose_time) * 4.0) & 1) if anim_pose else 0
			if pi >= 16:                                  # U3b emotions breathe slowly between 2 frames
				f = int(pose_time * 1.6) & 1
			sh = ps; row = pi; col = clampi(dir, 0, 3) * 2 + f
	var k: int = sh.k
	_sprite.texture = sh.tex
	_sprite.region_enabled = true
	_sprite.region_rect = Rect2(col * FW * k, mini(row, sh.rows - 1) * FH * k, FW * k, FH * k)
	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS if k == 2 else CanvasItem.TEXTURE_FILTER_NEAREST
	var sc: float = style.scale / k
	# gait: two steps per cycle, bounce + side sway (same numbers as the Java build)
	var lift := 0.0
	var dx := 0.0
	var gait := sin(anim * PI / 6.0)
	if walking:
		lift += absf(gait) * (2.2 if sprinting else 1.4) * motion_blend * style.bounce
		dx += gait * (-0.8 if dir == DIR_LEFT else 0.8 if dir == DIR_RIGHT else 0.0) * motion_blend * style.sway
		dx += (-1.6 if facing8 in [1, 3] else 1.6 if facing8 in [5, 7] else 0.0) * motion_blend
	else:
		lift += maxf(0.0, sin((life + style.phase) * 2.12 * style.breathing)) * .65 * style.bounce
	if pose != null and pi < 0:     # procedural gestures
		var t := pose_time
		match pose:
			"laugh": lift = absf(sin(t * 12.0)) * 2.5
			"surprised": lift = sin(t / 0.35 * PI) * 7.0 if t < 0.35 else 0.0
			"jump": lift = absf(sin(t * 6.0)) * 8.0
			"nod": lift = -absf(sin(t * 9.0)) * 1.5
			"shake": dx = sin(t * 30.0) * 1.5 * maxf(0.0, 1.0 - t)
			"shy": dx = sin(t * 3.5) * 0.85; lift = -1.0
			"excited": lift = absf(sin(t * 11.0)) * 4.8
			"ponder": dx = sin(t * 1.9) * 0.7; lift = sin(t * 2.2) * 0.45
	if pose != null and pi >= 16:   # U3b emotions: the sheet pose plus a little motion that sells it
		var t2 := pose_time
		match pose:
			"senang": lift += absf(sin(t2 * 7.0)) * 2.2 * maxf(0.0, 1.0 - t2 * 0.5)
			"malu": dx += sin(t2 * 3.0) * 0.9
			"sedih": lift -= minf(1.2, t2 * 2.0)
			"marah": dx += sin(t2 * 26.0) * 0.8 * maxf(0.0, 1.0 - t2 * 0.8)
			"kaget": lift += sin(t2 / 0.3 * PI) * 6.0 if t2 < 0.3 else 0.0
	if pose == null:
		dx += sin(life * 5.0 + style.phase) * turn_impulse * 1.5
	# squash keeps the feet planted and the width roughly constant in volume; subtle idle breathing
	var br_rate: float = float(style.breathing)
	var breath: float = 0.0 if walking else (sin((life + float(style.phase)) * 2.12 * br_rate) * 0.015 * br_rate)
	var sy: float = squash + breath
	var sx: float = 1.0 + (1.0 - squash) * 0.6 - breath * 0.45
	_sprite.scale = Vector2(sc * sx, sc * sy)
	_sprite.rotation = lean
	var fw: float = FW * style.scale * sx
	var fh: float = FH * style.scale * sy
	var foot := Vector2(dx, 1.0 - lift)
	_sprite.position = foot - Vector2(fw / 2.0, fh).rotated(lean)
	if _shadow.texture:
		var sk := 1.0 - minf(0.4, lift / 20.0)
		_shadow.scale = Vector2(28.0 * sk / _shadow.texture.get_width(), 11.5 / _shadow.texture.get_height())
		_shadow.modulate.a = (0.76 if in_rain else 0.95) * sk
		_shadow.position = Vector2(0, 1)
	modulate.a = 0.0 if hidden_by_couple else alpha
	_place_umbrella(dx, lift, fh)
	_emote_sprite.visible = emote != null and _emote_sprite.texture != null
	if _emote_sprite.visible:
		var age := maxf(0.0, _emote_dur - emote_time)
		var pop := minf(1.0, age / 0.16)
		if age < 0.24:
			pop += sin(clampf(age / 0.24, 0.0, 1.0) * PI) * 0.18
		var fade := clampf(emote_time / 0.25, 0.0, 1.0)
		var bob := sin(life * 5.2) * 1.8
		var tw := _emote_sprite.texture.get_width()
		_emote_sprite.scale = Vector2(22.0 / tw, 22.0 / tw) * pop
		_emote_sprite.modulate.a = fade
		_emote_sprite.position = Vector2(0, -FH * style.scale - 13 - lift + bob)


## U3b: the pair sprite. Returns false when the sheet is missing (falls back to the single sprite).
func _couple_frame() -> bool:
	var name := "hug" if couple == "hug" else ("hand_walk" if walking else "hand_idle")
	var key := "couple/" + name
	var sh: Dictionary = _sheets.get(key, {})
	if sh.is_empty():
		var path := "res://assets/characters/couple/%s@2x.png" % name
		if not ResourceLoader.exists(path):
			return false
		var t: Texture2D = load(path)
		sh = {"tex": t, "k": 2, "cols": t.get_width() / (CFW * 2), "rows": t.get_height() / (FH * 2)}
		_sheets[key] = sh
	var d := couple_dir if couple_dir >= 0 else dir
	var col := 0
	if walking and couple == "hand":
		col = posmod(int(anim / 2.0), sh.cols)
	else:
		col = int((life + style.phase) * (0.9 if couple == "hug" else 1.4)) % sh.cols
	var k: int = sh.k
	_sprite.texture = sh.tex
	_sprite.region_enabled = true
	_sprite.region_rect = Rect2(col * CFW * k, mini(d, sh.rows - 1) * FH * k, CFW * k, FH * k)
	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var lift := 0.0
	if walking:
		lift = absf(sin(anim * PI / 6.0)) * 1.0 * motion_blend
	var sc := 1.0 / k
	_sprite.scale = Vector2(sc, sc)
	_sprite.rotation = 0.0
	var own: float = COUPLE_X[character][d] if couple == "hand" else 0.0
	_sprite.position = Vector2(-CFW / 2.0 - own + couple_dx, 1.0 - lift - FH)
	if _shadow.texture:
		_shadow.scale = Vector2(56.0 / _shadow.texture.get_width(), 14.0 / _shadow.texture.get_height())
		_shadow.modulate.a = 0.78 if in_rain else 0.95
		_shadow.position = Vector2(couple_dx - own, 1)
	modulate.a = alpha
	_place_umbrella(couple_dx - own, lift, FH)
	_emote_sprite.visible = false
	return true


func _place_umbrella(dx: float, lift: float, fh: float) -> void:
	_umb.visible = umbrella and _umb.texture != null and not hidden_by_couple
	if not _umb.visible:
		return
	var tw := float(_umb.texture.get_width())
	var w := 68.0 if couple != "" else 46.0          # one big umbrella over the pair
	_umb.scale = Vector2(w / tw, w / tw)
	_umb.position = Vector2(dx, -fh * 0.96 - lift + sin(life * 2.3) * 0.6)


static func puff_color_for(kind: String, rain_splash := false) -> Color:
	if rain_splash:
		return Color(0.76, 0.88, 1.0, 0.72)
	match kind:
		"grass": return Color(0.74, 0.84, 0.62, 0.72)
		"wood": return Color(0.84, 0.76, 0.64, 0.58)
		"gravel": return Color(0.76, 0.72, 0.68, 0.78)
	return Color(0.82, 0.76, 0.66, 0.78)


func _spawn_puff(rain_splash := false) -> void:
	if _puff_tex == null:
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 0.9)); g.set_color(1, Color(1, 1, 1, 0))
		var gt := GradientTexture2D.new()
		gt.gradient = g; gt.fill = GradientTexture2D.FILL_RADIAL
		gt.fill_from = Vector2(0.5, 0.5); gt.fill_to = Vector2(1.0, 0.5)
		gt.width = 32; gt.height = 32
		_puff_tex = gt
	var n := Sprite2D.new()
	n.texture = _puff_tex
	n.set_meta("flat", true)
	n.show_behind_parent = true
	add_child(n)
	var side := -6.0 if (_last_step % 2) == 0 else 6.0
	var col := puff_color_for(ground_kind, rain_splash or in_rain)
	_puffs.append({"node": n, "pos": position + Vector2(side, -1), "t": 0.0, "col": col, "rain": rain_splash or in_rain})


func _update_puffs(dt: float) -> void:
	for i in range(_puffs.size() - 1, -1, -1):
		var p: Dictionary = _puffs[i]
		p.t += dt
		var n: Sprite2D = p.node
		var dur := 0.36 if bool(p.get("rain", false)) else 0.5
		if p.t > dur:
			n.queue_free()
			_puffs.remove_at(i)
			continue
		var k: float = p.t / dur
		n.position = p.pos - position + Vector2(0, -k * (1.8 if bool(p.get("rain", false)) else 3.0))
		var sz := (6.0 + 13.0 * k) if bool(p.get("rain", false)) else (8.0 + 14.0 * k)
		n.scale = Vector2(sz, sz * 0.6) / 32.0
		var c: Color = p.get("col", Color(0.8, 0.74, 0.64, 0.8))
		n.modulate = Color(c.r, c.g, c.b, c.a * (1.0 - k))


func _update_couple_hearts(dt: float) -> void:
	if couple == "hand":
		_heart_t -= dt * (1.35 if walking else 0.7)
		if _heart_t <= 0.0:
			_heart_t = randf_range(2.4, 4.0)
			_spawn_heart()
	for i in range(_hearts.size() - 1, -1, -1):
		var h: Dictionary = _hearts[i]
		h.t = float(h.t) + dt
		var n: Sprite2D = h.node
		var dur: float = float(h.dur)
		if float(h.t) >= dur:
			n.queue_free()
			_hearts.remove_at(i)
			continue
		var k: float = float(h.t) / dur
		var sway: float = sin(float(h.t) * 3.8 + float(h.ph)) * 5.0
		n.position = Vector2(float(h.x0) + sway, -FH * 0.92 - k * 28.0)
		var sc: float = (0.45 + 0.55 * minf(1.0, k * 4.0)) * (1.0 - 0.25 * k) * 0.55
		n.scale = Vector2(sc, sc)
		n.modulate = Color(1.0, 0.72, 0.84, sin(k * PI) * 0.88)


func _spawn_heart() -> void:
	if _heart_tex == null:
		var img := Image.create(24, 24, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		for py in 24:
			for px in 24:
				var x: float = (float(px) - 11.5) / 8.2
				var y: float = -(float(py) - 12.2) / 8.2
				var eq: float = pow(x * x + y * y - 1.0, 3.0) - x * x * y * y * y
				if eq <= 0.0:
					img.set_pixel(px, py, Color(1.0, 0.86, 0.92, 1.0))
		_heart_tex = ImageTexture.create_from_image(img)
	var n := Sprite2D.new()
	n.texture = _heart_tex
	n.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	add_child(n)
	_hearts.append({"node": n, "x0": randf_range(-10.0, 10.0), "t": 0.0, "dur": 1.65, "ph": randf() * TAU})
