extends Node
## PantherAC bridge for Godot 4. Register as an autoload named "PantherAC"
## (Project Settings > Globals > Autoload).
##
## panther-launcher.exe starts protection, then starts the game with a few
## environment variables. This node reads them and mirrors the verdict the
## launcher keeps writing to a small status file.
##
## Everything in this script runs on the player's machine and can be patched
## out together with the rest of the game. Use it to tell the player what to
## fix and to gate menus. Anything that matters (leaderboards, matchmaking,
## progression stored online) must be decided by a server that asks PantherAC
## about `session_id`.
##
## Tested with Godot 4.7.2.

## Emitted whenever the status reported by the launcher changes.
signal status_changed(status: Dictionary)
## Emitted once, when the verdict becomes "kick" or "ban".
signal violation(action: String, messages: Array)
## Emitted once, when the launcher stops refreshing the status file.
signal protection_lost()

enum Mode {
	UNPROTECTED, ## started directly, not through the launcher
	OFFLINE,     ## launcher could not reach the PantherAC server
	PROTECTED,   ## launcher is running and reporting
	EDITOR,      ## running from the Godot editor
}

## Error codes the game shows itself. Every code is explained on the help
## site (help_url in panther-launcher.json, see get_help_url()).
const CODE_FORBIDDEN_ARGS := "DAEDALUS-302"
const CODE_NO_LAUNCHER := "DAEDALUS-307"
const CODE_PROTECTION_LOST := "HERMES-407"
const CODE_HIDDEN := "ARGUS-500"

const POLL_SECONDS := 2.0
## The launcher rewrites the file at least every 5 seconds.
const STALE_AFTER_SECONDS := 30.0
const LAUNCHER_NAME := "panther-launcher.exe"
## Engine switches that replace game scripts, enable debugging or change time.
const FORBIDDEN_ARGS: Array[String] = [
	"--main-pack", "--script", "-s", "--path", "--upwards", "--editor", "-e",
	"--debug", "-d", "--remote-debug", "--time-scale", "--fixed-fps",
	"--debug-collisions", "--debug-navigation", "--debug-paths", "--debug-avoidance",
]

var mode: Mode = Mode.UNPROTECTED
var session_id := ""
var server_url := ""
## Last status read from the launcher: session_id, appeal_code, help_url,
## state, verdict, action, trust, messages, updated.
var status: Dictionary = {}

var _status_path := ""
## Engine.time_scale before any game code ran: anything but 1.0 means --time-scale.
var _start_time_scale := Engine.time_scale
var _timer: Timer
var _violation_sent := false
var _lost_sent := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if OS.has_feature("editor"):
		mode = Mode.EDITOR
		return
	session_id = OS.get_environment("PANTHER_SESSION_ID")
	server_url = OS.get_environment("PANTHER_SERVER_URL")
	_status_path = OS.get_environment("PANTHER_STATUS_FILE")
	match OS.get_environment("PANTHER_STATE"):
		"protected":
			if session_id != "" and _status_path != "":
				mode = Mode.PROTECTED
		"offline":
			mode = Mode.OFFLINE
	if mode == Mode.PROTECTED:
		_timer = Timer.new()
		_timer.wait_time = POLL_SECONDS
		_timer.timeout.connect(_poll)
		add_child(_timer)
		_timer.start()
		_poll()


## True when the game was started by the launcher (protected or offline).
func started_by_launcher() -> bool:
	return mode == Mode.PROTECTED or mode == Mode.OFFLINE


## True while the launcher is alive and reporting.
func is_protected() -> bool:
	return mode == Mode.PROTECTED and not _is_stale()


## True when online features may be offered to the player.
## The editor counts as allowed so that development is not blocked.
func is_allowed() -> bool:
	if mode == Mode.EDITOR:
		return true
	return is_protected() and get_action() == "allow"


func get_action() -> String:
	return str(status.get("action", "allow"))


func get_verdict() -> String:
	return str(status.get("verdict", ""))


func get_trust() -> int:
	return int(status.get("trust", 0))


## Hints for the player: an Array of { "id", "code", "title", "message" }.
## Only what the player can fix is disclosed (Secure Boot, TPM, VT-d, game
## files, connection, drivers, bans); anything else arrives as ARGUS-500.
func get_messages() -> Array:
	var messages: Variant = status.get("messages", [])
	return messages if typeof(messages) == TYPE_ARRAY else []


## Human-readable lines built from get_messages(), each starting with its
## code ("AEGIS-101 · Secure Boot выключен. Включите …") unless with_codes is false.
func get_hint_lines(with_codes: bool = true) -> PackedStringArray:
	var lines := PackedStringArray()
	for m in get_messages():
		if typeof(m) != TYPE_DICTIONARY:
			continue
		var title := str(m.get("title", ""))
		var text := str(m.get("message", ""))
		var line := title if text == "" else "%s. %s" % [title.trim_suffix("."), text]
		var code := str(m.get("code", ""))
		lines.append("%s · %s" % [code, line] if with_codes and code != "" else line)
	return lines


