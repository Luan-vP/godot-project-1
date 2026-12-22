extends GutTest
## Covers the spout's power-ups: drifting across to where the spout can hit
## them, bursting on a bubble, how long each effect lasts, and what each of
## the five does to the bubbles and the ducks.

const LEVEL := preload("res://features/levels/spout/bubbles/level_three.tscn")
const _TEST_SETTINGS_PATH := "user://test_spout_powerups_settings.cfg"

var _level: SpoutLevel
var _emitter: BubbleEmitter
var _powerups: SpoutPowerups


## The level with the music held still: the tests move it with
## [method BubbleEmitter.tick_clock].
func before_each() -> void:
	SaveManager.settings_path = _TEST_SETTINGS_PATH
	SaveManager.reload()
	AudioManager.set_music_time_source(ScriptedMusicTime.new())
	_level = LEVEL.instantiate()
	# On the game's own canvas: headless, the test window is only 64 px wide.
	var screen := SubViewport.new()
	screen.size = Vector2i(1152, 648)
	add_child_autofree(screen)
	var shared := SharedLayers.new()
	screen.add_child(shared)
	shared.stage.add_child(_level)
	_emitter = _level.emitter
	_emitter.reads_input = false
	_powerups = _emitter.powerups
	_emitter.tick_clock(0.0)


func after_each() -> void:
	if FileAccess.file_exists(_TEST_SETTINGS_PATH):
		DirAccess.remove_absolute(_TEST_SETTINGS_PATH)
	SaveManager.settings_path = SaveManager.DEFAULT_SETTINGS_PATH
	SaveManager.reload()
	AudioManager.set_tempo(120.0, 4)
	AudioManager.set_music_time_source(WallClockMusicTime.new())


func test_there_are_five_each_with_an_icon_and_a_name() -> void:
	assert_eq(SpoutPowerup.Kind.size(), 5)
	assert_eq(SpoutPowerup.ICONS.size(), 5)
	assert_eq(SpoutPowerup.TITLES.size(), 5)


func test_one_sets_off_after_the_first_bars_and_only_one() -> void:
	_powerups.tick(SpoutPowerups.FIRST_BARS - 0.1, false)
	assert_null(_powerups.drifting())
	_powerups.tick(0.2, false)
	var first := _powerups.drifting()
	assert_not_null(first)
	_powerups.tick(20.0, false)
	assert_eq(_powerups.drifting(), first, "The next waits for this one to go")


func test_all_five_come_round_before_any_repeats_and_never_twice_running() -> void:
	var last := -1
	for bag in 20:
		var seen := {}
		for i in 5:
			var kind := _powerups._next_kind()
			assert_ne(int(kind), last)
			last = kind
			seen[kind] = true
		assert_eq(seen.size(), 5)


func test_it_drifts_right_across_between_the_spout_and_the_ducks() -> void:
	var powerup := _powerups.launch(SpoutPowerup.Kind.DOUBLE)
	var width := _level.get_viewport_rect().size.x
	var ducks_top := _level.pins.area.position.y
	for heading: float in [1.0, -1.0]:
		powerup.heading = heading
		var start := powerup.path_at(0.0).x
		var end := powerup.path_at(SpoutPowerup.CROSS_SECONDS).x
		assert_lt(minf(start, end), -SpoutPowerup.RADIUS, "Out of sight at one side")
		assert_gt(maxf(start, end), width + SpoutPowerup.RADIUS, "And at the other")
		assert_eq(signf(end - start), heading)
	for height: float in [SpoutPowerups.BAND_TOP, SpoutPowerups.BAND_BOTTOM]:
		var y := height * _level.get_viewport_rect().size.y
		var reach := SpoutPowerup.BOB + SpoutPowerup.RADIUS
		assert_gt(y - reach, _level.spout.position.y + _level.spout.barrel_length)
		assert_lt(y + reach, ducks_top)


func test_one_missed_goes_and_grants_nothing() -> void:
	var powerup := _powerups.launch(SpoutPowerup.Kind.DOUBLE)
	powerup._physics_process(SpoutPowerup.CROSS_SECONDS + 0.1)
	assert_true(powerup.is_queued_for_deletion())
	assert_null(_powerups.drifting())
	assert_false(_powerups.is_active(SpoutPowerup.Kind.DOUBLE))


func test_a_fired_bubble_bursts_it_and_flies_on() -> void:
	var powerup := _powerups.launch(SpoutPowerup.Kind.TRIPLE)
	# Halfway across: right under the spout, which points straight down.
	powerup.age = SpoutPowerup.CROSS_SECONDS * 0.5
	var bubble := _emitter.fire()
	await wait_until(func() -> bool: return powerup.is_burst(), 1.0)
	assert_true(powerup.is_burst(), "Shot")
	assert_true(_powerups.is_active(SpoutPowerup.Kind.TRIPLE), "And on")
	assert_null(_powerups.drifting())
	assert_gt(bubble.linear_velocity.y, BubbleEmitter.MUZZLE_SPEED * 0.9, "Not slowed")


