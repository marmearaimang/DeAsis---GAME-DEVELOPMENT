extends Node

## Autoload "PlayerProfile". Week 13 (PT5) player-data component.
##
## Two jobs:
##   1. One place that decides what a valid player name is. The name is shown to
##      every player in the lobby, the feed and the leaderboard, and it is the
##      leaderboard's record key, so it is checked here on the way in (title
##      screen) and again on the host when a client registers (network_manager).
##   2. A local "solo record" for matches against bots. Practice/offline matches
##      never reach the Leaderboard (it only banks completed series), so before
##      this a solo player had no saved progress at all.
##
## Identity model: LOCAL PROFILE, no account. Nothing leaves the device. The
## file holds a display name and match counters only - no email, no password,
## no device id, no location - so there is nothing worth protecting with an
## online login, and no server credentials exist to leak.

signal changed

const NAME_MIN := 1
const NAME_MAX := 16
## Letters (any language, so "Niño" works), digits, space, underscore, hyphen, dot.
const NAME_PATTERN := "^[\\p{L}\\p{N} _.\\-]+$"
## Bots are labelled "Juan (Bot)". A human must not be able to pose as one.
const BOT_SUFFIX := "(bot)"

const SAVE_VERSION := 1

## A var so a test can point it at a scratch file instead of the real profile.
var save_path := "user://profile.json"

var stats: Dictionary = {}

var _name_regex := RegEx.new()


func _init() -> void:
	_name_regex.compile(NAME_PATTERN)
	stats = _empty_stats()


func _ready() -> void:
	load_profile()
	var match_manager := get_node_or_null("/root/MatchManager")
	if match_manager:
		match_manager.match_ended.connect(_on_match_ended)


# --- Name validation --------------------------------------------------------

## Returns {"ok": bool, "name": String (cleaned), "error": String}.
## Never throws; the error text is written to be shown to the player as-is.
func validate_name(raw: String) -> Dictionary:
	var cleaned := _collapse_spaces(_strip_control_chars(raw)).strip_edges()
	if cleaned.length() < NAME_MIN:
		return {"ok": false, "name": "", "error": "Please type a name."}
	if cleaned.length() > NAME_MAX:
		return {"ok": false, "name": cleaned.left(NAME_MAX),
			"error": "Names can be at most %d characters." % NAME_MAX}
	if _name_regex.search(cleaned) == null:
		return {"ok": false, "name": cleaned,
			"error": "Use only letters, numbers, spaces, _ - or ."}
	if _looks_like_bot(cleaned):
		return {"ok": false, "name": cleaned, "error": "That name is reserved for bots."}
	return {"ok": true, "name": cleaned, "error": ""}


## For places that must end up with SOME usable name and cannot show a dialog
## (the host receiving a client's name). Invalid characters are dropped, the
## result is cut to length, and an unusable result falls back to `fallback`.
func sanitize_name(raw: String, fallback: String = "Player") -> String:
	var kept := ""
	for ch in _collapse_spaces(_strip_control_chars(raw)).strip_edges():
		if _name_regex.search(ch) != null:
			kept += ch
	kept = kept.strip_edges().left(NAME_MAX).strip_edges()
	# Week 15 (D-03): "Juan (Bot)" used to come out as "Juan Bot", which still
	# looked like the real bot. Drop any trailing "(bot)" or "bot" word.
	while _looks_like_bot(kept) and kept.length() > 0:
		if kept.to_lower().ends_with(BOT_SUFFIX):
			kept = kept.left(kept.length() - BOT_SUFFIX.length()).strip_edges()
		else:
			kept = kept.left(kept.length() - 3).strip_edges()
	return kept if kept.length() >= NAME_MIN else fallback


## True for "Juan (Bot)", "Juan Bot", "juan bot" and a lone "Bot": anything
## a player could mistake for one of the computer players.
func _looks_like_bot(candidate: String) -> bool:
	var lower := candidate.to_lower().strip_edges()
	return lower.ends_with(BOT_SUFFIX) or lower == "bot" or lower.ends_with(" bot")


func _strip_control_chars(s: String) -> String:
	var out := ""
	for i in s.length():
		var code := s.unicode_at(i)
		if code >= 32 and code != 127:
			out += s[i]
	return out


func _collapse_spaces(s: String) -> String:
	var out := s
	while out.contains("  "):
		out = out.replace("  ", " ")
	return out


# --- Solo record ------------------------------------------------------------

