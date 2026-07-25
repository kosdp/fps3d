extends Node3D

## Builds a fresh, randomized level layout every time this scene loads:
## a random number of crates and walls (never overlapping, scattered across
## the whole play area), 5 enemies, and a safe random player spawn point.
## Also tracks enemy kills and elapsed time to trigger the win screen once
## every enemy is defeated. Attach this to the root Node3D of scenes/world.tscn.
##
## Nothing in this level is fixed/hand-placed — every run looks different.

const ENEMY_SCENE: PackedScene = preload("res://scenes/enemy.tscn")
const CRATE_MATERIAL: StandardMaterial3D = preload("res://assets/materials/mat_crate.tres")
const WALL_MATERIAL: StandardMaterial3D = preload("res://assets/materials/mat_wall.tres")

## How many enemies to spawn. Fixed, unlike the crate/wall counts.
@export var enemy_count: int = 7
## How many of those enemies carry a rifle (ranged variant). The rest are melee.
@export var ranged_enemy_count: int = 2
@export var crate_count_min: int = 5
@export var crate_count_max: int = 8
@export var wall_count_min: int = 3
@export var wall_count_max: int = 6
## Random positions are chosen within [-play_area_extent, play_area_extent]
## on both X and Z (the ground plane is 50x50, so this keeps a safe margin).
@export var play_area_extent: float = 22.0

## The play area is divided into a GRID_DIM x GRID_DIM grid, and crates/walls
## each claim one random, distinct cell. This spreads them across the whole
## board instead of letting pure randomness cluster them by chance.
const GRID_DIM: int = 4
## How far a candidate position is kept from a cell's own edges, so a wide
## wall placed near a cell boundary still doesn't overlap the neighbor cell.
const CELL_INSET: float = 1.5

## Extra gap kept between objects, on top of their own half-sizes, so
## nothing spawns flush against anything else.
const SPACING_MARGIN: float = 0.5

const CRATE_HALF_SIZE := Vector2(1.0, 1.0)
const WALL_HALF_SIZE := Vector2(4.0, 0.25)
const PLAYER_HALF_SIZE := Vector2(0.6, 0.6)
const ENEMY_HALF_SIZE := Vector2(0.6, 0.6)

## Minimum distance from the player's spawn point to any enemy's.
const MIN_PLAYER_ENEMY_DISTANCE: float = 7.0
## Minimum distance between two enemies' spawn points.
const MIN_ENEMY_ENEMY_DISTANCE: float = 4.0

## Reserved footprints (crates, walls) that new objects, the player, and
## enemies must all avoid overlapping. Each entry is
## {"center": Vector2, "half": Vector2} in XZ world coordinates.
var _footprints: Array[Dictionary] = []

var _enemies_remaining: int = 0
var _start_time_msec: int = 0

@onready var player: CharacterBody3D = $Player


func _ready() -> void:
	_generate_crates_and_walls()
	_place_player()
	_place_enemies()

	# Only start the win-time clock once the player actually presses Start —
	# not while the start screen is sitting on top of the paused level.
	player.game_started.connect(_on_game_started)


func _on_game_started() -> void:
	_start_time_msec = Time.get_ticks_msec()


## Places crates and walls together, each claiming a distinct cell from a
## shuffled grid so they end up spread across the whole board.
func _generate_crates_and_walls() -> void:
	var crate_count: int = randi_range(crate_count_min, crate_count_max)
	var wall_count: int = randi_range(wall_count_min, wall_count_max)

	var cells: Array[Vector2i] = []
	for gx in range(GRID_DIM):
		for gz in range(GRID_DIM):
			cells.append(Vector2i(gx, gz))
	cells.shuffle()

	var cell_size: float = (2.0 * play_area_extent) / float(GRID_DIM)
	var next_cell: int = 0

	for i in range(crate_count):
		# Occasionally stack a crate on an existing one for visual variety;
		# this reuses the same footprint (and claims no new cell), so it
		# needs no overlap check.
		if not _footprints.is_empty() and randf() < 0.25:
			var base: Dictionary = _footprints[randi_range(0, _footprints.size() - 1)]
			var base_center: Vector2 = base["center"]
			_make_crate(Vector3(base_center.x, 3.5, base_center.y))
			continue

		if next_cell >= cells.size():
			break
		var spot: Variant = _spot_in_cell(cells[next_cell], cell_size, CRATE_HALF_SIZE)
		next_cell += 1
		if spot == null:
			continue
		_footprints.append({"center": spot, "half": CRATE_HALF_SIZE})
		_make_crate(Vector3(spot.x, 1.5, spot.y))

	for i in range(wall_count):
		if next_cell >= cells.size():
			break
		var rotated: bool = randf() < 0.5
		var half_size: Vector2 = Vector2(WALL_HALF_SIZE.y, WALL_HALF_SIZE.x) if rotated else WALL_HALF_SIZE
		var spot: Variant = _spot_in_cell(cells[next_cell], cell_size, half_size)
		next_cell += 1
		if spot == null:
			continue
		_footprints.append({"center": spot, "half": half_size})
		_make_wall(Vector3(spot.x, 2.0, spot.y), rotated)


## Y to spawn the player's root at so its feet rest exactly on the ground
## instead of dropping onto it. The player's capsule is 2m tall and centred on
## its root, so its feet are 1m below the root; the ground's top surface is at
## y = 0.5 (a 1m-thick box centred on the origin). 0.5 + 1.0 = 1.5.
const PLAYER_SPAWN_Y: float = 1.5


