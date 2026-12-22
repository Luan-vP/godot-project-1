extends GutTest
## Covers taking a constellation out of the spout level and keeping it in the
## eye tank: a hold on one in the air takes it ([ConstellationGrab]) and the
## host keeps it; in the eye tank it plays its phrase on every bar
## ([KeptConstellations]), a tap mutes it as a tap mutes an eye, and a hold
## stamps it into the water and lets it go.

const Hosting := preload("res://tests/hosting.gd")
const SPOUT := preload("res://features/levels/spout/bubbles/level_three.tscn")
const EYES := preload("res://features/levels/secret_eyes/eye_band_demo.tscn")


func after_each() -> void:
	AudioManager.set_tempo(120.0, 4)
	AudioManager.set_music_time_source(WallClockMusicTime.new())


func _kept(points: Array[Vector2], steps: Array[int]) -> KeptConstellation:
	var notes: Array[int] = []
	var strengths: Array[float] = []
	var colors: Array[Color] = []
	for i in points.size():
		notes.append(60 + i)
		strengths.append(0.8)
		colors.append(Color.WHITE)
	return KeptConstellation.from_points(points, notes, strengths, steps, colors)


## The spout level with one constellation lifted off its bar, in the air.
func _spout_with_constellation() -> SpoutLevel:
	AudioManager.set_music_time_source(ScriptedMusicTime.new())
	var level: SpoutLevel = SPOUT.instantiate()
	Hosting.host(self, level).game_menu.visible = false
	var emitter: BubbleEmitter = level.emitter
	emitter.reads_input = false
	var sixteenth := 1.0 / BubbleEmitter.sixteenths_per_bar()
	var live := level.pins.live_pins()
	emitter.tick_clock(0.01)
	emitter.stick(emitter.fire(), live[1], 400.0)
	emitter.stick(emitter.fire(), live[6], 400.0)
	emitter.tick_clock(sixteenth + 0.001)
	emitter.tick_clock(1.1)
	return level


func _eyes() -> Node2D:
	var level: Node2D = EYES.instantiate()
	Hosting.host(self, level).game_menu.visible = false
	return level


func test_a_constellation_covers_its_stars_and_the_lines_between() -> void:
	var kept := _kept(
		[Vector2(100, 100), Vector2(300, 100)] as Array[Vector2], [0, 4] as Array[int]
	)
	assert_eq(kept.centre, Vector2(200, 100))
	assert_true(kept.covers(Vector2(105, 110)), "On a star")
	assert_true(kept.covers(Vector2(200, 112)), "On the line")
	assert_false(kept.covers(Vector2(200, 160)), "Off it")
	assert_eq(kept.stars_on(4, 16).size(), 1)
	assert_eq(kept.stars_on(4, 16)[0].note, 61)


func test_the_host_keeps_at_most_so_many_stamping_the_oldest() -> void:
	var shared := SharedLayers.new()
	add_child_autofree(shared)
	var first := _kept([Vector2(10, 10)] as Array[Vector2], [0] as Array[int])
	shared.keep(first)
	for i in SharedLayers.MAX_KEPT:
		shared.keep(_kept([Vector2(10, 10)] as Array[Vector2], [0] as Array[int]))
	assert_eq(shared.kept.size(), SharedLayers.MAX_KEPT)
	assert_false(shared.kept.has(first), "The oldest made room")


