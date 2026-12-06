extends RefCounted
class_name ScoresService

# Service de lecture/ecriture des scores.
# Pour l'instant les donnees sont gardees en memoire (pas de stockage local).
# Plus tard : remplacer l'implementation par des appels base de donnees,
# sans changer l'interface utilisee par les menus.
static var _entries: Array[Dictionary] = []

# Nombre de mondes / niveaux affiches dans le tableau des scores.
const WORLD_COUNT := 3
const LEVELS_PER_WORLD := 4


# Enregistre le resultat d'une partie pour une equipe (2 joueurs).
# Une "equipe" est identifiee par la paire (p1_name, p2_name), ce qui permet
# au meme joueur 1 de jouer avec plusieurs joueurs 2.
static func record_result(world: int, level: int, p1_name: String, p2_name: String, time_ms: int, score: int) -> void:
	_entries.append({
		"world": world,
		"level": level,
		"p1_name": p1_name,
		"p2_name": p2_name,
		"time_ms": time_ms,
		"score": score,
	})


# Retourne toutes les equipes ayant un resultat pour ce niveau,
# triees par meilleur score puis meilleur temps.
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


# Retourne le meilleur resultat par niveau pour un monde (4 niveaux).
# Index = numero du niveau, valeur = entree ou null si aucun resultat.
static func get_best_by_level(world: int) -> Array:
	var best: Array = []
	best.resize(LEVELS_PER_WORLD)
	best.fill(null)
	for level in range(LEVELS_PER_WORLD):
		var board := get_leaderboard(world, level)
		if board.size() > 0:
			best[level] = board[0]
	return best


# Formate un temps en millisecondes pour l'affichage (mm:ss.cc ou ss.cc).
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


# Nom affiche pour une equipe (les deux joueurs de la partie).
static func team_name(entry: Dictionary) -> String:
	return "%s & %s" % [entry["p1_name"], entry["p2_name"]]
