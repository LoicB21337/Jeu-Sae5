extends Control
# Écran d'attente : on voit les deux joueurs et le code de salle.
# Le serveur tient l'état autoritaire (maître, rôles, déconnexions) via Session.

const SELECTION_SCENE := "res://Scenes/level_select.tscn"
const GAME_SCENE := "res://Scenes/level.tscn"
const MENU_SCENE := "res://Scenes/main_menu.tscn"

@onready var room_code_label: Button = $Center/InfoPanel/InfoBox/RoomCode
@onready var players_box: HBoxContainer = $Center/Players
@onready var player1_panel: PanelContainer = $Center/Players/Player1
@onready var player2_panel: PanelContainer = $Center/Players/Player2
@onready var swap_button: Button = $Center/Players/Swap
@onready var player1_status: Label = $Center/Players/Player1/Player1Box/Player1Status
@onready var player2_status: Label = $Center/Players/Player2/Player2Box/Player2Status
@onready var play: Button = $Center/Buttons/Play
@onready var choose_level: Button = $Center/Buttons/ChooseLevel
@onready var message: Label = $Center/Message

# Message affiché quand deux sessions utilisent le même compte.
const DUPLICATE_ACCOUNT_MESSAGE := "Impossible de jouer : les deux sessions utilisent le même compte."

# Empêche de traiter deux fois un départ (refus serveur + déconnexion).
var _leaving: bool = false

# État affiché. En réseau, il vient du serveur ; hors réseau, il sert au test local.
var player1_connected: bool = true
var player2_connected: bool = false
var is_master: bool = true

# Gestion de l'ordre visuel des cartes (Joueur 1 à gauche par défaut).
var state_initialized: bool = false
var visual_swapped: bool = false
var swap_pending: bool = false

# Animation en cours et éventuel échange demandé pendant celle-ci.
var animating_swap: bool = false
var has_pending_swap: bool = false
var pending_swap_target: bool = false


func _ready() -> void:
	# Session.room_code est rempli par le lobby ; affiche ---- si on lance la scène seule.
	var code := Session.room_code.strip_edges()
	room_code_label.text = "Code de salle : %s" % (code if not code.is_empty() else "----")

	if not Session.lobby_state_changed.is_connected(_on_lobby_state_changed):
		Session.lobby_state_changed.connect(_on_lobby_state_changed)
	if not Session.session_rejected.is_connected(_on_session_rejected):
		Session.session_rejected.connect(_on_session_rejected)
	if not Session.start_refused.is_connected(_on_start_refused):
		Session.start_refused.connect(_on_start_refused)
	if not multiplayer.server_disconnected.is_connected(_on_server_disconnected):
		multiplayer.server_disconnected.connect(_on_server_disconnected)

	# Le refus a pu arriver juste avant l'ouverture de cet écran.
	if not Session.last_error.is_empty():
		_on_session_rejected(Session.last_error)
		return

	# Scene lancée seule (sans passer par le menu) : on se considère joueur 1
	# et on simule la présence du second joueur pour pouvoir tester l'interface.
	if Session.player_slot == 0:
		Session.player_slot = 1
	if not Session.has_network_peer():
		player2_connected = true

	# En réseau, on demande l'état courant au serveur (maître, rôles, ordre).
	if Session.has_network_peer() and not multiplayer.is_server():
		Session.request_lobby_state.rpc_id(1)

	# Charge la progression du duo pour savoir quel niveau lancer par défaut.
	Session.refresh_progress()
	refresh()


# À appeler depuis le réseau quand un joueur arrive ou part.
func set_player1_connected(value: bool) -> void:
	player1_connected = value
	refresh()


func set_player2_connected(value: bool) -> void:
	player2_connected = value
	refresh()


# Met à jour les cartes et n'active les boutons que pour le maître.
func refresh() -> void:
	player1_status.text = "Connecté" if player1_connected else "En attente…"
	player2_status.text = "Connecté" if player2_connected else "En attente…"

	var both_connected := player1_connected and player2_connected
	var duplicate_account: bool = Session.has_duplicate_accounts()
	var can_control := both_connected and is_master and not duplicate_account

	play.disabled = not can_control
	choose_level.disabled = not can_control
	swap_button.disabled = not can_control or swap_pending or animating_swap

	if duplicate_account:
		_show_message(DUPLICATE_ACCOUNT_MESSAGE)
	elif message.text == DUPLICATE_ACCOUNT_MESSAGE:
		_show_message("")


# État reçu du serveur : met à jour les statuts, le contrôle et l'ordre des cartes.
func _on_lobby_state_changed(p1_connected: bool, p2_connected: bool, local_is_master: bool, swapped: bool) -> void:
	player1_connected = p1_connected
	player2_connected = p2_connected
	is_master = local_is_master
	swap_pending = false

	_handle_card_order(swapped)
	# Un nouveau partenaire vient peut-être d'arriver : recharge la progression
	# du duo (elle dépend des deux comptes).
	Session.refresh_progress()
	refresh()


