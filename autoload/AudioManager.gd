# gdlint: disable=max-public-methods
# AudioManager is the single owner of playback, routing and bus effects, so its
# surface grows with each of those (loop layers #31, effects #32). New audio
# features should land in their own classes rather than widen this further.
extends Node
## Owns audio playback and bus routing. This is the only script allowed to
## talk to [AudioServer] directly — everything else asks it to play a sound,
## change a volume, or mute a bus.
##
## Buses come from a committed layout (project setting
## `audio/buses/default_bus_layout`), not from code: [constant MASTER_BUS],
## [constant MUSIC_BUS] and [constant SFX_BUS] name buses that already exist
## by the time this node wakes up.
##
## Volume is set and read as a [b]linear[/b] fraction in [0, 1], the shape a
## UI slider produces, and converted to decibels at the boundary with
## [method @GlobalScope.linear_to_db]. A raw linear multiplier bunches all the
## perceptible range into the last stretch of a slider's travel; going
## through dB is what makes the middle of the slider sound like the middle.
##
## Bus volumes, mutes, and whether losing focus mutes are persisted through
## [SaveManager] and reloaded in [method _ready]. Nothing here knows about
## floaters, edges, or any other game concept — it is equally usable by a
## menu, a level, or a test.
##
## Loop layering (see core/audio/README.md for the reasoning) plays a set of
## [LoopLayer]s through one [AudioStreamSynchronized], so they share a single
## playback clock and cannot drift apart the way separate
## [AudioStreamPlayer]s could. [method set_layer_active] queues its change on
## a [LoopLayerScheduler] and releases it on the next bar boundary, computed
## by a [MusicClock] from a monotonic session clock (see
## its [MusicTimeSource]; see [method set_music_time_source]).
##
## [method add_bus_effect] and [method get_bus_effect] hand out effect
## instances for a caller to drive directly — typically through a
## [ParameterFader], which smooths a per-frame value into an effect's
## property instead of assigning it straight and producing zipper noise.
##
## The committed layout also puts a capture and then a limiter on Master, so
## nothing the game plays can clip the output. A [LevelMeter] child reads the
## capture through [method drain_master_peak] and logs every time the mix went
## over full scale (see [method get_level_meter]).

## Emitted whenever a bus's volume changes, including on load. Carries the
## linear fraction, not decibels, so a slider can be driven directly.
signal bus_volume_changed(bus_name: String, linear_volume: float)

## Emitted whenever a bus's mute state changes, including on load.
signal bus_mute_changed(bus_name: String, muted: bool)

## Emitted whenever the loop layer clock's tempo changes, from [method set_tempo]
## or [method set_bpm], for a HUD readout to follow.
signal tempo_changed(tempo_bpm: float)

## Emitted whenever [method set_swing] changes the swing, with the new ratio.
signal swing_changed(ratio: float)

const MASTER_BUS := "Master"
const MUSIC_BUS := "Music"
const SFX_BUS := "SFX"

const _ALL_BUSES: Array[String] = [MASTER_BUS, MUSIC_BUS, SFX_BUS]

## Sub-buses of Music, made in code at startup, one per kind of part so the
## mix can be set by ear (see [method set_mix_db]): the band's synths and
## drums, the spout's duck solo, its delay ([PinEcho]), the boids' rhythm
## voices, and the rhythm levels' drum pads. Music's chorus and reverb still
## apply to all of them.
const BAND_BUS := "Band"
const SOLO_BUS := "Solo"
const DELAY_BUS := "Delay"
const RHYTHM_BUS := "Rhythm"
const DRUMS_BUS := "Drums"
## Each mix bus's default level in dB. The solo and rhythm sit well above the
## band, which gives way under them. The drums start where they played when
## they shared the rhythm's bus. The delay starts where its echoes played
## before it had a bus of its own.
const MIX_DEFAULT_DB := {
	BAND_BUS: -6.0, SOLO_BUS: 9.0, DELAY_BUS: 0.0, RHYTHM_BUS: 9.0, DRUMS_BUS: 9.0
}
const MIX_MIN_DB := -36.0
const MIX_MAX_DB := 18.0
const _SETTINGS_SECTION := "audio"
const _FOCUS_SETTING_KEY := "mute_on_focus_loss"
const _SWING_SETTING_KEY := "swing"

