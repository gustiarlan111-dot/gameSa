class_name Game
extends Node
## One play session: world + quest engine + action runner + dialogue + cutscenes + interaction.
## Port of screens/GameScreen.java and PlayerController/TownDirector (story parts). Implements the
## ActionRunner presenter and the Cutscene host.

signal idle
signal quit_to_title
signal replay_requested(progress: Progress)

var p: Progress
var engine: QuestEngine
var runner: ActionRunner
var world: World
var cine: Cutscene
var dialog: DialogBox
var replay := false

var _ui: CanvasLayer
var _overlay: CutsceneOverlay
var _toast: Label
var _toast_time := 0.0
var hud: Hud
var controls: TouchControls
var pause: PauseMenu
var settings: SettingsMenu       # V8: graphics / audio / controls window, opened from the pause menu
var minigame: MinigameOverlay
var puzzle: PuzzleOverlay
var shop: ShopOverlay
var book: MemoryBook
var romance: RomanceOverlay
var _clock_acc := 0.0
var _prompt: PanelContainer
var _prompt_label: Label
var _card: Control
var _card_done: Callable
var _fade: ColorRect
var _target := {}                 # {kind, data, x, y, label}
var _spawned := {}                # cutscene extras
var _markers := {}                # interactable id -> Node2D
var _time := 0.0
var atmosphere: Atmosphere
var view3d: WorldView3D
var stage: RenderStage                    # U1: null when the world draws natively
var _fps_label: Label
var npc_life: NpcLife           # U3b: neighbour chatter bubbles, umbrellas, lightning flinch
var confirm: ConfirmBox
var _clock_step := ""
var _sound_clock := 0.0
var _step_clock := 0.0
var _autosave_acc := 0.0


func setup(progress: Progress, is_replay := false) -> Game:
	p = progress
	replay = is_replay
	return self


func _ready() -> void:
	engine = QuestEngine.new(p, replay)
	engine.both_routes_completed = SaveStore.both_completed("C06")
	runner = ActionRunner.new(engine, self)
	world = World.new()
	# U1: on 2x screens the world lives in a SubViewport (render_stage.gd): full size on Tinggi/Ultra,
	# the design size on Sedang/Rendah; the UI always stays native
	if RenderStage.wanted(Vector2(get_window().size)):
		stage = RenderStage.new()
		add_child(stage)
		stage.viewport.add_child(world)
	else:
		add_child(world)
	cine = Cutscene.new()
	cine.host = self
	world.add_child(cine)
	world.cine = cine
	world.door_touched.connect(_on_door)
	atmosphere = Atmosphere.new()
	atmosphere.world = world
	world.atmo = atmosphere
	world.add_child(atmosphere)
	_build_ui()
	world.flags = p.flags
	world.start(p.route, p.area, Vector2(p.x, p.y), p.dir)
	world.partner_mode = 2 if p.companion else 0
	view3d = WorldView3D.new()
	view3d.world = world
	view3d.atmosphere = atmosphere
	world.get_parent().add_child(view3d)
	npc_life = NpcLife.new().setup(self)
	_ui.add_child(npc_life)
	_ui.move_child(npc_life, 0)          # under the HUD, dialog and menus
	_after_enter(false)


