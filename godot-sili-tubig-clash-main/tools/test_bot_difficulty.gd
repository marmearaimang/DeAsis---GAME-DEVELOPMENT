extends Node

## Checks the difficulty knob added to offline bot matches, headless:
##   godot --headless --fixed-fps 60 --path . res://tools/test_bot_difficulty.tscn
##
## Three things: _apply_difficulty() actually spreads easy/medium/hard apart
## (not just "different strings, same numbers"), GameSettings.bot_difficulty
## round-trips through save/load, and start_offline_match() carries a chosen
## difficulty all the way to the BotBrain instances an arena spawns - not just
## into a variable nobody reads.

var _failures := 0
var _frame := 0
var _phase := -1
var _t := 0.0
var _begin_msec := 0


func _begin() -> void:
	print("Bot difficulty tests")
	_test_scaling()
	_test_settings_roundtrip()

	# Now the end-to-end part: an offline match started with "hard" should
	# hand every bot body a BotBrain whose difficulty is "hard".
	NetworkManager.start_offline_match("Tester", "hard")
	_c("offline mode is on", NetworkManager.offline_mode, true)
	_c("bot_difficulty recorded as hard", NetworkManager.bot_difficulty, "hard")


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
				var brains_checked := 0
				for b in _bodies():
					if NetworkManager.is_bot(b.get_multiplayer_authority()):
						var brain: BotBrain = b.get_node_or_null("BotBrain")
						_c("bot body has a brain", brain != null, true)
						if brain != null:
							_c("brain picked up \"hard\"", brain.difficulty, "hard")
							_c("hard brain sees further than medium's 300",
								brain.sili_sight > 300.0, true)
							brains_checked += 1
				_c("checked all four bots", brains_checked, NetworkManager.MATCH_SIZE - 1)
				_finish()
				return
			elif Time.get_ticks_msec() - _begin_msec > 120000:
				_c("match started", false, true)
				_finish()
				return


func _test_scaling() -> void:
	var easy := BotBrain.new()
	easy.difficulty = "easy"
	easy._apply_difficulty()

	var medium := BotBrain.new()
	medium.difficulty = "medium"
	medium._apply_difficulty()

	var hard := BotBrain.new()
	hard.difficulty = "hard"
	hard._apply_difficulty()

	var nonsense := BotBrain.new()
	nonsense.difficulty = "extreme"
	nonsense._apply_difficulty()

	_c("medium matches the untouched defaults", medium.sili_sight, 300.0)
	_c("easy sees less far than medium", easy.sili_sight < medium.sili_sight, true)
	_c("hard sees further than medium", hard.sili_sight > medium.sili_sight, true)
	_c("easy reacts slower than medium", easy.tag_reaction_min > medium.tag_reaction_min, true)
	_c("hard reacts faster than medium", hard.tag_reaction_min < medium.tag_reaction_min, true)
	_c("easy tubig notices the Sili later", easy.tubig_sight < medium.tubig_sight, true)
	_c("hard tubig notices the Sili sooner", hard.tubig_sight > medium.tubig_sight, true)
	_c("an unrecognized difficulty falls back to medium", nonsense.sili_sight, 300.0)

	easy.free()
	medium.free()
	hard.free()
	nonsense.free()


func _test_settings_roundtrip() -> void:
	var original := GameSettings.bot_difficulty
	GameSettings.set_bot_difficulty("easy")
	_c("setter updates the in-memory value", GameSettings.bot_difficulty, "easy")
	GameSettings.load_settings()
	_c("reloading from disk keeps the saved difficulty", GameSettings.bot_difficulty, "easy")
	GameSettings.set_bot_difficulty("nonsense")
	_c("an invalid difficulty is rejected", GameSettings.bot_difficulty, "easy")
	GameSettings.set_bot_difficulty(original if original in ["easy", "medium", "hard"] else "medium")


func _bodies() -> Array:
	return get_tree().get_nodes_in_group("sili") + get_tree().get_nodes_in_group("tubig")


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
