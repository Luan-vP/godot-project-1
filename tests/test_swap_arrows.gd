extends GutTest
## Covers the corner arrows that hint at changing level: when they show, and
## what a tap on one does. Two stand-in levels take the place of the real
## ones, as in test_carousel_swipe.gd.

const STAND_IN_NAMES: Array[String] = ["ArrowStandInA", "ArrowStandInB", "ArrowStandInC"]
const STAND_IN_DIR := "user://test_swap_arrows_"

var _carousel: FluidCarousel


func before_all() -> void:
	for stand_in_name in STAND_IN_NAMES:
		var level := Node2D.new()
		level.name = stand_in_name
		var packed := PackedScene.new()
		packed.pack(level)
		ResourceSaver.save(packed, _stand_in_path(stand_in_name))
		level.free()


func after_all() -> void:
	for stand_in_name in STAND_IN_NAMES:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_stand_in_path(stand_in_name)))


func before_each() -> void:
	_carousel = FluidCarousel.new()
	_carousel.slide_seconds = 0.0
	var paths: Array[String] = []
	for stand_in_name in STAND_IN_NAMES:
		paths.append(_stand_in_path(stand_in_name))
	_carousel.level_paths = paths
	add_child_autofree(_carousel)


func after_each() -> void:
	AudioManager.set_tempo(120.0, 4)


func test_they_show_after_three_quiet_seconds_for_two_more() -> void:
	assert_false(SwapArrows.shown_after(0.0), "Not straight away")
	assert_false(SwapArrows.shown_after(2.9), "Not before three seconds")
	assert_true(SwapArrows.shown_after(3.0), "At three seconds")
	assert_true(SwapArrows.shown_after(4.9), "Still, just under two seconds later")
	assert_false(SwapArrows.shown_after(5.0), "Gone again after two")
	assert_false(SwapArrows.shown_after(60.0), "And they stay gone")


func test_a_tap_or_a_held_drag_is_action_but_a_resting_cursor_is_not() -> void:
	assert_true(SwapArrows.is_action(_touch(Vector2.ZERO, true)), "A touch")
	var drag := InputEventMouseMotion.new()
	drag.button_mask = MOUSE_BUTTON_MASK_LEFT
	assert_true(SwapArrows.is_action(drag), "A held-button drag")
	assert_false(SwapArrows.is_action(InputEventMouseMotion.new()), "A cursor moving")


func test_the_arrows_sit_in_the_bottom_corners_inside_the_safe_area() -> void:
	var screen := Vector2(1152, 648)
	var insets := Vector4(40, 0, 40, 20)
	assert_eq(SwapArrows.step_at(Vector2(60, 610), screen, insets), -1, "Bottom left: back")
	assert_eq(SwapArrows.step_at(Vector2(1090, 610), screen, insets), 1, "Bottom right: next")
	assert_eq(SwapArrows.step_at(Vector2(20, 610), screen, insets), 0, "Under the rounded corner")
	assert_eq(SwapArrows.step_at(Vector2(576, 610), screen, insets), 0, "Bottom middle")
	assert_eq(SwapArrows.step_at(Vector2(60, 300), screen, insets), 0, "Up the side")


func test_they_stay_clear_of_the_rhythm_levels_drum_centres() -> void:
	var screen := Vector2(1152, 648)
	for pad in [DrumPads.Pad.KICK, DrumPads.Pad.SNARE]:
		assert_eq(
			SwapArrows.step_at(DrumPads.centre(pad, screen), screen), 0, DrumPads.name_of(pad)
		)


func test_a_tap_on_a_showing_arrow_changes_level() -> void:
	# A headless window is too small to hold two separate corners.
	var window := get_tree().root
	var was := window.size
	window.size = Vector2i(1152, 648)
	var arrows := _carousel.swap_arrows()
	var screen := _carousel.get_viewport_rect().size
	_show(arrows)
	arrows._input(_touch(SwapArrows.touch_rect(1, screen).get_center(), true))
	assert_eq(_carousel.current_index(), 1, "Right arrow: the next level")
	_show(arrows)
	arrows._input(_touch(SwapArrows.touch_rect(-1, screen).get_center(), true))
	assert_eq(_carousel.current_index(), 0, "Left arrow: back again")
	_show(arrows)
	arrows._input(_touch(SwapArrows.touch_rect(-1, screen).get_center(), true))
	assert_eq(_carousel.current_index(), 2, "Left from the first: round to the last")
	window.size = was


func test_a_tap_where_a_faded_arrow_would_be_does_nothing_but_wake_the_clock() -> void:
	var arrows := _carousel.swap_arrows()
	var screen := _carousel.get_viewport_rect().size
	arrows.idle = 2.5
	arrows._input(_touch(SwapArrows.touch_rect(1, screen).get_center(), true))
	assert_eq(_carousel.current_index(), 0, "Still on the first level")
	assert_eq(arrows.idle, 0.0, "The quiet spell starts again")


func test_they_fade_in_when_left_alone_and_out_again() -> void:
	var arrows := _carousel.swap_arrows()
	assert_false(arrows.is_showing(), "Hidden at the start")
	arrows.idle = SwapArrows.APPEAR_AFTER
	arrows._process(SwapArrows.FADE_SECONDS)
	assert_true(arrows.is_showing(), "Faded in")
	arrows._process(SwapArrows.LINGER + SwapArrows.FADE_SECONDS)
	assert_false(arrows.is_showing(), "Faded away again")


func test_a_carousel_of_one_has_none() -> void:
	var solo := FluidCarousel.new()
	var paths: Array[String] = [_stand_in_path(STAND_IN_NAMES[0])]
	solo.level_paths = paths
	add_child_autofree(solo)
	assert_null(solo.swap_arrows(), "Nothing to swap to")


## Bring the arrows fully in, as if the player had left them alone.
func _show(arrows: SwapArrows) -> void:
	arrows.idle = SwapArrows.APPEAR_AFTER
	arrows._process(SwapArrows.FADE_SECONDS)


func _stand_in_path(stand_in_name: String) -> String:
	return "%s%s.tscn" % [STAND_IN_DIR, stand_in_name]


func _touch(at: Vector2, pressed: bool) -> InputEventScreenTouch:
	var touch := InputEventScreenTouch.new()
	touch.index = 0
	touch.position = at
	touch.pressed = pressed
	return touch
