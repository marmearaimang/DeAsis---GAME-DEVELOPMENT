extends Node

## Canopy cover works against the OTHER team only.
##
## This screen plays a Tubig. With a teammate under one palm and the Sili under
## another, and the local Tubig out in the open:
##
##   - the teammate's palm fades on this screen, as if both stood under it
##   - the teammate stays on the mini-map and keeps their name tag
##   - the Sili's palm does NOT fade, and the Sili is off the mini-map with no
##     name tag - cover still works against the other side
##   - once the teammate walks out, their palm goes back to opaque
##
## Run it as a SCENE (autoloads):
##     godot --headless --path . res://tools/test_canopy_team.tscn

const ME := 1
const SILI := 2
const MATE := 3

var _f := 0
var _arena: Node = null


func _c(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("  PASS  %s" % label)
	else:
		_f += 1
		print("  FAIL  %s  (got %s, expected %s)" % [label, actual, expected])


func _ready() -> void:
	print("Canopy team cover tests")
	NetworkManager.players = {ME: "Me", SILI: "Sili", MATE: "Mate"}
	NetworkManager.roles = {ME: "tubig", SILI: "sili", MATE: "tubig"}
	NetworkManager.current_map_id = MapRegistry.DEFAULT_MAP
	_arena = load("res://game/arena/arena.tscn").instantiate()
	get_tree().root.add_child.call_deferred(_arena)
	_run()


func _secs(s: float) -> void:
	await get_tree().create_timer(s).timeout


func _run() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	# Nobody stands behind peers 2 and 3; report them in so the round spawns.
	NetworkManager._record_arena_ready(SILI)
	NetworkManager._record_arena_ready(MATE)
	await _secs(0.5)

	var me := _body(ME)
	var sili := _body(SILI)
	var mate := _body(MATE)
	_c("all three bodies spawned", [me != null, sili != null, mate != null], [true, true, true])
	if me == null or sili == null or mate == null:
		_finish()
		return

	var canopies := _two_canopies()
	_c("found two separate canopies", canopies.size(), 2)
	if canopies.size() < 2:
		_finish()
		return
	var mate_palm: CanopyFade = canopies[0]
	var sili_palm: CanopyFade = canopies[1]
	var open := _open_spot(me.global_position)
	_c("found an open spot for the local Tubig", open != Vector2.INF, true)
	if open == Vector2.INF:
		_finish()
		return

	# Hold everyone in place for the duration - the round is in its reveal, so
	# nothing else moves them.
	me.global_position = open
	mate.global_position = _centre_of(mate_palm)
	sili.global_position = _centre_of(sili_palm)
	await _secs(1.0)

	# --- The static rule ---
	_c("teammates are the same team", CanopyFade.same_team(me, mate), true)
	_c("Tubig and Sili are not", CanopyFade.same_team(me, sili), false)
	_c("cover never hides a teammate", CanopyFade.conceals_from(get_tree(), mate, me), false)
	_c("cover still hides the Sili from a Tubig", CanopyFade.conceals_from(get_tree(), sili, me), true)
	_c("and hides a Tubig from the Sili", CanopyFade.conceals_from(get_tree(), mate, sili), true)
	_c("the Sili has no teammates", CanopyFade.teammates_of(get_tree(), sili).size(), 0)

	# --- On screen ---
	_c("the teammate's palm fades on this screen", mate_palm._target_blend, 1.0)
	_c("  and it is fading for the teammate", mate_palm._cover_subject, mate)
	_c("  the palm is visibly lifting", mate_palm.modulate.a < 1.0, true)
	_c("the Sili's palm stays solid", sili_palm._target_blend, 0.0)
	_c("  and its alpha is untouched", sili_palm.modulate.a, 1.0)

	# --- Mini-map and name tags ---
	var minimap = _arena.get_node("HUD/Minimap")
	_c("the teammate stays on the mini-map", minimap._under_hidden_canopy(mate), false)
	_c("the Sili is off the mini-map", minimap._under_hidden_canopy(sili), true)
	_c("the teammate keeps their name tag", mate.name_label.visible, true)
	_c("the Sili's name tag is hidden", sili.name_label.visible, false)

	# --- The teammate leaves the palm ---
	mate.global_position = open + Vector2(24, 0)
	await _secs(1.0)
	_c("the palm lets go once the teammate is out", mate_palm._target_blend, 0.0)
	_c("  and fades back towards opaque", mate_palm.modulate.a > mate_palm.faded_alpha, true)
	_finish()


func _body(peer_id: int) -> Node2D:
	for group in ["sili", "tubig"]:
		for b in get_tree().get_nodes_in_group(group):
			if b.get_multiplayer_authority() == peer_id:
				return b
	return null


func _centre_of(layer: CanopyFade) -> Vector2:
	var cells := layer.get_used_cells()
	var sum := Vector2.ZERO
	for cell in cells:
		sum += layer.to_global(layer.map_to_local(cell))
	var centre := sum / cells.size()
	# Snap to a painted cell so the point is definitely under this canopy.
	var best: Vector2 = centre
	var best_d := INF
	for cell in cells:
		var p := layer.to_global(layer.map_to_local(cell))
		if p.distance_to(centre) < best_d:
			best_d = p.distance_to(centre)
			best = p
	return best


## Two canopy layers far enough apart that no point is under both.
func _two_canopies() -> Array:
	var layers: Array = []
	for node in get_tree().get_nodes_in_group(CanopyFade.GROUP):
		var layer := node as CanopyFade
		if layer != null and not layer.get_used_cells().is_empty():
			layers.append(layer)
	for a in layers:
		for b in layers:
			if a != b and _centre_of(a).distance_to(_centre_of(b)) > 300.0:
				return [a, b]
	return []


func _covered(point: Vector2) -> bool:
	for node in get_tree().get_nodes_in_group(CanopyFade.GROUP):
		if (node as CanopyFade).covers_point(point):
			return true
	return false


## A nearby point no canopy covers.
func _open_spot(near: Vector2) -> Vector2:
	for r in range(0, 600, 16):
		for i in 16:
			var p := near + Vector2.from_angle(TAU * i / 16.0) * r
			if not _covered(p) and not _covered(p + Vector2(24, 0)):
				return p
	return Vector2.INF


func _finish() -> void:
	print("")
	print("ALL TESTS PASSED" if _f == 0 else "%d TEST(S) FAILED" % _f)
	get_tree().quit(1 if _f > 0 else 0)