func _place_player() -> void:
	var spot: Variant = _find_free_spot(PLAYER_HALF_SIZE)
	if spot == null:
		spot = Vector2.ZERO
	player.position = Vector3(spot.x, PLAYER_SPAWN_Y, spot.y)


func _place_enemies() -> void:
	# Exactly ranged_enemy_count enemies this round carry a rifle; which
	# ones is random.
	var indices: Array[int] = []
	for i in range(enemy_count):
		indices.append(i)
	indices.shuffle()
	var ranged_indices: Array[int] = indices.slice(0, ranged_enemy_count)

	var enemy_spots: Array[Vector2] = []
	for i in range(enemy_count):
		var spot: Variant = _find_enemy_spot(enemy_spots)
		if spot == null:
			# Extremely unlikely fallback: just drop it anywhere so we
			# always end up with the full enemy count.
			spot = _random_point()
		enemy_spots.append(spot)
		_make_enemy(Vector3(spot.x, 0.5, spot.y), i in ranged_indices)

	_enemies_remaining = enemy_spots.size()


## Picks a random point inside the given grid cell whose footprint doesn't
## overlap any reserved footprint, trying a few times before giving up.
func _spot_in_cell(cell: Vector2i, cell_size: float, half_size: Vector2) -> Variant:
	var cell_min_x: float = -play_area_extent + cell.x * cell_size
	var cell_min_z: float = -play_area_extent + cell.y * cell_size
	for attempt in range(15):
		var candidate := Vector2(
			randf_range(cell_min_x + CELL_INSET, cell_min_x + cell_size - CELL_INSET),
			randf_range(cell_min_z + CELL_INSET, cell_min_z + cell_size - CELL_INSET)
		)
		if _fits(candidate, half_size):
			return candidate
	return null


## Finds a random XZ point anywhere in the play area whose footprint doesn't
## overlap any reserved footprint, trying a limited number of times.
func _find_free_spot(half_size: Vector2) -> Variant:
	for attempt in range(40):
		var candidate: Vector2 = _random_point()
		if _fits(candidate, half_size):
			return candidate
	return null


## Like _find_free_spot, but also keeps distance from the player and from
## enemies already placed this round.
func _find_enemy_spot(existing: Array[Vector2]) -> Variant:
	for attempt in range(60):
		var candidate: Vector2 = _random_point()
		if not _fits(candidate, ENEMY_HALF_SIZE):
			continue
		var player_pos := Vector2(player.position.x, player.position.z)
		if candidate.distance_to(player_pos) < MIN_PLAYER_ENEMY_DISTANCE:
			continue
		var too_close_to_other := false
		for other in existing:
			if candidate.distance_to(other) < MIN_ENEMY_ENEMY_DISTANCE:
				too_close_to_other = true
				break
		if too_close_to_other:
			continue
		return candidate
	return null


func _fits(candidate: Vector2, half_size: Vector2) -> bool:
	for fp in _footprints:
		var center: Vector2 = fp["center"]
		var half: Vector2 = fp["half"]
		if absf(candidate.x - center.x) < (half.x + half_size.x + SPACING_MARGIN) \
				and absf(candidate.y - center.y) < (half.y + half_size.y + SPACING_MARGIN):
			return false
	return true


func _random_point() -> Vector2:
	return Vector2(
		randf_range(-play_area_extent, play_area_extent),
		randf_range(-play_area_extent, play_area_extent)
	)


func _make_crate(pos: Vector3) -> void:
	var body := StaticBody3D.new()
	add_child(body)
	body.position = pos

	var shape := BoxShape3D.new()
	shape.size = Vector3(2, 2, 2)
	var coll := CollisionShape3D.new()
	coll.shape = shape
	body.add_child(coll)

	var box := BoxMesh.new()
	box.size = Vector3(2, 2, 2)
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.mesh = box
	mesh_inst.material_override = CRATE_MATERIAL
	body.add_child(mesh_inst)


func _make_wall(pos: Vector3, rotated: bool) -> void:
	var body := StaticBody3D.new()
	add_child(body)
	body.position = pos
	body.rotation.y = PI / 2.0 if rotated else 0.0

	var shape := BoxShape3D.new()
	shape.size = Vector3(8, 3, 0.5)
	var coll := CollisionShape3D.new()
	coll.shape = shape
	body.add_child(coll)

	var box := BoxMesh.new()
	box.size = Vector3(8, 3, 0.5)
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.mesh = box
	mesh_inst.material_override = WALL_MATERIAL
	body.add_child(mesh_inst)


func _make_enemy(pos: Vector3, ranged: bool) -> void:
	var enemy: CharacterBody3D = ENEMY_SCENE.instantiate()
	# Set before add_child(): that call triggers the enemy's _ready(), which
	# reads is_ranged to decide whether to attach a rifle.
	enemy.is_ranged = ranged
	add_child(enemy)
	enemy.position = pos
	enemy.died.connect(_on_enemy_died)


func _on_enemy_died() -> void:
	_enemies_remaining -= 1
	if _enemies_remaining <= 0:
		var elapsed: float = (Time.get_ticks_msec() - _start_time_msec) / 1000.0
		player.win(elapsed)
