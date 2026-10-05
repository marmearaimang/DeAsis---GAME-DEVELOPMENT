extends Node
class_name BotBrain

## The "player" behind an offline bot. Sits as a child of a Sili or Tubig body
## and, every physics frame, decides what a person would be pressing: a move
## direction, whether Run is held, whether E is held, and whether E was tapped.
## The body reads those instead of Input (see _bot in sili.gd / tubig.gd), so a
## bot runs through exactly the same movement, stamina, tagging, rescue, tunnel
## and fountain code as a human - it can't do anything a player couldn't.
##
## Deliberately imperfect: the Sili only sees Tubig that would be on its screen
## (and not under a canopy or concealed in a hiding spot), and reacts to a Tubig
## in reach after a short human-ish delay rather than on the exact frame.

# --- Outputs the body reads ---
var move_dir: Vector2 = Vector2.ZERO
var run: bool = false
var hold_e: bool = false
var _tap_e: bool = false

## Set by arena.gd right after instantiating, before add_child() (so it's in
## place before _ready() runs _apply_difficulty()). One of "easy", "medium",
## "hard" - anything else is treated as "medium". Defaults to "medium" so
## anything that builds a BotBrain without setting this (tools/tests) still
## gets the original tuning.
var difficulty: String = "medium"

## --- Sili tuning (medium values; _apply_difficulty scales these) ---
## About what a Sili would have on screen around itself.
var sili_sight := 300.0
## A concealed Tubig is only noticed once you're practically on top of it.
var sili_sight_concealed := 40.0
## How long the Sili keeps heading for where it last saw someone.
var sili_memory := 4.0
var sili_sprint_range := 220.0
## Delay between a Tubig entering reach and the bot pressing E.
var tag_reaction_min := 0.12
var tag_reaction_max := 0.35
## How much a chasing Sili leads a moving target (0 = aims straight at them).
var lead_factor := 0.25

## --- Tubig tuning (medium values) ---
var tubig_sight := 260.0
var tubig_panic := 170.0
## Won't stand still channelling a rescue with the Sili closer than this.
var rescue_safe_dist := 110.0
var flee_step := 150.0

## --- Movement ---
const WAYPOINT_REACHED := 5.0
var repath_interval := 0.35
const STUCK_CHECK := 0.5
const STUCK_MIN_MOVE := 3.0

var _body: CharacterBody2D = null
## Same node as _body, untyped, for the role scripts' own members - the base
## type knows nothing about stamina or tunnels, and each role has different ones.
var _actor = null
var _role: String = ""

var _path := PackedVector2Array()
var _path_goal := Vector2.INF
var _repath_timer: float = 0.0
var _stuck_timer: float = 0.0
var _stuck_from := Vector2.ZERO
var _unstick_timer: float = 0.0
var _unstick_dir := Vector2.ZERO

var _goal := Vector2.INF
var _idle_timer: float = 0.0
var _decide_timer: float = 0.0

# Sili memory
var _chase_target: Node2D = null
var _last_seen := Vector2.INF
var _last_seen_age: float = 0.0
var _reach_timer: float = -1.0

# Tubig state
var _hiding_timer: float = 0.0


func _ready() -> void:
	_body = get_parent() as CharacterBody2D
	_actor = _body
	# By script, not group: a child's _ready runs before its parent's, and the
	# body only joins "sili"/"tubig" in its own _ready.
	_role = "sili" if _actor.has_method("_nearest_taggable") else "tubig"
	_stuck_from = _body.global_position
	_apply_difficulty()