## How many overlapping one-shot sounds can play at once before the oldest is
## cut off to make room for a new one.
const _SFX_POOL_SIZE := 8

## [AudioStreamSynchronized] supports at most this many simultaneous streams.
const MAX_LOOP_LAYERS := 32

## dB floor a loop layer fades to when switched off. Not -INF, so a fade has
## a concrete value to tween from when the layer is switched back on.
const _LAYER_SILENT_DB := -80.0

## How long a layer's on/off volume change takes, so it is a short crossfade
## rather than an instant, potentially clicky jump.
const _LAYER_FADE_SECONDS := 0.05

## Whether losing window focus (alt-tab, minimizing) mutes the Master bus.
## Persisted like any other audio setting.
@export var mute_on_focus_loss: bool = true

var _music_player: AudioStreamPlayer
var _sfx_players: Array[AudioStreamPlayer] = []
var _next_sfx_player := 0

var _focus_muted := false
var _master_mute_before_focus_loss := false

var _loop_player: AudioStreamPlayer
var _loop_stream: AudioStreamSynchronized
var _loop_layers: Dictionary = {}  # layer_name -> {index: int, volume_db: float}
var _loop_active_states: Dictionary = {}  # layer_name -> bool
var _loop_clock: MusicClock
var _loop_scheduler: LoopLayerScheduler
var _time_source: MusicTimeSource = WallClockMusicTime.new()
## Tempo the configured loop layers were rendered at; see
## [method get_loop_playback_rate].
var _loop_render_tempo: float = 0.0
var _swing: float = Swing.STRAIGHT

## First on Master, before its limiter; see [method drain_master_peak].
var _master_capture: AudioEffectCapture
var _level_meter: LevelMeter


func _ready() -> void:
	_music_player = AudioStreamPlayer.new()
	_music_player.name = "MusicPlayer"
	_music_player.bus = MUSIC_BUS
	add_child(_music_player)

	for i in _SFX_POOL_SIZE:
		var player := AudioStreamPlayer.new()
		player.name = "SfxPlayer%d" % i
		player.bus = SFX_BUS
		add_child(player)
		_sfx_players.append(player)

	_loop_player = AudioStreamPlayer.new()
	_loop_player.name = "LoopPlayer"
	_loop_player.bus = MUSIC_BUS
	add_child(_loop_player)
	_swing = Swing.clamp_ratio(
		SaveManager.get_value(_SETTINGS_SECTION, _SWING_SETTING_KEY, Swing.STRAIGHT)
	)
	_loop_clock = MusicClock.new(120.0, 4, 4, _swing)
	_loop_scheduler = LoopLayerScheduler.new(_loop_clock)

	_build_mix_buses()
	_load_settings()

	_master_capture = _find_master_capture()
	_level_meter = LevelMeter.new()
	_level_meter.name = "LevelMeter"
	add_child(_level_meter)


func _process(_delta: float) -> void:
	if _loop_player == null or not _loop_player.playing:
		return
	var beats := _get_loop_playback_beats()
	var changes := _loop_scheduler.update(beats)
	for layer_name: String in changes:
		_apply_layer_active(layer_name, changes[layer_name])


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_set_focus_muted(true)
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_set_focus_muted(false)


## Plays a one-shot sound on the SFX bus and returns the player that ended up
## carrying it, mainly so a caller can await [signal AudioStreamPlayer.finished]
## if it cares. Players round-robin through a small pool so overlapping
## effects don't cut each other off.
func play_sfx(stream: AudioStream, volume_db: float = 0.0) -> AudioStreamPlayer:
	if stream == null:
		return null
	var player := _sfx_players[_next_sfx_player]
	_next_sfx_player = (_next_sfx_player + 1) % _sfx_players.size()
	player.stream = stream
	player.volume_db = volume_db
	player.play()
	return player