func _build_ui() -> void:
	_ui = CanvasLayer.new()
	_ui.layer = 2
	add_child(_ui)
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST     # crisp pixel UI frames
	_ui.add_child(root)
	_overlay = CutsceneOverlay.new()
	_overlay.cine = cine
	cine.overlay = _overlay
	root.add_child(_overlay)
	hud = Hud.new()
	root.add_child(hud)
	controls = TouchControls.new()
	root.add_child(controls)
	controls.action_pressed.connect(func():
		if dialog.active:
			dialog.advance()
		else:
			interact())
	controls.pause_pressed.connect(open_pause)
	controls.book_pressed.connect(open_book)
	# interaction prompt (bottom centre)
	_prompt = PanelContainer.new()
	var pp: StyleBoxTexture = UiTheme.button_box("accent").duplicate()
	pp.content_margin_left = 22; pp.content_margin_right = 22; pp.content_margin_top = 9; pp.content_margin_bottom = 12
	_prompt.add_theme_stylebox_override("panel", pp)
	_prompt_label = UiTheme.label("", 17, UiTheme.TEXT, "bold")
	_prompt_label.add_theme_color_override("font_outline_color", UiTheme.EDGE)
	_prompt_label.add_theme_constant_override("outline_size", 3)
	_prompt.add_child(_prompt_label)
	_prompt.visible = false
	root.add_child(_prompt)
	# U1: frame counter (Pengaturan → Penghitung FPS), with the size the world is drawn at
	_fps_label = UiTheme.label("", 14, UiTheme.TEXT, "bold")
	_fps_label.add_theme_color_override("font_outline_color", UiTheme.EDGE)
	_fps_label.add_theme_constant_override("outline_size", 3)
	_fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps_label.visible = false
	root.add_child(_fps_label)
	# toast
	_toast = UiTheme.label("", 18, UiTheme.TEXT, "bold")
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.add_theme_color_override("font_outline_color", UiTheme.EDGE)
	_toast.add_theme_constant_override("outline_size", 3)
	_toast.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.45))
	_toast.add_theme_constant_override("shadow_offset_y", 2)
	_toast.set_anchors_preset(Control.PRESET_CENTER_TOP)
	var tst: StyleBoxTexture = UiTheme.button_box("plain").duplicate()
	tst.modulate_color = Color(1, 1, 1, 0.92)
	tst.content_margin_left = 20; tst.content_margin_right = 20; tst.content_margin_top = 8; tst.content_margin_bottom = 11
	_toast.add_theme_stylebox_override("normal", tst)
	root.add_child(_toast)
	# dialogue
	dialog = DialogBox.new()
	root.add_child(dialog)
	dialog.line_shown.connect(_on_line)
	dialog.choice_made.connect(_on_choice)
	minigame = MinigameOverlay.new()
	root.add_child(minigame)
	puzzle = PuzzleOverlay.new()
	root.add_child(puzzle)
	confirm = ConfirmBox.new()
	root.add_child(confirm)
	shop = ShopOverlay.new()
	shop.engine = engine
	root.add_child(shop)
	romance = RomanceOverlay.new()
	romance.engine = engine
	root.add_child(romance)
	book = MemoryBook.new()
	root.add_child(book)
	book.replay_requested.connect(func(ch: String):
		var rp := p.replay_from(ch)
		if rp == null:
			toast("Replay belum tersedia")
			return
		save_now()
		replay_requested.emit(rp))
	# fade + chapter card on top
	_fade = ColorRect.new(); _fade.color = Color(0.03, 0.02, 0.06, 0); _fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_fade)
	_card = Control.new(); _card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); _card.visible = false
	root.add_child(_card)
	pause = PauseMenu.new()
	root.add_child(pause)
	pause.resume.connect(func(): pause.visible = false; get_tree().paused = false)
	pause.save_requested.connect(func(): pause.set_status("Progress tersimpan" if save_now() else "Gagal menyimpan. Periksa ruang penyimpanan."))
	pause.quit_requested.connect(func():
		get_tree().paused = false
		if not replay:
			save_now()
		quit_to_title.emit())
	pause.process_mode = Node.PROCESS_MODE_ALWAYS
	pause.book_requested.connect(func():
		pause.visible = false
		get_tree().paused = false
		open_book())
	settings = SettingsMenu.new()
	root.add_child(settings)
	pause.settings_requested.connect(func(): settings.open())


## Called right after the game node enters the tree for a new game.
func begin_new_game() -> void:
	var l: Array = [{"do": "chapterCard", "chapter": engine.chapter()}]
	l.append_array(engine.resolve(engine.step().get("onStart", [])))
	runner.run(l)


func resume_game() -> void:
	toast(("Mode replay: progres tidak disimpan" if replay else "Cerita %s dimuat" % Routes.display(p.route)))
	runner.run(engine.on_enter_area(p.area))


# ------------------------------------------------------------------ frame
func _process(delta: float) -> void:
	_update_fps_label(delta)
	_time += delta
	var busy := dialog.active or minigame.visible or puzzle.visible or shop.visible or book.visible or romance.visible or confirm.visible or cine.active or runner.busy() or _card.visible or _fade.color.a > 0.02
	world.locked = busy
	world.input_vec = controls.vec if not busy else Vector2.ZERO
	world.sprint_held = controls.sprint
	world.hand_in_hand = p.holding_hands        # U3b: shown as one pair sprite (World._hand_walk)
	controls.visible = not cine.letterboxed()
	controls.set_talking(dialog.active)    # tapping the box advances; no stick/buttons over the text
	Audio.duck(dialog.active or cine.active)
	Audio.listen(world.player.position)
	_update_atmosphere()
	sync_clock_to_step()
	_sound_clock -= delta
	if _sound_clock <= 0 and not cine.active and not runner.busy():
		_sound_clock = 1.2
		sync_soundscape()
	if not busy:
		_tick_clock(delta)
		_footsteps(delta)
		if not replay:
			_autosave_acc += delta
			if _autosave_acc >= 90.0:
				_autosave_acc = 0
				save_now()
	world.talking_to = _target.get("npc_id", "") if dialog.active else ""
	p.x = world.player.position.x; p.y = world.player.position.y
	p.dir = world.player.dir_name()
	if not replay:
		p.play_seconds += delta
	if not busy:
		_find_target()
	_update_hud(delta, busy)
	for id in _markers:
		var m: Node2D = _markers[id]
		if m.has_meta("bob"):
			var bob := sin(_time * 2.4 + m.position.x) * 2.5
			for c in m.get_children():
				c.position.y = c.get_meta("y0", 0.0) + bob


