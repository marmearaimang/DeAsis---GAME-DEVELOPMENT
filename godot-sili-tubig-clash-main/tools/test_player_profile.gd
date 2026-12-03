extends SceneTree

## Week 13 security / player-data tests for PlayerProfile.
##   godot --headless --path . --script res://tools/test_player_profile.gd
##
## Uses a scratch file, never the real user://profile.json.

var _f := 0
func _c(l, a, e) -> void:
	if a == e: print("  PASS  %s" % l)
	else:
		_f += 1
		print("  FAIL  %s  (got %s, expected %s)" % [l, a, e])


func _initialize() -> void:
	print("PlayerProfile tests")
	var p = load("res://autoloads/player_profile.gd").new()
	p.save_path = "user://test_profile.json"
	p.reset()

	# --- Valid input
	_c("plain name accepted", p.validate_name("Romar")["ok"], true)
	_c("spaces trimmed", p.validate_name("  Romar  ")["name"], "Romar")
	_c("inner spaces collapsed", p.validate_name("Juan   Dela Cruz")["name"], "Juan Dela Cruz")
	_c("accented letters accepted", p.validate_name("Niño")["ok"], true)
	_c("16 characters accepted", p.validate_name("ABCDEFGHIJKLMNOP")["ok"], true)

	# --- Invalid input
	_c("empty rejected", p.validate_name("   ")["ok"], false)
	_c("17 characters rejected", p.validate_name("ABCDEFGHIJKLMNOPQ")["ok"], false)
	_c("markup characters rejected", p.validate_name("[color=red]x")["ok"], false)
	_c("control characters removed", p.validate_name("Ro\nmar")["name"], "Romar")
	_c("bot impersonation rejected", p.validate_name("Juan (Bot)")["ok"], false)

	# --- Host-side sanitising (what a modified client would send)
	_c("sanitize strips markup", p.sanitize_name("[b]Ana[/b]"), "bAnab")
	_c("sanitize cuts to 16", p.sanitize_name("A".repeat(40)).length(), 16)
	_c("sanitize removes bot suffix", p.sanitize_name("Pedro (Bot)"), "Pedro")
	_c("look-alike 'Juan Bot' rejected (D-03)", p.validate_name("Juan Bot")["ok"], false)
	_c("lone 'Bot' rejected (D-03)", p.validate_name("bot")["ok"], false)
	_c("'Robotnik' still allowed", p.validate_name("Robotnik")["ok"], true)
	_c("sanitize 'Bot' alone falls back", p.sanitize_name("Bot", "Player3"), "Player3")
	_c("sanitize falls back when nothing usable", p.sanitize_name("<<>>", "Player7"), "Player7")

	# --- Recording
	_c("rejects unknown role", p.record_solo_match("referee", true, 0), false)
	p.record_solo_match("sili", true, 0)
	p.record_solo_match("tubig", false, 42)
	p.record_solo_match("tubig", true, 180)
	_c("three matches counted", p.stats["solo_matches"], 3)
	_c("one Sili win", p.stats["sili_wins"], 1)
	_c("one escape", p.stats["tubig_survived"], 1)
	_c("best Tubig time kept", p.stats["best_tubig_seconds"], 180)

	# --- Persistence round trip
	var q = load("res://autoloads/player_profile.gd").new()
	q.save_path = p.save_path
	q.load_profile()
	_c("saved stats reload", q.stats["solo_matches"], 3)

	# --- Corrupt / tampered file
	var f := FileAccess.open(p.save_path, FileAccess.WRITE)
	f.store_string("{ this is not json")
	f.close()
	q.load_profile()
	_c("corrupt file -> empty profile, no crash", q.stats["solo_matches"], 0)
	_c("corrupt file kept for inspection", FileAccess.file_exists(p.save_path + ".corrupt"), true)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(p.save_path + ".corrupt"))

	f = FileAccess.open(p.save_path, FileAccess.WRITE)
	f.store_string('{"version":1,"stats":{"solo_matches":-50,"sili_wins":"lots","admin":true}}')
	f.close()
	q.load_profile()
	_c("negative counter clamped", q.stats["solo_matches"], 0)
	_c("non-number ignored", q.stats["sili_wins"], 0)
	_c("unknown key ignored", q.stats.has("admin"), false)

	# --- Reset
	p.reset()
	_c("reset clears stats", p.stats["solo_matches"], 0)
	_c("reset deletes file", FileAccess.file_exists(p.save_path), false)

	p.free()
	q.free()
	print("%s - %d failure(s)" % ["OK" if _f == 0 else "FAILED", _f])
	quit(1 if _f > 0 else 0)