func test_holding_a_constellation_in_the_spout_takes_it_to_the_host() -> void:
	var level := _spout_with_constellation()
	var echo := (level.emitter as BubbleEmitter).echo
	var grab := (level.emitter as BubbleEmitter).grab
	assert_eq(echo.phrase_count(), 1)
	var phrase: PinEcho.Phrase = echo.phrases()[0]
	var at := echo.to_global(phrase.stars[0].at + phrase.drift)
	assert_eq(echo.phrase_at(at), phrase, "Found under a finger")
	assert_true(grab.press(0, at), "A press on it is the grab's")
	assert_true(phrase.held, "It stops while held")
	echo.tick(3.5, BubbleEmitter.sixteenths_per_bar())
	assert_false(phrase.printed, "Never printed while held")
	var kept := grab.take_held()
	assert_not_null(kept)
	assert_eq(echo.phrase_count(), 0, "Gone from the spout")
	var shared := SharedLayers.find(level)
	assert_eq(shared.kept, [kept] as Array[KeptConstellation], "Kept by the host")
	assert_eq(kept.stars.size(), 2)
	assert_eq(kept.stars[0].step, 1, "Each star keeps its sixteenth")
	assert_eq(kept.key_root, shared.band.key_root())
	assert_not_null(level.find_child("ConstellationSparkle", true, false), "And it sparkles away")


func test_a_press_off_every_constellation_is_left_for_the_spout() -> void:
	var level := _spout_with_constellation()
	var grab := (level.emitter as BubbleEmitter).grab
	assert_false(grab.press(0, Vector2(-500.0, -500.0)))
	assert_null(grab.held())


func test_letting_go_early_leaves_it_rising() -> void:
	var level := _spout_with_constellation()
	var echo := (level.emitter as BubbleEmitter).echo
	var grab := (level.emitter as BubbleEmitter).grab
	var phrase: PinEcho.Phrase = echo.phrases()[0]
	grab.press(0, echo.to_global(phrase.stars[0].at + phrase.drift))
	grab.hold.end(0)
	grab._process(0.016)
	assert_false(phrase.held)
	assert_null(grab.held())
	assert_eq(echo.phrase_count(), 1, "Still in the spout")


func test_a_kept_constellation_plays_its_phrase_in_the_eye_tank() -> void:
	var level := _eyes()
	var keeper: KeptConstellations = level.call("kept_constellations")
	var shared := SharedLayers.find(level)
	var kept := _kept(
		[Vector2(300, 300), Vector2(400, 300)] as Array[Vector2], [0, 4] as Array[int]
	)
	kept.key_root = shared.band.key_root()
	shared.keep(kept)
	assert_eq(keeper.play_step(0, 16), [] as Array[int], "Silent while it flies in")
	kept.arrival = 1.0
	assert_eq(keeper.play_step(0, 16), [60] as Array[int])
	assert_eq(keeper.play_step(4, 16), [61] as Array[int])
	assert_eq(keeper.play_step(2, 16), [] as Array[int])
	keeper.toggle_mute(kept)
	assert_eq(keeper.play_step(0, 16), [] as Array[int], "Muted, it plays nothing")


func test_it_stays_in_the_bands_key() -> void:
	var level := _eyes()
	var keeper: KeptConstellations = level.call("kept_constellations")
	var shared := SharedLayers.find(level)
	var kept := _kept([Vector2(300, 300)] as Array[Vector2], [0] as Array[int])
	kept.arrival = 1.0
	kept.key_root = posmod(shared.band.key_root() - 5, 12)
	shared.keep(kept)
	assert_eq(keeper.key_shift(kept), 5)
	kept.key_root = posmod(shared.band.key_root() + 5, 12)
	assert_eq(keeper.key_shift(kept), -5, "The nearest way round")


func test_a_tap_on_it_mutes_it_and_another_unmutes_it() -> void:
	var level := _eyes()
	var keeper: KeptConstellations = level.call("kept_constellations")
	var shared := SharedLayers.find(level)
	# Every eye out of the way, so the tap can only be on the constellation.
	for child in level.get_children():
		if child is FloatyEye:
			(child as FloatyEye).global_position = Vector2(-1000.0, -1000.0)
	var kept := _kept(
		[Vector2(300, 300), Vector2(380, 320)] as Array[Vector2], [0, 4] as Array[int]
	)
	kept.arrival = 1.0
	shared.keep(kept)
	var at := level.get_global_transform_with_canvas() * Vector2(300, 300)
	assert_eq(keeper.constellation_at(at), kept)
	_click(level, at, true)
	_click(level, at + Vector2(3.0, 2.0), false)
	assert_true(kept.muted, "Muted")
	_click(level, at, true)
	_click(level, at, false)
	assert_false(kept.muted, "Unmuted")