## 1 real second = 1 game minute while exploring (WorldClock). The day ends at 02:00.
func _tick_clock(delta: float) -> void:
	if realm():
		return      # the clock stops in memory realms
	_clock_acc += delta
	while _clock_acc >= 1.0:
		_clock_acc -= 1.0
		p.minute += 1
		if p.minute % 10 == 0:
			refresh_npcs(true)
			sync_soundscape()
		if p.minute >= WorldClock.DAY_END:
			pass_out()
			break


var _step_t := 0.0
func _footsteps(delta: float) -> void:
	_step_t -= delta
	var pl := world.player
	if pl.walking:
		var hit := world.rustle(pl.position, delta)
		if hit != "":
			Audio.sfx(("rustle_bush" if hit == "bush" else "rustle_grass") + ("_b" if randf() < 0.5 else ""), 0.5)
	if pl.walking and _step_t <= 0:
		var stairs := world.on_stairs(pl.position)
		var snd := "step_stairs" if stairs else world.step_sound(pl.position)
		Audio.sfx(snd if snd != "" else Soundscape.footstep_for(p.area), 0.24 if stairs else 0.19)
		# on steps the feet land shorter and harder: a quicker, firmer rhythm
		_step_t = (0.2 if pl.sprinting else 0.3) if stairs else (0.22 if pl.sprinting else 0.35)


func _update_hud(delta: float, busy: bool) -> void:
	hud.refresh(engine, cine.letterboxed())
	_toast_time = maxf(0, _toast_time - delta)
	_toast.modulate.a = clampf(_toast_time * 2.0, 0, 1)
	_toast.position = Vector2(_ui.get_viewport().get_visible_rect().size.x / 2 - _toast.size.x / 2, hud.bottom() + 12)
	var show := not busy and not _target.is_empty()
	_prompt.visible = show
	if show:
		_prompt_label.text = "E / Ketuk  ·  " + str(_target.get("label", "Periksa"))
		var vs := _ui.get_viewport().get_visible_rect().size
		_prompt.position = Vector2(vs.x / 2 - _prompt.size.x / 2, vs.y - 92)


func _unhandled_input(event: InputEvent) -> void:
	if dialog.active:
		return
	if cine.active and event is InputEventKey:
		cine.fast = event.pressed and event.keycode == KEY_SPACE
		return
	if _card.visible and (event.is_action_pressed("ui_accept") or (event is InputEventMouseButton and event.pressed)):
		_finish_card()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_cancel") and not world.locked:
		open_pause()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and event.keycode == KEY_M and not world.locked:
		open_book()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_accept") or (event is InputEventKey and event.pressed and event.keycode == KEY_E):
		interact()
		get_viewport().set_input_as_handled()


func open_romance() -> void:
	var pl := world.player
	pl.face_to(world.partner); world.partner.face_to(pl)
	controls.reset()
	romance.open(p.area, func(acts: Array, msg: String):
		save_now()
		toast(msg)
		if msg.begins_with("Hadiah"):
			sfx("gift", 0.7)
			world.partner.show_emote("heart", 2.0)
			world.partner.set_pose("senang", 1.8, true)
		elif msg.begins_with("Kencan") or msg.begins_with("Momen"):
			sfx("heart", 0.7)
			world.player.show_emote("heart", 1.9)
			world.partner.show_emote("heart", 1.9)
		elif msg.begins_with("Aksi berdua") or msg.begins_with("Bergandengan"):
			sfx("hug", 0.6)
			world.player.show_emote("heart", 1.8)
			world.partner.show_emote("heart", 1.8)
		runner.run(acts))


func open_book() -> void:
	if world.locked:
		return
	controls.reset()
	book.open(p, replay)


func open_pause() -> void:
	if world.locked or pause.visible:
		return
	controls.reset()
	pause.open(p.dialogue_history)
	get_tree().paused = true


## Save the slot and fold its progress into global.json. Replays never save.
func save_now() -> bool:
	if replay:
		return false
	if not SaveStore.save_slot(p):
		toast("Gagal menyimpan! Periksa ruang penyimpanan.")
		return false
	var added = SaveStore.absorb_global(p)
	if added is Array:
		for id in added:
			toast("Prestasi terbuka: " + Achievements.name_of(id))
			Audio.sfx("sparkle", 0.6)
	return true


