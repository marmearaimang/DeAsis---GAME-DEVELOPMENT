extends Node

## Plays an offline match against bots end to end, headless:
##   godot --headless --fixed-fps 60 --path . res://tools/test_bots.tscn
##
## Checks the session is set up (one player, four bots, exactly one Sili), that
## the arena gives every bot a brain and builds the nav grid, that the bots
## actually move once the countdown ends, and that the match reaches a verdict.
## When the Sili is a bot it must land at least one tag.

var _failures := 0
var _frame := 0
var _phase := -1
var _t := 0.0
var _start_positions := {}
var _tags := 0
var _rescues := 0
var _ended := false
var _begin_msec := 0


func _begin() -> void:
	print("Bot match tests")
	NetworkManager.start_offline_match("Tester")
	MatchManager.event_logged.connect(func(_msg: String, kind: String):
		print("    feed [%.0fs]: %s" % [MatchManager.MATCH_DURATION - MatchManager.time_remaining, _msg])
		if kind == "tag":
			_tags += 1
		elif kind == "rescue":
			_rescues += 1)
	MatchManager.match_ended.connect(func(sili_won: bool):
		_ended = true
		print("  (ended at %.0fs, %s won)" % [MatchManager.MATCH_DURATION - MatchManager.time_remaining,
			"Sili" if sili_won else "Tubig"]))

	_c("offline mode is on", NetworkManager.offline_mode, true)
	_c("five in the match", NetworkManager.players.size(), NetworkManager.MATCH_SIZE)
	_c("four of them bots", NetworkManager.bots.size(), NetworkManager.MATCH_SIZE - 1)
	var silis := 0
	for id in NetworkManager.roles:
		if NetworkManager.roles[id] == "sili":
			silis += 1
	_c("exactly one Sili", silis, 1)
	_c("the local player is not a bot", NetworkManager.is_bot(1), false)
	print("  (Sili this run: %s)" % NetworkManager.players[_sili_id()])


func _ready() -> void:
	# Detached from current_scene, so the scene change into the arena does not
	# free the test along with this placeholder scene.
	get_tree().current_scene = null


func _process(delta: float) -> void:
	_frame += 1
	_t += delta
	match _phase:
		-1:
			_begin()
			_begin_msec = Time.get_ticks_msec()
			_t = 0.0
			_phase = 0
		0:
			if MatchManager.is_running:
				var bodies := _bodies()
				_c("every seat has a body", bodies.size(), NetworkManager.MATCH_SIZE)
				var brains := 0
				for b in bodies:
					if b.get_node_or_null("BotBrain") != null:
						brains += 1
				_c("every bot body has a brain", brains, NetworkManager.MATCH_SIZE - 1)
				_c("the human body has none",
					_body_for(1) != null and _body_for(1).get_node_or_null("BotBrain") == null, true)
				var nav := BotNav.find(get_tree())
				_c("nav grid is built", nav != null and nav.is_ready(), true)
				for b in bodies:
					_start_positions[b] = b.global_position
				_t = 0.0
				_phase = 1
			elif Time.get_ticks_msec() - _begin_msec > 120000:
				# Wall clock, not _t: under --fixed-fps game time races ahead
				# while the arena is still loading on a worker thread.
				_c("match started", false, true)
				_finish()
				return
		1:
			if _t > 5.0:
				var moved := 0
				for b in _start_positions:
					if is_instance_valid(b) and NetworkManager.is_bot(b.get_multiplayer_authority()) \
							and b.global_position.distance_to(_start_positions[b]) > 30.0:
						moved += 1
				_c("bots are moving (%d/4)" % moved, moved >= 3, true)
				_t = 0.0
				_phase = 2
		2:
			if _ended or _t > MatchManager.MATCH_DURATION + 10.0:
				_c("the match reached a verdict", _ended, true)
				print("  (tags: %d, rescues: %d)" % [_tags, _rescues])
				if NetworkManager.is_bot(_sili_id()):
					_c("a bot Sili lands a tag", _tags > 0, true)
				_finish()
				return



func _sili_id() -> int:
	for id in NetworkManager.roles:
		if NetworkManager.roles[id] == "sili":
			return id
	return 0


func _bodies() -> Array:
	return get_tree().get_nodes_in_group("sili") + get_tree().get_nodes_in_group("tubig")


func _body_for(peer_id: int) -> Node2D:
	for b in _bodies():
		if b.get_multiplayer_authority() == peer_id:
			return b
	return null


func _c(label: String, got, want) -> void:
	if got == want:
		print("  PASS  %s" % label)
	else:
		_failures += 1
		print("  FAIL  %s - got %s, want %s" % [label, got, want])


func _finish() -> void:
	print("ALL TESTS PASSED" if _failures == 0 else "%d FAILED" % _failures)
	NetworkManager.leave_game()
	get_tree().quit(1 if _failures else 0)
