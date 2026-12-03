extends Node
class_name BotNav

## Walkability grid the offline bots path over. The map has no NavigationRegion,
## so instead of asking a level designer to paint one (and keep it in step with
## every tree they move), the grid is sampled straight off the physics world at
## match start: every cell whose character-sized box would touch world collision
## (layer 1 - tiles, trees, buildings) is solid. Whatever the Tubig and Sili
## bump into, the bots route around, by construction.
##
## Built once per arena, only when there are bots to use it (see arena.gd).
## Everything is local - bots only exist offline, so nothing here is networked.

const GROUP := "bot_nav"

## Half a tile. Coarser grids close the gaps between palms that a player can
## walk through; finer ones cost more queries at load for no visible gain.
const CELL := 8.0

## Roughly the characters' own collision box (6x14, offset 4px down - see
## tubig.tscn), padded a touch so paths don't hug walls and snag on corners.
const PROBE_SIZE := Vector2(8, 14)
const PROBE_OFFSET := Vector2(0, 4)

## World collision only - player bodies are layer 2 and must not count as walls.
const WORLD_MASK := 1

var map_root: Node2D = null

var _grid: AStarGrid2D = null
var _origin: Vector2 = Vector2.ZERO
var _walkable_cells: Array[Vector2i] = []

## Week 16 (SA6) optimisation. Measured baseline on the Boracay map: 57,352
## cells, 57,352 physics queries, about 120 ms - and it was paid again at the
## start of EVERY solo match, although the map's walls never move between
## matches. The finished grid is now kept here (static = shared by every
## BotNav, survives scene changes) and reused when the same map comes back.
## Key = map scene + its bounds, so a different or edited map is rebuilt.
static var _cache: Dictionary = {}


func _ready() -> void:
	add_to_group(GROUP)
	# Tile and static-body collision is registered with the physics server over
	# the first frames after the map enters the tree; sampling any earlier reads
	# an empty world and marks every cell walkable.
	await get_tree().physics_frame
	await get_tree().physics_frame
	_build()


static func find(tree: SceneTree) -> BotNav:
	return tree.get_first_node_in_group(GROUP) as BotNav if tree else null


func is_ready() -> bool:
	return _grid != null


## Grid path between two world points as world-space waypoints, start excluded.
## Endpoints inside a wall snap to the nearest open cell. Empty when there's no
## route (or the grid isn't built yet) - callers fall back to steering straight.
func path(from: Vector2, to: Vector2) -> PackedVector2Array:
	var result := PackedVector2Array()
	if _grid == null:
		return result
	var a := _nearest_open(_to_cell(from))
	var b := _nearest_open(_to_cell(to))
	if a == Vector2i(-1, -1) or b == Vector2i(-1, -1):
		return result
	var cells := _grid.get_id_path(a, b, true)
	for i in range(1, cells.size()):
		result.append(_to_world(cells[i]))
	if not result.is_empty() and is_walkable(to):
		result[result.size() - 1] = to
	return result


func is_walkable(point: Vector2) -> bool:
	if _grid == null:
		return true
	var cell := _to_cell(point)
	return _grid.is_in_boundsv(cell) and not _grid.is_point_solid(cell)


func random_walkable_point() -> Vector2:
	if _walkable_cells.is_empty():
		return Vector2.ZERO
	return _to_world(_walkable_cells[randi() % _walkable_cells.size()])


## A random open point within `radius` of `center`, or `center` itself if a few
## tries all land in walls.
func random_point_near(center: Vector2, radius: float) -> Vector2:
	for _i in 12:
		var p := center + Vector2.from_angle(randf() * TAU) * randf_range(radius * 0.3, radius)
		if is_walkable(p):
			return p
	return center


func _build() -> void:
	if map_root == null or not is_instance_valid(map_root):
		return
	var bounds := _map_bounds()
	if bounds.size == Vector2.ZERO:
		return

	_origin = bounds.position
	var size := Vector2i(ceili(bounds.size.x / CELL), ceili(bounds.size.y / CELL))

	var t0 := Time.get_ticks_usec()
	var key := "%s|%s" % [map_root.scene_file_path, bounds]
	if _cache.has(key):
		# Bots only read the grid (paths, walkable checks), never change it,
		# so every match can safely share the same one.
		_grid = _cache[key]["grid"]
		_walkable_cells = _cache[key]["walkable"]
		if OS.is_debug_build():
			print("[PERF] BotNav build: %d cells, %d walkable, 0 physics queries (reused), %.1f ms" % [
				size.x * size.y, _walkable_cells.size(), (Time.get_ticks_usec() - t0) / 1000.0])
		return

	_grid = AStarGrid2D.new()
	_grid.region = Rect2i(Vector2i.ZERO, size)
	_grid.cell_size = Vector2(CELL, CELL)
	_grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	_grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	_grid.update()

	var probe := RectangleShape2D.new()
	probe.size = PROBE_SIZE
	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = probe
	query.collision_mask = WORLD_MASK
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var space := map_root.get_world_2d().direct_space_state

	_walkable_cells = []
	# Week 16 (SA6): measure how long building the walk grid takes at match
	# start. Debug builds only, so the release APK prints nothing.
	var queries := 0
	for y in size.y:
		for x in size.x:
			var cell := Vector2i(x, y)
			query.transform = Transform2D(0.0, _to_world(cell) + PROBE_OFFSET)
			queries += 1
			if space.intersect_shape(query, 1).is_empty():
				_walkable_cells.append(cell)
			else:
				_grid.set_point_solid(cell, true)
	_cache[key] = {"grid": _grid, "walkable": _walkable_cells}
	if OS.is_debug_build():
		print("[PERF] BotNav build: %d cells, %d walkable, %d physics queries, %.1f ms" % [
			size.x * size.y, _walkable_cells.size(), queries, (Time.get_ticks_usec() - t0) / 1000.0])


## Union of every painted TileMapLayer under the map, in world space.
func _map_bounds() -> Rect2:
	var bounds := Rect2()
	var first := true
	for layer in map_root.find_children("*", "TileMapLayer", true, false):
		var tml := layer as TileMapLayer
		var used := tml.get_used_rect()
		if used.size == Vector2i.ZERO or tml.tile_set == null:
			continue
		var half := Vector2(tml.tile_set.tile_size) * 0.5
		var a := tml.to_global(tml.map_to_local(used.position) - half)
		var b := tml.to_global(tml.map_to_local(used.end - Vector2i.ONE) + half)
		var r := Rect2(a, Vector2.ZERO).expand(b)
		if first:
			bounds = r
			first = false
		else:
			bounds = bounds.merge(r)
	return bounds


func _to_cell(point: Vector2) -> Vector2i:
	return Vector2i(floori((point.x - _origin.x) / CELL), floori((point.y - _origin.y) / CELL))


func _to_world(cell: Vector2i) -> Vector2:
	return _origin + (Vector2(cell) + Vector2(0.5, 0.5)) * CELL


## Spiral out to the closest open cell - a body pressed against a wall often
## has its centre in a cell the probe calls solid.
func _nearest_open(cell: Vector2i) -> Vector2i:
	var clamped := Vector2i(
		clampi(cell.x, 0, _grid.region.size.x - 1),
		clampi(cell.y, 0, _grid.region.size.y - 1))
	if not _grid.is_point_solid(clamped):
		return clamped
	for r in range(1, 12):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var c := clamped + Vector2i(dx, dy)
				if _grid.is_in_boundsv(c) and not _grid.is_point_solid(c):
					return c
	return Vector2i(-1, -1)
