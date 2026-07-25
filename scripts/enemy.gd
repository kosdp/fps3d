extends CharacterBody3D

## A robot enemy that chases the player and attacks at close range.
## Attach this to the root CharacterBody3D of the Enemy scene.
## The player's raycast calls take_damage() when a shot lands.

## Emitted when this enemy's health reaches zero, just before it is removed.
signal died

## Starting (and maximum) health.
@export var max_health: int = 50
## How fast the enemy walks toward the player, in metres per second.
@export var speed: float = 2.5
## How close the player needs to be before this enemy notices and chases.
@export var detection_range: float = 15.0
## How close the enemy must get to the player to land an attack.
@export var attack_range: float = 1.5
## Damage dealt per attack.
@export var attack_damage: int = 10
## Seconds between attacks (so it doesn't hit every single frame).
@export var attack_cooldown: float = 1.0
## How far into the punch animation the fist actually connects, as a fraction
## of the animation's length. Damage is held back until this point so the
## player's red pain vignette peaks on the visible impact instead of firing at
## the start of the wind-up. Expressed as a fraction (rather than a fixed
## number of seconds) so it stays correct if the animation is ever swapped.
@export_range(0.0, 1.0) var attack_impact_fraction: float = 0.35
## If true, this enemy carries a rifle and shoots the player from range
## instead of chasing all the way into melee punching distance.
@export var is_ranged: bool = false
## How far a ranged enemy can be from the player and still shoot.
@export var ranged_attack_range: float = 12.0
## Damage dealt per rifle shot.
@export var ranged_damage: int = 8
## Seconds between rifle shots.
@export var ranged_cooldown: float = 1.5
## When this enemy is shot or attacks, other enemies within this radius are
## also alerted to the player. The enemy actually shot/attacking is always
## alerted itself, regardless of distance — this radius only controls how
## far that alert spreads to its allies.
@export var alert_radius: float = 12.0

## How fast the enemy swivels to face the player, in radians per second.
## It turns gradually rather than snapping round the instant it's alerted.
@export var turn_speed: float = 3.0

const RIFLE_SCENE: PackedScene = preload("res://assets/models/blaster.glb")

## The robot model's melee attack animation. ~0.83s long and non-looping.
const ATTACK_ANIM: String = "Punch"

## Current health, set from max_health when the scene loads.
var health: int = 0

## True once the enemy has been destroyed, so it stops reacting to hits/damage.
var _dead: bool = false
## Counts down between attacks; the enemy can only attack when this hits 0.
var _attack_timer: float = 0.0
## Cached reference to the player, found once via the "player" group.
var _player: Node3D = null
## The rifle model, only present on ranged enemies (melee ones punch bare-handed).
## Kept so it can be hidden on death — it's a plain child at a fixed offset
## rather than being attached to a hand bone, so it does NOT follow the death
## animation and would otherwise hang in mid-air while the robot collapses
## under it. Because the model's origin is its muzzle tip (see below), this
## node's global_position doubles as the muzzle for tracer spawning.
var _weapon_model: Node3D = null
## True once this enemy has been alerted (either by noticing the player
## itself, or by another enemy attacking nearby) — once set, it keeps
## chasing regardless of detection_range.
var _alerted: bool = false

## The imported robot model (a glTF scene instanced as a child).
@onready var model: Node3D = $Model
## The model's own AnimationPlayer, used for idle/walk/death animations.
@onready var anim: AnimationPlayer = _find_animation_player(model)


func _ready() -> void:
	health = max_health
	add_to_group("enemies")
	_play_anim("Idle")
	if is_ranged:
		_add_rifle_model()


## Attaches a visible rifle near the robot's side. Not bone-attached to its
## arm (that would need a BoneAttachment3D and the exact hand bone name) —
## just a fixed offset, which reads fine at this game's scale/stylization.
##
## The 180° Y rotation is required: blaster.glb's muzzle tip sits at the model
## origin and the gun extends *backwards* along +Z to its stock, so its barrel
## points local -Z. The robot faces its own +Z, so without the flip the rifle
## would be held pointing behind the robot. With it, the muzzle (the origin,
## and hence this node's own position) leads at z = 0.8 and the stock trails
## back to z ≈ -0.1, next to the robot's body.
func _add_rifle_model() -> void:
	_weapon_model = RIFLE_SCENE.instantiate()
	add_child(_weapon_model)
	_weapon_model.scale = Vector3(0.65, 0.65, 0.65)
	_weapon_model.position = Vector3(0.35, 1.25, 0.8)
	_weapon_model.rotation_degrees = Vector3(0, 180, 0)