## Scales the medium-tuned defaults up or down. Sight ranges and reaction
## speed are what a player actually feels turn to turn; the rest (flee step,
## rescue caution, repath rate) move with them so an easy bot is consistently
## a little oblivious rather than sharp-eyed but slow-fingered.
func _apply_difficulty() -> void:
	match difficulty:
		"easy":
			sili_sight = 220.0
			sili_sight_concealed = 30.0
			sili_memory = 2.5
			sili_sprint_range = 160.0
			tag_reaction_min = 0.35
			tag_reaction_max = 0.65
			lead_factor = 0.0
			tubig_sight = 190.0
			tubig_panic = 150.0
			rescue_safe_dist = 90.0
			flee_step = 130.0
			repath_interval = 0.5
		"hard":
			sili_sight = 380.0
			sili_sight_concealed = 55.0
			sili_memory = 6.0
			sili_sprint_range = 260.0
			tag_reaction_min = 0.05
			tag_reaction_max = 0.15
			lead_factor = 0.45
			tubig_sight = 320.0
			tubig_panic = 200.0
			rescue_safe_dist = 140.0
			flee_step = 170.0
			repath_interval = 0.25
		_:
			pass  # "medium" (or anything unrecognized): keep the defaults above.


## One-shot: true once per tap, the way Input.is_action_just_pressed would be.
func consume_tap() -> bool:
	var tapped := _tap_e
	_tap_e = false
	return tapped


## Called by the body at the top of its own _physics_process, so the answers
## are fresh for this frame's input read.
func think(delta: float) -> void:
	move_dir = Vector2.ZERO
	run = false
	hold_e = false
	if MatchManager.inputs_locked():
		_path = PackedVector2Array()
		return

	_repath_timer -= delta
	_decide_timer -= delta
	if _role == "sili":
		_think_sili(delta)
	else:
		_think_tubig(delta)
	_apply_unstick(delta)


# --- Sili -----------------------------------------------------------------

func _think_sili(delta: float) -> void:
	# Tag first: in reach is in reach, wherever we were going.
	if _actor._nearest_taggable() != null:
		if _reach_timer < 0.0:
			_reach_timer = randf_range(tag_reaction_min, tag_reaction_max)
		_reach_timer -= delta
		if _reach_timer <= 0.0:
			_tap_e = true
			_reach_timer = randf_range(tag_reaction_min, tag_reaction_max)
	else:
		_reach_timer = -1.0

	var target := _visible_tubig()
	if target != null:
		_chase_target = target
		_last_seen = target.global_position
		_last_seen_age = 0.0
		# Lead the target a little so a straight-line runner can be cut off.
		var aim: Vector2 = target.global_position + (target as CharacterBody2D).velocity * lead_factor
		_go_to(aim)
		var dist := _body.global_position.distance_to(target.global_position)
		run = dist < sili_sprint_range and _can_sprint()
		return

	_last_seen_age += delta
	if _last_seen != Vector2.INF and _last_seen_age < sili_memory:
		if _body.global_position.distance_to(_last_seen) > 10.0:
			_go_to(_last_seen)
			run = _can_sprint() and _actor.stamina > 60.0
			return
		_last_seen = Vector2.INF

	_patrol_sili(delta)


## Closest Tubig the Sili could plausibly see from here.
func _visible_tubig() -> Node2D:
	var best: Node2D = null
	var best_dist := INF
	for t in _body.get_tree().get_nodes_in_group("tubig"):
		var tubig := t as Node2D
		if tubig == null or not is_instance_valid(tubig):
			continue
		var heat: HeatStatus = tubig.get_node_or_null("HeatStatus")
		if heat == null or heat.is_incapacitated() or heat.is_immune:
			continue
		var dist := _body.global_position.distance_to(tubig.global_position)
		var sight := sili_sight_concealed if tubig.get("is_concealed") else sili_sight
		if dist > sight:
			continue
		if CanopyFade.conceals(_body.get_tree(), tubig.global_position, _body.global_position):
			continue
		# Stick with the current target unless someone is clearly closer, so
		# the bot doesn't dither between two runners.
		if tubig == _chase_target:
			dist *= 0.7
		if dist < best_dist:
			best_dist = dist
			best = tubig
	return best