# ------------------------------------------------------------------ areas
func _on_door(d: Dictionary, old: Vector2) -> void:
	if world.locked:
		return
	var lock := engine.door_lock(d)
	if lock != "":
		toast(lock)
		sfx("soft_wrong")
		world.player.position = old
		world.door_cooldown = 1.2
		return
	_fade_through(func():
		_enter(str(d.get("to", "")), Vector2(float(d.get("tx", 0)), float(d.get("ty", 0))), str(d.get("dir", "down")), true),
		func(): runner.run(engine.on_enter_area(p.area)))


func _enter(area_id: String, pos: Vector2, facing: String, announce: bool) -> void:
	if Data.area(area_id).is_empty():
		area_id = Routes.room(p.route)
	if announce:
		sfx("door_open", 0.45)
	world.enter_area(area_id, pos, facing)
	p.area = area_id
	p.visited_areas[area_id] = true
	_after_enter(announce)


func _after_enter(_announce: bool) -> void:
	_spawned.clear()
	refresh_npcs()
	_build_markers()
	var a := world.area
	atmosphere.indoor = bool(a.get("indoor", false))
	atmosphere.ambient = str(a.get("ambient", "")) if a.get("ambient") != null else ""
	atmosphere.realm = realm()
	_update_atmosphere()
	sync_soundscape()


# ------------------------------------------------------------------ time, weather, light, sound
## Memory realms (dreamlike areas) stop the clock and keep their own light.
func realm() -> bool:
	return ["memory", "star", "tender"].has(str(world.area.get("music", "")))


func weather() -> String:
	var w := engine.weather_now()
	return "rain" if w == "hujan" or w == "storm" else w


## Effective light: the story step's tint when it has one, else the clock. a = strength.
func light_now() -> Color:
	var st := engine.step()
	if st.get("tint") != null:
		var c := Color(str(st.tint))
		return Color(c.r, c.g, c.b, float(st.get("tintAlpha", 0.25)))
	if realm():
		return Color(1, 1, 1, 0)
	var l := WorldClock.light(p.minute)
	return Color(l[0], l[1], l[2], l[3])


func _update_atmosphere() -> void:
	atmosphere.light = light_now()
	atmosphere.weather = weather()
	atmosphere.storm = atmosphere.weather == "rain" and (WorldClock.storm(p.day) or engine.step().get("weather") == "storm")
	atmosphere.minute = p.minute


func sync_soundscape() -> void:
	var a := world.area
	var st := engine.step()
	var areas: Array = st.get("musicAreas", [])
	var quest_music = st.get("music") if st.get("music") != null and (areas.is_empty() or areas.has(p.area)) else null
	Audio.music(Soundscape.music_for(p.area, a.get("music"), weather(), atmosphere.indoor, p.minute, quest_music))
	if Audio.area_sound.has_area(p.area):
		Audio.area(p.area, a, weather(), p.minute)
	else:
		Audio.area_stop()
		Audio.ambience(Soundscape.ambience_for(p.area, weather(), atmosphere.indoor, p.minute))


## Evening and night story steps move the clock forward (never back), so sky, HUD and NPCs agree.
func sync_clock_to_step() -> void:
	var st := engine.step()
	if st.is_empty() or st.get("id", p.step) == _clock_step:
		return
	_clock_step = str(st.get("id", p.step))
	if st.get("tint") == null or replay:
		return
	var c := Color(str(st.tint))
	var target := 20 * 60 if c.b > c.r else 17 * 60 + 30
	if p.minute < target:
		p.minute = target
		refresh_npcs()


func new_day(msg: String) -> void:
	p.day += 1
	p.minute = 7 * 60
	_clock_acc = 0
	refresh_npcs()
	sync_soundscape()
	var w := WorldClock.weather(p.day)
	toast("%s %s, hari ke-%d • %s" % [msg, WorldClock.day_name(p.day), p.day, w.capitalize()])
	save_now()


func bed_spot() -> Vector2:
	var b = world.area.get("bed")
	if b is Array and b.size() > 1:
		return Vector2(float(b[0]), float(b[1]))
	return Vector2(830 if p.route == "arland" else 130, 380)


func ask_sleep() -> void:
	var early := p.minute < 17 * 60
	confirm.ask("Tidur?", ("Masih %s. Tidur sampai besok pagi?" % WorldClock.hhmm(p.minute)) if early else "Istirahat sampai besok pagi. Progress tersimpan otomatis.",
		"Tidur", func(): _fade_through(func():
			world.player.dir = Actor.dir_of("down")
			new_day("Selamat pagi!"), Callable()), "Nanti")


