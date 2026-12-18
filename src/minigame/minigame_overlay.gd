class_name MinigameOverlay
extends Control
## Minigame frame: title, hint, quit button, result screen (port of MinigameOverlay.java).
## Calls done(score) with -1 when the player quits.

var game: Minigame
var _cb: Callable
var _title := ""
var _desc := ""
var _result := false
var _quit: Button
var _done: Button
var px := 0.0
var py := 0.0
var pw := 0.0
var ph := 0.0
var _open_t := 0.0
var _prev_score := 0
var _combo := 0
var _combo_t := 0.0
var _flash := 0.0
var _particles: Array = []    # [{x, y, vx, vy, sz, rot, vrot, col, t, dur, star}]
var _popups: Array = []       # [{x, y, text, col, t, dur}]
var _ripples: Array = []      # [{x, y, t, dur}]
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS   # board art keeps its smooth scaling
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	_quit = UiTheme.button("Keluar", 19)
	_quit.pressed.connect(func(): _finish(-1))
	add_child(_quit)
	_done = UiTheme.button("Lanjut", 24, true)
	_done.pressed.connect(func(): _finish(game.score))
	add_child(_done)
	resized.connect(func():
		if visible and game != null:
			_layout())


func active() -> bool:
	return visible


func open(id: String, cfg: Dictionary, route: String, done: Callable) -> void:
	_cb = done
	game = Games.create(str(cfg.get("type", id)))
	game.init(cfg, route)
	_title = str(cfg.get("title", "Minigame"))
	_desc = str(cfg.get("desc", ""))
	_result = false
	_open_t = 0.0
	_prev_score = game.score
	_combo = 0
	_combo_t = 0.0
	_flash = 0.0
	_particles.clear()
	_popups.clear()
	_ripples.clear()
	_rng.randomize()
	visible = true
	_layout()


func _finish(score: int) -> void:
	visible = false
	var c := _cb
	_cb = Callable()
	if c.is_valid():
		c.call(score)


func _layout() -> void:
	var W := size.x
	var H := size.y
	pw = minf(980, W - 40); ph = minf(640, H - 40); px = (W - pw) / 2; py = (H - ph) / 2
	game.x = px + 24; game.y = py + 24; game.w = pw - 48; game.h = ph - 150
	game.screen_h = H
	# Java y-up rects -> Godot y-down
	_quit.position = Vector2(px + pw - 160, H - (py + ph - 76) - 56); _quit.size = Vector2(140, 56)
	_done.position = Vector2(px + (pw - 260) / 2, H - (py + 30) - 66); _done.size = Vector2(260, 66)
	_quit.visible = not _result
	_done.visible = _result


func _process(dt: float) -> void:
	if not visible or game == null:
		return
	_open_t = minf(1.0, _open_t + dt * 5.0)
	_flash = maxf(0.0, _flash - dt * 3.2)
	if _combo_t > 0.0:
		_combo_t = maxf(0.0, _combo_t - dt)
		if _combo_t <= 0.0:
			_combo = 0
	game.update(dt)
	if game.score > _prev_score:
		var delta_s: int = game.score - _prev_score
		_prev_score = game.score
		_combo += 1
		_combo_t = 2.6
		_flash = 0.85
		var cx: float = px + pw * 0.5
		var cy: float = size.y - (py + ph - 128.0)
		_spawn_burst(cx, cy, mini(18, 8 + _combo * 2), false)
		var label_txt: String = "+%d  ·  Kombo x%d!" % [delta_s, _combo] if _combo >= 2 else "+%d" % delta_s
		_popups.append({"x": cx, "y": cy, "text": label_txt, "col": UiTheme.GOLD if _combo >= 2 else UiTheme.CREAM, "t": 0.0, "dur": 1.1})
	if game.finished and not _result:
		_result = true
		_flash = 1.0
		_spawn_burst(px + pw * 0.5, size.y - (py + ph * 0.55), 42, true)
		Audio.sfx("sparkle", 0.65)
		_layout()
		_done.grab_focus.call_deferred()
	_tick_fx(dt)
	queue_redraw()


func _spawn_burst(cx: float, cy: float, count: int, celebrate: bool) -> void:
	var palette := [UiTheme.GOLD, UiTheme.GEM, Color("8fd3fe"), Color("a6e8a4"), Color("ffd4e5")]
	for _i in count:
		var ang: float = _rng.randf_range(0.0, TAU)
		var spd: float = _rng.randf_range(90.0, 290.0 if celebrate else 190.0)
		_particles.append({
			"x": cx + _rng.randf_range(-24.0, 24.0),
			"y": cy + _rng.randf_range(-14.0, 14.0),
			"vx": cos(ang) * spd,
			"vy": sin(ang) * spd - (110.0 if celebrate else 70.0),
			"sz": _rng.randf_range(4.0, 8.5),
			"rot": _rng.randf_range(0.0, TAU),
			"vrot": _rng.randf_range(-6.0, 6.0),
			"col": palette[_rng.randi() % palette.size()],
			"t": 0.0,
			"dur": _rng.randf_range(0.75, 1.45 if celebrate else 1.0),
			"star": _rng.randf() < 0.4,
		})


