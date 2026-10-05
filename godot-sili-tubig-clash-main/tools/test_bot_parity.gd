extends Node

## Bots play by the same numbers as people. A bot body is the same scene and
## script as a human's - only where its input comes from differs - so this pins
## that down in a live arena rather than trusting it:
##
##   - same stamina pool, drain, regen and exhaustion as the human Tubig
##   - same walk/run speeds, same hearts, same tunnel charges
##   - holding Run drains a bot exactly as fast as a human holding Shift, and
##     both hit exhaustion on the same frame
##   - a bot loses a heart per tag and goes out on the third, like a human
##   - a bot Sili's tag lands through the real E-press path and costs a heart
##
## Run it as a SCENE (autoloads):
##     godot --headless --fixed-fps 60 --path . res://tools/test_bot_parity.tscn

const HUMAN := 1
const SILI_BOT := 2
const RUNNER_BOT := 3
const IDLE_BOT := 4
const HEARTS_BOT := 5


## Stand-in brains so the test decides exactly what each bot presses.
class HoldRun extends BotBrain:
	func think(_delta: float) -> void:
		move_dir = Vector2.RIGHT
		run = true
		hold_e = false


class Idle extends BotBrain:
	func think(_delta: float) -> void:
		move_dir = Vector2.ZERO
		run = false
		hold_e = false


var _f := 0
var _phase := 0
var _t := 0.0
var _arena: Node = null