func pass_out() -> void:
	var room := Routes.room(p.route)
	_fade_through(func():
		_enter(room, bed_spot_of(room) + Vector2(0, 50), "down", false)
		new_day("Kamu ketiduran sampai pagi..."), Callable())


func bed_spot_of(area_id: String) -> Vector2:
	var b = Data.area(area_id).get("bed")
	if b is Array and b.size() > 1:
		return Vector2(float(b[0]), float(b[1]))
	return Vector2(830 if p.route == "arland" else 130, 380)


## Town NPCs by schedule, and the partner when the active step places them in this area.
## `live` (the 10-minute clock tick while the player is here): V8 Living NPC 3.0 - someone whose
## schedule takes them elsewhere walks out through the door that leads there, and someone arriving
## comes in through a door and walks to their spot, instead of popping in or out in front of you.
var _npc_where := {}             # npc id -> area of its last schedule place (to pick the right door)


func refresh_npcs(live := false) -> void:
	var keep := {}
	for n in engine.town_npcs_now(p.area):
		var pl := engine.npc_place(n)
		var id: String = n.get("id", "?")
		keep[id] = true
		var home := Vector2(pl.x, pl.y)
		if not world.npcs.has(id):
			var from: String = str(_npc_where.get(id, ""))
			var door_pt = world.door_point(from, home) if live else null
			if door_pt != null and world.clear_path(door_pt, home):
				var a := world.add_npc(id, n.get("sprite", id), door_pt, pl.dir, pl.wander)
				var b: Dictionary = world.npc_brain[id]
				b.home = world.nearest_open(home); b.target = b.home; b.pause = 0.0
				world.npc_route(id, b.home)
				a.face(home.x - door_pt.x, home.y - door_pt.y)
			else:
				world.add_npc(id, n.get("sprite", id), home, pl.dir, pl.wander)
		else:
			var b: Dictionary = world.npc_brain[id]
			b.erase("leaving")
			b.home = world.nearest_open(home); b.target = b.home; b.radius = pl.wander
	for n in Data.quests.get("townNpcs", []):
		var pl2 := engine.npc_place(n)
		var nid: String = n.get("id", "?")
		var dest: String = str(pl2.get("area", "")) if not pl2.is_empty() else ""
		if live and world.npcs.has(nid) and not keep.has(nid) and not _spawned.has(nid):
			if not world.npc_leave(nid, dest):
				world.remove_npc(nid)
		_npc_where[nid] = dest if dest != "" else _npc_where.get(nid, "")
	for id in world.npcs.keys():
		if not keep.has(id) and not _spawned.has(id) and not world.npc_brain[id].has("leaving"):
			world.remove_npc(id)
	if world.partner_mode != 2:
		world.partner_mode = 0
		for n in engine.npcs(p.area):
			if n.who == world.partner.character:
				world.partner_mode = 1
				world.partner.position = Vector2(n.x, n.y)
				world.partner.dir = Actor.dir_of(n.dir)
				world.partner.facing8 = [0, 2, 6, 4][world.partner.dir]
				world.partner.walking = false
	world.partner.visible = world.partner_mode != 0


## Quest item sprites (bobbing) and ✦ markers for interactables in this area.
func _build_markers() -> void:
	for c in world.extras.get_children():
		c.queue_free()
	_markers.clear()
	var marker_tex := Data.tex("ui/marker.png")
	for it in engine.interactables(p.area) + engine.side_interactables(p.area):
		var n := Node2D.new()
		n.position = Vector2(float(it.get("x", 0)), float(it.get("y", 0)))
		var spr: Dictionary = it.get("sprite", {})
		if not spr.is_empty():
			var t := Data.tex(spr.get("image", ""))
			if t:
				n.position = Vector2(float(spr.get("x", n.position.x)), float(spr.get("y", n.position.y)))
				var s := Sprite2D.new()
				s.texture = t
				s.offset = Vector2(0, -t.get_height() / 2.0)
				# quest items are painted large (up to 192 px); show them at a readable world size
				var k := minf(1.0, 34.0 / maxf(t.get_width(), t.get_height()))
				s.scale = Vector2(k, k)
				s.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS if k < 1.0 else CanvasItem.TEXTURE_FILTER_NEAREST
				n.add_child(s)
				if bool(spr.get("bob", false)):
					n.set_meta("bob", true); n.set_meta("base", 0.0)
		if bool(it.get("marker", true)) and marker_tex and engine.interactables(p.area).has(it):
			var m := Sprite2D.new()
			m.texture = marker_tex
			var top := -40.0 if n.get_child_count() > 0 else -34.0
			m.position = Vector2(0, top)
			m.set_meta("y0", top)
			var iid := str(it.get("id", ""))
			m.modulate = Color(1, 0.85, 0.45) if (iid.begins_with("shard") or iid.begins_with("WE27_") or iid.begins_with("V50_")) else Color(0.97, 0.7, 0.83)
			n.add_child(m)
			if not n.has_meta("bob"):
				n.set_meta("bob", true); n.set_meta("base", top)
		if n.get_child_count() > 0:
			world.extras.add_child(n)
			_markers[str(it.get("id", ""))] = n
		else:
			n.free()


