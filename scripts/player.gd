extends CharacterBody3D

## First-person player controller.
## Attach this to the root CharacterBody3D of the Player scene.
## Handles: WASD movement, mouse look, jumping, and gravity.

## How fast the player walks, in metres per second.
@export var speed: float = 5.0
## Upward velocity applied when jumping.
@export var jump_velocity: float = 4.5
## How much the view turns per pixel of mouse movement. Higher = more sensitive.
@export var mouse_sensitivity: float = 0.002
## Damage dealt to an enemy per shot.
@export var gun_damage: int = 10
## How far the shot reaches, in metres.
@export var gun_range: float = 100.0
## Maximum (and starting) health.
@export var max_health: int = 100
## Total shots available. There's no reload yet — once it's gone, it's gone.
@export var max_ammo: int = 30
## Damage dealt to an enemy per sword swing. Matches gun_damage so both
## weapons take the same number of hits (3) to kill a 30-health enemy.
@export var sword_damage: int = 10
## How far a sword swing reaches, in metres.
@export var sword_range: float = 2.5
## Minimum seconds between sword swings.
@export var sword_cooldown: float = 0.5
## Falling below this Y (e.g. off the edge of the level) is instant death.
const FALL_DEATH_Y: float = -10.0

## The two weapons the player can carry, switched with the "switch_weapon"
## action (Q).
enum Weapon { GUN, SWORD }

## Emitted whenever health changes, so the HUD (or other systems) can react.
signal health_changed(current: int, maximum: int)
## Emitted when the player's health reaches zero.
signal died
## Emitted once the player presses Start, so the World knows when to begin
## timing the level (rather than counting the time spent on the start screen).
signal game_started

## Current health, set from max_health when the scene loads.
var health: int = 0
## Current ammo, set from max_ammo when the scene loads.
var ammo: int = 0
## Which weapon is currently equipped.
var current_weapon: Weapon = Weapon.GUN
## True once the run has ended, either by dying or by winning. Guards against
## the death screen and the win screen both appearing (see _die()).
var _game_over: bool = false
## Timestamp (Time.get_ticks_msec()) of the last sword swing, so
## sword_cooldown can gate repeated swings without a per-frame timer.
var _last_swing_msec: int = -1000000

## The camera we tilt up/down for looking. Set in the scene as a child node.
@onready var camera: Camera3D = $Camera3D
## The on-screen health bar inside the player's HUD.
@onready var health_bar: ProgressBar = $HUD/HealthBar
## The "current / max" text drawn on top of the health bar.
@onready var health_label: Label = $HUD/HealthBar/HealthLabel
## The Continue/Exit menu shown when the player pauses with Escape.
@onready var pause_menu: Control = $HUD/PauseMenu
## The Restart/Exit menu shown when the player's health reaches zero.
@onready var death_menu: Control = $HUD/DeathMenu
## The Restart/Exit menu shown when every enemy has been defeated.
@onready var win_menu: Control = $HUD/WinMenu
## Shows the elapsed time on the win menu.
@onready var win_time_label: Label = $HUD/WinMenu/CenterContainer/VBoxContainer/TimeLabel
## Where shots originate visually (roughly the gun's barrel tip).
@onready var muzzle: Marker3D = $Camera3D/Weapon/MuzzlePoint
## Briefly lit up on each shot to sell the muzzle flash.
@onready var muzzle_light: OmniLight3D = $Camera3D/Weapon/MuzzlePoint/MuzzleLight
## The gun viewmodel, shown while Weapon.GUN is equipped.
@onready var gun_model: Node3D = $Camera3D/Weapon
## The sword viewmodel, shown while Weapon.SWORD is equipped.
@onready var sword_model: Node3D = $Camera3D/Sword
## Shows remaining ammo in the corner of the HUD.
@onready var ammo_label: Label = $HUD/AmmoLabel
## Full-screen red vignette that flashes when the player takes damage.
@onready var damage_vignette: ColorRect = $HUD/DamageVignette
## The Start/Exit menu shown over the (already generated, paused) level
## the moment the game loads.
@onready var start_menu: Control = $HUD/StartMenu