## No one in sight: camp a burning Tubig (their rescuers have to come to it)
## or sweep the map.
func _patrol_sili(delta: float) -> void:
	if _goal == Vector2.INF or _reached(_goal, 16.0) or _decide_timer <= 0.0:
		_decide_timer = randf_range(4.0, 7.0)
		var burning := _nearest_burning_tubig()
		if burning != null and randf() < 0.6:
			_goal = _nav_point_near(burning.global_position, 90.0)
		else:
			_goal = _nav_random_point()
	_go_to(_goal)


# --- Tubig ----------------------------------------------------------------

func _think_tubig(delta: float) -> void:
	var heat: HeatStatus = _actor.heat_status
	if heat.is_incapacitated() or _actor._tunnel_phase != 0:
		_path = PackedVector2Array()
		return

	var sili := _body.get_tree().get_first_node_in_group("sili") as Node2D
	var sili_dist := INF
	if sili != null and is_instance_valid(sili):
		sili_dist = _body.global_position.distance_to(sili.global_position)
	var threatened := sili_dist < tubig_sight and not CanopyFade.conceals(
		_body.get_tree(), sili.global_position, _body.global_position) if sili else false

	# Mid-rescue, or next to someone who needs one: hold E and stay put, unless
	# the Sili is right there - then save yourself and come back.
	if MatchManager.rescues_available() and _actor._find_burning_ally() != null \
			and sili_dist > rescue_safe_dist:
		hold_e = true
		_path = PackedVector2Array()
		return

	if threatened:
		_hiding_timer = 0.0
		if _actor._nearby_tunnel != null and _actor.tunnel_uses_left > 0 \
				and _actor._tunnel_cooldown <= 0.0 and sili_dist < tubig_panic:
			_tap_e = true
			return
		_flee(sili)
		run = sili_dist < tubig_panic + 40.0 and _can_sprint()
		return

	var fountain = _actor._nearby_fountain
	if fountain != null and is_instance_valid(fountain) and fountain.is_charged:
		_tap_e = true

	var burning := _nearest_burning_tubig(_body)
	if burning != null and MatchManager.rescues_available():
		_go_to(burning.global_position)
		var d := _body.global_position.distance_to(burning.global_position)
		run = d > 120.0 and _actor.stamina > 45.0 and _can_sprint()
		return

	_wander_tubig(delta)


## Pick the open point a step away that puts the most distance between us and
## the Sili; a tunnel mouth on the far side of us is worth even more.
func _flee(sili: Node2D) -> void:
	if _decide_timer <= 0.0 or _goal == Vector2.INF or _reached(_goal, 12.0):
		_decide_timer = 0.4
		var here := _body.global_position
		var away := (here - sili.global_position).normalized()
		var best := here + away * flee_step
		var best_score := -INF
		for i in 16:
			var dir := Vector2.from_angle(TAU * i / 16.0)
			var p := here + dir * flee_step
			if not _nav_walkable(p):
				continue
			var score := p.distance_to(sili.global_position) + dir.dot(away) * 40.0
			if score > best_score:
				best_score = score
				best = p
		if _actor.tunnel_uses_left > 0:
			for tunnel in _body.get_tree().get_nodes_in_group("tunnels"):
				var mouth: Vector2 = tunnel.global_position
				var d := here.distance_to(mouth)
				if d < 220.0 and mouth.distance_to(sili.global_position) > d + 40.0:
					best = mouth
					break
		_goal = best
	_go_to(_goal)


func _wander_tubig(delta: float) -> void:
	if _hiding_timer > 0.0:
		_hiding_timer -= delta
		return  # stand still: that's what makes a hiding spot conceal you

	if _idle_timer > 0.0:
		_idle_timer -= delta
		return

	if _goal == Vector2.INF or _reached(_goal, 10.0):
		if _goal != Vector2.INF:
			# Arrived. Linger, and if this was a hiding spot, settle in.
			for spot in _body.get_tree().get_nodes_in_group("hiding_spot"):
				if spot.contains_point(_body.global_position):
					_hiding_timer = randf_range(3.0, 7.0)
					break
			if _hiding_timer <= 0.0:
				_idle_timer = randf_range(0.3, 1.5)
		_goal = _pick_wander_goal()
		return
	_go_to(_goal)