# ------------------------------------------------------------------ interaction
func _d(x: float, y: float) -> float:
	return world.player.position.distance_to(Vector2(x, y))


func _find_target() -> void:
	_target = {}
	var best := INF
	for it in engine.interactables(p.area):
		var d := _d(float(it.get("x", 0)), float(it.get("y", 0)))
		if d <= float(it.get("r", 64)) and d < best:
			best = d
			_target = {"kind": "quest", "data": it, "label": _label(it)}
	if not _target.is_empty():
		return
	best = INF
	for it in engine.side_interactables(p.area):
		var d := _d(float(it.get("x", 0)), float(it.get("y", 0)))
		if d <= float(it.get("r", 64)) and d < best:
			best = d
			_target = {"kind": "side", "data": it, "label": _label(it)}
	for n in engine.town_npcs_now(p.area):
		var a: Actor = world.npcs.get(n.get("id"))
		if a == null:
			continue
		var d := _d(a.position.x, a.position.y)
		if d <= 64 and d < best and not engine.npc_dialog(n).is_empty():
			best = d
			_target = {"kind": "npc", "data": n, "npc_id": n.get("id"), "label": "Bicara dengan " + str(n.get("name", n.get("id")))}
	if not _target.is_empty():
		return
	if p.area == Routes.room(p.route) and _d(bed_spot().x, bed_spot().y) < 60:
		_target = {"kind": "bed", "label": "Tidur"}
		return
	if world.partner_mode == 2 and _d(world.partner.position.x, world.partner.position.y) <= 58:
		var t := engine.partner_talk(p.area)
		if not t.is_empty():
			_target = {"kind": "talk", "data": t, "label": "Ngobrol dengan " + Routes.display(world.partner.character)}
			return
		if engine.romance_ready():
			_target = {"kind": "romance", "label": "Waktu berdua dengan " + Routes.display(world.partner.character)}
			return
	best = INF
	for e in engine.examine(world.area):
		var d := _d(float(e.get("x", 0)), float(e.get("y", 0)))
		if d <= float(e.get("r", 56)) and d < best:
			best = d
			_target = {"kind": "examine", "data": e, "label": e.get("label", "Periksa")}


func _label(it: Dictionary) -> String:
	return str(it.get("labelByRoute", {}).get(p.route, it.get("label", "Periksa")))


func interact() -> void:
	if world.locked:
		return
	var pl := world.player
	match _target.get("kind", ""):
		"quest", "side":
			var it: Dictionary = _target.data
			pl.face(float(it.get("x", 0)) - pl.position.x, float(it.get("y", 0)) - pl.position.y)
			runner.run(engine.resolve(it.get("actions", [])))
		"npc":
			var a: Actor = world.npcs.get(_target.npc_id)
			if a:
				pl.face_to(a); a.face_to(pl)
			runner.run(engine.resolve(engine.npc_dialog(_target.data).get("actions", [])))
		"talk":
			pl.face_to(world.partner); world.partner.face_to(pl)
			runner.run(engine.talk_actions(_target.data))
		"romance":
			open_romance()
		"bed":
			ask_sleep()
		"examine":
			var e: Dictionary = _target.data
			pl.face(float(e.get("x", 0)) - pl.position.x, float(e.get("y", 0)) - pl.position.y)
			sfx("page_turn", 0.42)
			dialog.start(e.get("lines", {}).get(p.route, []), null, p.route)
		_:
			toast("Dekati penanda ✦ untuk berinteraksi")


# ------------------------------------------------------------------ dialogue hooks
func _on_line(line: Dictionary) -> void:
	var spk := str(line.get("s", "narrator"))
	var sp := Data.speaker(spk)
	p.add_history(sp.get("name", spk), str(line.get("e", "neutral")), str(line.get("t", "")), p.area, p.day)
	var e := Data.emotion(str(line.get("e", "neutral")))
	var who: Actor = null
	if spk == world.player.character:
		who = world.player
	elif spk == world.partner.character and world.partner_mode != 0:
		who = world.partner
	else:
		for id in world.npcs:
			if world.npcs[id].character == sp.get("sprite", ""):
				who = world.npcs[id]
	if who and e.get("emote") != null:
		who.show_emote(e.emote, 1.8)
	# U3b: the speaker acts the line (body pose from the expression) unless a cutscene posed them
	if who and not who.walking and (who.pose == null or who.acting) and who.couple == "":
		var ap := Acting.pose_for(str(line.get("e", "neutral")), who.character in ["arland", "sofia"])
		if ap != "":
			who.set_pose(ap, Acting.HOLD, true)
		elif who.acting:
			who.clear_pose()
	if line.get("e") == "jatuh_cinta":
		sfx("cinema_heartbeat", 0.18)


