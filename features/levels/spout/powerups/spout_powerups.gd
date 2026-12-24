class_name SpoutPowerups
extends Node2D
## The spout level's power-ups: sends a [SpoutPowerup] drifting across every
## few bars, and keeps count of the effects that are on.
##
## Shooting one turns its effect on for [constant EFFECT_BARS] bars:
## [br]- [b]double bubbles[/b]: every shot is two, side by side.
## [br]- [b]triple bubbles[/b]: every shot is a fan of three.
## [br]- [b]ripple[/b]: a duck that plays spreads to its nearest neighbours,
## which play a sixteenth later.
## [br]- [b]quick ducks[/b]: popped ducks come back every beat, not every bar.
## [br]- [b]duck magnet[/b]: bubbles bend towards the nearest free duck.
##
## Different effects run together; the same one again starts its time over.
## With double and triple both on, triple wins.
##
## This only decides what is on. [BubbleEmitter] owns one, moves its time on
## with [method tick], and does what [method is_active] and
## [method bubbles_per_shot] say. Everything is counted in bars of the music,
## so it keeps to the tempo.
##
## The effects that are on are shown left of the spout, each icon in a ring
## that runs down.

const EFFECT_BARS := 6.0
## Bars before the first power-up, and between one going and the next.
const FIRST_BARS := 2.0
const GAP_BARS_MIN := 3.0
const GAP_BARS_MAX := 5.0
## The heights they cross at, as fractions of the screen: under the spout's
## foot and over the ducks.
const BAND_TOP := 0.36
const BAND_BOTTOM := 0.47
## Badges: how big, how far apart, and how far left of the spout's pivot the
## first sits, clear of the spout swung level.
const BADGE_RADIUS := 19.0
const BADGE_GAP := 48.0
const BADGE_OFFSET := Vector2(-190.0, 14.0)
## The flourish on a hit, in semitones over the key's root, one a sixteenth.
## Root, fifth and octaves, so it fits every scale, major or minor.
const JINGLE: Array[int] = [0, 7, 12, 19]
const JINGLE_ROOT := 72
const JINGLE_HOLD := 0.05

## The spout the badges sit beside.
var spout: Spout
## Physics layers a power-up listens for: the bubbles'.
var bubble_mask := 0
## The band's key's root, 0 = C, for the flourish; set as one is shot.
var key_root := 0
## The tank a burst splashes; none, and it only bursts.
var fluid: FluidSimulation

## Kind to bars left, for every effect that is on.
var _left := {}
var _until_next := FIRST_BARS
var _drifting: SpoutPowerup
## Kinds still to come before all five come round again.
var _bag: Array[int] = []
var _last_kind := -1
var _jingle: Array[int] = []
var _synth: Synth
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	var patch := SynthPatch.new()
	patch.waveform = SynthWavetable.Waveform.SINE
	patch.attack_seconds = 0.003
	patch.release_seconds = 0.6
	patch.level = 0.12
	patch.glide_seconds = 0.0
	_synth = Synth.new()
	_synth.name = "Flourish"
	_synth.patch = patch
	_synth.polyphony = 4
	_synth.bus = AudioManager.SOLO_BUS
	add_child(_synth)


func _process(_delta: float) -> void:
	queue_redraw()


## Move the music on by [param bars], over a sixteenth line if
## [param on_sixteenth]: effects run down, the flourish plays its next note,
## and the next power-up sets off when it is due.
func tick(bars: float, on_sixteenth: bool) -> void:
	for kind in _left.keys():
		_left[kind] -= bars
		if _left[kind] <= 0.0:
			_left.erase(kind)
	if on_sixteenth and not _jingle.is_empty():
		_play(_jingle.pop_front())
	if _drifting != null:
		return
	_until_next -= bars
	if _until_next <= 0.0:
		launch(_next_kind())


