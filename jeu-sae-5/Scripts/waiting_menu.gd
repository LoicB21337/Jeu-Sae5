extends Control
# Écran d'attente (frontend) : on voit les deux joueurs et le code de salle.
# Le réseau sera branché plus tard ; pour l'instant les boutons sont locaux.

const SELECTION_SCENE := "res://Scenes/level_select.tscn"
const MENU_SCENE := "res://Scenes/main_menu.tscn"

@onready var room_code_label: Label = $Center/InfoPanel/InfoBox/RoomCode
@onready var host_status: Label = $Center/Players/Host/HostBox/HostStatus
@onready var guest_status: Label = $Center/Players/Guest/GuestBox/GuestStatus
@onready var choose_level: Button = $Center/Buttons/ChooseLevel

# Le créateur de la salle est déjà présent ; l'invité arrive quand le réseau sera branché.
var host_connected: bool = true
var guest_connected: bool = false


func _ready() -> void:
	# Session.room_code est rempli par le lobby ; affiche ---- si on lance la scène seule.
	var code := Session.room_code.strip_edges()
	room_code_label.text = "Code de salle : %s" % (code if not code.is_empty() else "----")
	# set_guest_connected(true)  # Décommenter la ligne pour tester le bouton en frontend.
	refresh()


# À appeler depuis le réseau quand un joueur arrive ou part.
func set_host_connected(value: bool) -> void:
	host_connected = value
	refresh()


func set_guest_connected(value: bool) -> void:
	guest_connected = value
	refresh()


# Met à jour les deux cartes et verrouille la sélection tant qu'on n'est pas à 2.
func refresh() -> void:
	host_status.text = "Connecté" if host_connected else "En attente…"
	guest_status.text = "Connecté" if guest_connected else "En attente…"
	choose_level.disabled = not (host_connected and guest_connected)


# Ouverture de la sélection de niveau dès que les deux joueurs sont là.
# Tant que la scène n'existe pas sur cette branche (issue de develop), on évite le crash.
func _on_choose_level_pressed() -> void:
	if choose_level.disabled:
		return
	if not ResourceLoader.exists(SELECTION_SCENE):
		push_warning("Sélection de niveau indisponible sur cette branche : fusionne feature/levels-menu.")
		return
	get_tree().change_scene_to_file(SELECTION_SCENE)


func _on_back_pressed() -> void:
	# On quitte la salle : sinon la connexion reste active en arrière-plan.
	if multiplayer.has_multiplayer_peer():
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	get_tree().change_scene_to_file(MENU_SCENE)
