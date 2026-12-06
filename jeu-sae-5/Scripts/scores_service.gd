extends RefCounted
class_name ScoresService

# Service de lecture/ecriture des scores.
# Pour l'instant les donnees sont gardees en memoire (pas de stockage local).
# Plus tard : remplacer l'implementation par des appels base de donnees,
# sans changer l'interface utilisee par les menus.
static var _entries: Array[Dictionary] = []

# Nombre de niveaux affiches par monde dans le tableau des scores.
const LEVELS_PER_WORLD := 4


# Initialise des fausses donnees pour tester l'affichage.
# A supprimer quand la base de donnees sera branchee.
static func _static_init() -> void:
	# Monde 1
	record_result(0, 0, "Alice", "Bob", 83450, 1200)
	record_result(0, 0, "Bob", "Alice", 91000, 1100) # meme duo (ordre inverse) -> doit fusionner
	record_result(0, 0, "Chloe", "Max", 95200, 980)
	record_result(0, 1, "Alice", "Chloe", 102300, 1100)
	record_result(0, 1, "Leo", "Max", 115000, 900)
	record_result(0, 3, "Alice", "Bob", 143500, 760)

	# Monde 2
	record_result(1, 0, "Nina", "Leo", 120000, 1050)
	record_result(1, 2, "Alice", "Max", 134200, 990)

	# Monde 3
	record_result(2, 0, "Chloe", "Nina", 150000, 870)


# Enregistre le resultat d'une partie pour une equipe (2 joueurs).
# Une "equipe" est identifiee par la paire de joueurs, peu importe l'ordre
# (Alice & Bob = Bob & Alice). On normalise donc l'ordre avant stockage.
static func record_result(world: int, level: int, p1_name: String, p2_name: String, time_ms: int, score: int) -> void:
	var names := _sorted_names(p1_name, p2_name)
	_entries.append({
		"world": world,
		"level": level,
		"p1_name": names[0],
		"p2_name": names[1],
		"team_key": team_key(p1_name, p2_name),
		"time_ms": time_ms,
		"score": score,
	})


# Retourne le meilleur resultat par equipe pour ce niveau,
# trie par meilleur score puis meilleur temps.
# Le meme duo dans un ordre different compte comme la meme equipe.
static func get_leaderboard(world: int, level: int) -> Array[Dictionary]:
	var best_by_team: Dictionary = {}
	for entry in _entries:
		if entry["world"] != world or entry["level"] != level:
			continue
		var key: String = str(entry.get("team_key", team_key(str(entry["p1_name"]), str(entry["p2_name"]))))
		if not best_by_team.has(key) or _is_better(entry, best_by_team[key]):
			best_by_team[key] = entry

	var result: Array[Dictionary] = []
	for key in best_by_team.keys():
		result.append(best_by_team[key])
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["score"] != b["score"]:
			return int(a["score"]) > int(b["score"])
		return int(a["time_ms"]) < int(b["time_ms"])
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


# Cle stable d'equipe (ordre indiffeent, insensible a la casse/espaces).
static func team_key(p1_name: String, p2_name: String) -> String:
	var names := _sorted_names(p1_name, p2_name)
	return names[0].to_lower() + "||" + names[1].to_lower()


# Trie les deux noms pour avoir un ordre canonique.
static func _sorted_names(p1_name: String, p2_name: String) -> Array[String]:
	var a := p1_name.strip_edges()
	var b := p2_name.strip_edges()
	if a.to_lower() <= b.to_lower():
		return [a, b]
	return [b, a]


# Vrai si "a" est un meilleur resultat que "b" (score plus haut, puis temps plus bas).
static func _is_better(a: Dictionary, b: Dictionary) -> bool:
	if int(a["score"]) != int(b["score"]):
		return int(a["score"]) > int(b["score"])
	return int(a["time_ms"]) < int(b["time_ms"])
