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
const SWORD_SCENE: PackedScene = preload("res://scenes/sword.tscn")

## Current health, set from max_health when the scene loads.
var health: int = 0

## True once the enemy has been destroyed, so it stops reacting to hits/damage.
var _dead: bool = false
## Counts down between attacks; the enemy can only attack when this hits 0.
var _attack_timer: float = 0.0
## Cached reference to the player, found once via the "player" group.
var _player: Node3D = null
## This enemy's weapon model: a rifle for ranged enemies, a sword for melee
## ones. Kept so it can be swung on attack and hidden on death — it's a plain
## child at a fixed offset rather than being attached to a hand bone, so it
## does NOT follow the death animation and would otherwise hang in mid-air
## while the robot collapses under it.
var _weapon_model: Node3D = null
## The sword's resting Z rotation, captured once when it's created. Swings
## tween back to this rather than to whatever the current rotation happens to
## be, so repeated swings can't drift the sword away from its rest pose.
var _sword_rest_z: float = 0.0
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
	else:
		_add_sword_model()


## Attaches a visible rifle near the robot's side. Not bone-attached to its
## arm (that would need a BoneAttachment3D and the exact hand bone name) —
## just a fixed offset, which reads fine at this game's scale/stylization.
func _add_rifle_model() -> void:
	_weapon_model = RIFLE_SCENE.instantiate()
	add_child(_weapon_model)
	_weapon_model.scale = Vector3(0.65, 0.65, 0.65)
	_weapon_model.position = Vector3(0.4, 1.25, 0.25)


## Gives a melee robot the same sword the player carries (scenes/sword.tscn),
## held at its side. Same fixed-offset-child approach as the rifle above —
## not bone-attached to its hand, but reads fine at this game's scale.
##
## The 90° Y rotation is essential, for two reasons. The blade mesh is wide on
## its local X (the cutting edges) and thin on its local Z (the flat faces),
## and the robot faces its own +Z — so at yaw 0 the blade's flats point
## straight at the player and it reads as a flat shovel, and the swing (which
## rotates about the sword's local Z) sweeps about the robot's own +Z axis,
## dragging the blade sideways across its own body. Yawing 90° maps the blade's
## edge axis onto the robot's ±Z (so the player sees it edge-on) and its swing
## axis onto the robot's +X (so the swing chops forward, toward the player).
func _add_sword_model() -> void:
	_weapon_model = SWORD_SCENE.instantiate()
	add_child(_weapon_model)
	_weapon_model.position = Vector3(0.45, 1.0, 0.2)
	_weapon_model.rotation_degrees = Vector3(25, 90, 0)
	_sword_rest_z = _weapon_model.rotation.z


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
		else:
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


func _attack() -> void:
	_alert_nearby_enemies()
	_play_anim("Punch")
	_play_sword_swing()
	if _player.has_method("take_damage"):
		_player.take_damage(attack_damage)
		print("Enemy attacks player for ", attack_damage)


## Fires the rifle: always hits when line-of-sight is clear (same
## guaranteed-hit simplicity as melee), plus a tracer so it reads as a shot.
func _ranged_attack() -> void:
	_alert_nearby_enemies()
	var forward: Vector3 = global_transform.basis.z
	var muzzle_pos: Vector3 = global_position + Vector3(0, 1.3, 0) + forward * 0.3
	var target_pos: Vector3 = _player.global_position + Vector3(0, 0.7, 0)
	_spawn_tracer(muzzle_pos, target_pos)

	if _player.has_method("take_damage"):
		_player.take_damage(ranged_damage)
		print("Enemy shoots player for ", ranged_damage)


## Quick lateral slash on the sword, mirroring the player's own swing
## (player.gd's _play_sword_swing) so a melee robot reads as actually striking
## rather than just bumping into the player. No-op for ranged enemies, whose
## weapon model is a rifle.
func _play_sword_swing() -> void:
	if is_ranged or _weapon_model == null:
		return
	var tween: Tween = create_tween()
	tween.tween_property(_weapon_model, "rotation:z", _sword_rest_z + 1.1, 0.08)
	tween.tween_property(_weapon_model, "rotation:z", _sword_rest_z, 0.12)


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