func test_a_hold_stamps_it_and_it_is_gone() -> void:
	var level := _eyes()
	var keeper: KeptConstellations = level.call("kept_constellations")
	var shared := SharedLayers.find(level)
	var kept := _kept([Vector2(300, 300)] as Array[Vector2], [0] as Array[int])
	kept.arrival = 1.0
	shared.keep(kept)
	assert_true(keeper.press(Vector2(300, 300)))
	# Held long enough: started well before now.
	keeper.hold.end(0)
	keeper.hold.begin(0, Vector2(300, 300), ConstellationGrab.now() - 10.0)
	keeper._process(0.016)
	assert_true(shared.kept.is_empty(), "Stamped and let go")
	assert_null(keeper.release(Vector2(300, 300)), "Letting go after is not a tap")


func test_it_is_kept_on_the_screen() -> void:
	var kept := _kept([Vector2(0, 0), Vector2(100, 0)] as Array[Vector2], [0, 1] as Array[int])
	kept.centre = Vector2(-400.0, 2000.0)
	var screen := Rect2(0, 0, 1000, 600)
	var centre := KeptConstellations.keep_on_screen(kept, screen)
	assert_eq(
		centre,
		Vector2(KeptConstellations.EDGE_MARGIN + 50.0, 600.0 - KeptConstellations.EDGE_MARGIN)
	)


func test_a_sparkle_runs_its_course_and_is_over() -> void:
	var sparkle := ConstellationSparkle.make(
		ConstellationSparkle.Mode.LEAVE,
		[Vector2(200, 200), Vector2(260, 220)] as Array[Vector2],
		[Color.RED, Color.BLUE] as Array[Color]
	)
	add_child_autofree(sparkle)
	assert_false(sparkle.is_over())
	sparkle.advance(ConstellationSparkle.FLARE_SECONDS + ConstellationSparkle.FLY_SECONDS)
	assert_lt(sparkle.star_at(0).x, 0.0, "Off the left edge")
	for i in 30:
		sparkle.advance(0.1)
	assert_true(sparkle.is_over())


func _click(level: Node2D, at: Vector2, pressed: bool) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = pressed
	click.position = at
	level.call("_unhandled_input", click)


func test_a_release_the_menu_takes_still_lets_go_in_the_spout() -> void:
	var level := _spout_with_constellation()
	var echo := (level.emitter as BubbleEmitter).echo
	var grab := (level.emitter as BubbleEmitter).grab
	var phrase: PinEcho.Phrase = echo.phrases()[0]
	var at := echo.to_global(phrase.stars[0].at + phrase.drift)
	grab.press(ConstellationGrab.MOUSE_INDEX, at)
	# Seen before the GUI, which would take it over the menu.
	grab._input(_mouse(at, false))
	grab._process(0.016)
	assert_null(grab.held(), "Let go")
	assert_false(phrase.held)
	assert_eq(echo.phrase_count(), 1, "Not taken")


func test_a_release_the_menu_takes_still_lets_go_in_the_eye_tank() -> void:
	var level := _eyes()
	var keeper: KeptConstellations = level.call("kept_constellations")
	var shared := SharedLayers.find(level)
	var kept := _kept([Vector2(300, 300)] as Array[Vector2], [0] as Array[int])
	kept.arrival = 1.0
	shared.keep(kept)
	assert_true(keeper.press(Vector2(300, 300)))
	keeper._input(_mouse(Vector2(300, 300) + Vector2(60.0, 0.0), false))
	assert_null(keeper.pressed(), "Let go")
	keeper.hold.end(0)
	keeper.hold.begin(0, Vector2(300, 300), ConstellationGrab.now() - 10.0)
	keeper._process(0.016)
	assert_eq(shared.kept, [kept] as Array[KeptConstellation], "Never stamped")


func _mouse(at: Vector2, pressed: bool) -> InputEventMouseButton:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = pressed
	click.position = at
	return click
