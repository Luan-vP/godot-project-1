class_name PinEcho
extends Node2D
## The spout level's delay. Every pin played comes back twice more, softer each
## time, after the pins' recharge: a popped pin returns on the next bar line,
## so the delay is a bar ([member delay_bars]). An echo keeps its sixteenth,
## so the bar's phrase loops whole, in time with the band, twice
## ([constant REPEATS], always): nearly as loud as it was played, then softer
## by the decay ([method level_of]). It replays the note that was played, even
## if the pins have scrolled to a new key since.
##
## The echoes have a mix bus of their own ([constant AudioManager.DELAY_BUS]),
## so the corner menu's mix ([MixPanel]) sets their volume, and their decay
## ([method set_decay_db]) beside it.
##
## Each bar's phrase is drawn as a constellation: a star where every pin
## played, joined in the order they played. When the bar ends it lifts off
## the pins and drifts up over them, carried a little by the current, a star
## twinkling as its echo sounds. After the last loop it is printed into the
## water as pigment ([DyePrint]) and the ghost fades out over it, leaving the
## shape to swirl away with the tank.
##
## A constellation in the air can be held and taken ([method phrase_at],
## [method take]): [ConstellationGrab] lifts it out to the eye tank. While a
## finger holds it, it stays still and is not printed.
##
## [BubbleEmitter] owns one: it calls [method record] for every pin it
## plays and [method tick] as the music moves.

## Emitted for every echo that sounds; [param repeat] is 1 for the first.
signal echoed(note: int, strength: float, repeat: int)

## How many times every note comes back. Always two, whatever the decay.
const REPEATS := 2
## How loud the first echo is, against the note it repeats.
const FIRST_LEVEL := 0.85
## dB each repeat drops below the one before, to begin with: 0.85, then 0.6.
const DECAY_DEFAULT_DB := 3.0
## The decay's range: from no drop at all to a second repeat barely there.
const DECAY_MAX_DB := 24.0
const _SETTINGS_SECTION := "audio"
const _DECAY_SETTING_KEY := "echo_decay_db"
## How far a constellation rises in a bar, in pixels.
const RISE_PER_BAR := 90.0
## How much of the current at its middle a constellation drifts with.
const CURRENT_SHARE := 0.4
## Seconds the ghost takes to fade once its shape is in the water.
const FADE_SECONDS := 0.9
## Pigment at a printed star's centre, and the dots' and lines' radii.
const PRINT_DENSITY := 1.3
const PRINT_DOT := 9.0
const PRINT_LINE := 3.5
## How a star is drawn: its core, the glow round it, and the ring a twinkle
## throws out.
const STAR_RADIUS := 4.5
const GLOW_RADIUS := 14.0
const TWINKLE_RADIUS := 18.0
const TWINKLE_SECONDS := 0.5
## Seconds a note is held before it is let go to ring, as [PinField] does.
const HOLD_SECONDS := 0.04

## The decay every echo shares, once read from the save; see [method get_decay_db].
static var _decay_db := NAN

## The pins it echoes, for their positions and loudness.
var pins: PinField
## The tank a finished constellation is printed into; none, and it only fades.
var fluid: FluidSimulation
## Bars between a note and its echo: the pins' recharge.
var delay_bars := 1

var _phrases: Array[Phrase] = []
var _echoes: Array[Echo] = []
var _synth: Synth
## Where the music was at the last [method tick], in bars.
var _now_bars := 0.0
var _sixteenths := 16


## One note played, as a star of the constellation.
class Star:
	var note: int
	var strength: float
	## Which sixteenth of its bar it played on.
	var step: int
	## Where its pin was, in this node's space, when it played.
	var at: Vector2
	var color: Color
	## 1 on a sound, easing to 0.
	var twinkle := 1.0


## A bar's notes.
class Phrase:
	var bar: int
	var stars: Array[Star] = []
	## How far it has risen and drifted since its bar ended.
	var drift := Vector2.ZERO
	var printed := false
	## Held by a finger: it stops drifting and is not printed until let go.
	var held := false
	## 1 until it is printed, then down to 0, when it goes.
	var fade := 1.0


## A repeat waiting for its sixteenth.
class Echo:
	var due: int
	var star: Star
	var repeat: int


func _ready() -> void:
	z_index = 15
	# Added light, so the ghost glows over the pins and the water.
	var glow := CanvasItemMaterial.new()
	glow.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material = glow
	var patch := SynthPatch.new()
	patch.waveform = SynthWavetable.Waveform.SINE
	patch.attack_seconds = 0.006
	patch.release_seconds = 1.3
	patch.level = pins.pluck_level if pins != null else 0.2
	patch.glide_seconds = 0.0
	_synth = Synth.new()
	_synth.name = "EchoVoice"
	_synth.patch = patch
	_synth.polyphony = 16
	_synth.bus = AudioManager.DELAY_BUS
	add_child(_synth)


