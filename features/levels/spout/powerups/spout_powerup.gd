class_name SpoutPowerup
extends Area2D
## A power-up drifting across the spout level: a big bubble with an icon in
## it, floating from one side of the screen to the other between the spout
## and the ducks. The first loose [SpoutBubble] to touch it bursts it, which
## tells [SpoutPowerups] to turn its effect on. The bubble that struck it
## carries on as if nothing were there, so a shot at a power-up can still
## reach a duck. Left alone, it drifts out the far side and is gone.

## Emitted once, when a bubble bursts it.
signal struck(powerup: SpoutPowerup)
## Emitted once it has floated out the far side unshot.
signal missed(powerup: SpoutPowerup)

## The five effects; [SpoutPowerups] describes what each does.
enum Kind { DOUBLE, TRIPLE, RIPPLE, QUICK, MAGNET }

const ICONS: Array[Texture2D] = [
	preload("res://features/levels/spout/powerups/icons/double.svg"),
	preload("res://features/levels/spout/powerups/icons/triple.svg"),
	preload("res://features/levels/spout/powerups/icons/ripple.svg"),
	preload("res://features/levels/spout/powerups/icons/quick.svg"),
	preload("res://features/levels/spout/powerups/icons/magnet.svg"),
]
const TITLES: Array[String] = [
	"double bubbles", "triple bubbles", "ripple", "quick ducks", "duck magnet"
]
## How big its bubble is, and how much of that its icon fills.
const RADIUS := 32.0
const ICON_SIZE := 44.0
## Seconds it takes to cross the screen.
const CROSS_SECONDS := 13.0
## How far it bobs up and down, in pixels, and seconds a bob.
const BOB := 16.0
const BOB_SECONDS := 3.4
## Seconds its burst, and its name floating up, take.
const BURST_SECONDS := 1.1

var kind := Kind.DOUBLE
## 1 drifting right, -1 left.
var heading := 1.0
## The width it crosses, and the height it bobs about.
var span := 1152.0
var height := 260.0
## Seconds since it set off.
var age := 0.0

## 0 when it bursts, rising to 1; -1 while whole.
var _burst := -1.0


func _init() -> void:
	collision_layer = 0
	monitorable = false
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = RADIUS
	shape.shape = circle
	add_child(shape)
	body_entered.connect(_on_body_entered)


## The colour it is drawn in: a dye each.
static func tint_of(of_kind: Kind) -> Color:
	return ArtPalette.dye(of_kind).lightened(0.2)


## Where it is [param seconds] after setting off: out of sight past one edge,
## to out of sight past the other.
func path_at(seconds: float) -> Vector2:
	var across := seconds / CROSS_SECONDS
	if heading < 0.0:
		across = 1.0 - across
	var x := lerpf(-RADIUS * 1.5, span + RADIUS * 1.5, across)
	return Vector2(x, height + BOB * sin(TAU * seconds / BOB_SECONDS))


func _physics_process(delta: float) -> void:
	if is_burst():
		return
	age += delta
	position = path_at(age)
	if age >= CROSS_SECONDS:
		missed.emit(self)
		queue_free()


func _process(delta: float) -> void:
	if is_burst():
		_burst += delta / BURST_SECONDS
		if _burst >= 1.0:
			queue_free()
			return
	queue_redraw()


## Burst it, as a bubble striking it does. Only the first call counts.
func burst() -> void:
	if is_burst():
		return
	_burst = 0.0
	# Called from a physics callback, where this cannot change at once.
	set_deferred("monitoring", false)
	struck.emit(self)


func is_burst() -> bool:
	return _burst >= 0.0


func _on_body_entered(body: Node2D) -> void:
	var bubble := body as SpoutBubble
	if bubble != null and not bubble.is_stuck():
		burst()


func _draw() -> void:
	var tint := tint_of(kind)
	if is_burst():
		_draw_burst(tint)
		return
	# A soft pulsing glow, so it stands out from the bubbles as worth a shot.
	var pulse := 0.5 + 0.5 * sin(age * 4.0)
	draw_circle(Vector2.ZERO, RADIUS + 5.0 + 3.0 * pulse, Color(tint, 0.16 + 0.1 * pulse))
	draw_circle(Vector2.ZERO, RADIUS, Color(ArtPalette.DEEP, 0.55))
	draw_circle(Vector2.ZERO, RADIUS, Color(tint, 0.25))
	draw_icon(self, kind, Vector2.ZERO, ICON_SIZE)
	draw_arc(Vector2.ZERO, RADIUS, 0.0, TAU, 48, tint.lerp(ArtPalette.LIGHT, 0.45), 2.0, true)
	var shine := Color(ArtPalette.LIGHT, 0.8)
	draw_arc(Vector2.ZERO, RADIUS * 0.86, PI * 1.1, PI * 1.36, 12, shine, 2.0, true)


## Draw [param of_kind]'s icon on [param canvas], centred on [param at].
static func draw_icon(
	canvas: CanvasItem, of_kind: Kind, at: Vector2, size: float, alpha: float = 1.0
) -> void:
	var box := Vector2(size, size)
	canvas.draw_texture_rect(
		ICONS[of_kind], Rect2(at - box * 0.5, box), false, Color(ArtPalette.LIGHT, alpha)
	)


## A ring and drops fly out while the icon and its name float up and fade.
func _draw_burst(tint: Color) -> void:
	var out := ease(clampf(_burst * 2.5, 0.0, 1.0), 0.4)
	var rim := Color(tint.lerp(ArtPalette.LIGHT, 0.45), 1.0 - out)
	if out < 1.0:
		draw_arc(Vector2.ZERO, RADIUS * (1.0 + out), 0.0, TAU, 48, rim, 3.0, true)
		for k in 12:
			var drop := Vector2.from_angle(TAU * k / 12.0) * RADIUS * (1.0 + 1.5 * out)
			draw_circle(drop, 3.0 * (1.0 - out) + 0.5, rim)
	var fade := 1.0 - smoothstep(0.5, 1.0, _burst)
	var lift := Vector2(0.0, -26.0 * ease(_burst, 0.4))
	draw_icon(self, kind, lift, ICON_SIZE * (1.0 + 0.25 * out), fade)
	var ink := Color(tint.lerp(ArtPalette.LIGHT, 0.6), fade)
	var line := lift + Vector2(-100.0, RADIUS + 16.0)
	var title := TITLES[kind]
	draw_string(UiTheme.hud_font(), line, title, HORIZONTAL_ALIGNMENT_CENTER, 200.0, 16, ink)