## Plays (or replaces) the current track on the Music bus.
func play_music(stream: AudioStream, volume_db: float = 0.0) -> void:
	_music_player.stream = stream
	_music_player.volume_db = volume_db
	_music_player.play()


func stop_music() -> void:
	_music_player.stop()


func is_music_playing() -> bool:
	return _music_player.playing


## Sets the tempo and bar length the loop layer clock schedules against.
## Configurable rather than baked in; safe to call before or during
## playback. Musical position is beats, not seconds (see [MusicTimeSource]),
## so there is nothing to rebase here: the same beats position reads as the
## same bar under the new clock as it did under the old one.
func set_tempo(tempo_bpm: float, beats_per_bar: int = 4) -> void:
	_set_tempo(tempo_bpm, beats_per_bar)


## Changes tempo alone, leaving the bar length as it is — what a live tempo
## control (see #72) wants, rather than [method set_tempo]'s full signature.
func set_bpm(tempo_bpm: float) -> void:
	_set_tempo(tempo_bpm, _loop_clock.beats_per_bar)


## The loop layer clock's current tempo, in beats per minute. Parts that must
## not go stale after a live tempo change (see [EyeBand]) read this instead of
## a [Song]'s starting tempo.
func get_tempo() -> float:
	return _loop_clock.tempo_bpm


func _set_tempo(tempo_bpm: float, beats_per_bar: int) -> void:
	_time_source.set_tempo_bpm(tempo_bpm)
	_replace_clock(tempo_bpm, beats_per_bar)
	if _loop_player != null:
		_loop_player.pitch_scale = get_loop_playback_rate()
	tempo_changed.emit(_loop_clock.tempo_bpm)


func _replace_clock(tempo_bpm: float, beats_per_bar: int) -> void:
	_loop_clock = MusicClock.new(tempo_bpm, beats_per_bar, 4, _swing)
	_loop_scheduler.set_clock(_loop_clock)


## Sets the swing everything on the music clock plays with, from
## [constant Swing.STRAIGHT] to [constant Swing.MAX], and keeps the choice.
## Live: the band, the flocks and anything else on a [StepSequencer] follow
## from the next step, because the swing rides on [method get_music_clock].
## Loops already rendered keep the swing they were rendered with.
func set_swing(ratio: float) -> void:
	var clamped := Swing.clamp_ratio(ratio)
	if is_equal_approx(clamped, _swing):
		return
	_swing = clamped
	_replace_clock(_loop_clock.tempo_bpm, _loop_clock.beats_per_bar)
	SaveManager.set_value(_SETTINGS_SECTION, _SWING_SETTING_KEY, _swing)
	swing_changed.emit(_swing)


func get_swing() -> float:
	return _swing


## How fast the loop layers play relative to how they were rendered: the live
## tempo over the tempo in force at [method configure_loop_layers]. A
## rendered loop has its tempo baked into its samples, so following a live
## tempo change (see [code]TempoControl[/code]) means playing it faster or
## slower — which shifts its pitch too, about 2.3 semitones for 70 to 80 bpm.
## Drums carry that well; anything tonal belongs on live [Synth] notes instead.
func get_loop_playback_rate() -> float:
	if _loop_render_tempo <= 0.0:
		return 1.0
	return _loop_clock.tempo_bpm / _loop_render_tempo


## Declares the set of loops available to layer together, as data (see
## [LoopLayer]) rather than paths hardcoded into a script. Stops playback and
## resets every layer to inactive; call [method play_loops] and
## [method set_layer_active] afterwards to start again. The layers are taken to
## be rendered at the tempo in force now — set it with [method set_tempo]
## first — so a later tempo change can play them faster or slower to match.
func configure_loop_layers(layers: Array[LoopLayer]) -> void:
	if layers.size() > MAX_LOOP_LAYERS:
		var msg := "AudioManager: %d loop layers requested, only %d supported; the rest are dropped"
		push_warning(msg % [layers.size(), MAX_LOOP_LAYERS])

	stop_loops()
	_loop_layers.clear()
	_loop_active_states.clear()

	var sync := AudioStreamSynchronized.new()
	sync.stream_count = mini(layers.size(), MAX_LOOP_LAYERS)
	for i in sync.stream_count:
		var layer := layers[i]
		sync.set_sync_stream(i, layer.stream)
		sync.set_sync_stream_volume(i, _LAYER_SILENT_DB)
		_loop_layers[layer.layer_name] = {"index": i, "volume_db": layer.volume_db}
		_loop_active_states[layer.layer_name] = false

	_loop_stream = sync
	_loop_player.stream = _loop_stream
	_loop_render_tempo = _loop_clock.tempo_bpm
	_loop_player.pitch_scale = 1.0


