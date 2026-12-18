extends Node
## Two looping streams (music and ambience) with crossfades, dialogue ducking, and one-shot sound
## effects (port of AudioManager.java). Autoload name: Audio.

const CACHE_MAX := 36
var music_volume := 0.7
var ambience_volume := 0.8
var sfx_volume := 0.9
var _cache := {}
var _cache_order: Array[String] = []
var _bus := {}            # "music"/"ambience" -> {id, active, outgoing, in, out, env}
var _duck := false
var _duck_level := 1.0
const SFX_POOL_SIZE := 12
var _sfx_pool: Array[AudioStreamPlayer] = []
var _sfx_cursor := 0
var _blip_wav: AudioStreamWAV
var _blip_last_ms := 0
var area_sound: AreaSound      # layered per-area soundscape (beds, random spots, positional loops)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for name in ["music", "ambience"]:
		_bus[name] = {"id": "", "active": null, "outgoing": null, "in": 0.0, "out": 0.0, "env": name == "ambience"}
	for _i in SFX_POOL_SIZE:
		var sp := AudioStreamPlayer.new()
		add_child(sp)
		_sfx_pool.append(sp)
	_blip_wav = _make_blip_wav()
	area_sound = AreaSound.new()
	area_sound.name = "AreaSound"
	add_child(area_sound)


func _stream(paths: Array) -> AudioStream:
	for p in paths:
		var key: String = str(p)
		if _cache.has(key):
			_touch_cache(key)
			return _cache[key]
		if ResourceLoader.exists(key):
			var s: AudioStream = load(key)
			_cache[key] = s
			_touch_cache(key)
			_evict_cache()
			return s
	return null


func _touch_cache(key: String) -> void:
	var idx := _cache_order.find(key)
	if idx >= 0:
		_cache_order.remove_at(idx)
	_cache_order.append(key)


func _evict_cache() -> void:
	var tries := _cache_order.size()
	while _cache.size() > CACHE_MAX and tries > 0:
		tries -= 1
		var oldest: String = _cache_order[0]
		var st = _cache.get(oldest)
		if _stream_in_use(st):
			_cache_order.remove_at(0)
			_cache_order.append(oldest)
			continue
		_cache_order.remove_at(0)
		_cache.erase(oldest)


func _stream_in_use(st) -> bool:
	if st == null:
		return false
	for b in _bus.values():
		if (b.active != null and is_instance_valid(b.active) and b.active.stream == st) or (b.outgoing != null and is_instance_valid(b.outgoing) and b.outgoing.stream == st):
			return true
	return false


func music(id: String) -> void:
	if id == "":
		return
	_change("music", id, _stream(["res://assets/audio/music/%s.ogg" % id, "res://assets/audio/music/%s_theme.ogg" % id]))


## Empty id fades the ambience out.
func ambience(id: String) -> void:
	_change("ambience", id, _stream(["res://assets/audio/ambience/%s.ogg" % id]) if id != "" else null)


func current_music() -> String:
	return _bus.music.id


func current_ambience() -> String:
	return _bus.ambience.id if _bus.ambience.id != "" else area_sound.current()


## Per-area soundscape: area = the maps.json dictionary of the area the player is in.
func area(id: String, a: Dictionary, weather: String, minute: int) -> void:
	if area_sound.has_area(id):
		ambience("")
		area_sound.sync(id, a, weather, minute)
	else:
		area_sound.stop_all()


func listen(pos: Vector2) -> void:
	area_sound.listener = pos


func area_stop() -> void:
	area_sound.stop_all()


func duck(speech: bool) -> void:
	_duck = speech


func _change(name: String, id: String, s: AudioStream) -> void:
	var b: Dictionary = _bus[name]
	if id == b.id:
		return
	if s == null and id != "":
		return      # keep the old stream when the new one is missing
	_drop(b.outgoing)
	b.outgoing = b.active
	b.out = b.in
	b.active = null
	b.in = 0.0
	b.id = id
	if s == null:
		return
	if s is AudioStreamOggVorbis:
		s.loop = true
	var pl := AudioStreamPlayer.new()
	pl.stream = s
	pl.volume_db = -80
	add_child(pl)
	pl.play()
	b.active = pl


func _drop(pl) -> void:
	if pl != null and is_instance_valid(pl):
		pl.stop()
		pl.queue_free()