func _on_choice(c: Dictionary) -> void:
	p.add_history("Pilihanmu", "neutral", str(c.get("text", "")), p.area, p.day)
	engine.add_flags(c.get("flags", []))


# ------------------------------------------------------------------ presenter (ActionRunner)
func play_scene(id: String, done: Callable) -> void:
	var sc := Data.scene(id)
	if sc.is_empty():
		done.call()
		return
	if world.partner_mode != 0 and not cine.active:
		world.partner.face_to(world.player)
		if world.partner_mode == 1:
			world.player.face_to(world.partner)
	dialog.start(sc.get("lines", []), sc.get("choices", []), p.route, done)


func play_scene_part(id: String, from: int, n: int, done: Callable) -> void:
	var sc := Data.scene(id)
	if sc.is_empty():
		done.call()
		return
	var lines: Array = sc.get("lines", [])
	var a := clampi(from, 0, lines.size())
	var b := lines.size() if n <= 0 else mini(lines.size(), a + n)
	dialog.start(lines.slice(a, b), sc.get("choices", []) if b >= lines.size() else null, p.route, done)


func play_lines(lines: Array, _name, done: Callable) -> void:
	dialog.start(lines, null, p.route, done)


func open_puzzle(id: String, done: Callable) -> void:
	var pz: Dictionary = Data.quests.get("puzzles", {}).get(id, {})
	if pz.is_empty():
		done.call(true)
		return
	controls.reset()
	puzzle.open(pz, p.route, p.has_flag(str(pz.get("hintFlag", {}).get(p.route, ""))), done)


func open_minigame(id: String, done: Callable) -> void:
	var mg: Dictionary = Data.quests.get("minigames", {}).get(id, {})
	controls.reset()
	minigame.open(id, mg, p.route, done)


func open_shop(id: String, done: Callable) -> void:
	controls.reset()
	shop.open(id, done, func(): save_now())


func warp(area_id: String, x: float, y: float, facing: String, done: Callable) -> void:
	_fade_through(func(): _enter(area_id, Vector2(x, y), facing, true), done)


func chapter_card(chapter: String, done: Callable) -> void:
	# U5c: a short "previously" so a player who stopped for a while (or does not read fantasy) keeps up
	var recap := Data.chapter_recap(chapter)
	_show_card(Data.chapter_title(chapter), p.route.to_upper() + " ROUTE", done, ("Sebelumnya: " + recap) if recap != "" else "")


func chapter_end(chapter: String, done: Callable) -> void:
	var sub := "Progress tersimpan. Memory Book diperbarui."
	if replay:
		sub = "Replay selesai. Kembali ke menu utama."
	_show_card("✦ " + Data.chapter_title(chapter) + " — selesai ✦", sub, done)


func credits(done: Callable) -> void:
	music("cinema_our_tomorrow")
	_show_card("Arland & Sofia", "\n".join(Data.quests.get("credits", [])), done)


func cine_play(cmds: Array, done: Callable) -> void:
	cine.start(cmds, func():
		for a in [world.player, world.partner]:
			a.clear_pose(); a.alpha = 1.0
		for id in world.npcs:
			world.npcs[id].clear_pose()
		world.partner.visible = world.partner_mode != 0
		if world.partner_mode == 2 and world.partner.position.distance_to(world.player.position) > 200:
			world.place_partner_beside()
		done.call())


func toast(text: String) -> void:
	_toast.text = text
	_toast.reset_size()
	_toast_time = 2.6


func sfx(id: String, mult := 1.0) -> void:
	Audio.sfx(id, mult)


func music(id: String) -> void:
	Audio.music(id)


func emote(who: String, e: String) -> void:
	var a := actor(who)
	if a:
		a.show_emote(e, 1.8)


func companion_changed(on: bool) -> void:
	if on:
		if world.partner_mode != 1:
			world.place_partner_beside()
		world.partner_mode = 2
	else:
		world.partner_mode = 0
		p.holding_hands = false
	refresh_npcs()


func step_changed() -> void:
	refresh_npcs()
	_build_markers()
	hud.flash_objective()
	sfx("quest_complete", 0.22)


