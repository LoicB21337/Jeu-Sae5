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
	record_result(0, 0, "Alice", "Bob", 83.45, 1200)
	record_result(0, 0, "Bob", "Alice", 91.00, 1100) # meme duo (ordre inverse) -> doit fusionner
	record_result(0, 0, "Chloe", "Max", 95.20, 980)
	record_result(0, 1, "Alice", "Chloe", 102.30, 1100)
	record_result(0, 1, "Leo", "Max", 115.00, 900)
	record_result(0, 2, "Alice", "Bob", 143.50, 760)

	# Monde 2
	record_result(1, 0, "Nina", "Leo", 120.00, 1050)
	record_result(1, 1, "Alice", "Max", 134.20, 990)

	# Monde 3
	record_result(2, 0, "Chloe", "Nina", 150.00, 870)


# Enregistre le resultat d'une partie pour une equipe (2 joueurs).
# Une "equipe" est identifiee par la paire de joueurs, peu importe l'ordre
# (Alice & Bob = Bob & Alice). On normalise donc l'ordre avant stockage.
static func record_result(world: int, level: int, p1_name: String, p2_name: String, time_s: float, score: int) -> void:
	var names := _sorted_names(p1_name, p2_name)
	_entries.append({
		"world": world,
		"level": level,
		"p1_name": names[0],
		"p2_name": names[1],
		"team_key": team_key(p1_name, p2_name),
		"time_s": time_s,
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
		if int(a["score"]) != int(b["score"]):
			return int(a["score"]) > int(b["score"])
		return float(a["time_s"]) < float(b["time_s"])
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


# Formate un temps (en secondes) pour l'affichage.
static func format_time(time_s: float) -> String:
	if time_s < 0:
		return "--"
	return "%.2f s" % time_s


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
	return float(a["time_s"]) < float(b["time_s"])