# Gère l'ordre Joueur 1 / Joueur 2 et lance l'animation si nécessaire.
func _handle_card_order(swapped: bool) -> void:
	if not state_initialized:
		state_initialized = true
		visual_swapped = swapped
		_apply_card_order(swapped)
		return

	if swapped == visual_swapped:
		return

	if animating_swap:
		pending_swap_target = swapped
		has_pending_swap = true
		return

	_start_swap_animation(swapped)


# Replace les cartes dans l'ordre demandé, sans animation.
func _apply_card_order(swapped: bool) -> void:
	var order: Array[Control] = [player1_panel, swap_button, player2_panel]
	if swapped:
		order = [player2_panel, swap_button, player1_panel]

	for i in order.size():
		players_box.move_child(order[i], i)


# Fait se croiser les deux cartes, puis laisse la nouvelle disposition en place.
func _start_swap_animation(target_swapped: bool) -> void:
	animating_swap = true
	refresh()

	var p1_start := player1_panel.position
	var p2_start := player2_panel.position
	var top_y := minf(p1_start.y, p2_start.y) - 40.0

	# Une carte passe devant l'autre pendant le croisement.
	player1_panel.z_index = 1
	player2_panel.z_index = 0

	var lift := create_tween().set_parallel(true)
	lift.tween_property(player1_panel, "position", Vector2(p1_start.x, top_y), 0.15) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	lift.tween_property(player2_panel, "position", Vector2(p2_start.x, top_y), 0.15) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	await lift.finished

	var cross := create_tween().set_parallel(true)
	cross.tween_property(player1_panel, "position", p2_start, 0.2) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	cross.tween_property(player2_panel, "position", p1_start, 0.2) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	await cross.finished

	player1_panel.z_index = 0
	player2_panel.z_index = 0
	visual_swapped = target_swapped
	_apply_card_order(target_swapped)

	# Laisse le HBox replacer les cartes avant une éventuelle animation suivante.
	await get_tree().process_frame
	animating_swap = false
	refresh()

	if has_pending_swap:
		has_pending_swap = false
		if pending_swap_target != visual_swapped:
			_start_swap_animation(pending_swap_target)


# Le maître demande l'échange des rôles. L'animation attend la réponse du serveur.
func _on_swap_pressed() -> void:
	if swap_button.disabled:
		return

	swap_pending = true
	refresh()

	if Session.has_network_peer():
		Session.request_swap.rpc_id(1)
	else:
		# Mode test local : on anime directement.
		swap_pending = false
		_handle_card_order(not visual_swapped)


# Lance la partie (le serveur a déjà chargé le même niveau de son côté).
func _on_play_pressed() -> void:
	if play.disabled:
		return
	if not ResourceLoader.exists(GAME_SCENE):
		push_warning("Scène de jeu introuvable : %s" % GAME_SCENE)
		return

	Session.ensure_selected_scene()
	if Session.selected_scene_code.is_empty():
		push_warning("Aucun niveau disponible pour lancer la partie.")
		return

	if Session.has_network_peer():
		# Le serveur prévient les deux clients et mémorise le niveau choisi.
		Session.request_start_game.rpc_id(1, Session.selected_scene_code)
	else:
		get_tree().change_scene_to_file(GAME_SCENE)


# Ouverture de la sélection de niveau dès que les deux joueurs sont là.
func _on_choose_level_pressed() -> void:
	if choose_level.disabled:
		return
	if not ResourceLoader.exists(SELECTION_SCENE):
		push_warning("Sélection de niveau introuvable : %s" % SELECTION_SCENE)
		return

	if Session.has_network_peer():
		# Tous les clients doivent voir le même écran de sélection.
		Session.request_scene_change.rpc_id(1, SELECTION_SCENE)
	else:
		get_tree().change_scene_to_file(SELECTION_SCENE)


# Affiche (ou masque) un message sous le panneau de la salle.
func _show_message(text: String) -> void:
	message.text = text
	message.visible = not text.is_empty()


# Le serveur a refusé cette session : prévenir puis revenir au menu principal.
func _on_session_rejected(reason: String) -> void:
	if _leaving:
		return
	Session.last_error = reason
	_show_message(reason)

	# Laisse le temps de lire le message avant de quitter la salle.
	await get_tree().create_timer(1.5).timeout
	_leave_to_menu()


# Le serveur refuse le lancement de la partie (comptes identiques ou pas
# encore vérifiés). On garde le joueur dans la salle pour qu'il réessaie.
func _on_start_refused(reason: String) -> void:
	if _leaving:
		return
	_show_message(reason)


# Coupure inattendue : on revient au menu avec un message si le serveur n'a
# pas déjà expliqué la raison (cas d'un refus de compte).
func _on_server_disconnected() -> void:
	if _leaving:
		return
	if Session.last_error.is_empty():
		Session.last_error = "Connexion au serveur interrompue."
	_leave_to_menu()


# Ferme la connexion puis revient au menu principal, sans laisser de pair
# réseau actif en arrière-plan.
func _leave_to_menu() -> void:
	if _leaving:
		return
	_leaving = true
	if Session.has_network_peer():
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	Session.reset_lobby()
	get_tree().change_scene_to_file(MENU_SCENE)


func _on_back_pressed() -> void:
	_leave_to_menu()


func _on_room_code_pressed() -> void:
	DisplayServer.clipboard_set(Session.room_code)