## Send a power-up of [param kind] across, from a side picked at random.
func launch(kind: SpoutPowerup.Kind) -> SpoutPowerup:
	var extent := get_viewport_rect().size
	var powerup := SpoutPowerup.new()
	powerup.kind = kind
	powerup.collision_mask = bubble_mask
	powerup.heading = 1.0 if _rng.randf() < 0.5 else -1.0
	powerup.span = extent.x
	powerup.height = extent.y * _rng.randf_range(BAND_TOP, BAND_BOTTOM)
	powerup.position = powerup.path_at(0.0)
	powerup.struck.connect(_on_struck)
	powerup.missed.connect(_on_gone)
	_drifting = powerup
	add_child(powerup)
	return powerup


## Turn [param kind] on, or start its time over.
func grant(kind: SpoutPowerup.Kind) -> void:
	_left[kind] = EFFECT_BARS


func is_active(kind: SpoutPowerup.Kind) -> bool:
	return _left.has(kind)


func any_active() -> bool:
	return not _left.is_empty()


## Bars [param kind] has left; 0 when it is off.
func bars_left(kind: SpoutPowerup.Kind) -> float:
	return _left.get(kind, 0.0)


## How many bubbles leave the spout at once.
func bubbles_per_shot() -> int:
	if is_active(SpoutPowerup.Kind.TRIPLE):
		return 3
	return 2 if is_active(SpoutPowerup.Kind.DOUBLE) else 1


## The power-up on its way across, or null.
func drifting() -> SpoutPowerup:
	return _drifting


## The next kind out of a shuffled bag of all five, so each comes up once
## before any comes again, and never the same twice running.
func _next_kind() -> SpoutPowerup.Kind:
	if _bag.is_empty():
		_bag.assign(SpoutPowerup.Kind.values())
	var choices := _bag.filter(func(kind: int) -> bool: return kind != _last_kind)
	_last_kind = choices[_rng.randi_range(0, choices.size() - 1)]
	_bag.erase(_last_kind)
	return _last_kind as SpoutPowerup.Kind


func _on_struck(powerup: SpoutPowerup) -> void:
	grant(powerup.kind)
	_jingle = JINGLE.duplicate()
	if fluid != null:
		var at := powerup.global_position
		fluid.add_paint(at, SpoutPowerup.tint_of(powerup.kind), 1.2, 44.0, 0.5)
		for k in 6:
			var out := Vector2.from_angle(TAU * k / 6.0)
			var rim := at + out * SpoutPowerup.RADIUS
			fluid.add_velocity_impulse(rim, out * 1600.0, 30.0, 1.0 / 30.0)
	_on_gone(powerup)


func _on_gone(_powerup: SpoutPowerup) -> void:
	_drifting = null
	_until_next = _rng.randf_range(GAP_BARS_MIN, GAP_BARS_MAX)


func _play(semitones: int) -> void:
	var note := JINGLE_ROOT + key_root + semitones
	var voice := _synth.note_on(Band.midi_to_hz(note), 0.8)
	if voice != null:
		get_tree().create_timer(JINGLE_HOLD).timeout.connect(
			_release.bind(voice, voice.started_usec)
		)


func _release(voice: SynthVoice, started_usec: int) -> void:
	if is_instance_valid(voice) and voice.started_usec == started_usec:
		voice.note_off()


func _draw() -> void:
	if spout == null:
		return
	var at := to_local(spout.global_position) + BADGE_OFFSET
	for kind: SpoutPowerup.Kind in _left:
		var left: float = _left[kind]
		var tint := SpoutPowerup.tint_of(kind)
		# Blinks through its last bar.
		var alpha := 1.0 if left > 1.0 else 0.6 + 0.4 * sin(left * TAU * 4.0)
		draw_circle(at, BADGE_RADIUS, Color(ArtPalette.DEEP, 0.6 * alpha))
		SpoutPowerup.draw_icon(self, kind, at, BADGE_RADIUS * 1.4, alpha)
		var ring := Color(tint.lerp(ArtPalette.LIGHT, 0.3), alpha)
		var sweep := TAU * clampf(left / EFFECT_BARS, 0.0, 1.0)
		draw_arc(at, BADGE_RADIUS, 0.0, TAU, 32, Color(ring, 0.2 * alpha), 3.0, true)
		draw_arc(at, BADGE_RADIUS, -PI / 2.0, -PI / 2.0 + sweep, 32, ring, 3.0, true)
		at.x -= BADGE_GAP
