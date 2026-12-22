class_name KeptConstellations
extends Node2D
## The constellations taken out of the spout level, floating in the eye tank.
##
## The host keeps them ([member SharedLayers.kept]); this draws them over the
## eyes and plays them. Each one that has just been taken flies in from the
## left edge, trailing light, and lands with a burst of glints
## ([ConstellationSparkle]). From then on it plays its phrase on every bar,
## each star on the sixteenth it was first played on, twinkling as it sounds,
## in the band's key: it moves with every key change since it was taken
## ([member KeptConstellation.key_root]). It drifts a little with the water,
## kept on the screen by a soft pull towards the middle.
##
## The eye tank passes its presses on here ([method press], [method moved],
## [method release]). A tap on a constellation mutes it, as a tap mutes an
## eye: it fades to grey, a grey ring stays round it, and it plays nothing,
## until it is tapped again. A hold ([constant HOLD_SECONDS]) stamps it into
## the water as pigment, with a splash and a burst of glints, and it is gone.

## Seconds a constellation takes to fly in.
const ARRIVE_SECONDS := 1.0
## Seconds it takes to grey out when muted, or come back.
const GREY_SECONDS := 0.35
## Seconds a hold on one takes to stamp it.
const HOLD_SECONDS := 0.7
const HOLD_WANDER := 36.0
## A press that lets go within this many pixels and seconds is a tap, as on an
## eye.
const TAP_SLOP := 18.0
const TAP_SECONDS := 0.4
## How much of the current at its middle a constellation drifts with, and its
## pull towards the middle of the screen, 1/second^2.
const CURRENT_SHARE := 0.25
const CENTRE_PULL := 0.08
## How quickly its drift dies away, 1/second.
const DRIFT_DAMP := 0.6
## How far in from the screen's edge its stars are kept, in pixels.
const EDGE_MARGIN := 40.0
## How a star is drawn: its core, the glow round it, the ring a twinkle throws.
const STAR_RADIUS := 4.5
const GLOW_RADIUS := 15.0
const TWINKLE_RADIUS := 18.0
const TWINKLE_SECONDS := 0.5
## The ring round each star of a muted constellation, as round a muted eye,
## and the one that fills round each star of one being held.
const MUTED_COLOR := Color(UiTokens.MUTED, 0.75)
const MUTED_RING_WIDTH := 3.0
const RING_RADIUS := 17.0
const HOLD_COLOR := Color(1.0, 1.0, 1.0, 0.85)
const GREY := Color(0.55, 0.55, 0.58)
## How loud the notes are, as the pins' pluck.
const PLAY_LEVEL := 0.2
## Seconds a note is held before it is let go to ring.
const NOTE_HOLD_SECONDS := 0.04
## How hard a stamp splashes the water outward from each star.
const STAMP_SPLASH := 700.0

## The host: what it keeps, the tank, the band.
var shared: SharedLayers
var hold := PressHold.new()

var _synth: Synth
## The sixteenth (from the start of the music) last played; none yet.
var _last_sixteenth := -1
var _pressed: KeptConstellation
var _press_from := Vector2.ZERO
var _press_msec := 0


func _ready() -> void:
	z_index = 45
	var glow := CanvasItemMaterial.new()
	glow.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material = glow
	hold.hold_seconds = HOLD_SECONDS
	hold.wander = HOLD_WANDER
	var patch := SynthPatch.new()
	patch.waveform = SynthWavetable.Waveform.SINE
	patch.attack_seconds = 0.006
	patch.release_seconds = 1.1
	patch.level = PLAY_LEVEL
	patch.glide_seconds = 0.0
	_synth = Synth.new()
	_synth.name = "Voice"
	_synth.patch = patch
	_synth.polyphony = 16
	_synth.bus = AudioManager.SOLO_BUS
	add_child(_synth)


## The constellations kept, oldest first.
func kept() -> Array[KeptConstellation]:
	if shared == null:
		return [] as Array[KeptConstellation]
	return shared.kept


func _process(delta: float) -> void:
	for constellation in kept().duplicate():
		advance(constellation, delta)
	if _pressed != null and hold.poll(ConstellationGrab.now()):
		stamp(_pressed)
		_pressed = null
	tick(BubbleEmitter.heard_bars(), BubbleEmitter.sixteenths_per_bar())
	queue_redraw()