func _physics_process(delta: float) -> void:
	if _dead:
		return

	# Looked up lazily (instead of once in _ready) because scene tree order
	# isn't guaranteed: if this enemy's _ready() runs before the player's,
	# the player wouldn't have joined the "player" group yet and this would
	# stay null forever.
	if _player == null:
		_player = get_tree().get_first_node_in_group("player")
		if _player == null:
			return

	if _attack_timer > 0.0:
		_attack_timer -= delta

	var to_player: Vector3 = _player.global_position - global_position
	to_player.y = 0.0
	var distance: float = to_player.length()

	var combat_range: float = ranged_attack_range if is_ranged else attack_range
	# Melee doesn't need line-of-sight (it's already adjacent); a rifle
	# shouldn't fire through walls/crates it can't actually see over.
	var has_los: bool = true if not is_ranged else _has_line_of_sight()

	if distance <= combat_range and has_los:
		# In range (and, for ranged enemies, a clear shot): stop and attack.
		velocity.x = 0.0
		velocity.z = 0.0
		_turn_toward(to_player, delta)
		if _attack_timer <= 0.0:
			if is_ranged:
				_ranged_attack()
				_attack_timer = ranged_cooldown
			else:
				_attack()
				_attack_timer = attack_cooldown
		elif not _is_attack_anim_playing():
			# Only drop back to Idle once the punch has actually finished.
			# The punch is ~0.8s but attack_cooldown is 1.0s, so without this
			# guard the very next frame after attacking would switch straight
			# back to Idle and the punch would never be visible.
			_play_anim("Idle")
	elif distance <= detection_range or _alerted:
		# Chase: walk straight toward the player and face them. Once alerted
		# (by noticing the player, or by a nearby ally attacking), keep
		# chasing regardless of distance.
		_alerted = true
		var direction: Vector3 = to_player.normalized()
		velocity.x = direction.x * speed
		velocity.z = direction.z * speed
		_turn_toward(to_player, delta)
		_play_anim("Walking")
	else:
		# Player is too far away to notice.
		velocity.x = 0.0
		velocity.z = 0.0
		_play_anim("Idle")

	if not is_on_floor():
		velocity += get_gravity() * delta

	move_and_slide()


## Melee attack: a bare-handed punch, using the robot model's own "Punch"
## animation for the visual.
##
## Damage lands partway through the swing rather than immediately (see
## attack_impact_fraction), so the player's pain vignette lines up with the
## fist actually connecting. The hit is still guaranteed once the swing starts —
## backing out of range mid-punch doesn't dodge it.
func _attack() -> void:
	_alert_nearby_enemies()
	_play_attack_anim()

	var impact_delay: float = _attack_impact_delay()
	if impact_delay > 0.0:
		# process_always = false so the timer respects get_tree().paused —
		# otherwise pausing mid-swing would still land the punch behind the
		# pause menu.
		await get_tree().create_timer(impact_delay, false).timeout
		# This enemy can be killed during its own wind-up.
		if _dead or _player == null:
			return

	if _player.has_method("take_damage"):
		_player.take_damage(attack_damage)
		print("Enemy attacks player for ", attack_damage)
		_celebrate_if_player_dead()


## Seconds from the start of the punch animation to the moment the fist
## connects, computed from the animation's actual length.
func _attack_impact_delay() -> float:
	if anim == null or not anim.has_animation(ATTACK_ANIM):
		return 0.0
	return anim.get_animation(ATTACK_ANIM).length * attack_impact_fraction


## Fires the rifle: always hits when line-of-sight is clear (same
## guaranteed-hit simplicity as melee), plus a tracer so it reads as a shot.
func _ranged_attack() -> void:
	_alert_nearby_enemies()
	# The rifle model's origin IS its muzzle tip (see _add_rifle_model), so the
	# node's own global position is exactly where the shot should come from.
	var muzzle_pos: Vector3 = global_position + Vector3(0, 1.3, 0)
	if _weapon_model != null:
		muzzle_pos = _weapon_model.global_position
	var target_pos: Vector3 = _player.global_position + Vector3(0, 0.7, 0)
	_spawn_tracer(muzzle_pos, target_pos)

	if _player.has_method("take_damage"):
		_player.take_damage(ranged_damage)
		print("Enemy shoots player for ", ranged_damage)
		_celebrate_if_player_dead()


## If that attack was the one that finished the player off, gloat with the
## robot model's "Dance" animation.
##
## The player's _die() has already set get_tree().paused = true by the time we
## get here, which would normally freeze the animation too. So the
## AnimationPlayer alone is switched to PROCESS_MODE_ALWAYS: the dance keeps
## playing over the death screen, while this enemy's own _physics_process stays
## pausable and therefore stops — it can't move, turn or attack while the
## death menu is up.
func _celebrate_if_player_dead() -> void:
	if _dead or _player == null or _player.health > 0:
		return
	if anim != null:
		anim.process_mode = Node.PROCESS_MODE_ALWAYS
	_play_anim("Dance")


## Rotates gradually toward the player instead of snapping round instantly,
## at turn_speed radians per second — so a robot that's just been alerted
## visibly swivels to face the player. The robot model faces its own local
## +Z, so the yaw that points at the player is atan2(offset.x, offset.z).
func _turn_toward(to_player: Vector3, delta: float) -> void:
	if to_player.length_squared() < 0.0001:
		return
	var target_yaw: float = atan2(to_player.x, to_player.z)
	# wrapf keeps the remaining angle in -PI..PI, so it always turns the short
	# way round instead of spinning most of the way about.
	var remaining: float = wrapf(target_yaw - rotation.y, -PI, PI)
	var max_step: float = turn_speed * delta
	rotation.y += clampf(remaining, -max_step, max_step)


