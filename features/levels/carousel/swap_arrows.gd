class_name SwapArrows
extends CanvasLayer
## Two small arrows in the bottom corners, a hint that the screen can be
## swapped: the left one for the previous level, the right one for the next.
##
## They keep out of the way. After [constant APPEAR_AFTER] seconds with no
## taps they fade in; after [constant LINGER] more with no action they fade
## away again, and they only come back after the next tap and another quiet
## spell. A tap anywhere else counts as action and sends them away. While they
## show, tapping one changes level ([signal stepped]); faded out, they take
## no taps.
##
## Every press is watched in [method _input], and this layer sits after the
## levels in the tree, so it hears a press before they do: a tap on a showing
## arrow is taken, and the level under it never sees it.

## Asks for a level change: 1 for the next level, -1 for the previous.
signal stepped(step: int)

## Seconds with no taps before the arrows fade in.
const APPEAR_AFTER := 3.0
## Seconds they stay, with no action, before fading away again.
const LINGER := 2.0
## Seconds a fade in or out takes.
const FADE_SECONDS := 0.4
## The square in each bottom corner, from the safe area's edges, that a tap
## on an arrow lands in: big enough for a thumb, small enough to stay clear
## of the rhythm level's corner drums.
const TOUCH_SIZE := 64.0
## The chevron drawn in the middle of that square.
const CHEVRON_SIZE := Vector2(12.0, 22.0)
const CHEVRON_WIDTH := 3.0
## Below the corner menu ([constant GameMenu.LAYER]), over the levels' HUDs.
const LAYER := 80

## Seconds since the last action.
var idle := 0.0

var _arrows: Control


func _ready() -> void:
	layer = LAYER
	_arrows = Control.new()
	_arrows.name = "Arrows"
	_arrows.set_anchors_preset(Control.PRESET_FULL_RECT)
	_arrows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_arrows.modulate.a = 0.0
	_arrows.draw.connect(_draw_arrows)
	add_child(_arrows)


func _process(delta: float) -> void:
	idle += delta
	var target := 1.0 if shown_after(idle) else 0.0
	var alpha := move_toward(_arrows.modulate.a, target, delta / FADE_SECONDS)
	if alpha != _arrows.modulate.a:
		_arrows.modulate.a = alpha
		_arrows.queue_redraw()


func _input(event: InputEvent) -> void:
	if not is_action(event):
		return
	idle = 0.0
	var press := FluidCarousel.press_of(event)
	if press.is_empty() or not press["pressed"] or not is_showing():
		return
	var step := step_at(press["position"], _screen(), _insets())
	if step != 0:
		get_viewport().set_input_as_handled()
		stepped.emit(step)


## Whether the arrows are anywhere above invisible, and so take taps.
func is_showing() -> bool:
	return _arrows.modulate.a > 0.0


## Whether the arrows should be showing [param seconds] after the last action.
static func shown_after(seconds: float) -> bool:
	return seconds >= APPEAR_AFTER and seconds < APPEAR_AFTER + LINGER


## Whether [param event] is the player doing something: a touch, a drag, a
## click or a held-button drag, a key, or a pad button or stick. Plain mouse
## movement is not, so a resting cursor does not keep the arrows away.
static func is_action(event: InputEvent) -> bool:
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		return true
	if event is InputEventMouseButton or event is InputEventKey:
		return event.is_pressed()
	if event is InputEventJoypadButton:
		return event.is_pressed()
	var motion := event as InputEventMouseMotion
	if motion != null:
		return motion.button_mask != 0
	var stick := event as InputEventJoypadMotion
	if stick != null:
		return absf(stick.axis_value) > 0.5
	return false


## Which arrow a tap at [param point] lands on, on a [param screen]-sized
## canvas inset by [param insets] (left, top, right, bottom): -1 for the left
## one (previous), 1 for the right one (next), 0 for neither.
static func step_at(point: Vector2, screen: Vector2, insets: Vector4 = Vector4.ZERO) -> int:
	for step in [-1, 1]:
		if touch_rect(step, screen, insets).has_point(point):
			return step
	return 0


## The square a tap on the arrow for [param step] lands in.
static func touch_rect(step: int, screen: Vector2, insets: Vector4 = Vector4.ZERO) -> Rect2:
	var top := screen.y - insets.w - TOUCH_SIZE
	var left := insets.x if step < 0 else screen.x - insets.z - TOUCH_SIZE
	return Rect2(left, top, TOUCH_SIZE, TOUCH_SIZE)


func _draw_arrows() -> void:
	for step in [-1, 1]:
		var centre := touch_rect(step, _screen(), _insets()).get_center()
		_draw_chevron(centre + Vector2(1.5, 1.5), step, UiTokens.HUD_SHADOW)
		_draw_chevron(centre, step, UiTokens.HUD_TEXT)


## A chevron pointing left for -1, right for 1.
func _draw_chevron(centre: Vector2, step: int, colour: Color) -> void:
	var half := CHEVRON_SIZE * 0.5
	var tip := centre + Vector2(half.x * step, 0.0)
	var back := centre.x - half.x * step
	var points := PackedVector2Array(
		[Vector2(back, centre.y - half.y), tip, Vector2(back, centre.y + half.y)]
	)
	_arrows.draw_polyline(points, colour, CHEVRON_WIDTH, true)


func _screen() -> Vector2:
	return get_viewport().get_visible_rect().size


## The safe area's insets, so the arrows clear a phone's rounded corners.
func _insets() -> Vector4:
	var viewport := get_viewport()
	return SafeArea.insets(SafeArea.canvas_rect(viewport), viewport.get_visible_rect().size)