## Move [param constellation] on [param delta] seconds: its flight in, its
## grey, its twinkles and its drift.
func advance(constellation: KeptConstellation, delta: float) -> void:
	if constellation.arrival < 1.0:
		constellation.arrival = minf(1.0, constellation.arrival + delta / ARRIVE_SECONDS)
		if constellation.arrival >= 1.0:
			_burst(constellation)
	var towards := 1.0 if constellation.muted else 0.0
	constellation.grey = move_toward(constellation.grey, towards, delta / GREY_SECONDS)
	for star in constellation.stars:
		star.twinkle = maxf(0.0, star.twinkle - delta / TWINKLE_SECONDS)
	if constellation.arrival < 1.0 or constellation == _pressed:
		return
	var screen := get_viewport_rect()
	if shared != null and shared.fluid != null and is_instance_valid(shared.fluid):
		var current := shared.fluid.sample_velocity(to_global(constellation.centre))
		constellation.drift += current * CURRENT_SHARE * delta
	constellation.drift += (screen.get_center() - constellation.centre) * CENTRE_PULL * delta
	constellation.drift *= exp(-DRIFT_DAMP * delta)
	constellation.centre += constellation.drift * delta
	constellation.centre = keep_on_screen(constellation, screen)


## [param constellation]'s middle, moved if need be so every star is on
## [param screen] with [constant EDGE_MARGIN] to spare.
static func keep_on_screen(constellation: KeptConstellation, screen: Rect2) -> Vector2:
	var low := Vector2.INF
	var high := -Vector2.INF
	for star in constellation.stars:
		low = low.min(star.offset)
		high = high.max(star.offset)
	if constellation.stars.is_empty():
		return constellation.centre
	var inner := screen.grow(-EDGE_MARGIN)
	var from := inner.position - low
	var to := inner.end - high
	var centre := constellation.centre
	# A constellation wider than the screen sits in its middle.
	centre.x = clampf(centre.x, from.x, to.x) if from.x <= to.x else (from.x + to.x) * 0.5
	centre.y = clampf(centre.y, from.y, to.y) if from.y <= to.y else (from.y + to.y) * 0.5
	return centre


## Move the music on to [param now_bars], in bars of
## [param sixteenths_per_bar]: on each sixteenth reached, every landed,
## unmuted constellation plays its stars on it.
func tick(now_bars: float, sixteenths_per_bar: int) -> void:
	var per_bar := maxi(1, sixteenths_per_bar)
	var now := floori(now_bars * per_bar)
	if _last_sixteenth < 0 or now < _last_sixteenth or now - _last_sixteenth > 2:
		# Starting, or the music jumped: from here on, nothing played late.
		_last_sixteenth = now
		return
	while _last_sixteenth < now:
		_last_sixteenth += 1
		play_step(posmod(_last_sixteenth, per_bar), per_bar)


## Play every star on sixteenth [param step] of the bar. Returns the notes
## played.
func play_step(step: int, sixteenths_per_bar: int) -> Array[int]:
	var played: Array[int] = []
	for constellation in kept():
		if constellation.muted or constellation.arrival < 1.0:
			continue
		for star in constellation.stars_on(step, sixteenths_per_bar):
			var note := star.note + key_shift(constellation)
			star.twinkle = 1.0
			played.append(note)
			_sound(note, star.strength)
	return played


## Semitones [param constellation] is moved by to stay in the band's key: the
## nearest way from the key it was taken in to the key now.
func key_shift(constellation: KeptConstellation) -> int:
	if shared == null or shared.band == null or constellation.key_root < 0:
		return 0
	return wrapi(shared.band.key_root() - constellation.key_root, -6, 6)


## The constellation under [param at] (canvas units), the newest where two
## overlap; null when none is, or one is still flying in.
func constellation_at(at: Vector2) -> KeptConstellation:
	var local := to_local(at)
	var all := kept()
	for i in range(all.size() - 1, -1, -1):
		if all[i].arrival >= 1.0 and all[i].covers(local):
			return all[i]
	return null


## A press under way is followed here, before the GUI: one that slides on to
## the corner menu and lets go there still lets go of the constellation,
## rather than holding on until it is stamped. The eye tank starts presses
## ([method press]), from its unhandled input, so the menu keeps its own.
func _input(event: InputEvent) -> void:
	if _pressed == null:
		return
	var drag := event as InputEventScreenDrag
	if drag != null and drag.index == 0:
		moved(drag.position)
		return
	var motion := event as InputEventMouseMotion
	if motion != null and motion.device != InputEvent.DEVICE_ID_EMULATION:
		moved(motion.position)
		return
	var press_event := FluidCarousel.press_of(event)
	if not press_event.is_empty() and not press_event["pressed"]:
		release(press_event["position"])


## A press at [param at] (canvas units): on a constellation, a tap or a hold
## may follow, and it returns true.
func press(at: Vector2) -> bool:
	var constellation := constellation_at(at)
	if constellation == null:
		return false
	_pressed = constellation
	_press_from = at
	_press_msec = Time.get_ticks_msec()
	hold.end(hold.index)
	hold.begin(0, at, ConstellationGrab.now())
	return true


## The press moved to [param at].
func moved(at: Vector2) -> void:
	hold.moved(0, at)
	if not hold.is_holding():
		_pressed = null