func on_idle() -> void:
	_build_markers()
	if not replay and is_inside_tree():
		save_now()        # autosave whenever the story queue settles
	idle.emit()


# ------------------------------------------------------------------ cutscene host
func actor(who: String) -> Actor:
	match who:
		"player", world.player.character:
			return world.player
		"partner", world.partner.character:
			return world.partner
	if world.npcs.has(who):
		return world.npcs[who]
	for id in world.npcs:
		if world.npcs[id].character == who:
			return world.npcs[id]
	return null


func spawn(id: String, sprite: String, x: float, y: float, d: int) -> void:
	var a := world.add_npc(id, sprite, Vector2(x, y), ["down", "left", "right", "up"][d], 0)
	a.position = Vector2(x, y)
	_spawned[id] = true


func despawn(id: String) -> void:
	world.remove_npc(id)
	_spawned.erase(id)


func show_partner(on: bool) -> void:
	world.partner.visible = on


func say(scene_id: String, from: int, n: int, done: Callable) -> void:
	play_scene_part(scene_id, from, n, done)


func line(s: String, e: String, t: String, done: Callable) -> void:
	dialog.start([{"s": s, "e": e, "t": t}], null, p.route, done)


func cam_center() -> Vector2:
	return world.view_rect().get_center()


func can_stand(x: float, y: float) -> bool:
	return world.can_stand(x, y)


# ------------------------------------------------------------------ fade & cards
func _fade_through(mid: Callable, end: Callable) -> void:
	var tw := create_tween()
	tw.tween_property(_fade, "color:a", 1.0, 0.25)
	tw.tween_callback(mid)
	tw.tween_property(_fade, "color:a", 0.0, 0.31)
	tw.tween_callback(func():
		if end.is_valid():
			end.call())


func _show_card(title: String, sub: String, done: Callable, body := "") -> void:
	for c in _card.get_children():
		c.queue_free()
	var bg := ColorRect.new(); bg.color = Color(0.07, 0.05, 0.12, 0.95); bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card.add_child(bg)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card.add_child(center)
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 14)
	var t := UiTheme.label(title, 52, UiTheme.TEXT, "title")
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t.add_theme_color_override("font_outline_color", UiTheme.EDGE)
	t.add_theme_constant_override("outline_size", 9)
	var line_r := UiTheme.divider(300)
	line_r.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var s := UiTheme.label(sub, 24, UiTheme.GILD, "pixel_soft")
	s.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var hint := UiTheme.label("Ketuk untuk lanjut", 16, Color(UiTheme.TEXT_DIM, 0.95), "pixel_soft")
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for c in [t, line_r, s]:
		box.add_child(c)
	if body != "":
		var bl := UiTheme.label(body, 21, UiTheme.TEXT, "pixel_soft")
		bl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		bl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		bl.custom_minimum_size = Vector2(minf(900.0, get_viewport().get_visible_rect().size.x - 120.0), 0)
		box.add_child(bl)
	box.add_child(hint)
	center.add_child(box)
	_card.modulate.a = 0
	_card.visible = true
	_card_done = done
	create_tween().tween_property(_card, "modulate:a", 1.0, 0.35)
	# a recap stays until it can be read (about 4 words a second), tapping still skips it
	get_tree().create_timer(3.2 + body.split(" ", false).size() * 0.25).timeout.connect(func():
		if _card.visible and _card_done == done:
			_finish_card())


func _finish_card() -> void:
	if not _card.visible:
		return
	var d := _card_done
	_card_done = Callable()
	var tw := create_tween()
	tw.tween_property(_card, "modulate:a", 0.0, 0.3)
	tw.tween_callback(func():
		_card.visible = false
		if d.is_valid():
			d.call())


func _exit_tree() -> void:
	Audio.area_stop()      # back to the title: let the area soundscape fade out


## Mobile & desktop safety: persist progress whenever the app goes to background or closes.
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_CLOSE_REQUEST:
		if not replay and p != null and world != null and world.player != null:
			p.x = world.player.position.x
			p.y = world.player.position.y
			p.dir = world.player.dir_name()
			save_now()


var _fps_t := 0.0


func _update_fps_label(delta: float) -> void:
	var on: bool = GameSettings.value("show_fps")
	_fps_label.visible = on
	if not on:
		return
	_fps_t -= delta
	if _fps_t > 0.0:
		return
	_fps_t = 0.5
	var px := RenderStage.world_pixels(self)
	_fps_label.text = "%d FPS · %dx%d" % [int(round(Engine.get_frames_per_second())), px.x, px.y]
	_fps_label.position = Vector2(22, hud.bottom() + 6)