func _tick_fx(dt: float) -> void:
	for i in range(_particles.size() - 1, -1, -1):
		var pt: Dictionary = _particles[i]
		pt.t = float(pt.t) + dt
		if float(pt.t) >= float(pt.dur):
			_particles.remove_at(i)
			continue
		pt.x = float(pt.x) + float(pt.vx) * dt
		pt.y = float(pt.y) + float(pt.vy) * dt
		pt.vy = float(pt.vy) + 340.0 * dt
		pt.rot = float(pt.rot) + float(pt.vrot) * dt
	for i in range(_popups.size() - 1, -1, -1):
		var pop: Dictionary = _popups[i]
		pop.t = float(pop.t) + dt
		pop.y = float(pop.y) - 38.0 * dt
		if float(pop.t) >= float(pop.dur):
			_popups.remove_at(i)
	for i in range(_ripples.size() - 1, -1, -1):
		var rp: Dictionary = _ripples[i]
		rp.t = float(rp.t) + dt
		if float(rp.t) >= float(rp.dur):
			_ripples.remove_at(i)


func _gui_input(e: InputEvent) -> void:
	if _result:
		return
	var pos = null
	if e is InputEventScreenTouch and e.pressed:
		pos = e.position
	elif e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT and not DisplayServer.is_touchscreen_available():
		pos = e.position
	if pos != null:
		_ripples.append({"x": pos.x, "y": pos.y, "t": 0.0, "dur": 0.32})
		game.tap(pos.x, size.y - pos.y)
		accept_event()


func _unhandled_key_input(e: InputEvent) -> void:
	if not visible or not (e is InputEventKey) or not e.pressed:
		return
	var k: int = e.keycode
	if k >= KEY_1 and k <= KEY_9:
		if not _result:
			game.key(k - KEY_1)
	elif k == KEY_SPACE or k == KEY_ENTER:
		if _result:
			_finish(game.score)
		else:
			game.key(99)
	elif k == KEY_ESCAPE and not _result:
		_finish(-1)
	get_viewport().set_input_as_handled()


func _draw() -> void:
	if game == null:
		return
	var H := size.y
	var ease_in: float = 1.0 - pow(1.0 - _open_t, 3.0)
	draw_rect(Rect2(Vector2.ZERO, size), Color(UiTheme.BG, 0.72 * ease_in))
	var win_r := Rect2(px, H - py - ph + (1.0 - ease_in) * 18.0, pw, ph)
	UiTheme.window().draw(get_canvas_item(), win_r)
	if _flash > 0.01:
		draw_rect(win_r.grow(-4.0), Color(UiTheme.GOLD, 0.14 * _flash), false, 3.0)
	game.canvas = self
	game.text(_title, px + 28, py + ph - 24, UiTheme.CREAM, 0.55, "left", 0, "title")
	game.text(_desc, px + 28, py + ph - 84, UiTheme.LAVENDER, 0.75, "left", pw - 220)
	if _result:
		game.text("★ " + game.result_text, px, py + ph / 2 + 40, UiTheme.GOLD, 0.45, "center", pw, "title")
	else:
		game.draw()
	for rp in _ripples:
		var k: float = float(rp.t) / float(rp.dur)
		draw_arc(Vector2(float(rp.x), float(rp.y)), 8.0 + k * 28.0, 0.0, TAU, 18, Color(UiTheme.GOLD, (1.0 - k) * 0.55), 2.0)
	for pt in _particles:
		var k2: float = float(pt.t) / float(pt.dur)
		var c: Color = pt.col
		var ca := Color(c.r, c.g, c.b, 1.0 - k2 * k2)
		var sz: float = float(pt.sz) * (1.0 - 0.35 * k2)
		draw_set_transform(Vector2(float(pt.x), float(pt.y)), float(pt.rot))
		if bool(pt.star):
			draw_rect(Rect2(-sz * 0.65, -sz * 0.22, sz * 1.3, sz * 0.44), ca)
			draw_rect(Rect2(-sz * 0.22, -sz * 0.65, sz * 0.44, sz * 1.3), ca)
		else:
			draw_rect(Rect2(-sz * 0.5, -sz * 0.32, sz, sz * 0.64), ca)
		draw_set_transform(Vector2.ZERO)
	for pop in _popups:
		var k3: float = float(pop.t) / float(pop.dur)
		var pc: Color = pop.col
		var f := UiTheme.font("bold")
		draw_string(f, Vector2(float(pop.x) - 80.0, float(pop.y)), str(pop.text), HORIZONTAL_ALIGNMENT_CENTER, 160.0, 22, Color(pc.r, pc.g, pc.b, clampf(1.0 - k3 * k3, 0.0, 1.0)))