## Starts the configured loop layers playing together. Layers switched on
## before this call (while nothing was playing yet) are already audible from
## the first frame; layers switched on afterwards fade in on the next bar.
func play_loops() -> void:
	if _loop_player.playing:
		return
	_time_source.start()
	_loop_player.play()
	_loop_scheduler.reset()


## Stops loop playback entirely and discards any pending layer changes.
func stop_loops() -> void:
	_loop_player.stop()
	_time_source.stop()
	_loop_scheduler.reset()


func is_loops_playing() -> bool:
	return _loop_player.playing


## Turns a loop layer on or off. Before playback has started, this takes
## effect immediately. Once loops are playing, the change is queued and only
## lands on the next bar boundary — a layer requested mid-bar enters at the
## next bar, not the instant it was asked for.
func set_layer_active(layer_name: String, active: bool) -> void:
	if not _loop_layers.has(layer_name):
		push_warning("AudioManager: unknown loop layer '%s'" % layer_name)
		return
	if not _loop_player.playing:
		_apply_layer_active(layer_name, active)
		return
	_loop_scheduler.request(layer_name, active)


func is_layer_active(layer_name: String) -> bool:
	return _loop_active_states.get(layer_name, false)


## The bar currently playing, computed from an [AudioServer]-corrected
## playback position. Bar 0 is the first bar; meaningless (0) while nothing
## is playing.
## The clock loop layers and the step grid run on. Replaced, not mutated, by
## [method set_tempo], so hold on to it only for the current frame.
func get_music_clock() -> MusicClock:
	return _loop_clock


## Where musical time comes from. Loop layers change bars and [StepClock]
## fires steps on this and nothing else.
func get_music_time_source() -> MusicTimeSource:
	return _time_source


## Replace where musical time comes from, e.g. with a more accurate clock or,
## in a test, [ScriptedMusicTime]. Takes effect from the next
## [method play_loops]; if loops are already playing, the new source is started
## now.
func set_music_time_source(source: MusicTimeSource) -> void:
	var was_running := _time_source.is_running()
	_time_source.stop()
	_time_source = source
	_time_source.set_tempo_bpm(_loop_clock.tempo_bpm)
	if was_running:
		_time_source.start()
	_loop_scheduler.reset()


func get_current_bar() -> int:
	return _loop_clock.bar_at(_get_loop_playback_beats())


## Position within the current bar, in beats, from 0 up to (not including)
## the configured beats per bar.
func get_current_beat() -> float:
	return _loop_clock.beat_in_bar_at(_get_loop_playback_beats())


func get_seconds_until_next_bar() -> float:
	var beats := _loop_clock.beats_until_next_bar(_get_loop_playback_beats())
	return beats * _loop_clock.seconds_per_beat()


func _apply_layer_active(layer_name: String, active: bool) -> void:
	_loop_active_states[layer_name] = active
	var info: Dictionary = _loop_layers[layer_name]
	var index: int = info["index"]
	var target_db: float = info["volume_db"] if active else _LAYER_SILENT_DB
	var tween := create_tween()
	tween.tween_method(
		func(db: float): _loop_stream.set_sync_stream_volume(index, db),
		_loop_stream.get_sync_stream_volume(index),
		target_db,
		_LAYER_FADE_SECONDS
	)


## Musical beats since [method play_loops], from the [MusicTimeSource]. See
## [WallClockMusicTime] for why that is a session clock and not the player's
## playback position.
func _get_loop_playback_beats() -> float:
	if not _loop_player.playing:
		return 0.0
	return _time_source.get_beats()