## Called whenever this enemy is shot or attacks: it is always alerted to the
## player itself (it's the one taking the hit or throwing the punch, so it
## has no excuse not to notice), and any ally within alert_radius joins in
## too — so a fight in one spot pulls in nearby allies without waking up
## the entire level from a single shot on the far side of the map.
func _alert_nearby_enemies() -> void:
	_alerted = true
	for other in get_tree().get_nodes_in_group("enemies"):
		if other == self or not is_instance_valid(other):
			continue
		if other.global_position.distance_to(global_position) <= alert_radius:
			other._alerted = true


## Checks whether a straight line from this enemy's "eyes" to the player's
## chest is blocked by anything (a wall, a crate...).
func _has_line_of_sight() -> bool:
	var space_state: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var from: Vector3 = global_position + Vector3(0, 1.3, 0)
	var to: Vector3 = _player.global_position + Vector3(0, 0.7, 0)

	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.exclude = [get_rid()]

	var result: Dictionary = space_state.intersect_ray(query)
	if result.is_empty():
		return true
	return result.collider == _player


## Draws a thin, fast-fading line from the rifle to the player so a
## guaranteed-hit shot still reads as "a bullet flew through the air".
func _spawn_tracer(start: Vector3, end: Vector3) -> void:
	var length: float = start.distance_to(end)
	if length < 0.01:
		return

	var mesh_instance := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.03, 0.03, length)
	mesh_instance.mesh = box

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.3, 0.2)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.2, 0.1)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh_instance.material_override = mat

	get_tree().current_scene.add_child(mesh_instance)
	mesh_instance.global_position = start.lerp(end, 0.5)
	mesh_instance.look_at(end, Vector3.UP)

	var tween: Tween = create_tween()
	tween.tween_property(mat, "albedo_color:a", 0.0, 0.1)
	tween.tween_callback(mesh_instance.queue_free)


## Called by the player when a shot hits this enemy.
func take_damage(amount: int) -> void:
	if _dead:
		return
	health -= amount
	print("Enemy hit for ", amount, " -> health: ", health)
	_alert_nearby_enemies()
	_flash()
	if health <= 0:
		_die()


## Briefly turns the whole robot white so a hit is obvious.
func _flash() -> void:
	var flash_mat := StandardMaterial3D.new()
	flash_mat.albedo_color = Color.WHITE
	flash_mat.emission_enabled = true
	flash_mat.emission = Color.WHITE

	var meshes := find_children("*", "MeshInstance3D", true, false)
	for m in meshes:
		(m as MeshInstance3D).material_override = flash_mat

	await get_tree().create_timer(0.08).timeout

	for m in meshes:
		if is_instance_valid(m):
			(m as MeshInstance3D).material_override = null


func _die() -> void:
	_dead = true
	print("Enemy destroyed.")
	# Stop it blocking movement / absorbing further shots during the death anim.
	$CollisionShape3D.set_deferred("disabled", true)

	# The rifle isn't bone-attached, so it can't follow the death animation —
	# leaving it visible would strand it floating at chest height while the
	# robot collapses. Hiding it reads as the robot dropping its weapon.
	if _weapon_model != null:
		_weapon_model.visible = false

	_play_anim("Death")
	await get_tree().create_timer(1.5).timeout
	# Emit died (which world.gd uses to trigger the win screen once every
	# enemy is gone) only once the death animation has actually finished, so
	# the win screen doesn't pop up mid-animation.
	died.emit()

	queue_free()


## Starts the punch animation, always from frame 0.
##
## Deliberately not _play_anim(): that skips the call when the requested
## animation is already current, which would silently swallow a second punch
## if one were thrown before the previous had finished. seek(0, true) forces
## the restart so every attack visibly swings.
func _play_attack_anim() -> void:
	if anim == null or not anim.has_animation(ATTACK_ANIM):
		return
	anim.play(ATTACK_ANIM)
	anim.seek(0.0, true)


## True while the punch animation is still running, so the idle animation
## doesn't cut it short. None of the RobotExpressive animations loop
## (all `loop_mode == NONE`), so is_playing() reliably goes false when the
## punch ends rather than staying true forever.
func _is_attack_anim_playing() -> bool:
	return anim != null and anim.is_playing() and anim.current_animation == ATTACK_ANIM


## Plays the named animation if it exists and isn't already playing,
## so we don't restart the same animation every physics frame.
func _play_anim(anim_name: String) -> void:
	if anim == null or not anim.has_animation(anim_name):
		return
	if anim.current_animation != anim_name:
		anim.play(anim_name)


## Returns the first AnimationPlayer found inside the given node, or null.
func _find_animation_player(root: Node) -> AnimationPlayer:
	for c in root.find_children("*", "AnimationPlayer", true, false):
		return c as AnimationPlayer
	return null
