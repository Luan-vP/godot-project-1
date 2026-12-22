class_name KeptConstellation
extends RefCounted
## A constellation lifted out of the spout level and kept in the eye tank.
##
## In the spout ([PinEcho]) every bar's notes rise as a constellation that is
## printed into the water after two loops. Hold one and it is taken instead
## ([ConstellationGrab]): it sparkles away and lands in the eye tank, where it
## floats and plays its phrase again on every bar, on the sixteenths it was
## played on, for as long as it stays ([KeptConstellations]). A tap there
## mutes it, as a tap mutes an eye; a hold stamps it into the water, where it
## swirls away, and it is gone.
##
## The host ([SharedLayers]) keeps these, so they outlive the levels that
## slide over it: take one in the spout, swipe to the eye tank and it is there.

## How close a press must come to a star, or to a line between two, to be on
## the constellation, in pixels: a fingertip's worth.
const STAR_REACH := 34.0
const LINE_REACH := 20.0
## Pigment at a stamped star's centre, and the dots' and lines' radii, as
## [PinEcho] prints its own.
const PRINT_DENSITY := 1.3
const PRINT_DOT := 9.0
const PRINT_LINE := 3.5

## The stars, in the order they played.
var stars: Array[Star] = []
## Where its middle is, in the level's space (the screen, once it has arrived).
var centre := Vector2.ZERO
## Muted: it floats on but plays nothing, drawn grey with a ring round it.
var muted := false
## 0 in colour, 1 fully grey; eases after [member muted].
var grey := 0.0
## 0 when it has only just been taken, 1 once it has flown into the eye tank.
var arrival := 0.0
## How it is moving, in pixels/second: the current and a pull to the middle.
var drift := Vector2.ZERO
## The band's key (its tonic, 0 = C) when it was taken; it is moved to stay in
## whatever key the band is in since. -1 for none: it plays as it was played.
var key_root := -1


## One note of the phrase, as a star.
class Star:
	var note: int
	var strength: float
	## Which sixteenth of the bar it plays on.
	var step: int
	## Where it sits, from [member KeptConstellation.centre].
	var offset: Vector2
	var color: Color
	## 1 on a sound, easing to 0.
	var twinkle := 0.0


## A constellation of [param notes] at [param points] (any one space), each
## played at [param strengths] on sixteenth [param steps] of the bar, drawn in
## [param colors]. Its [member centre] is the points' middle.
static func from_points(
	points: Array[Vector2],
	notes: Array[int],
	strengths: Array[float],
	steps: Array[int],
	colors: Array[Color]
) -> KeptConstellation:
	var kept := KeptConstellation.new()
	var sum := Vector2.ZERO
	for point in points:
		sum += point
	kept.centre = sum / maxi(1, points.size())
	for i in points.size():
		var star := Star.new()
		star.note = notes[i]
		star.strength = strengths[i]
		star.step = steps[i]
		star.offset = points[i] - kept.centre
		star.color = colors[i]
		kept.stars.append(star)
	return kept


## Where each star is now, in the level's space.
func points() -> Array[Vector2]:
	var out: Array[Vector2] = []
	for star in stars:
		out.append(centre + star.offset)
	return out


## Whether a press at [param at] (the level's space) is on it: near a star, or
## near a line between two.
func covers(at: Vector2) -> bool:
	var all := points()
	for point in all:
		if point.distance_to(at) <= STAR_REACH:
			return true
	for i in range(1, all.size()):
		var nearest := Geometry2D.get_closest_point_to_segment(at, all[i - 1], all[i])
		if nearest.distance_to(at) <= LINE_REACH:
			return true
	return false


## The stars that play on sixteenth [param step] of a bar of
## [param sixteenths_per_bar].
func stars_on(step: int, sixteenths_per_bar: int) -> Array[Star]:
	var out: Array[Star] = []
	for star in stars:
		if posmod(star.step, maxi(1, sixteenths_per_bar)) == step:
			out.append(star)
	return out


## Print it into [param fluid] where it is now, as pigment: [param to_world]
## takes a point in the level's space to the tank's world space.
func stamp(fluid: FluidSimulation, to_world: Transform2D = Transform2D.IDENTITY) -> void:
	if fluid == null or not is_instance_valid(fluid) or stars.is_empty():
		return
	var world := fluid.get_world_rect()
	var at: Array[Vector2] = []
	var colors: Array[Color] = []
	for point in points():
		at.append(to_world * point - world.position)
	for star in stars:
		colors.append(star.color)
	var picture := DyePrint.constellation(
		at, colors, world.size, fluid.config.simulation_size(), PRINT_DENSITY, PRINT_DOT, PRINT_LINE
	)
	if not picture.is_empty():
		fluid.add_dye(picture["dye"], picture["cell"])
