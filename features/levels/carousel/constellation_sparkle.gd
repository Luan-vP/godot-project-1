class_name ConstellationSparkle
extends Node2D
## The sparkle a constellation makes as it is taken, lands or is stamped
## ([KeptConstellation]). Drawn in vectors, in added light, and gone when it
## is over.
##
## [b]Leave[/b]: every star flares and throws out a spray of glints, then the
## stars streak off the left edge of the screen, trailing glints, towards the
## eye tank (the level before the spout in the carousel).
##
## [b]Burst[/b]: the flare and the spray alone, where the stars are, for a
## constellation landing in the eye tank or stamped into its water.

enum Mode { LEAVE, BURST }

## Seconds the stars flare before they fly.
const FLARE_SECONDS := 0.3
## Seconds they take to fly off the edge once they go.
const FLY_SECONDS := 0.8
## Glints thrown out by each star at the start, and per second as it flies.
const GLINTS_PER_STAR := 10
const TRAIL_GLINTS_PER_SECOND := 40.0
const GLINT_SPEED := Vector2(60.0, 260.0)
const GLINT_LIFE := Vector2(0.4, 0.9)
const STAR_RADIUS := 4.5
const FLARE_RADIUS := 22.0

var mode := Mode.LEAVE
## Where the stars start, in this node's space, and their colours.
var points: Array[Vector2] = []
var colors: Array[Color] = []

var _time := 0.0
var _glints: Array[Glint] = []
var _rng := RandomNumberGenerator.new()


## One glint of the spray: a four-pointed twinkle that drifts and fades.
class Glint:
	var at: Vector2
	var velocity: Vector2
	var life: float
	var age := 0.0
	var color: Color
	var size: float


## A sparkle of [param mode] for stars at [param at] (in the space of the node
## it is added under), coloured [param tints].
static func make(p_mode: Mode, at: Array[Vector2], tints: Array[Color]) -> ConstellationSparkle:
	var sparkle := ConstellationSparkle.new()
	sparkle.name = "ConstellationSparkle"
	sparkle.mode = p_mode
	sparkle.points = at
	sparkle.colors = tints
	return sparkle


func _ready() -> void:
	z_index = 40
	var glow := CanvasItemMaterial.new()
	glow.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material = glow
	_rng.randomize()
	for i in points.size():
		for k in GLINTS_PER_STAR:
			_spray(points[i], _color(i), 1.0)


func _process(delta: float) -> void:
	advance(delta)
	queue_redraw()
	if is_over():
		queue_free()


## Move it on [param delta] seconds.
func advance(delta: float) -> void:
	_time += delta
	if mode == Mode.LEAVE and _time > FLARE_SECONDS and _time < duration():
		var count := TRAIL_GLINTS_PER_SECOND * delta
		for i in points.size():
			# The fraction left over is a chance of one more, so the trail is
			# as thick at any frame rate.
			var due := int(count) + (1 if _rng.randf() < count - floorf(count) else 0)
			for k in due:
				_spray(star_at(i), _color(i), 0.5)
	for glint in _glints.duplicate():
		glint.age += delta
		glint.at += glint.velocity * delta
		glint.velocity *= exp(-2.5 * delta)
		if glint.age >= glint.life:
			_glints.erase(glint)


## How long the stars show: the flare, and for [constant Mode.LEAVE] the
## flight.
func duration() -> float:
	return FLARE_SECONDS + (FLY_SECONDS if mode == Mode.LEAVE else 0.3)


## Whether it is over: the stars gone and every glint faded.
func is_over() -> bool:
	return _time >= duration() and _glints.is_empty()


## Where star [param i] is now.
func star_at(i: int) -> Vector2:
	var from := points[i]
	if mode != Mode.LEAVE or _time <= FLARE_SECONDS:
		return from
	var u := clampf((_time - FLARE_SECONDS) / FLY_SECONDS, 0.0, 1.0)
	# Eased in, so they gather speed, all reaching past the left edge together.
	var reach := from.x + 120.0
	return from + Vector2(-reach * u * u, -30.0 * u)


func _color(i: int) -> Color:
	return colors[i] if i < colors.size() else Color.WHITE


func _spray(at: Vector2, color: Color, speed_share: float) -> void:
	var glint := Glint.new()
	glint.at = at
	var speed := _rng.randf_range(GLINT_SPEED.x, GLINT_SPEED.y) * speed_share
	glint.velocity = Vector2.from_angle(_rng.randf() * TAU) * speed
	glint.life = _rng.randf_range(GLINT_LIFE.x, GLINT_LIFE.y)
	glint.color = color.lerp(Color.WHITE, _rng.randf_range(0.2, 0.6))
	glint.size = _rng.randf_range(3.0, 7.0)
	_glints.append(glint)


func _draw() -> void:
	var flare := clampf(1.0 - absf(_time / FLARE_SECONDS - 0.6) / 0.6, 0.0, 1.0)
	var fading := 1.0 - clampf((_time - FLARE_SECONDS) / (duration() - FLARE_SECONDS), 0.0, 1.0)
	if _time < duration():
		for i in range(1, points.size()):
			var tint := _color(i - 1).lerp(_color(i), 0.5)
			tint.a = 0.6 * (fading if mode == Mode.LEAVE else 1.0 - flare * 0.3)
			draw_line(star_at(i - 1), star_at(i), tint, 2.0, true)
		for i in points.size():
			var at := star_at(i)
			var color := _color(i)
			var glow := color
			glow.a = 0.25 + 0.5 * flare
			draw_circle(at, FLARE_RADIUS * (0.6 + flare), glow)
			draw_circle(at, STAR_RADIUS * (1.0 + flare), color.lerp(Color.WHITE, 0.5 + 0.5 * flare))
			if mode == Mode.LEAVE and _time > FLARE_SECONDS:
				var tail := color
				tail.a = 0.5
				draw_line(at, at + (points[i] - at) * 0.35, tail, 3.0, true)
	for glint in _glints:
		var left := 1.0 - glint.age / glint.life
		var color := glint.color
		color.a = left
		var arm := glint.size * (0.5 + left)
		draw_line(glint.at - Vector2(arm, 0.0), glint.at + Vector2(arm, 0.0), color, 1.4, true)
		draw_line(glint.at - Vector2(0.0, arm), glint.at + Vector2(0.0, arm), color, 1.4, true)
		draw_circle(glint.at, 1.6 * left + 0.6, color)