## Sets a bus's volume from a linear fraction in [0, 1], converting to
## decibels at the boundary and persisting the choice.
func set_bus_volume_linear(bus_name: String, linear_volume: float) -> void:
	var index := AudioServer.get_bus_index(bus_name)
	if index == -1:
		push_warning("AudioManager: unknown bus '%s'" % bus_name)
		return
	var clamped := clampf(linear_volume, 0.0, 1.0)
	AudioServer.set_bus_volume_db(index, linear_to_db(clamped))
	SaveManager.set_value(_SETTINGS_SECTION, _volume_key(bus_name), clamped)
	bus_volume_changed.emit(bus_name, clamped)


## Reads a bus's current volume back as a linear fraction in [0, 1].
func get_bus_volume_linear(bus_name: String) -> float:
	var index := AudioServer.get_bus_index(bus_name)
	if index == -1:
		return 0.0
	return db_to_linear(AudioServer.get_bus_volume_db(index))


## Mutes or unmutes a bus. Independent of volume, so effects can be silenced
## without losing the level a player dialled in.
func set_bus_mute(bus_name: String, muted: bool) -> void:
	var index := AudioServer.get_bus_index(bus_name)
	if index == -1:
		push_warning("AudioManager: unknown bus '%s'" % bus_name)
		return
	AudioServer.set_bus_mute(index, muted)
	SaveManager.set_value(_SETTINGS_SECTION, _mute_key(bus_name), muted)
	bus_mute_changed.emit(bus_name, muted)


func is_bus_mute(bus_name: String) -> bool:
	var index := AudioServer.get_bus_index(bus_name)
	return index != -1 and AudioServer.is_bus_mute(index)


## Toggles and persists whether losing window focus mutes the Master bus.
func set_mute_on_focus_loss(enabled: bool) -> void:
	mute_on_focus_loss = enabled
	SaveManager.set_value(_SETTINGS_SECTION, _FOCUS_SETTING_KEY, enabled)


## Adds an effect to a bus and returns its index in that bus's effect chain,
## for later use with [method get_bus_effect] — e.g. to hand the instance to a
## [ParameterFader]. Returns -1 for an unknown bus.
func add_bus_effect(bus_name: String, effect: AudioEffect) -> int:
	var index := AudioServer.get_bus_index(bus_name)
	if index == -1:
		push_warning("AudioManager: unknown bus '%s'" % bus_name)
		return -1
	AudioServer.add_bus_effect(index, effect)
	return AudioServer.get_bus_effect_count(index) - 1


## Returns the effect instance at [param effect_index] on a bus, so its
## parameters can be read or driven directly — e.g. by a [ParameterFader].
## Returns null for an unknown bus or effect index.
func get_bus_effect(bus_name: String, effect_index: int) -> AudioEffect:
	var index := AudioServer.get_bus_index(bus_name)
	if index == -1:
		return null
	if effect_index < 0 or effect_index >= AudioServer.get_bus_effect_count(index):
		return null
	return AudioServer.get_bus_effect(index, effect_index)


## Removes an effect from a bus, e.g. one added by [method add_bus_effect] for
## a demo that should not leave it behind.
func remove_bus_effect(bus_name: String, effect_index: int) -> void:
	var index := AudioServer.get_bus_index(bus_name)
	if index == -1:
		return
	AudioServer.remove_bus_effect(index, effect_index)


func _load_settings() -> void:
	for bus_name in _ALL_BUSES:
		var index := AudioServer.get_bus_index(bus_name)
		if index == -1:
			continue
		var volume_key := _volume_key(bus_name)
		if SaveManager.has_section_key(_SETTINGS_SECTION, volume_key):
			var linear: float = SaveManager.get_value(_SETTINGS_SECTION, volume_key, 1.0)
			AudioServer.set_bus_volume_db(index, linear_to_db(clampf(linear, 0.0, 1.0)))
		var mute_key := _mute_key(bus_name)
		if SaveManager.has_section_key(_SETTINGS_SECTION, mute_key):
			var muted: bool = SaveManager.get_value(_SETTINGS_SECTION, mute_key, false)
			AudioServer.set_bus_mute(index, muted)
	mute_on_focus_loss = SaveManager.get_value(_SETTINGS_SECTION, _FOCUS_SETTING_KEY, true)