func _pick_wander_goal() -> Vector2:
	var spots := _body.get_tree().get_nodes_in_group("hiding_spot")
	if not spots.is_empty() and randf() < 0.3:
		var spot: Node2D = spots[randi() % spots.size()]
		return spot.global_position
	return _nav_point_near(_body.global_position, 450.0)


# --- Shared ---------------------------------------------------------------

func _nearest_burning_tubig(exclude: Node = null) -> Node2D:
	var best: Node2D = null
	var best_dist := INF
	for t in _body.get_tree().get_nodes_in_group("tubig"):
		if t == exclude or not is_instance_valid(t):
			continue
		var heat: HeatStatus = t.get_node_or_null("HeatStatus")
		if heat == null or not heat.is_burning():
			continue
		var d := _body.global_position.distance_to(t.global_position)
		if d < best_dist:
			best_dist = d
			best = t
	return best


func _can_sprint() -> bool:
	return not _actor.is_exhausted and _actor.stamina > 15.0


func _reached(point: Vector2, tolerance: float) -> bool:
	return _body.global_position.distance_to(point) <= tolerance


func _go_to(goal: Vector2) -> void:
	var here := _body.global_position
	var nav := BotNav.find(_body.get_tree())
	if nav == null or not nav.is_ready():
		move_dir = (goal - here).normalized() if here.distance_to(goal) > WAYPOINT_REACHED else Vector2.ZERO
		return

	var need_repath := _path.is_empty() or _path_goal.distance_to(goal) > 24.0
	if need_repath and _repath_timer <= 0.0:
		_path = nav.path(here, goal)
		_path_goal = goal
		_repath_timer = repath_interval

	while not _path.is_empty() and here.distance_to(_path[0]) < WAYPOINT_REACHED:
		_path.remove_at(0)

	if _path.is_empty():
		move_dir = (goal - here).normalized() if here.distance_to(goal) > WAYPOINT_REACHED else Vector2.ZERO
	else:
		move_dir = (_path[0] - here).normalized()


## A body that wants to move but hasn't for a while is caught on a corner the
## grid thought was open. Sidestep briefly and force a fresh path.
func _apply_unstick(delta: float) -> void:
	if _unstick_timer > 0.0:
		_unstick_timer -= delta
		move_dir = _unstick_dir
		return
	if move_dir == Vector2.ZERO:
		_stuck_timer = 0.0
		_stuck_from = _body.global_position
		return
	_stuck_timer += delta
	if _stuck_timer < STUCK_CHECK:
		return
	if _body.global_position.distance_to(_stuck_from) < STUCK_MIN_MOVE:
		_unstick_dir = move_dir.rotated(PI * 0.5 * (1 if randf() < 0.5 else -1))
		_unstick_timer = 0.25
		_path = PackedVector2Array()
		_repath_timer = 0.0
	_stuck_timer = 0.0
	_stuck_from = _body.global_position


func _nav_walkable(p: Vector2) -> bool:
	var nav := BotNav.find(_body.get_tree())
	return nav == null or nav.is_walkable(p)


func _nav_point_near(center: Vector2, radius: float) -> Vector2:
	var nav := BotNav.find(_body.get_tree())
	if nav == null or not nav.is_ready():
		return center + Vector2.from_angle(randf() * TAU) * radius * 0.5
	return nav.random_point_near(center, radius)


func _nav_random_point() -> Vector2:
	var nav := BotNav.find(_body.get_tree())
	if nav == null or not nav.is_ready():
		return _nav_point_near(_body.global_position, 400.0)
	return nav.random_walkable_point()
