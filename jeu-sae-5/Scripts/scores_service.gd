extends RefCounted
class_name ScoresService

# Stockage en mémoire (remplacé par la base de données plus tard).
static var _entries: Array[Dictionary] = []

const WORLD_COUNT := 3
const LEVELS_PER_WORLD := 4


static func record_result(world: int, level: int, p1_name: String, p2_name: String, time_ms: int, score: int) -> void:
	_entries.append({
		"world": world,
		"level": level,
		"p1_name": p1_name,
		"p2_name": p2_name,
		"time_ms": time_ms,
		"score": score,
	})


static func get_leaderboard(world: int, level: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry in _entries:
		if entry["world"] == world and entry["level"] == level:
			result.append(entry)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["score"] != b["score"]:
			return a["score"] > b["score"]
		return a["time_ms"] < b["time_ms"]
	)
	return result


static func get_best_by_level(world: int) -> Array:
	var best: Array = []
	best.resize(LEVELS_PER_WORLD)
	best.fill(null)
	for level in range(LEVELS_PER_WORLD):
		var board := get_leaderboard(world, level)
		if board.size() > 0:
			best[level] = board[0]
	return best


static func format_time(time_ms: int) -> String:
	if time_ms < 0:
		return "--:--"
	var total_seconds := int(time_ms / 1000)
	var minutes := int(total_seconds / 60)
	var seconds := total_seconds % 60
	var centis := int((time_ms % 1000) / 10)
	if minutes > 0:
		return "%d:%02d.%02d" % [minutes, seconds, centis]
	return "%02d.%02d" % [seconds, centis]


static func team_name(entry: Dictionary) -> String:
	return "%s & %s" % [entry["p1_name"], entry["p2_name"]]