func _process(delta: float) -> void:
	var seconds_per_bar := maxf(AudioManager.get_music_clock().seconds_per_bar(), 0.1)
	for phrase in _phrases.duplicate():
		for star in phrase.stars:
			star.twinkle = maxf(0.0, star.twinkle - delta / TWINKLE_SECONDS)
		if phrase.printed:
			phrase.fade -= delta / FADE_SECONDS
			if phrase.fade <= 0.0:
				_phrases.erase(phrase)
				continue
		if age_of(phrase) > 0.0 and not phrase.held:
			phrase.drift.y -= RISE_PER_BAR / seconds_per_bar * delta
			if fluid != null:
				phrase.drift += (
					fluid.sample_velocity(to_global(centre_of(phrase))) * CURRENT_SHARE * delta
				)
	queue_redraw()


## Echo [param note], played at [param strength] by the pin at
## [param at_global] on sixteenth [param sixteenth] (counted from the start
## of the music) of a bar of [param sixteenths_per_bar]: its repeats are
## queued, and it joins its bar's constellation.
func record(
	note: int, strength: float, at_global: Vector2, sixteenth: int, sixteenths_per_bar: int
) -> void:
	_sixteenths = maxi(1, sixteenths_per_bar)
	var bar := floori(float(sixteenth) / _sixteenths)
	var phrase := _phrase_for(bar)
	var star := Star.new()
	star.note = note
	star.strength = strength
	star.step = sixteenth - bar * _sixteenths
	star.at = to_local(at_global)
	star.color = PinField.note_color(note, 1.0).lightened(0.25)
	phrase.stars.append(star)
	for i in REPEATS:
		var echo := Echo.new()
		echo.due = sixteenth + (i + 1) * delay_bars * _sixteenths
		echo.star = star
		echo.repeat = i + 1
		_echoes.append(echo)


## Move the music on to [param now_bars], in bars of
## [param sixteenths_per_bar]: every echo whose sixteenth has come sounds,
## and every constellation whose last loop is over goes into the water.
func tick(now_bars: float, sixteenths_per_bar: int) -> void:
	_sixteenths = maxi(1, sixteenths_per_bar)
	_now_bars = now_bars
	var now := floori(now_bars * _sixteenths)
	for echo in _echoes.duplicate():
		if echo.due > now:
			continue
		_echoes.erase(echo)
		# One left far behind by a jump in the clock is dropped, not played late.
		if now - echo.due <= 1:
			_sound(echo)
	for phrase in _phrases:
		if not phrase.printed and not phrase.held and age_of(phrase) >= REPEATS * delay_bars:
			print_phrase(phrase)


## How loud repeat [param repeat] (1 for the first) is against the note it
## repeats: [constant FIRST_LEVEL], then [method get_decay_db] softer each time.
static func level_of(repeat: int) -> float:
	return FIRST_LEVEL * db_to_linear(-get_decay_db() * (repeat - 1))


## Set the dB each repeat drops below the one before, within 0 and
## [constant DECAY_MAX_DB], and keep the choice. Echoes already waiting
## sound at the new decay.
static func set_decay_db(db: float) -> void:
	_decay_db = clampf(db, 0.0, DECAY_MAX_DB)
	SaveManager.set_value(_SETTINGS_SECTION, _DECAY_SETTING_KEY, _decay_db)


## The dB each repeat drops below the one before.
static func get_decay_db() -> float:
	if is_nan(_decay_db):
		var saved: float = SaveManager.get_value(
			_SETTINGS_SECTION, _DECAY_SETTING_KEY, DECAY_DEFAULT_DB
		)
		_decay_db = clampf(saved, 0.0, DECAY_MAX_DB)
	return _decay_db


## The music started again: nothing waiting sounds, and every constellation
## still in the air goes into the water now.
func reset() -> void:
	_echoes.clear()
	for phrase in _phrases:
		if not phrase.printed:
			print_phrase(phrase)


## Bars since [param phrase]'s own bar ended: negative while it is still
## being played.
func age_of(phrase: Phrase) -> float:
	return _now_bars - (phrase.bar + 1)


## The middle of [param phrase]'s stars, where they are now.
func centre_of(phrase: Phrase) -> Vector2:
	var sum := Vector2.ZERO
	for star in phrase.stars:
		sum += star.at
	return sum / maxi(1, phrase.stars.size()) + phrase.drift


## Print [param phrase] into the tank where it is now, and start it fading.
func print_phrase(phrase: Phrase) -> void:
	phrase.printed = true
	if fluid == null or not is_instance_valid(fluid):
		return
	var world := fluid.get_world_rect()
	var points: Array[Vector2] = []
	var colors: Array[Color] = []
	for star in phrase.stars:
		points.append(to_global(star.at + phrase.drift) - world.position)
		colors.append(star.color)
	var grid := fluid.config.simulation_size()
	var picture := DyePrint.constellation(
		points, colors, world.size, grid, PRINT_DENSITY, PRINT_DOT, PRINT_LINE
	)
	if not picture.is_empty():
		fluid.add_dye(picture["dye"], picture["cell"])