func _process(dt: float) -> void:
	_duck_level += ((0.62 if _duck else 1.0) - _duck_level) * minf(1.0, dt * 3.0)
	_advance(_bus.music, dt, music_volume * _duck_level)
	_advance(_bus.ambience, dt, ambience_volume * 0.55 * (0.8 + 0.2 * _duck_level))
	area_sound.level = ambience_volume * (0.75 + 0.25 * _duck_level)


func _advance(b: Dictionary, dt: float, level: float) -> void:
	var rate := 0.45 if b.env else 0.75
	if b.active != null:
		b.in = minf(1.0, b.in + dt * rate)
		b.active.volume_db = linear_to_db(maxf(0.0001, minf(1.0, level * b.in)))
	if b.outgoing != null:
		b.out -= dt * rate
		if b.out <= 0:
			_drop(b.outgoing)
			b.outgoing = null
		else:
			b.outgoing.volume_db = linear_to_db(maxf(0.0001, minf(1.0, level * b.out)))


func sfx(id: String, mult := 1.0) -> void:
	var s := _stream(["res://assets/audio/sfx/%s.wav" % id, "res://assets/audio/sfx/%s.ogg" % id])
	if s == null or mult <= 0:
		return
	var p: AudioStreamPlayer = null
	for cand in _sfx_pool:
		if not cand.playing:
			p = cand
			break
	if p == null:
		if _sfx_pool.is_empty():
			return
		p = _sfx_pool[_sfx_cursor % _sfx_pool.size()]
		_sfx_cursor += 1
		p.stop()
	p.stream = s
	p.pitch_scale = randf_range(0.94, 1.06) if (id.begins_with("step_") or id.begins_with("rustle_")) else 1.0
	p.volume_db = linear_to_db(clampf(sfx_volume * mult, 0.001, 1.0))
	p.play()


## Soft procedural dialogue voice blip, pitched distinctly per character and emotion.
static func voice_pitch_for(speaker_id: String, emo := "neutral") -> float:
	var id := speaker_id.to_lower()
	var base := 1.0
	if id.begins_with("sofia"):
		base = 1.24
	elif id.begins_with("arland"):
		base = 0.88
	elif id.begins_with("lumi"):
		base = 1.44
	elif id in ["dito", "tika", "rara", "bimo"]:
		base = 1.32
	elif id in ["sari", "darmo", "ina", "harun", "darto"]:
		base = 0.78
	elif id in ["melati", "laras", "rini", "wulan", "nara"]:
		base = 1.15 + float(absi(id.hash()) % 7) * 0.015
	else:
		base = 0.90 + float(absi(id.hash()) % 9) * 0.02
	var e := emo.to_lower()
	if e in ["senang", "tertawa", "tersenyum", "bahagia", "kaget", "semangat"]:
		base *= 1.06
	elif e in ["sedih", "khawatir", "lelah"]:
		base *= 0.93
	return clampf(base, 0.65, 1.65)


func voice_blip(speaker_id: String, emo := "neutral") -> void:
	if _blip_wav == null or sfx_volume <= 0.01 or _sfx_pool.is_empty():
		return
	var now := Time.get_ticks_msec()
	if now - _blip_last_ms < 62:
		return
	_blip_last_ms = now
	var p: AudioStreamPlayer = null
	for cand in _sfx_pool:
		if not cand.playing:
			p = cand
			break
	if p == null:
		return
	p.stream = _blip_wav
	p.pitch_scale = voice_pitch_for(speaker_id, emo) * randf_range(0.97, 1.03)
	p.volume_db = linear_to_db(clampf(sfx_volume * 0.14, 0.001, 1.0))
	p.play()


static func _make_blip_wav() -> AudioStreamWAV:
	var rate := 22050
	var count := int(rate * 0.042)
	var data := PackedByteArray()
	data.resize(count * 2)
	var freq := 430.0
	for i in count:
		var tt := float(i) / float(rate)
		var norm := float(i) / float(count)
		var env := minf(1.0, norm / 0.12) * pow(1.0 - norm, 1.8)
		var sig := (sin(TAU * freq * tt) * 0.78 + sin(TAU * freq * 2.0 * tt) * 0.22) * env * 0.55
		var v := clampi(int(round(sig * 32767.0)), -32768, 32767)
		data[i * 2] = v & 0xFF
		data[i * 2 + 1] = (v >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	return wav