## Only Master is touched, and only if this manager did the muting — a
## player's own mute choices on other buses must survive regaining focus.
func _set_focus_muted(losing_focus: bool) -> void:
	var index := AudioServer.get_bus_index(MASTER_BUS)
	if index == -1:
		return
	if losing_focus:
		if not mute_on_focus_loss or _focus_muted:
			return
		_master_mute_before_focus_loss = AudioServer.is_bus_mute(index)
		AudioServer.set_bus_mute(index, true)
		_focus_muted = true
	else:
		if not _focus_muted:
			return
		AudioServer.set_bus_mute(index, _master_mute_before_focus_loss)
		_focus_muted = false


## The loudest sample, linear (1.0 is 0 dBFS), of everything mixed into the
## Master bus since the last call, before its limiter: every sample, not a
## once-a-frame reading. 0.0 when nothing was mixed, or there is no capture.
func drain_master_peak() -> float:
	if _master_capture == null:
		return 0.0
	var frames := _master_capture.get_frames_available()
	if frames <= 0:
		return 0.0
	var peak := 0.0
	for frame in _master_capture.get_buffer(frames):
		peak = maxf(peak, maxf(absf(frame.x), absf(frame.y)))
	return peak


## The [LevelMeter] watching the mix for overs, for a HUD to read or a level
## to add a note to.
func get_level_meter() -> LevelMeter:
	return _level_meter


func _find_master_capture() -> AudioEffectCapture:
	var index := AudioServer.get_bus_index(MASTER_BUS)
	if index == -1:
		return null
	for i in AudioServer.get_bus_effect_count(index):
		var effect := AudioServer.get_bus_effect(index, i)
		if effect is AudioEffectCapture:
			return effect
	push_warning("AudioManager: no capture on Master; overs will not be logged")
	return null


func _volume_key(bus_name: String) -> String:
	return "%s_volume" % bus_name.to_lower()


func _mute_key(bus_name: String) -> String:
	return "%s_muted" % bus_name.to_lower()


## Make the mix buses ([constant MIX_DEFAULT_DB]) under Music if they are not
## already there, at their default levels.
func _build_mix_buses() -> void:
	for bus_name: String in MIX_DEFAULT_DB:
		var index := AudioServer.get_bus_index(bus_name)
		if index == -1:
			AudioServer.add_bus()
			index = AudioServer.bus_count - 1
			AudioServer.set_bus_name(index, bus_name)
			AudioServer.set_bus_send(index, MUSIC_BUS)
		var key := "mix_db_" + bus_name.to_lower()
		var db: float = SaveManager.get_value(_SETTINGS_SECTION, key, MIX_DEFAULT_DB[bus_name])
		AudioServer.set_bus_volume_db(index, clampf(db, MIX_MIN_DB, MIX_MAX_DB))


## Set a mix bus ([constant BAND_BUS], [constant SOLO_BUS],
## [constant DELAY_BUS], [constant RHYTHM_BUS] or [constant DRUMS_BUS]) to
## [param db], within [constant MIX_MIN_DB] and [constant MIX_MAX_DB], and keep
## the choice.
func set_mix_db(bus_name: String, db: float) -> void:
	var index := AudioServer.get_bus_index(bus_name)
	if index == -1 or not MIX_DEFAULT_DB.has(bus_name):
		push_warning("AudioManager: unknown mix bus '%s'" % bus_name)
		return
	var clamped := clampf(db, MIX_MIN_DB, MIX_MAX_DB)
	AudioServer.set_bus_volume_db(index, clamped)
	SaveManager.set_value(_SETTINGS_SECTION, "mix_db_" + bus_name.to_lower(), clamped)


## A mix bus's level in dB, or 0 for a bus that is not there.
func get_mix_db(bus_name: String) -> float:
	var index := AudioServer.get_bus_index(bus_name)
	return AudioServer.get_bus_volume_db(index) if index != -1 else 0.0