func _ready() -> void:
	# Let enemies find the player by group instead of a hardcoded node path.
	add_to_group("player")

	health = max_health
	health_bar.max_value = max_health
	_update_health_ui()

	ammo = max_ammo
	_update_ammo_ui()

	# Guard against a stale leftover tint (e.g. if this material ever ends up
	# shared instead of per-instance) rather than trusting a mid-fade value.
	(damage_vignette.material as ShaderMaterial).set_shader_parameter("intensity", 0.0)

	if GameState.skip_start_menu:
		# We got here via Restart, not a fresh load — go straight into
		# gameplay instead of showing the Start screen again.
		GameState.skip_start_menu = false
		start_menu.visible = false
		# Deferred: children's _ready() (this one) runs before the parent
		# World's _ready(), which is where world.gd connects to
		# game_started. Emitting it immediately here would fire before
		# anyone is listening, so world.gd's win-time clock never starts
		# and elapsed time reads as total engine uptime instead of
		# resetting. Deferring runs this after the whole scene is ready.
		call_deferred("_begin_gameplay")
	else:
		# Start paused, showing the Start/Exit menu over the generated
		# level, instead of dropping the player straight into gameplay.
		get_tree().paused = true
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_move_mouse_away_from_menu()
		start_menu.visible = true


func _on_start_pressed() -> void:
	start_menu.visible = false
	_begin_gameplay()


func _begin_gameplay() -> void:
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	game_started.emit()


## Called by enemies (or anything else) that damages the player.
func take_damage(amount: int) -> void:
	if health <= 0:
		return
	health = maxi(health - amount, 0)
	_update_health_ui()
	_flash_damage_vignette()
	if health <= 0:
		_die()


func _update_ammo_ui() -> void:
	ammo_label.text = "Ammo: %d / %d" % [ammo, max_ammo]


## Briefly tints the screen edges red, like a typical FPS "you got hit" cue.
func _flash_damage_vignette() -> void:
	var mat: ShaderMaterial = damage_vignette.material
	mat.set_shader_parameter("intensity", 1.0)
	var tween: Tween = create_tween()
	tween.tween_method(
		func(v: float) -> void: mat.set_shader_parameter("intensity", v),
		1.0, 0.0, 0.5
	)


func _update_health_ui() -> void:
	health_bar.value = health
	health_label.text = "%d / %d" % [health, max_health]
	health_changed.emit(health, max_health)


func _die() -> void:
	# An enemy's died signal now fires 2.5s after its health hits zero (so the
	# win screen waits for the death animation). That leaves a window where
	# the player can kill the last enemy and then die — e.g. fall off the
	# level — before win() runs, which would stack both menus on screen.
	# Whichever outcome lands first wins; the other is ignored.
	if _game_over:
		return
	_game_over = true

	# Falling off the level calls this directly without going through
	# take_damage(), so zero the health here too — otherwise the death
	# screen sits behind a health bar still reading full.
	health = 0
	_update_health_ui()

	died.emit()
	print("Player died.")
	set_physics_process(false)
	set_process_unhandled_input(false)
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_move_mouse_away_from_menu()
	death_menu.visible = true


## Called by the World once every enemy has been defeated.
func win(elapsed_seconds: float) -> void:
	# See _die(): ignore a win that arrives after the player already died.
	if _game_over:
		return
	_game_over = true

	print("Player won!")
	set_physics_process(false)
	set_process_unhandled_input(false)
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_move_mouse_away_from_menu()
	win_time_label.text = "Time: %s" % _format_time(elapsed_seconds)
	win_menu.visible = true


## Menu buttons are stacked in the centre of the screen, but switching the
## mouse from captured to visible drops the cursor at its last position —
## usually screen-center too. Nudge it to a neutral spot (well above the
## button stack) so the menu opening never registers an incidental click.
func _move_mouse_away_from_menu() -> void:
	var viewport_size: Vector2 = get_viewport().get_visible_rect().size
	Input.warp_mouse(Vector2(viewport_size.x / 2.0, viewport_size.y * 0.15))