func test_an_effect_runs_out_and_another_hit_starts_it_over() -> void:
	_powerups.grant(SpoutPowerup.Kind.DOUBLE)
	_powerups.tick(SpoutPowerups.EFFECT_BARS - 1.0, false)
	assert_almost_eq(_powerups.bars_left(SpoutPowerup.Kind.DOUBLE), 1.0, 0.001)
	_powerups.grant(SpoutPowerup.Kind.DOUBLE)
	assert_eq(_powerups.bars_left(SpoutPowerup.Kind.DOUBLE), SpoutPowerups.EFFECT_BARS)
	_powerups.tick(SpoutPowerups.EFFECT_BARS, false)
	assert_false(_powerups.is_active(SpoutPowerup.Kind.DOUBLE))


func test_double_and_triple_fire_more_a_shot() -> void:
	_emitter.fire_shot()
	assert_eq(_emitter.in_play(), 1)
	_powerups.grant(SpoutPowerup.Kind.DOUBLE)
	_emitter.fire_shot()
	assert_eq(_emitter.in_play(), 3)
	_powerups.grant(SpoutPowerup.Kind.TRIPLE)
	_emitter.fire_shot()
	assert_eq(_emitter.in_play(), 6, "Triple wins over double")
	var fan := _emitter._bubbles.slice(3)
	for i in 2:
		var gap: float = fan[i].position.distance_to(fan[i + 1].position)
		assert_gt(gap, SpoutBubble.RADIUS * 2.0, "Side by side, not on top of each other")
		var closing: Vector2 = fan[i + 1].linear_velocity - fan[i].linear_velocity
		assert_gt(closing.dot(fan[i + 1].position - fan[i].position), 0.0, "Fanning out")


func test_ripple_spreads_to_neighbours_a_sixteenth_later_and_stops() -> void:
	var sixteenth := 1.0 / BubbleEmitter.sixteenths_per_bar()
	_powerups.grant(SpoutPowerup.Kind.RIPPLE)
	var pin := _level.pins.live_pins()[8]
	_emitter.stick(_emitter.fire(), pin, 1300.0)
	_emitter.tick_clock(sixteenth * 1.01)
	assert_eq(_emitter.played_count(), 1, "The struck duck")
	assert_eq(_emitter.stuck_count(), BubbleEmitter.RIPPLE_PINS, "Its neighbours wait")
	_emitter.tick_clock(sixteenth * 2.01)
	assert_eq(_emitter.played_count(), 1 + BubbleEmitter.RIPPLE_PINS)
	assert_eq(_emitter.stuck_count(), 0, "And it goes no further")


func test_quick_ducks_come_back_on_the_beat() -> void:
	var pin := _level.pins.live_pins()[0]
	_level.pins.pop(pin)
	_emitter.tick_clock(0.26)
	assert_true(_level.pins.is_popped(pin), "Normally gone until the bar")
	_powerups.grant(SpoutPowerup.Kind.QUICK)
	_emitter.tick_clock(0.49)
	assert_true(_level.pins.is_popped(pin))
	_emitter.tick_clock(0.51)
	assert_false(_level.pins.is_popped(pin), "Back on the next beat")


func test_the_magnet_bends_a_bubble_to_a_duck_at_the_same_speed() -> void:
	var pin := _level.pins.live_pins()[0]
	var duck := _level.pins.to_global(_level.pins.pin_position(pin))
	var bubble := _emitter.fire()
	bubble.global_position = duck + Vector2(-60.0, -60.0)
	bubble.linear_velocity = Vector2(0.0, 500.0)
	_emitter._pull_to_ducks(1.0 / 60.0)
	assert_gt(bubble.linear_velocity.x, 0.0, "Turned towards it")
	assert_almost_eq(bubble.linear_velocity.length(), 500.0, 0.1)
	bubble.global_position = Vector2(duck.x, 100.0)
	bubble.linear_velocity = Vector2(300.0, 0.0)
	_emitter._pull_to_ducks(1.0 / 60.0)
	assert_eq(bubble.linear_velocity, Vector2(300.0, 0.0), "Out of reach: left alone")


func test_a_crowd_of_ducks_plays_softer_each_with_a_power_up_on() -> void:
	var heard: Array[float] = []
	_level.pins.pin_hit.connect(
		func(_pin: int, _note: int, strength: float) -> void: heard.append(strength)
	)
	var ducks := _level.pins.live_pins()
	for powered: bool in [false, true]:
		if powered:
			_powerups.grant(SpoutPowerup.Kind.TRIPLE)
		for i in 4:
			_emitter.stick(_emitter.fire(), ducks[i + (4 if powered else 0)], 1300.0)
		_emitter.play_waiting()
	assert_eq(heard, [1.0, 1.0, 1.0, 1.0, 0.5, 0.5, 0.5, 0.5] as Array[float])