## The press let go at [param at]: close by and soon after, it was a tap, and
## the constellation pressed is muted or unmuted. Returns it if so.
func release(at: Vector2) -> KeptConstellation:
	var constellation := _pressed
	_pressed = null
	hold.end(0)
	if constellation == null or not kept().has(constellation):
		return null
	if at.distance_to(_press_from) > TAP_SLOP:
		return null
	if Time.get_ticks_msec() - _press_msec > TAP_SECONDS * 1000.0:
		return null
	toggle_mute(constellation)
	return constellation


## The constellation being pressed, or null.
func pressed() -> KeptConstellation:
	return _pressed


## Mute [param constellation] if it plays, unmute it if it is muted.
func toggle_mute(constellation: KeptConstellation) -> void:
	constellation.muted = not constellation.muted


## Stamp [param constellation] into the water where it is, with a splash and
## a burst of glints, and let it go.
func stamp(constellation: KeptConstellation) -> void:
	if shared == null:
		return
	var fluid := shared.fluid
	if fluid != null and is_instance_valid(fluid):
		constellation.stamp(fluid, get_global_transform())
		for point in constellation.points():
			var out := (point - constellation.centre).normalized()
			if out == Vector2.ZERO:
				out = Vector2.UP
			fluid.add_velocity_impulse(to_global(point), out * STAMP_SPLASH, 30.0, 1.0 / 30.0)
	_burst(constellation)
	shared.let_go(constellation)


func _burst(constellation: KeptConstellation) -> void:
	var tints: Array[Color] = []
	for star in constellation.stars:
		tints.append(star.color)
	var parent := get_parent() if get_parent() != null else self
	var sparkle := ConstellationSparkle.make(
		ConstellationSparkle.Mode.BURST, constellation.points(), tints
	)
	parent.add_child(sparkle)
	sparkle.position = position


func _sound(note: int, strength: float) -> void:
	if _synth == null:
		return
	var voice := _synth.note_on(Band.midi_to_hz(note), strength)
	if voice != null and is_inside_tree():
		get_tree().create_timer(NOTE_HOLD_SECONDS).timeout.connect(
			_release_voice.bind(voice, voice.started_usec)
		)


func _release_voice(voice: SynthVoice, started_usec: int) -> void:
	if is_instance_valid(voice) and voice.started_usec == started_usec:
		voice.note_off()


## Where star [param i] of [param constellation] is drawn: in place once it
## has landed, flying in from beyond the left edge before.
static func drawn_at(constellation: KeptConstellation, i: int) -> Vector2:
	var at := constellation.centre + constellation.stars[i].offset
	var left := 1.0 - constellation.arrival
	if left <= 0.0:
		return at
	# Eased out: fast off the edge, settling into place.
	return at + Vector2(-(at.x + 120.0) * left * left, 30.0 * left * left)


func _draw() -> void:
	var now := ConstellationGrab.now()
	for constellation in kept():
		var shown := clampf(constellation.arrival * 2.0, 0.0, 1.0)
		var colors: Array[Color] = []
		for star in constellation.stars:
			colors.append(star.color.lerp(GREY, constellation.grey))
		for i in range(1, constellation.stars.size()):
			var tint := colors[i - 1].lerp(colors[i], 0.5)
			tint.a = 0.55 * shown
			draw_line(drawn_at(constellation, i - 1), drawn_at(constellation, i), tint, 2.0, true)
		for i in constellation.stars.size():
			var star := constellation.stars[i]
			var at := drawn_at(constellation, i)
			var glow := colors[i]
			glow.a = shown * (0.2 + 0.35 * star.twinkle)
			draw_circle(at, GLOW_RADIUS * (1.0 + 0.4 * star.twinkle), glow)
			var core := colors[i].lightened(0.4 * star.twinkle)
			core.a = shown
			draw_circle(at, STAR_RADIUS, core)
			if star.twinkle > 0.0:
				var ring := colors[i]
				ring.a = shown * star.twinkle * 0.6
				var radius := TWINKLE_RADIUS * (1.0 - star.twinkle) + STAR_RADIUS
				draw_arc(at, radius, 0.0, TAU, 24, ring, 1.2, true)
		var sweep := TAU * hold.progress(now) if constellation == _pressed else 0.0
		var muted := MUTED_COLOR
		muted.a *= constellation.grey
		for i in constellation.stars.size():
			var at := drawn_at(constellation, i)
			if constellation.grey > 0.0:
				draw_arc(at, RING_RADIUS, 0.0, TAU, 32, muted, MUTED_RING_WIDTH, true)
			if sweep > 0.0:
				draw_arc(
					at, RING_RADIUS + 5.0, -PI / 2.0, -PI / 2.0 + sweep, 32, HOLD_COLOR, 2.5, true
				)
