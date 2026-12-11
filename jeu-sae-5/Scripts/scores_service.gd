extends RefCounted
class_name ScoresService

# Service utilitaire pour l'affichage des temps.
# Les classements réels sont chargés depuis l'API par scores_menu.gd.

# Formate un temps (en secondes) pour l'affichage.
static func format_time(time_s: float) -> String:
	if time_s < 0.0:
		return "--"
	var minutes := int(time_s) / 60
	var seconds := fmod(time_s, 60.0)
	if minutes > 0:
		return "%d:%05.2f" % [minutes, seconds]
	return "%.2f s" % seconds


# Formate un temps (en millisecondes) pour l'affichage.
static func format_time_ms(time_ms: int) -> String:
	if time_ms <= 0:
		return "--"
	return format_time(float(time_ms) / 1000.0)