## Formats a duration in seconds as "M:SS" for the win screen.
func _format_time(seconds: float) -> String:
	var total_seconds: int = int(seconds)
	var minutes: int = total_seconds / 60
	var secs: int = total_seconds % 60
	return "%d:%02d" % [minutes, secs]


func _unhandled_input(event: InputEvent) -> void:
	# Mouse look: turning left/right rotates the whole body (yaw),
	# looking up/down tilts only the camera (pitch).
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * mouse_sensitivity)
		camera.rotate_x(-event.relative.y * mouse_sensitivity)
		# Stop the camera from flipping over when looking straight up or down.
		camera.rotation.x = clampf(camera.rotation.x, -PI / 2.0, PI / 2.0)

	# Press Escape to bring up the pause menu (Continue / Exit).
	if event.is_action_pressed("ui_cancel"):
		_pause()

	# Q swaps between the gun and the sword.
	if event.is_action_pressed("switch_weapon") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_switch_weapon()

	# Left mouse button fires a shot or swings the sword (only while the
	# mouse is captured, so clicking in the editor to re-focus doesn't
	# accidentally fire).
	if event.is_action_pressed("shoot") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if current_weapon == Weapon.GUN:
			_shoot()
		else:
			_swing_sword()


func _pause() -> void:
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_move_mouse_away_from_menu()
	pause_menu.visible = true


func _resume() -> void:
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	pause_menu.visible = false


func _on_continue_pressed() -> void:
	_resume()


func _on_restart_pressed() -> void:
	GameState.skip_start_menu = true
	get_tree().paused = false
	get_tree().reload_current_scene()


func _on_exit_pressed() -> void:
	get_tree().quit()


## Fire a hitscan ray straight out from the centre of the camera.
## If it hits something that knows how to take_damage(), deal damage.
## Also triggers the muzzle flash, a bullet tracer, and impact particles.
func _shoot() -> void:
	if ammo <= 0:
		print("Out of ammo!")
		return
	ammo -= 1
	_update_ammo_ui()

	var space_state: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var from: Vector3 = camera.global_position
	# The camera looks down its own -Z axis, so that's "forward".
	var to: Vector3 = from - camera.global_transform.basis.z * gun_range

	var query := PhysicsRayQueryParameters3D.create(from, to)
	# Don't let the ray hit our own body.
	query.exclude = [get_rid()]

	var result: Dictionary = space_state.intersect_ray(query)
	# If we missed everything, the tracer should still fly out to full range.
	var hit_point: Vector3 = to
	var hit_normal: Vector3 = -camera.global_transform.basis.z

	if not result.is_empty():
		hit_point = result.position
		hit_normal = result.normal
		var collider: Object = result.collider
		if collider != null and collider.has_method("take_damage"):
			collider.take_damage(gun_damage)
		_spawn_hit_particles(hit_point, hit_normal)

	_play_muzzle_flash()
	_spawn_tracer(muzzle.global_position, hit_point)


## Swaps the equipped weapon between the gun and the sword: toggles which
## viewmodel is visible, and hides the (irrelevant while swinging) ammo
## counter.
func _switch_weapon() -> void:
	if current_weapon == Weapon.GUN:
		current_weapon = Weapon.SWORD
		gun_model.visible = false
		sword_model.visible = true
		ammo_label.visible = false
	else:
		current_weapon = Weapon.GUN
		gun_model.visible = true
		sword_model.visible = false
		ammo_label.visible = true


## Melee attack: a short-range hitscan straight out from the camera, gated
## by sword_cooldown so the player can't land a hit every single frame.
func _swing_sword() -> void:
	var now: int = Time.get_ticks_msec()
	if now - _last_swing_msec < int(sword_cooldown * 1000.0):
		return
	_last_swing_msec = now

	_play_sword_swing()

	var space_state: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var from: Vector3 = camera.global_position
	var to: Vector3 = from - camera.global_transform.basis.z * sword_range

	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.exclude = [get_rid()]

	var result: Dictionary = space_state.intersect_ray(query)
	if not result.is_empty():
		var collider: Object = result.collider
		if collider != null and collider.has_method("take_damage"):
			collider.take_damage(sword_damage)
		_spawn_hit_particles(result.position, result.normal)


