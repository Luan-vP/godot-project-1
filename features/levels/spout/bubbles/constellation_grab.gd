class_name ConstellationGrab
extends Node2D
## Hold a constellation in the spout level to send it to the eye tank.
##
## A press (a finger, or the mouse) that lands on a constellation in the air
## ([method PinEcho.phrase_at]) is this node's, not the spout's: it does not
## aim or fire. The constellation stops where it is and brightens while a ring
## fills round it; held still for [constant HOLD_SECONDS], it flares, sprays
## glints and streaks off the left edge ([ConstellationSparkle]), and the host
## keeps it ([method SharedLayers.keep]) for the eye tank, where it floats and
## plays on ([KeptConstellations]). Let go early, or drift off it, and it
## carries on rising as before.
##
## [BubbleEmitter] adds one after its [PinEcho]. Being later in the tree than
## the level's [SpoutPointer], it sees each press first.

## Emitted when a constellation has been taken, with what the host now keeps.
signal taken(constellation: KeptConstellation)

## Seconds a constellation must be held to be taken.
const HOLD_SECONDS := 0.6
## How far the finger may wander while holding, in pixels.
const WANDER := 36.0
## The finger index the mouse holds with, apart from any touch's.
const MOUSE_INDEX := 100
## The ring that fills round each star while it is held.
const RING_RADIUS := 17.0
const RING_COLOR := Color(1.0, 1.0, 1.0, 0.85)

var echo: PinEcho
## The level, for its host and to hang the sparkle on.
var level: Node2D
var hold := PressHold.new()

var _phrase: PinEcho.Phrase


func _ready() -> void:
	z_index = 35
	hold.hold_seconds = HOLD_SECONDS
	hold.wander = WANDER


func _process(_delta: float) -> void:
	if _phrase != null and (not hold.is_holding() or _phrase.printed):
		_let_go()
	elif _phrase != null and hold.poll(now()):
		take_held()
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	var touch := event as InputEventScreenTouch
	if touch != null:
		if touch.pressed:
			if press(touch.index, touch.position):
				get_viewport().set_input_as_handled()
		elif touch.index == hold.index:
			hold.end(touch.index)
			get_viewport().set_input_as_handled()
		return
	var drag := event as InputEventScreenDrag
	if drag != null:
		hold.moved(drag.index, drag.position)
		return
	var click := event as InputEventMouseButton
	if click == null or click.button_index != MOUSE_BUTTON_LEFT:
		var motion := event as InputEventMouseMotion
		if motion != null and motion.device != InputEvent.DEVICE_ID_EMULATION:
			hold.moved(MOUSE_INDEX, motion.position)
		return
	if click.device == InputEvent.DEVICE_ID_EMULATION:
		# The mouse Godot makes up from a touch already read: kept from the
		# spout while that touch is holding a constellation.
		if _phrase != null:
			get_viewport().set_input_as_handled()
		return
	if click.pressed:
		if press(MOUSE_INDEX, click.position):
			get_viewport().set_input_as_handled()
	elif hold.index == MOUSE_INDEX:
		hold.end(MOUSE_INDEX)
		get_viewport().set_input_as_handled()


## A press by finger [param index] at [param at], in canvas units: on a
## constellation in the air, it starts a hold and returns true.
func press(index: int, at: Vector2) -> bool:
	if echo == null or _phrase != null:
		return false
	var shared := SharedLayers.find(self)
	if shared != null and shared.game_menu != null and shared.game_menu.covers(at):
		return false
	var phrase := echo.phrase_at(at)
	if phrase == null:
		return false
	hold.begin(index, at, now())
	_phrase = phrase
	_phrase.held = true
	return true


## The constellation being held, or null.
func held() -> PinEcho.Phrase:
	return _phrase


## Take the constellation being held now, whether or not the hold is done:
## it sparkles away and the host keeps it. Returns it, or null when nothing
## is held.
func take_held() -> KeptConstellation:
	if _phrase == null:
		return null
	var phrase := _phrase
	_phrase = null
	hold.end(hold.index)
	var kept := echo.take(phrase)
	var owner_node: Node2D = level if level != null else self
	var at: Array[Vector2] = []
	var tints: Array[Color] = []
	for point in kept.points():
		at.append(owner_node.to_local(point))
	for star in kept.stars:
		tints.append(star.color)
	kept.centre = owner_node.to_local(kept.centre)
	owner_node.add_child(ConstellationSparkle.make(ConstellationSparkle.Mode.LEAVE, at, tints))
	var shared := SharedLayers.find(self)
	if shared != null:
		if shared.band != null:
			kept.key_root = shared.band.key_root()
		shared.keep(kept)
	var haptics: Haptics = level.get("haptics") if level != null else null
	if haptics != null:
		haptics.pulse(0.9, 0.06)
	taken.emit(kept)
	return kept


func _let_go() -> void:
	_phrase.held = false
	_phrase = null


## Seconds on the clock holds are timed by.
static func now() -> float:
	return Time.get_ticks_msec() / 1000.0


func _draw() -> void:
	if _phrase == null or echo == null:
		return
	var sweep := TAU * hold.progress(now())
	var faint := RING_COLOR
	faint.a = 0.25
	for star in _phrase.stars:
		var at := to_local(echo.to_global(star.at + _phrase.drift))
		draw_arc(at, RING_RADIUS, 0.0, TAU, 32, faint, 1.5, true)
		if sweep > 0.0:
			draw_arc(at, RING_RADIUS, -PI / 2.0, -PI / 2.0 + sweep, 32, RING_COLOR, 2.5, true)