func _c(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("  PASS  %s" % label)
	else:
		_f += 1
		print("  FAIL  %s  (got %s, expected %s)" % [label, actual, expected])


func _ready() -> void:
	print("Bot parity tests")
	NetworkManager.players = {
		HUMAN: "Human", SILI_BOT: "S (Bot)", RUNNER_BOT: "R (Bot)",
		IDLE_BOT: "I (Bot)", HEARTS_BOT: "H (Bot)",
	}
	NetworkManager.roles = {
		HUMAN: "tubig", SILI_BOT: "sili", RUNNER_BOT: "tubig",
		IDLE_BOT: "tubig", HEARTS_BOT: "tubig",
	}
	NetworkManager.bots = {SILI_BOT: true, RUNNER_BOT: true, IDLE_BOT: true, HEARTS_BOT: true}
	NetworkManager.offline_mode = true
	NetworkManager.current_map_id = MapRegistry.DEFAULT_MAP
	_arena = load("res://game/arena/arena.tscn").instantiate()
	get_tree().root.add_child.call_deferred(_arena)


func _physics_process(delta: float) -> void:
	_t += delta
	match _phase:
		0:
			if not MatchManager.is_running:
				if _t > 60.0:
					_c("match started", false, true)
					_finish()
				return
			_swap_brains()
			_check_static()
			# Everyone starts the sprint test full.
			for id in [HUMAN, RUNNER_BOT]:
				var b = _body(id)
				b.stamina = b.MAX_STAMINA
				b.is_exhausted = false
			Input.action_press("right")
			Input.action_press("run")
			_t = 0.0
			_phase = 1
		1:
			if _t >= 1.0:
				var human = _body(HUMAN)
				var bot = _body(RUNNER_BOT)
				print("    after 1s sprinting: human %.2f, bot %.2f" % [human.stamina, bot.stamina])
				_c("a second of sprint drains a bot the same as a human",
					absf(human.stamina - bot.stamina) < 0.01, true)
				_c("and it actually drained",
					bot.stamina < bot.MAX_STAMINA - 20.0, true)
				_phase = 2
		2:
			var human = _body(HUMAN)
			var bot = _body(RUNNER_BOT)
			if human.is_exhausted or bot.is_exhausted:
				_c("both hit exhaustion on the same frame",
					[human.is_exhausted, bot.is_exhausted], [true, true])
				Input.action_release("right")
				Input.action_release("run")
				_body(RUNNER_BOT)._bot = _stub(_body(RUNNER_BOT), Idle)
				_t = 0.0
				_phase = 3
			elif _t > 10.0:
				_c("sprinting ends in exhaustion", false, true)
				_phase = 3
		3:
			if _t >= 3.0:
				var human = _body(HUMAN)
				var bot = _body(RUNNER_BOT)
				print("    after 3s rest: human %.2f, bot %.2f" % [human.stamina, bot.stamina])
				_c("resting refills a bot the same as a human",
					absf(human.stamina - bot.stamina) < 0.01, true)
				_c("and both recovered from exhaustion",
					[human.is_exhausted, bot.is_exhausted], [false, false])
				_check_hearts()
				_check_bot_tag()
				_finish()


func _swap_brains() -> void:
	for id in [SILI_BOT, RUNNER_BOT, IDLE_BOT, HEARTS_BOT]:
		var body = _body(id)
		body._bot = _stub(body, HoldRun if id == RUNNER_BOT else Idle)


func _stub(body: Node, kind) -> BotBrain:
	var old: Node = body.get_node_or_null("BotBrain")
	if old:
		old.name = "OldBrain"
		old.queue_free()
	var brain: BotBrain = kind.new()
	brain.name = "BotBrain"
	body.add_child(brain)
	return brain


func _check_static() -> void:
	var human = _body(HUMAN)
	_c("every bot body really is a bot", [
		_body(SILI_BOT)._bot != null, _body(RUNNER_BOT)._bot != null,
		_body(IDLE_BOT)._bot != null, _body(HEARTS_BOT)._bot != null,
		human._bot == null], [true, true, true, true, true])

	for id in [RUNNER_BOT, IDLE_BOT, HEARTS_BOT]:
		var bot = _body(id)
		var who := "bot %d" % id
		_c("%s: same stamina pool" % who, bot.MAX_STAMINA, human.MAX_STAMINA)
		_c("%s: same drain rate" % who, bot.STAMINA_DRAIN_RATE, human.STAMINA_DRAIN_RATE)
		_c("%s: same regen rate" % who, bot.STAMINA_REGEN_RATE, human.STAMINA_REGEN_RATE)
		_c("%s: same exhaustion time" % who, bot.EXHAUSTION_DURATION, human.EXHAUSTION_DURATION)
		_c("%s: same walk/run speed" % who,
			[bot.WALK_SPEED, bot.RUN_SPEED], [human.WALK_SPEED, human.RUN_SPEED])
		_c("%s: same hearts" % who,
			[bot.heat_status.MAX_LIVES, bot.heat_status.lives_left],
			[human.heat_status.MAX_LIVES, human.heat_status.lives_left])
		_c("%s: same tunnel charges" % who, bot.tunnel_uses_left, human.tunnel_uses_left)
		_c("%s: same rescue channel time" % who, bot.RESCUE_CHANNEL_TIME, human.RESCUE_CHANNEL_TIME)

	# No human Sili in this match, so compare the bot Sili with a fresh one.
	var sili = _body(SILI_BOT)
	var reference: Node = (load("res://game/arena/actors/sili/sili.tscn") as PackedScene).instantiate()
	_c("bot Sili: same stamina numbers as any Sili",
		[sili.MAX_STAMINA, sili.STAMINA_DRAIN_RATE, sili.STAMINA_REGEN_RATE, sili.EXHAUSTION_DURATION],
		[reference.MAX_STAMINA, reference.STAMINA_DRAIN_RATE, reference.STAMINA_REGEN_RATE,
			reference.EXHAUSTION_DURATION])
	_c("bot Sili: same speeds as any Sili",
		[sili.WALK_SPEED, sili.RUN_SPEED], [reference.WALK_SPEED, reference.RUN_SPEED])
	reference.free()


## Three tags, rescued in between, for the human and a bot side by side.
func _check_hearts() -> void:
	var trail := {}
	for id in [HUMAN, HEARTS_BOT]:
		var heat: HeatStatus = _body(id).heat_status
		var lives: Array = []
		for i in 3:
			heat.ignite()
			lives.append(heat.lives_left)
			if not heat.is_dead():
				heat.cool_fully()
				heat.is_immune = false
				heat._immunity_remaining = 0.0
		trail[id] = [lives, heat.is_dead()]
	print("    hearts after each tag: human %s, bot %s" % [trail[HUMAN], trail[HEARTS_BOT]])
	_c("a bot loses hearts exactly like a human", trail[HEARTS_BOT], trail[HUMAN])
	_c("three tags takes a Tubig out", trail[HUMAN], [[2, 1, 0], true])


## The bot Sili's own E-press path, not a direct ignite().
func _check_bot_tag() -> void:
	var sili = _body(SILI_BOT)
	var victim = _body(IDLE_BOT)
	var before: int = victim.heat_status.lives_left
	victim.global_position = sili.global_position + Vector2(6, 0)
	sili._try_tag(victim)
	_c("a bot Sili's tag costs a heart", victim.heat_status.lives_left, before - 1)
	_c("and sets them burning", victim.heat_status.is_burning(), true)

	# Out of reach it must be refused, same range check a human's tag gets.
	var far = _body(RUNNER_BOT)
	var far_before: int = far.heat_status.lives_left
	far.global_position = sili.global_position + Vector2(200, 0)
	sili._tag_cooldowns.clear()
	sili._try_tag(far)
	_c("a bot Sili can't tag from across the map", far.heat_status.lives_left, far_before)


func _body(peer_id: int) -> Node:
	for group in ["sili", "tubig"]:
		for b in get_tree().get_nodes_in_group(group):
			if b.get_multiplayer_authority() == peer_id:
				return b
	return null


func _finish() -> void:
	Input.action_release("right")
	Input.action_release("run")
	print("")
	print("ALL TESTS PASSED" if _f == 0 else "%d TEST(S) FAILED" % _f)
	get_tree().quit(1 if _f > 0 else 0)