## Quick lateral slash so a sword hit reads as an actual swing instead of
## the blade just sitting there. Rotating on Z (a sideways swipe) rather
## than X (which just tips the blade forward/down, reading as a bow or a
## knighting tap instead of an attack) is what makes this look like hitting
## something with the edge.
func _play_sword_swing() -> void:
	var rest_rotation: Vector3 = sword_model.rotation
	var tween: Tween = create_tween()
	tween.tween_property(sword_model, "rotation:z", rest_rotation.z + 1.1, 0.08)
	tween.tween_property(sword_model, "rotation:z", rest_rotation.z, 0.12)


## Briefly lights up the muzzle to sell the gunshot.
func _play_muzzle_flash() -> void:
	muzzle_light.visible = true
	await get_tree().create_timer(0.05).timeout
	muzzle_light.visible = false


## Draws a thin, fast-fading line from the muzzle to wherever the shot
## landed, so a hitscan shot still reads as "a bullet flew through the air".
func _spawn_tracer(start: Vector3, end: Vector3) -> void:
	var length: float = start.distance_to(end)
	if length < 0.01:
		return

	var mesh_instance := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.02, 0.02, length)
	mesh_instance.mesh = box

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.9, 0.4)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.8, 0.3)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh_instance.material_override = mat

	get_tree().current_scene.add_child(mesh_instance)
	mesh_instance.global_position = start.lerp(end, 0.5)
	mesh_instance.look_at(end, Vector3.UP)

	var tween: Tween = create_tween()
	tween.tween_property(mat, "albedo_color:a", 0.0, 0.08)
	tween.tween_callback(mesh_instance.queue_free)


## Spawns a quick burst of spark particles wherever a shot lands.
func _spawn_hit_particles(hit_point: Vector3, hit_normal: Vector3) -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.7, 0.2)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.6, 0.1)

	var spark_mesh := SphereMesh.new()
	spark_mesh.radius = 0.03
	spark_mesh.height = 0.06
	spark_mesh.material = mat

	var particles := CPUParticles3D.new()
	particles.mesh = spark_mesh

	particles.emitting = false
	particles.one_shot = true
	particles.amount = 14
	particles.lifetime = 0.4
	particles.explosiveness = 1.0
	particles.direction = hit_normal
	particles.spread = 40.0
	particles.initial_velocity_min = 1.5
	particles.initial_velocity_max = 3.5
	particles.gravity = Vector3(0, -6.0, 0)
	particles.scale_amount_min = 0.5
	particles.scale_amount_max = 1.2

	get_tree().current_scene.add_child(particles)
	particles.global_position = hit_point
	particles.emitting = true

	await get_tree().create_timer(particles.lifetime + 0.1).timeout
	particles.queue_free()


func _physics_process(delta: float) -> void:
	# Falling off the level (or through a gap) is instant death.
	if global_position.y < FALL_DEATH_Y:
		_die()
		return

	# Pull the player down while airborne. get_gravity() reads the project's
	# gravity setting for us.
	if not is_on_floor():
		velocity += get_gravity() * delta

	# Jump only when standing on the floor.
	if Input.is_action_just_pressed("jump") and is_on_floor():
		velocity.y = jump_velocity

	# Read WASD as a 2D vector, then turn it into a direction relative to
	# where the player is currently facing.
	var input_dir: Vector2 = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction: Vector3 = (transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()

	if direction:
		velocity.x = direction.x * speed
		velocity.z = direction.z * speed
	else:
		# No keys pressed: ease horizontal movement back to a stop.
		velocity.x = move_toward(velocity.x, 0.0, speed)
		velocity.z = move_toward(velocity.z, 0.0, speed)

	# Godot 4: move_and_slide() takes no arguments and uses the built-in velocity.
	move_and_slide()