## The constellation in the air under [param at_global], one that has lifted
## off its bar and is not yet in the water; null when there is none. The
## newest wins where two overlap.
func phrase_at(at_global: Vector2) -> Phrase:
	var at := to_local(at_global)
	for i in range(_phrases.size() - 1, -1, -1):
		var phrase := _phrases[i]
		if phrase.printed or phrase.stars.is_empty() or age_of(phrase) < 0.0:
			continue
		if _covers(phrase, at):
			return phrase
	return null


## Take [param phrase] out of the air: it is drawn here no more and never
## printed. Its echoes still waiting sound as they would. Returns it as a
## [KeptConstellation] whose points are global (canvas) positions.
func take(phrase: Phrase) -> KeptConstellation:
	_phrases.erase(phrase)
	var points: Array[Vector2] = []
	var notes: Array[int] = []
	var strengths: Array[float] = []
	var steps: Array[int] = []
	var colors: Array[Color] = []
	for star in phrase.stars:
		points.append(to_global(star.at + phrase.drift))
		notes.append(star.note)
		strengths.append(star.strength)
		steps.append(star.step)
		colors.append(star.color)
	return KeptConstellation.from_points(points, notes, strengths, steps, colors)


func phrase_count() -> int:
	return _phrases.size()


func pending_count() -> int:
	return _echoes.size()


## The constellations, oldest first, for tests and the HUD.
func phrases() -> Array[Phrase]:
	return _phrases


func _phrase_for(bar: int) -> Phrase:
	for phrase in _phrases:
		if phrase.bar == bar:
			return phrase
	var phrase := Phrase.new()
	phrase.bar = bar
	_phrases.append(phrase)
	return phrase


func _covers(phrase: Phrase, at: Vector2) -> bool:
	for i in phrase.stars.size():
		var point := phrase.stars[i].at + phrase.drift
		if point.distance_to(at) <= KeptConstellation.STAR_REACH:
			return true
		if i > 0:
			var from := phrase.stars[i - 1].at + phrase.drift
			var nearest := Geometry2D.get_closest_point_to_segment(at, from, point)
			if nearest.distance_to(at) <= KeptConstellation.LINE_REACH:
				return true
	return false


func _sound(echo: Echo) -> void:
	var strength := echo.star.strength * level_of(echo.repeat)
	echo.star.twinkle = 1.0
	if _synth != null:
		var voice := _synth.note_on(Band.midi_to_hz(echo.star.note), strength)
		if voice != null and is_inside_tree():
			get_tree().create_timer(HOLD_SECONDS).timeout.connect(
				_release.bind(voice, voice.started_usec)
			)
	echoed.emit(echo.star.note, strength, echo.repeat)


func _release(voice: SynthVoice, started_usec: int) -> void:
	if is_instance_valid(voice) and voice.started_usec == started_usec:
		voice.note_off()


## How strongly [param phrase] shows: faint while it is being played, at its
## brightest as it lifts off, dimming with each loop, then fading out.
func _alpha(phrase: Phrase) -> float:
	var age := age_of(phrase)
	var loops := float(REPEATS * delay_bars)
	var shown := 0.45 if age < 0.0 else lerpf(0.85, 0.45, clampf(age / loops, 0.0, 1.0))
	if phrase.held:
		shown = 1.0
	return shown * clampf(phrase.fade, 0.0, 1.0)


func _draw() -> void:
	for phrase in _phrases:
		var alpha := _alpha(phrase)
		if alpha <= 0.0:
			continue
		for i in range(1, phrase.stars.size()):
			var a := phrase.stars[i - 1]
			var b := phrase.stars[i]
			var tint := a.color.lerp(b.color, 0.5)
			tint.a = alpha * 0.55
			draw_line(a.at + phrase.drift, b.at + phrase.drift, tint, 2.0, true)
		for star in phrase.stars:
			var at := star.at + phrase.drift
			var glow := star.color
			glow.a = alpha * (0.18 + 0.3 * star.twinkle)
			draw_circle(at, GLOW_RADIUS * (1.0 + 0.4 * star.twinkle), glow)
			var core := star.color.lightened(0.4 * star.twinkle)
			core.a = alpha
			draw_circle(at, STAR_RADIUS, core)
			if star.twinkle > 0.0:
				var ring := star.color
				ring.a = alpha * star.twinkle * 0.6
				draw_arc(
					at,
					TWINKLE_RADIUS * (1.0 - star.twinkle) + STAR_RADIUS,
					0.0,
					TAU,
					24,
					ring,
					1.2,
					true
				)