## Error codes of the current messages, e.g. ["AEGIS-101"]. A kick or ban
## without a disclosed reason gives ["ARGUS-500"].
func get_error_codes() -> PackedStringArray:
	var codes := PackedStringArray()
	for m in get_messages():
		if typeof(m) == TYPE_DICTIONARY:
			var code := str(m.get("code", ""))
			if code != "" and not codes.has(code):
				codes.append(code)
	var action := get_action()
	if codes.is_empty() and (action == "kick" or action == "ban"):
		codes.append(CODE_HIDDEN)
	return codes


## The code the player quotes to support, e.g. "D857-2A8B-C1F0".
## Show it on every refusal screen. Empty when there is no session.
func get_appeal_code() -> String:
	var code := str(status.get("appeal_code", ""))
	if code != "":
		return code
	# Same rule as the server: the first 12 hex digits of the session id.
	var hex := session_id.trim_prefix("ps_")
	if hex.length() < 12:
		return ""
	hex = hex.substr(0, 12).to_upper()
	return "%s-%s-%s" % [hex.substr(0, 4), hex.substr(4, 4), hex.substr(8, 4)]


## Page that explains `code` (help_url from panther-launcher.json), for a
## "Подробнее" button: OS.shell_open(PantherAC.get_help_url(code)).
## Empty when the launcher has no help_url.
func get_help_url(code: String = "") -> String:
	var base := str(status.get("help_url", "")).get_slice("#", 0)
	if not (base.begins_with("https://") or base.begins_with("http://")):
		return ""
	return base if code == "" else "%s#%s" % [base, code]


## Restarts the game through the launcher. Call it when started_by_launcher()
## is false in an exported build. Returns false when the launcher is missing.
func relaunch_through_launcher() -> bool:
	var launcher := OS.get_executable_path().get_base_dir().path_join(LAUNCHER_NAME)
	if not FileAccess.file_exists(launcher):
		return false
	if OS.create_process(launcher, OS.get_cmdline_user_args()) <= 0:
		return false
	get_tree().quit()
	return true


## Engine switches a player has no business using. The launcher already
## refuses them (DAEDALUS-302); this is the check for a game started some
## other way. Godot 4 keeps most engine switches out of
## OS.get_cmdline_args(), so their effects are checked as well: the time
## scale at startup, an attached debugger and the debug drawing flags.
## Call it in exported builds: the editor's own debugger counts as "--debug".
func forbidden_arguments() -> PackedStringArray:
	var found := PackedStringArray()
	for arg in OS.get_cmdline_args():
		var name := arg.split("=")[0].to_lower()
		if FORBIDDEN_ARGS.has(name) and not found.has(name):
			found.append(name)
	var effects := {
		"--time-scale": not is_equal_approx(_start_time_scale, 1.0),
		"--debug": EngineDebugger.is_active(),
		"--debug-collisions": is_inside_tree() and get_tree().debug_collisions_hint,
		"--debug-navigation": is_inside_tree() and get_tree().debug_navigation_hint,
		"--debug-paths": is_inside_tree() and get_tree().debug_paths_hint,
	}
	for name in effects:
		if effects[name] and not found.has(name):
			found.append(name)
	return found


## Godot reads override.cfg next to the executable and lets it replace project
## settings. Shipping builds have none, so its presence means tampering.
func has_override_file() -> bool:
	return FileAccess.file_exists(OS.get_executable_path().get_base_dir().path_join("override.cfg"))


func _is_stale() -> bool:
	var updated := float(status.get("updated", 0))
	if updated <= 0.0:
		return true
	return Time.get_unix_time_from_system() - updated > STALE_AFTER_SECONDS


func _poll() -> void:
	# The launcher replaces the file atomically; a failed read just means "try again".
	var file := FileAccess.open(_status_path, FileAccess.READ)
	if file != null:
		var parsed: Variant = JSON.parse_string(file.get_as_text())
		file.close()
		if typeof(parsed) == TYPE_DICTIONARY and str(parsed.get("session_id", "")) == session_id:
			var changed := false
			for key in ["state", "verdict", "action", "trust"]:
				if status.get(key) != parsed.get(key):
					changed = true
			status = parsed
			if changed:
				status_changed.emit(status)
	var action := get_action()
	if (action == "kick" or action == "ban") and not _violation_sent:
		_violation_sent = true
		violation.emit(action, get_messages())
	if _is_stale() and not status.is_empty() and not _lost_sent:
		_lost_sent = true
		protection_lost.emit()