func _empty_stats() -> Dictionary:
	return {
		"solo_matches": 0,
		"sili_matches": 0,
		"sili_wins": 0,
		"tubig_matches": 0,
		"tubig_survived": 0,
		"best_tubig_seconds": 0,
		"last_played_unix": 0,
	}


## Only offline (vs bots) matches are recorded here; online series already go
## to the Leaderboard and must not be counted twice.
func _on_match_ended(sili_won: bool) -> void:
	var nm := get_node_or_null("/root/NetworkManager")
	if nm == null or not nm.offline_mode:
		return
	var my_role: String = nm.roles.get(1, "")
	if my_role == "sili":
		record_solo_match("sili", sili_won, 0)
		return
	if my_role != "tubig":
		return
	var survived := true
	var seconds := 0
	for body in get_tree().get_nodes_in_group("tubig"):
		if body.name != "player_1":
			continue
		var heat = body.get_node_or_null("HeatStatus")
		if heat:
			survived = not (heat.is_dead() or (sili_won and heat.is_incapacitated()))
			var mm := get_node_or_null("/root/MatchManager")
			if mm:
				seconds = int(round(heat.survived_fraction() * mm.MATCH_DURATION))
	record_solo_match("tubig", survived, seconds)


## role: "sili" or "tubig". won: Sili wiped everyone / Tubig was still standing.
## seconds_free: how long a Tubig lasted before the final catch (full match if
## never caught). Anything else is rejected rather than guessed at.
func record_solo_match(role: String, won: bool, seconds_free: int) -> bool:
	if role != "sili" and role != "tubig":
		push_warning("PlayerProfile: unknown role '%s', match not recorded." % role)
		return false
	stats["solo_matches"] += 1
	if role == "sili":
		stats["sili_matches"] += 1
		if won:
			stats["sili_wins"] += 1
	else:
		stats["tubig_matches"] += 1
		if won:
			stats["tubig_survived"] += 1
		stats["best_tubig_seconds"] = maxi(int(stats["best_tubig_seconds"]), maxi(0, seconds_free))
	stats["last_played_unix"] = int(Time.get_unix_time_from_system())
	save_profile()
	changed.emit()
	return true


## Wipes the solo record and deletes the file (Settings -> Reset solo record).
func reset() -> void:
	stats = _empty_stats()
	if FileAccess.file_exists(save_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))
	changed.emit()


# --- Persistence ------------------------------------------------------------

func save_profile() -> bool:
	# Write to a temp file first, then swap it in, so a crash or a phone killing
	# the app mid-write cannot leave a half-written profile behind.
	var tmp_path := save_path + ".tmp"
	var file := FileAccess.open(tmp_path, FileAccess.WRITE)
	if file == null:
		push_warning("PlayerProfile: could not write '%s' (error %d)." % [
			tmp_path, FileAccess.get_open_error()])
		return false
	file.store_string(JSON.stringify({"version": SAVE_VERSION, "stats": stats}, "\t"))
	file.close()
	var err := DirAccess.rename_absolute(
		ProjectSettings.globalize_path(tmp_path), ProjectSettings.globalize_path(save_path))
	if err != OK:
		push_warning("PlayerProfile: could not replace '%s' (error %d)." % [save_path, err])
		return false
	return true


## A missing, unreadable or hand-edited file must never stop the game from
## starting. Bad files are kept as <name>.corrupt for inspection and the
## profile starts empty.
func load_profile() -> void:
	stats = _empty_stats()
	if not FileAccess.file_exists(save_path):
		return
	var file := FileAccess.open(save_path, FileAccess.READ)
	if file == null:
		push_warning("PlayerProfile: could not read '%s'." % save_path)
		return
	var raw := file.get_as_text()
	file.close()

	var parsed = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_DICTIONARY or typeof(parsed.get("stats")) != TYPE_DICTIONARY:
		push_warning("PlayerProfile: '%s' is not a valid profile; starting fresh." % save_path)
		DirAccess.rename_absolute(ProjectSettings.globalize_path(save_path),
			ProjectSettings.globalize_path(save_path + ".corrupt"))
		return

	# Field by field, never trusted wholesale: unknown keys are ignored, and
	# every counter is forced to a non-negative int.
	var saved: Dictionary = parsed["stats"]
	for key in stats.keys():
		var value = saved.get(key, 0)
		if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT:
			stats[key] = maxi(0, int(value))
